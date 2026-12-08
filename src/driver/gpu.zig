//! Build device images separately from pure emission, retaining failing inputs
//! and transferring validated image ownership to the host emitter's caller.
const std = @import("std");
const backend = @import("../backend/gpu.zig");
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

    fn finish(self: Intermediates, io: std.Io, succeeded: bool, keep: bool, retain_failure: bool) void {
        if ((succeeded and !keep) or (!succeeded and !retain_failure)) self.remove(io);
    }

    fn remove(self: Intermediates, io: std.Io) void {
        for ([_]?[]const u8{ self.source, self.checked, self.image, self.fma_image }) |maybe_path| {
            if (maybe_path) |path| std.Io.Dir.cwd().deleteFile(io, path) catch {};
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
        path.remove(io);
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
        path.finish(io, succeeded, keep, retain_failure);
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
            },
        }
    }
    succeeded = true;
    return .{ .images = images };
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
            paths.finish(io, false, true, retain_failure);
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
    switch (try prepare(gpa, t.io, &module, &sink, "cpu-only-preparation", false, false)) {
        .images => |images| try t.expectEqual(@as(usize, 0), images.len),
        else => return error.UnexpectedDevicePreparation,
    }
    try t.expect(!sink.hasErrors());
    // The same input really does detect admission when the driver gate is
    // bypassed: this pure control invokes no external compiler tools.
    try t.expect((try backend.emitAll(gpa, &module, &sink)) == null);
    try t.expect(sink.hasErrors());
}
