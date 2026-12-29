//! Build device images separately from pure emission, retaining failing inputs
//! and transferring validated image ownership to the host emitter's caller.
const std = @import("std");
const backend = @import("../backend/gpu.zig");
const metal_image = @import("../backend/gpu/metal_image.zig");
const matmul = @import("../backend/gpu/matmul.zig");
const gelu_pair = @import("../backend/gpu/gelu_pair.zig");
const layer_norm = @import("../backend/gpu/layer_norm.zig");
const softmax_adjoint = @import("../backend/gpu/softmax_adjoint.zig");
const softmax_forward = @import("../backend/gpu/softmax_forward.zig");
const compensated_sum = @import("../backend/gpu/compensated_sum.zig");
const spirv_fma = @import("../backend/gpu/spirv_fma.zig");
const mir = @import("../mir/mir.zig");
const Sink = @import("../diagnostics/sink.zig").Sink;
const toolchain = @import("toolchain.zig");

pub const Result = union(enum) {
    images: []backend.Image,
    failure: toolchain.Failure,
    defect: void,
};

const Intermediates = struct {
    source: []const u8,
    checked: []const u8,
    image: []const u8,
    fma_image: ?[]const u8,

    fn init(gpa: std.mem.Allocator, prefix: []const u8, function: mir.FunctionId, mode: []const u8, profile: backend.Profile) !Intermediates {
        const suffix = switch (profile) {
            .software => "",
            .guarded => ".guarded",
            .preserve => ".preserve",
        };
        const source = try std.fmt.allocPrint(gpa, "{s}.gpu-{d}{s}{s}.mlir", .{ prefix, function.index(), mode, suffix });
        errdefer gpa.free(source);
        const checked = try std.fmt.allocPrint(gpa, "{s}.gpu-{d}{s}{s}.checked.mlir", .{ prefix, function.index(), mode, suffix });
        errdefer gpa.free(checked);
        const image = try std.fmt.allocPrint(gpa, "{s}.gpu-{d}{s}{s}.spv", .{ prefix, function.index(), mode, suffix });
        errdefer gpa.free(image);
        const fma_image = if (profile == .software) null else try std.fmt.allocPrint(gpa, "{s}.gpu-{d}{s}{s}-fma.spv", .{ prefix, function.index(), mode, suffix });
        return .{ .source = source, .checked = checked, .image = image, .fma_image = fma_image };
    }

    fn deinit(self: Intermediates, gpa: std.mem.Allocator) void {
        gpa.free(self.source);
        gpa.free(self.checked);
        gpa.free(self.image);
        if (self.fma_image) |path| gpa.free(path);
    }

    fn finish(self: Intermediates, gpa: std.mem.Allocator, io: std.Io, succeeded: bool, keep: bool, retain_failure: bool) void {
        if ((succeeded and !keep) or (!succeeded and !retain_failure)) self.remove(gpa, io);
    }

    fn remove(self: Intermediates, gpa: std.mem.Allocator, io: std.Io) void {
        for ([_]?[]const u8{ self.source, self.checked, self.image, self.fma_image }) |maybe_path| {
            if (maybe_path) |path| std.Io.Dir.cwd().deleteFile(io, path) catch {};
        }
        if (self.fma_image == null) {
            for (metal_image.names) |entry| removeMetal(gpa, io, self.image, entry);
            removeMetal(gpa, io, self.image, matmul.native_rows_entry);
            removeMetal(gpa, io, self.image, gelu_pair.entry);
            for (layer_norm.entries) |entry| removeMetal(gpa, io, self.image, entry);
            removeMetal(gpa, io, self.image, softmax_adjoint.entry);
        } else {
            removeMetal(gpa, io, self.image, metal_image.matrix_classifier);
            removeMetal(gpa, io, self.image, "packed-" ++ metal_image.matrix_classifier);
            removeMetal(gpa, io, self.image, softmax_forward.entry);
            removeMetal(gpa, io, self.fma_image.?, softmax_forward.entry);
            for (compensated_sum.entries) |entry| {
                removeMetal(gpa, io, self.image, entry);
                removeMetal(gpa, io, self.fma_image.?, entry);
            }
            for (metal_image.names) |entry| {
                removeMetal(gpa, io, self.image, entry);
                removeMetal(gpa, io, self.fma_image.?, entry);
            }
        }
    }
    fn removeMetal(gpa: std.mem.Allocator, io: std.Io, image: []const u8, entry: []const u8) void {
        for ([_][]const u8{ "spv", "metal" }) |extension| {
            const path = std.fmt.allocPrint(gpa, "{s}.{s}.{s}", .{ image, entry, extension }) catch continue;
            defer gpa.free(path);
            std.Io.Dir.cwd().deleteFile(io, path) catch {};
        }
    }
};

