//! Apply the production SPIR-V encoding to the arithmetic hardware fixtures.
const std = @import("std");
const spirv_fma = @import("spirv_fma");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    if (args.len != 3) return error.InvalidArguments;
    const input = try std.Io.Dir.cwd().readFileAlloc(init.io, args[1], allocator, .limited(64 << 20));
    const output = (try spirv_fma.variant(allocator, input)) orelse return error.MissingFloat32Arithmetic;
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = args[2], .data = output });
}
