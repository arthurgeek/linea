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

pub const Prepared = struct {
    images: []backend.Image,
    files: toolchain.GpuFiles = .{},

    pub fn deinit(self: *Prepared, gpa: std.mem.Allocator) void {
        for (self.images) |image| freeImage(gpa, image);
        gpa.free(self.images);
        self.files.deinit(gpa);
    }
};

pub const Result = union(enum) {
    images: Prepared,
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
};

fn freeImage(gpa: std.mem.Allocator, image: backend.Image) void {
    gpa.free(image.bytes);
    if (image.guarded) |bytes| gpa.free(bytes);
    if (image.preserve) |bytes| gpa.free(bytes);
    if (image.guarded_fma) |bytes| gpa.free(bytes);
    if (image.preserve_fma) |bytes| gpa.free(bytes);
    if (image.metal_entries) |bytes| gpa.free(bytes);
}

/// Successful host builds and temporary test actions settle only the files
/// explicitly recorded while preparing this invocation.
pub fn removeRecordedInputs(io: std.Io, files: []const []const u8) void {
    // The worker may have been cancelled between creating the file and
    // handing it to the parent. Cleanup must still reach every owned path.
    const previous = io.swapCancelProtection(.blocked);
    defer _ = io.swapCancelProtection(previous);
    for (files) |path| std.Io.Dir.cwd().deleteFile(io, path) catch {};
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
    if (!@import("build_options").gpu) return .{ .images = .{ .images = &.{} } };
    const sources = (try backend.emitAll(gpa, module, sink)) orelse return .defect;
    defer {
        for (sources) |source| gpa.free(source.mlir);
        gpa.free(sources);
    }

    return prepareSources(gpa, io, module, prefix, keep, retain_failure, native_metal, sources, @min(max_workers, std.Thread.getCpuCount() catch 1));
}

const max_workers = 8;

fn prepareSources(gpa: std.mem.Allocator, io: std.Io, module: *const mir.Module, prefix: []const u8, keep: bool, retain_failure: bool, native_metal: bool, sources: []const backend.Source, width: usize) !Result {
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

    var files: toolchain.GpuFiles = .{};
    defer if (!succeeded or !keep) {
        if ((succeeded and !keep) or (!succeeded and !retain_failure)) removeRecordedInputs(io, files.paths.items);
        files.deinit(gpa);
    };

    // Profiles for one image share state and output paths. Only independent
    // images can run in parallel. Keep the working set bounded and publish
    // the resulting images and diagnostics in the original source order.
    std.debug.assert(width > 0 and width <= max_workers);
    var start: usize = 0;
    while (start < sources.len) {
        // A large translated kernel must not hold up the next short one.
        // Limit speculative work and private arenas to four jobs per worker.
        var batch: [4 * max_workers]ImageJob = undefined;
        var count: usize = 0;
        var group: std.Io.Group = .init;
        defer {
            group.cancel(io);
            for (batch[0..count]) |*job| {
                if (!job.transferred) removeRecordedInputs(io, job.files.paths.items);
                job.arena.deinit();
            }
        }
        while (count < 4 * width and start < sources.len) : (count += 1) {
            const first = start;
            std.debug.assert(sources[first].profile == .software);
            start += 1;
            while (start < sources.len and sources[start].profile != .software) start += 1;
            const job = &batch[count];
            job.* = .{ .sources = sources[first..start] };
        }
        var queue: ImageQueue = .{ .jobs = batch[0..count] };
        for (1..@min(width, count)) |_| {
            group.concurrent(io, ImageQueue.run, .{ &queue, io, module, prefix, native_metal }) catch break;
        }
        queue.run(io, module, prefix, native_metal);
        try group.await(io);
        for (batch[0..count]) |*job| {
            // Transfer ownership of the recorded paths before any fallible
            // image copy, so the existing cleanup handles allocation failure.
            try files.paths.ensureUnusedCapacity(gpa, job.files.paths.items.len);
            for (job.files.paths.items) |path| files.paths.appendAssumeCapacity(try gpa.dupe(u8, path));
            job.transferred = true;
            if (try job.result) |failure| {
                var retained = failure;
                retained.output = try gpa.dupe(u8, failure.output);
                return .{ .failure = retained };
            }
            images[image_count] = try retainImage(gpa, job.image);
            image_count += 1;
        }
    }
    succeeded = true;
    return .{ .images = .{ .images = images, .files = if (keep) files else .{} } };
}