/// Frees the image bytes and their containing array. A tool failure instead
/// transfers its output buffer to the caller, just as toolchain.build does.
pub fn deinitImages(gpa: std.mem.Allocator, images: []backend.Image) void {
    for (images) |image| freeImage(gpa, image);
    gpa.free(images);
}

fn freeImage(gpa: std.mem.Allocator, image: backend.Image) void {
    gpa.free(image.bytes);
    if (image.guarded) |bytes| gpa.free(bytes);
    if (image.preserve) |bytes| gpa.free(bytes);
    if (image.guarded_fma) |bytes| gpa.free(bytes);
    if (image.preserve_fma) |bytes| gpa.free(bytes);
    if (image.metal_entries) |bytes| gpa.free(bytes);
}

/// Removes the inputs belonging to these images after the complete host
/// artifact succeeds. Callers retaining inputs during preparation can defer
/// this until host lowering and linking have succeeded as well.
pub fn removeInputs(
    gpa: std.mem.Allocator,
    io: std.Io,
    prefix: []const u8,
    images: []const backend.Image,
) void {
    for (images) |image| removeInput(gpa, io, prefix, .{ .function = image.function, .kind = image.kind, .other = image.other });
}

/// Host emission only retains the identities of its device images.
pub const Input = backend.ImageIdentity;

pub fn removeRecordedInputs(gpa: std.mem.Allocator, io: std.Io, prefix: []const u8, inputs: []const Input) void {
    for (inputs) |input| removeInput(gpa, io, prefix, input);
}

fn removeInput(gpa: std.mem.Allocator, io: std.Io, prefix: []const u8, input: Input) void {
    var suffix: [32]u8 = undefined;
    const mode = input.suffix(&suffix);
    for (std.enums.values(backend.Profile)) |profile| {
        const path = Intermediates.init(gpa, prefix, input.function, mode, profile) catch continue;
        defer path.deinit(gpa);
        path.remove(gpa, io);
    }
}

