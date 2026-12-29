//! Generate the native entry records for the runtime's checked SPIR-V
//! primitives. The compiler uses the same reflection and record encoding.
const std = @import("std");
const metal = @import("metal_image");

fn run(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8) !void {
    const result = try std.process.run(gpa, io, .{ .argv = argv });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    if (result.term != .exited or result.term.exited != 0) {
        std.debug.print("{s}: {s}{s}\n", .{ argv[0], result.stdout, result.stderr });
        return error.ShaderTranslationFailed;
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(gpa);
    if (args.len != 3) return error.InvalidArguments;
    const input = try std.Io.Dir.cwd().readFileAlloc(io, args[1], gpa, .limited(64 << 20));
    const selected = try std.fmt.allocPrint(gpa, "{s}.spv", .{args[2]});
    const translated = try std.fmt.allocPrint(gpa, "{s}.metal", .{args[2]});
    defer std.Io.Dir.cwd().deleteFile(io, selected) catch {};
    defer std.Io.Dir.cwd().deleteFile(io, translated) catch {};
    var blob: std.ArrayList(u8) = .empty;
    for (metal.names) |name| {
        const bytes = metal.selectEntry(gpa, input, name) catch |err| switch (err) {
            error.EntryNotFound => continue,
            else => return err,
        };
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = selected, .data = bytes });
        try run(gpa, io, &.{ "spirv-val", "--target-env", "vulkan1.1", selected });
        const source = (try metal.philoxSource(gpa, name)) orelse translated_source: {
            const argv = metal.converterArgs(selected, translated);
            try run(gpa, io, &argv);
            break :translated_source try std.Io.Dir.cwd().readFileAlloc(io, translated, gpa, .limited(64 << 20));
        };
        const layout = (try metal.bindingLayout(bytes, source, name)) orelse {
            std.debug.print("{s}: unsupported native binding layout\n", .{name});
            return error.InvalidNativeBinding;
        };
        try (metal.Entry{ .name = name, .source = source, .bindings = layout }).append(gpa, &blob);
        if (std.mem.eql(u8, name, "linea_broadcast")) {
            for (metal.strided_copy_entries) |entry| try entry.append(gpa, &blob);
        }
    }
    if (blob.items.len == 0) return error.NoNativeEntries;
    var output: std.Io.Writer.Allocating = .init(gpa);
    for (blob.items, 0..) |byte, i| {
        try output.writer.print("{d},", .{byte});
        if (i % 16 == 15) try output.writer.writeByte('\n');
    }
    try output.writer.writeByte('\n');
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = args[2], .data = output.written() });
}