const ImageQueue = struct {
    jobs: []ImageJob,
    next: std.atomic.Value(usize) = .init(0),

    fn run(self: *ImageQueue, io: std.Io, module: *const mir.Module, prefix: []const u8, native_metal: bool) void {
        while (true) {
            const index = self.next.fetchAdd(1, .monotonic);
            if (index >= self.jobs.len) return;
            const job = &self.jobs[index];
            job.run(io, module, prefix, native_metal);
            if ((job.result catch return) != null) return;
        }
    }
};

const ImageJob = struct {
    sources: []const backend.Source,
    // The caller can supply an arena, so no two jobs may allocate through it.
    // Scratch belongs to the driver and ends with the batch, before emission.
    arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator),
    files: toolchain.GpuFiles = .{},
    image: backend.Image = undefined,
    result: anyerror!?toolchain.Failure = null,
    transferred: bool = false,

    fn run(self: *ImageJob, io: std.Io, module: *const mir.Module, prefix: []const u8, native_metal: bool) void {
        self.result = prepareImage(self.arena.allocator(), io, module, prefix, native_metal, self.sources, &self.files, &self.image);
    }
};

fn retainImage(gpa: std.mem.Allocator, source: backend.Image) !backend.Image {
    var image = source;
    image.bytes = try gpa.dupe(u8, source.bytes);
    image.guarded = null;
    image.preserve = null;
    image.guarded_fma = null;
    image.preserve_fma = null;
    image.metal_entries = null;
    errdefer freeImage(gpa, image);
    if (source.guarded) |bytes| image.guarded = try gpa.dupe(u8, bytes);
    if (source.preserve) |bytes| image.preserve = try gpa.dupe(u8, bytes);
    if (source.guarded_fma) |bytes| image.guarded_fma = try gpa.dupe(u8, bytes);
    if (source.preserve_fma) |bytes| image.preserve_fma = try gpa.dupe(u8, bytes);
    if (source.metal_entries) |bytes| image.metal_entries = try gpa.dupe(u8, bytes);
    return image;
}

fn prepareImage(gpa: std.mem.Allocator, io: std.Io, module: *const mir.Module, prefix: []const u8, native_metal: bool, sources: []const backend.Source, files: *toolchain.GpuFiles, image: *backend.Image) !?toolchain.Failure {
    const max_profiles = std.enums.values(backend.Profile).len;
    var paths: [max_profiles]Intermediates = undefined;
    var profiles: [max_profiles]toolchain.GpuProfile = undefined;
    var initialized: usize = 0;
    defer for (paths[0..initialized]) |path| path.deinit(gpa);
    const batch_profiles = sources.len > 1 and sources[0].format == .staging;
    for (sources, 0..) |source, index| {
        var suffix: [32]u8 = undefined;
        const input: backend.ImageIdentity = .{ .function = source.function, .kind = source.kind, .other = source.other };
        const path = try Intermediates.init(gpa, prefix, source.function, input.suffix(&suffix), source.profile);
        paths[index] = path;
        initialized += 1;
        try files.write(gpa, io, path.source, source.mlir);
        profiles[index] = .{ .text = source.mlir, .checked = path.checked, .image = path.image };
    }
    if (batch_profiles) {
        if (try toolchain.gpuStructuredProfiles(gpa, io, profiles[0..sources.len], files)) |refusal| return refusal;
    }
    for (sources, paths[0..sources.len]) |source, path| {
        if (!batch_profiles) {
            const failure = switch (source.format) {
                .spirv => try toolchain.gpuImage(gpa, io, path.source, path.checked, path.image, files),
                .staging => try toolchain.gpuStructuredImage(gpa, io, path.source, path.checked, path.image, files),
            };
            if (failure) |refusal| return refusal;
        }
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path.image, gpa, .unlimited);
        switch (source.profile) {
            .software => {
                image.* = .{
                    .function = source.function,
                    .other = source.other,
                    .bytes = bytes,
                    .kind = source.kind,
                    .strict_f64 = source.strict_f64,
                    .mixed_conversion = source.mixed_conversion,
                    .int64_storage = source.int64_storage,
                };
                if (native_metal and toolchain.Tool.metal_shader_converter.enabled() and
                    !source.strict_f64 and !source.int64_storage and !source.mixed_conversion)
                {
                    var native: std.ArrayList(u8) = .empty;
                    defer native.deinit(gpa);
                    if (try appendNativeEntries(gpa, io, files, module, source, bytes, path.image, &native)) |refusal| return refusal;
                    if (native.items.len != 0) image.metal_entries = try native.toOwnedSlice(gpa);
                }
            },
            .guarded, .preserve => {
                std.debug.assert(image.function == source.function and image.kind == source.kind and image.other == source.other);
                if (source.profile == .guarded) image.guarded = bytes else image.preserve = bytes;
                const fma_path = path.fma_image.?;
                if (try spirv_fma.variant(gpa, bytes)) |fma_bytes| {
                    if (source.profile == .guarded) image.guarded_fma = fma_bytes else image.preserve_fma = fma_bytes;
                    try files.write(gpa, io, fma_path, fma_bytes);
                    if (try toolchain.validateGpuImage(gpa, io, fma_path)) |refusal| return refusal;
                }
                // Matrix admission remains integer-only. Other eligible
                // callbacks also carry the existing strict guarded profile
                // for devices that qualify the native rounding mode.
                if (native_metal and toolchain.Tool.metal_shader_converter.enabled() and
                    source.profile == .guarded and !source.strict_f64 and !source.int64_storage and !source.mixed_conversion)
                {
                    var native: std.ArrayList(u8) = .empty;
                    defer native.deinit(gpa);
                    if (image.metal_entries) |previous| try native.appendSlice(gpa, previous);
                    const guarded = if (source.kind == .matmul) bytes else image.guarded_fma orelse bytes;
                    const guarded_path = if (source.kind != .matmul and image.guarded_fma != null) fma_path else path.image;
                    if (try appendNativeEntries(gpa, io, files, module, source, guarded, guarded_path, &native)) |refusal| return refusal;
                    if (native.items.len != 0) {
                        const combined = try native.toOwnedSlice(gpa);
                        if (image.metal_entries) |previous| gpa.free(previous);
                        image.metal_entries = combined;
                    }
                }
            },
        }
    }
    return null;
}