/// MIR verification and candidate admission belong to the backend. The driver
/// only writes the returned sources and invokes the shared toolchain. With no
/// admitted candidates this returns an empty owned slice and starts no tool.
pub fn prepare(
    gpa: std.mem.Allocator,
    io: std.Io,
    module: *const mir.Module,
    sink: *Sink,
    prefix: []const u8,
    keep: bool,
    retain_failure: bool,
    native_metal: bool,
) !Result {
    if (!@import("build_options").gpu) return .{ .images = try gpa.alloc(backend.Image, 0) };
    const sources = (try backend.emitAll(gpa, module, sink)) orelse return .defect;
    defer {
        for (sources) |source| gpa.free(source.mlir);
        gpa.free(sources);
    }

    var root_count: usize = 0;
    for (sources) |source| {
        if (source.profile == .software) root_count += 1;
    }
    const images = try gpa.alloc(backend.Image, root_count);
    var image_count: usize = 0;
    var succeeded = false;
    defer if (!succeeded) {
        for (images[0..image_count]) |image| freeImage(gpa, image);
        gpa.free(images);
    };

    const paths = try gpa.alloc(Intermediates, sources.len);
    defer gpa.free(paths);
    var path_count: usize = 0;
    defer for (paths[0..path_count]) |path| {
        // Builds retain failed inputs. Tests settle temporary inputs even
        // when preparation exits before it can return owned images.
        path.finish(gpa, io, succeeded, keep, retain_failure);
        path.deinit(gpa);
    };

    for (sources, 0..) |source, i| {
        var suffix: [32]u8 = undefined;
        const input: Input = .{ .function = source.function, .kind = source.kind, .other = source.other };
        paths[i] = try Intermediates.init(gpa, prefix, source.function, input.suffix(&suffix), source.profile);
        path_count += 1;
        const path = paths[i];
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path.source, .data = source.mlir });
        const failure = switch (source.format) {
            .spirv => try toolchain.gpuImage(gpa, io, path.source, path.checked, path.image),
            .staging => try toolchain.gpuStructuredImage(gpa, io, path.source, path.checked, path.image),
        };
        if (failure) |refusal| return .{ .failure = refusal };
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path.image, gpa, .unlimited);
        switch (source.profile) {
            .software => {
                images[image_count] = .{
                    .function = source.function,
                    .other = source.other,
                    .bytes = bytes,
                    .kind = source.kind,
                    .strict_f64 = source.strict_f64,
                    .mixed_conversion = source.mixed_conversion,
                    .int64_storage = source.int64_storage,
                };
                image_count += 1;
                if (native_metal and toolchain.Tool.metal_shader_converter.enabled() and
                    !source.strict_f64 and !source.int64_storage and !source.mixed_conversion)
                {
                    var native: std.ArrayList(u8) = .empty;
                    defer native.deinit(gpa);
                    for (metal_image.names) |entry| {
                        const semantic: NativeSpecialization = if (source.kind == .map_split_typed and source.function == module.gpu_gelu_pair and std.mem.eql(u8, entry, "linea_map_split")) .gelu else if (source.kind == .zip_uniform and source.function == module.gpu_layer_norm_inverse and std.mem.eql(u8, entry, "linea_zip")) .{ .layer_norm = source.function } else if (source.kind == .zip_uniform and source.function == module.gpu_softmax_adjoint and std.mem.eql(u8, entry, "linea_zip")) .{ .softmax_adjoint = source.function } else .none;
                        if (try appendNativeEntry(gpa, io, bytes, path.image, entry, entry, &native, semantic)) |refusal|
                            return .{ .failure = refusal };
                    }
                    if (native.items.len != 0) images[image_count - 1].metal_entries = try native.toOwnedSlice(gpa);
                }
            },
            .guarded, .preserve => {
                const image = &images[image_count - 1];
                std.debug.assert(image.function == source.function and image.kind == source.kind and image.other == source.other);
                if (source.profile == .guarded) image.guarded = bytes else image.preserve = bytes;
                const fma_path = path.fma_image.?;
                if (try spirv_fma.variant(gpa, bytes)) |fma_bytes| {
                    if (source.profile == .guarded) image.guarded_fma = fma_bytes else image.preserve_fma = fma_bytes;
                    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = fma_path, .data = fma_bytes });
                    if (try toolchain.validateGpuImage(gpa, io, fma_path)) |refusal| return .{ .failure = refusal };
                } else std.Io.Dir.cwd().deleteFile(io, fma_path) catch {};
                // Matrix admission remains integer-only. Other eligible
                // callbacks also carry the existing strict guarded profile
                // for devices that qualify the native rounding mode.
                if (native_metal and toolchain.Tool.metal_shader_converter.enabled() and
                    source.profile == .guarded and !source.strict_f64 and !source.int64_storage and !source.mixed_conversion)
                {
                    var native: std.ArrayList(u8) = .empty;
                    defer native.deinit(gpa);
                    if (image.metal_entries) |previous| try native.appendSlice(gpa, previous);
                    if (source.kind == .matmul) {
                        if (try appendNativeEntry(gpa, io, bytes, path.image, metal_image.matrix_classifier, metal_image.matrix_classifier, &native, .none)) |refusal|
                            return .{ .failure = refusal };
                    } else {
                        const guarded = image.guarded_fma orelse bytes;
                        const guarded_path = if (image.guarded_fma != null) fma_path else path.image;
                        for (metal_image.names) |entry| {
                            const name = try std.fmt.allocPrint(gpa, "guarded:{s}", .{entry});
                            defer gpa.free(name);
                            const semantic: NativeSpecialization = if (source.kind == .reduce and source.function == module.gpu_add_elements and std.mem.eql(u8, entry, "linea_axis_reduce_regular")) .{ .compensated_sum = source.function } else if (source.kind == .zip_uniform and source.function == module.gpu_softmax_forward and std.mem.eql(u8, entry, "linea_zip")) .{ .softmax_forward = source.function } else .none;
                            if (try appendNativeEntry(gpa, io, guarded, guarded_path, entry, name, &native, semantic)) |refusal|
                                return .{ .failure = refusal };
                        }
                    }
                    if (native.items.len != 0) {
                        const combined = try native.toOwnedSlice(gpa);
                        if (image.metal_entries) |previous| gpa.free(previous);
                        image.metal_entries = combined;
                    }
                }
            },
        }
    }
    succeeded = true;
    return .{ .images = images };
}

const NativeSpecialization = union(enum) { none, gelu, layer_norm: mir.FunctionId, softmax_adjoint: mir.FunctionId, softmax_forward: mir.FunctionId, compensated_sum: mir.FunctionId };

fn appendNativeEntry(gpa: std.mem.Allocator, io: std.Io, bytes: []const u8, path: []const u8, entry: []const u8, name: []const u8, out: *std.ArrayList(u8), semantic: NativeSpecialization) !?toolchain.Failure {
    const selected = try std.fmt.allocPrint(gpa, "{s}.{s}.spv", .{ path, entry });
    defer gpa.free(selected);
    const msl = try std.fmt.allocPrint(gpa, "{s}.{s}.metal", .{ path, entry });
    defer gpa.free(msl);
    const refusal = toolchain.metalShader(gpa, io, bytes, entry, selected, msl) catch |err| switch (err) {
        error.EntryNotFound => return null,
        else => return err,
    };
    if (refusal) |failure| return failure;
    const source = try std.Io.Dir.cwd().readFileAlloc(io, msl, gpa, .unlimited);
    defer gpa.free(source);
    if (try metal_image.bindingLayout(bytes, source, entry)) |layout| {
        try (metal_image.Entry{ .name = name, .source = source, .bindings = layout }).append(gpa, out);
        if (std.mem.eql(u8, name, "linea_batched_matmul_rhs_transposed")) {
            if (try matmul.nativeRows(gpa, source)) |rows| {
                defer gpa.free(rows);
                try appendSpecializedEntry(gpa, io, bytes, path, matmul.native_rows_entry, rows, layout, out);
            }
        }
        if (std.mem.eql(u8, entry, metal_image.matrix_classifier)) {
            const packed_source = matmul.native_packed_classifier;
            if ((try metal_image.bindingLayout(bytes, packed_source, entry)) == layout) {
                try (metal_image.Entry{ .name = "packed:" ++ metal_image.matrix_classifier, .source = packed_source, .bindings = layout }).append(gpa, out);
                const packed_path = try std.fmt.allocPrint(gpa, "{s}.packed-{s}.metal", .{ path, entry });
                defer gpa.free(packed_path);
                try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = packed_path, .data = packed_source });
            }
        }
        switch (semantic) {
            .none => {},
            .gelu => if (try gelu_pair.source(gpa, source)) |specialized| {
                defer gpa.free(specialized);
                try appendSpecializedEntry(gpa, io, bytes, path, gelu_pair.entry, specialized, layout, out);
            },
            .compensated_sum => |function| for (compensated_sum.entries) |specialized_entry| {
                if (try compensated_sum.source(gpa, source, @intCast(function.index()), specialized_entry)) |specialized| {
                    defer gpa.free(specialized);
                    try appendSpecializedEntry(gpa, io, bytes, path, specialized_entry, specialized, layout, out);
                }
            },
            .softmax_forward => |function| if (try softmax_forward.source(gpa, source, @intCast(function.index()))) |specialized| {
                defer gpa.free(specialized);
                try appendSpecializedEntry(gpa, io, bytes, path, softmax_forward.entry, specialized, layout, out);
            },
            .softmax_adjoint => |function| if (try softmax_adjoint.source(gpa, source, @intCast(function.index()))) |specialized| {
                defer gpa.free(specialized);
                try appendSpecializedEntry(gpa, io, bytes, path, softmax_adjoint.entry, specialized, layout, out);
            },
            .layer_norm => |function| for (layer_norm.entries) |specialized_entry| {
                if (try layer_norm.source(gpa, source, @intCast(function.index()), specialized_entry)) |specialized| {
                    defer gpa.free(specialized);
                    try appendSpecializedEntry(gpa, io, bytes, path, specialized_entry, specialized, layout, out);
                }
            },
        }
    }
    return null;
}