const NativeSpecialization = union(enum) { none, gelu, layer_norm: mir.FunctionId, softmax_adjoint: mir.FunctionId, softmax_forward: mir.FunctionId, compensated_sum: mir.FunctionId };

fn appendNativeEntries(gpa: std.mem.Allocator, io: std.Io, files: *toolchain.GpuFiles, module: *const mir.Module, source: backend.Source, bytes: []const u8, path: []const u8, out: *std.ArrayList(u8)) !?toolchain.Failure {
    const guarded = source.profile == .guarded;
    const classifier = guarded and source.kind == .matmul;
    const entries: []const []const u8 = if (classifier) &.{metal_image.matrix_classifier} else &metal_image.names;
    var translated: [metal_image.names.len]?[]u8 = undefined;
    const shaders = translated[0..entries.len];
    if (try toolchain.metalShaderSet(gpa, io, bytes, path, files, entries, shaders)) |failure| return failure;
    defer for (shaders) |shader| {
        if (shader) |text| gpa.free(text);
    };
    for (entries, shaders) |entry, shader| {
        const msl = shader orelse continue;
        const name = if (guarded and !classifier) try std.fmt.allocPrint(gpa, "guarded:{s}", .{entry}) else entry;
        defer if (guarded and !classifier) gpa.free(name);
        const semantic = specialization(module, source, entry);
        try appendNativeEntry(gpa, io, files, bytes, path, entry, name, out, semantic, msl);
    }
    return null;
}

fn specialization(module: *const mir.Module, source: backend.Source, entry: []const u8) NativeSpecialization {
    if (source.profile == .guarded) {
        if (source.kind == .reduce and source.function == module.gpu_add_elements and std.mem.eql(u8, entry, "linea_axis_reduce_regular")) return .{ .compensated_sum = source.function };
        if (source.kind == .zip_uniform and source.function == module.gpu_softmax_forward and std.mem.eql(u8, entry, "linea_zip")) return .{ .softmax_forward = source.function };
        return .none;
    }
    if (source.kind == .map_split_typed and source.function == module.gpu_gelu_pair and std.mem.eql(u8, entry, "linea_map_split")) return .gelu;
    if (source.kind == .zip_uniform and std.mem.eql(u8, entry, "linea_zip")) {
        if (source.function == module.gpu_layer_norm_inverse) return .{ .layer_norm = source.function };
        if (source.function == module.gpu_softmax_adjoint) return .{ .softmax_adjoint = source.function };
    }
    return .none;
}

fn appendNativeEntry(gpa: std.mem.Allocator, io: std.Io, files: *toolchain.GpuFiles, bytes: []const u8, path: []const u8, entry: []const u8, name: []const u8, out: *std.ArrayList(u8), semantic: NativeSpecialization, source: []const u8) !void {
    if (try metal_image.bindingLayout(bytes, source, entry)) |layout| {
        try (metal_image.Entry{ .name = name, .source = source, .bindings = layout }).append(gpa, out);
        if (std.mem.eql(u8, name, "linea_batched_matmul_rhs_transposed")) {
            if (try matmul.nativeRows(gpa, source)) |rows| {
                defer gpa.free(rows);
                try appendSpecializedEntry(gpa, io, files, bytes, path, matmul.native_rows_entry, rows, layout, out);
            }
        }
        if (std.mem.eql(u8, entry, metal_image.matrix_classifier)) {
            const packed_source = matmul.native_packed_classifier;
            if ((try metal_image.bindingLayout(bytes, packed_source, entry)) == layout) {
                try (metal_image.Entry{ .name = "packed:" ++ metal_image.matrix_classifier, .source = packed_source, .bindings = layout }).append(gpa, out);
                const packed_path = try std.fmt.allocPrint(gpa, "{s}.packed-{s}.metal", .{ path, entry });
                defer gpa.free(packed_path);
                try files.write(gpa, io, packed_path, packed_source);
            }
        }
        switch (semantic) {
            .none => {},
            .gelu => if (try gelu_pair.source(gpa, source)) |specialized| {
                defer gpa.free(specialized);
                try appendSpecializedEntry(gpa, io, files, bytes, path, gelu_pair.entry, specialized, layout, out);
            },
            .compensated_sum => |function| for (compensated_sum.entries) |specialized_entry| {
                if (try compensated_sum.source(gpa, source, @intCast(function.index()), specialized_entry)) |specialized| {
                    defer gpa.free(specialized);
                    try appendSpecializedEntry(gpa, io, files, bytes, path, specialized_entry, specialized, layout, out);
                }
            },
            .softmax_forward => |function| if (try softmax_forward.source(gpa, source, @intCast(function.index()))) |specialized| {
                defer gpa.free(specialized);
                try appendSpecializedEntry(gpa, io, files, bytes, path, softmax_forward.entry, specialized, layout, out);
            },
            .softmax_adjoint => |function| if (try softmax_adjoint.source(gpa, source, @intCast(function.index()))) |specialized| {
                defer gpa.free(specialized);
                try appendSpecializedEntry(gpa, io, files, bytes, path, softmax_adjoint.entry, specialized, layout, out);
            },
            .layer_norm => |function| for (layer_norm.entries) |specialized_entry| {
                if (try layer_norm.source(gpa, source, @intCast(function.index()), specialized_entry)) |specialized| {
                    defer gpa.free(specialized);
                    try appendSpecializedEntry(gpa, io, files, bytes, path, specialized_entry, specialized, layout, out);
                }
            },
        }
    }
}

fn appendSpecializedEntry(gpa: std.mem.Allocator, io: std.Io, files: *toolchain.GpuFiles, bytes: []const u8, path: []const u8, entry: []const u8, specialized: []const u8, layout: u32, out: *std.ArrayList(u8)) !void {
    const native_layout = (try metal_image.bindingLayout(bytes, specialized, entry)) orelse return;
    if (layout != native_layout) return;
    try (metal_image.Entry{ .name = entry, .source = specialized, .bindings = layout }).append(gpa, out);
    const specialized_path = try std.fmt.allocPrint(gpa, "{s}.{s}.metal", .{ path, entry });
    defer gpa.free(specialized_path);
    try files.write(gpa, io, specialized_path, specialized);
}