fn appendSpecializedEntry(gpa: std.mem.Allocator, io: std.Io, bytes: []const u8, path: []const u8, entry: []const u8, specialized: []const u8, layout: u32, out: *std.ArrayList(u8)) !void {
    const native_layout = (try metal_image.bindingLayout(bytes, specialized, entry)) orelse return;
    if (layout != native_layout) return;
    try (metal_image.Entry{ .name = entry, .source = specialized, .bindings = layout }).append(gpa, out);
    const specialized_path = try std.fmt.allocPrint(gpa, "{s}.{s}.metal", .{ path, entry });
    defer gpa.free(specialized_path);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = specialized_path, .data = specialized });
}

test "driver compilation GPU preparation failures settle test inputs only" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", t.allocator);
    defer t.allocator.free(directory);
    const prefix = try std.fs.path.join(t.allocator, &.{ directory, "artifact" });
    defer t.allocator.free(prefix);
    for (std.enums.values(backend.Profile)) |profile| {
        const paths = try Intermediates.init(t.allocator, prefix, .at(7), "", profile);
        defer paths.deinit(t.allocator);
        for ([_]bool{ true, false }) |retain_failure| {
            for ([_][]const u8{ paths.source, paths.checked, paths.image }) |path|
                try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = "prepared" });
            paths.finish(t.allocator, io, false, true, retain_failure);
            for ([_][]const u8{ paths.source, paths.checked, paths.image }) |path| {
                if (retain_failure) {
                    try std.Io.Dir.cwd().access(io, path, .{});
                } else try t.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, path, .{}));
            }
        }
    }
}

test "CPU-only preparation bypasses device admission independently of tool arguments" {
    if (@import("build_options").gpu) return error.SkipZigTest;
    const t = std.testing;
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Missing symbol coverage is refused before the verifier reads any body.
    // Reaching device admission therefore produces a defect, not an empty
    // image list, without relying on a particular subprocess or argument.
    var functions = [_]mir.Mir{.{
        .insts = .empty,
        .block_insts = &.{},
        .blocks = &.{},
        .locals = &.{},
        .entry = .at(0),
        .extra = &.{},
        .param_count = 0,
        .slot_roles = &.{},
        .slot_arrays = &.{},
        .file = .none,
        .return_type = .poison,
        .return_array = .ordinary,
        .signature = .poison,
        .call_sites = &.{},
    }};
    const module: mir.Module = .{
        .functions = &functions,
        .external = &.{false},
        .gpu_function = .at(0),
        .bytes = &.{},
        .names = &.{},
        .origins = &.{},
        .layouts = &.{},
        .entry = .none,
    };
    var sink = Sink.init(gpa);
    switch (try prepare(gpa, t.io, &module, &sink, "cpu-only-preparation", false, false, false)) {
        .images => |images| try t.expectEqual(@as(usize, 0), images.len),
        else => return error.UnexpectedDevicePreparation,
    }
    try t.expect(!sink.hasErrors());
    // The same input really does detect admission when the driver gate is
    // bypassed: this pure control invokes no external compiler tools.
    try t.expect((try backend.emitAll(gpa, &module, &sink)) == null);
    try t.expect(sink.hasErrors());
}