test "driver compilation GPU cleanup removes only recorded outputs" {
    const t = std.testing;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", t.allocator);
    defer t.allocator.free(directory);
    const prefix = try std.fs.path.join(t.allocator, &.{ directory, "artifact" });
    defer t.allocator.free(prefix);
    const paths = try Intermediates.init(t.allocator, prefix, .at(7), "", .software);
    defer paths.deinit(t.allocator);
    const sentinel = try std.mem.concat(t.allocator, u8, &.{ paths.image, ".linea_map.metal" });
    defer t.allocator.free(sentinel);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = sentinel, .data = "unrelated" });
    var files: toolchain.GpuFiles = .{};
    defer files.deinit(t.allocator);
    try files.write(t.allocator, io, paths.source, "source");
    try files.write(t.allocator, io, paths.image, "image");
    removeRecordedInputs(io, files.paths.items);
    try t.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, paths.source, .{}));
    try t.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, paths.image, .{}));
    const preserved = try std.Io.Dir.cwd().readFileAlloc(io, sentinel, t.allocator, .unlimited);
    defer t.allocator.free(preserved);
    try t.expectEqualStrings("unrelated", preserved);
}

// Inject failures only into the parent allocator. Workers keep their real
// private arenas and tools, so a refusal can occur after every image exists.
fn checkImageHandoff(gpa: std.mem.Allocator, module: *const mir.Module, prefix: []const u8, sources: []const backend.Source, keep: bool, paths: []const []const u8) !void {
    const io = std.testing.io;
    const result = prepareSources(gpa, io, module, prefix, keep, false, false, sources, 2) catch |err| {
        for (paths) |path| try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, path, .{}));
        return err;
    };
    var prepared = result.images;
    defer prepared.deinit(gpa);
    defer removeRecordedInputs(io, prepared.files.paths.items);
    try std.testing.expectEqual(sources.len, prepared.images.len);
    for (paths) |path| {
        if (keep) {
            try std.Io.Dir.cwd().access(io, path, .{});
        } else {
            try std.testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, path, .{}));
        }
    }
}

test "driver GPU parallel preparation preserves source order and cleans failed batches" {
    if (!@import("build_options").gpu) return error.SkipZigTest;
    const t = std.testing;
    const gpa = t.allocator;
    const io = t.io;
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(directory);
    const prefix = try std.fs.path.join(gpa, &.{ directory, "artifact" });
    defer gpa.free(prefix);
    // With Metal disabled, preparing explicit SPIR-V needs no MIR bodies.
    const module: mir.Module = .{
        .functions = &.{},
        .external = &.{},
        .gpu_function = .none,
        .bytes = &.{},
        .names = &.{},
        .origins = &.{},
        .layouts = &.{},
        .entry = .none,
    };
    const kernel =
        \\spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
        \\  spirv.func @linea_map() "None" { spirv.Return }
        \\  spirv.EntryPoint "GLCompute" @linea_map
        \\  spirv.ExecutionMode @linea_map "LocalSize", 64, 1, 1
        \\}
    ;
    var sources = [_]backend.Source{
        .{ .function = .at(7), .mlir = kernel },
        .{ .function = .at(2), .mlir = kernel },
        .{ .function = .at(9), .mlir = kernel },
    };
    var serial = (try prepareSources(gpa, io, &module, prefix, false, false, false, &sources, 1)).images;
    defer serial.deinit(gpa);
    var parallel = (try prepareSources(gpa, io, &module, prefix, true, false, false, &sources, 2)).images;
    defer parallel.deinit(gpa);
    try t.expectEqual(sources.len, parallel.images.len);
    for (sources, serial.images, parallel.images) |source, original, image| {
        try t.expectEqual(source.function, image.function);
        try t.expectEqualSlices(u8, original.bytes, image.bytes);
    }
    removeRecordedInputs(io, parallel.files.paths.items);
    for ([_]bool{ false, true }) |keep| {
        try t.checkAllAllocationFailures(gpa, checkImageHandoff, .{ &module, prefix, sources[0..], keep, parallel.files.paths.items });
    }
    sources[1].mlir = "invalid";
    const failure = (try prepareSources(gpa, io, &module, prefix, false, false, false, &sources, 2)).failure;
    defer gpa.free(failure.output);
    for (parallel.files.paths.items) |path| try t.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, path, .{}));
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
        .images => |images| try t.expectEqual(@as(usize, 0), images.images.len),
        else => return error.UnexpectedDevicePreparation,
    }
    try t.expect(!sink.hasErrors());
    // The same input really does detect admission when the driver gate is
    // bypassed: this pure control invokes no external compiler tools.
    try t.expect((try backend.emitAll(gpa, &module, &sink)) == null);
    try t.expect(sink.hasErrors());
}
