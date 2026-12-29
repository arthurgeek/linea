//! Specialize the checked standard-library element callback with a row dot.
const std = @import("std");

pub const entry = "linea_softmax_adjoint";

pub fn source(gpa: std.mem.Allocator, strict: []const u8, callback_id: u32) !?[]u8 {
    const launch = "kernel void linea_zip(";
    if (std.mem.count(u8, strict, launch) != 1) return null;
    const begin = std.mem.indexOf(u8, strict, launch).?;
    const prefix = strict[0..begin];
    const callback = try std.fmt.allocPrint(gpa, "linea_dev{d}(", .{callback_id});
    defer gpa.free(callback);
    if (std.mem.count(u8, prefix, callback) != 1 or std.mem.count(u8, strict[begin..], callback) != 1) return null;
    for ([_][]const u8{ "linea_f32_add(", "linea_f32_sub(", "linea_f32_mul(" }) |name|
        if (std.mem.indexOf(u8, prefix, name) == null) return null;
    return try std.fmt.allocPrint(gpa, "{s}\nstatic inline uint linea_softmax_adjoint_element(uint incoming, uint probability, uint dot) {{ return {s}incoming, probability, dot); }}\n{s}", .{ prefix, callback, @embedFile("softmax_adjoint.metal") });
}

test "softmax adjoint requires the exact scalar callback and one recognized entry" {
    const t = std.testing;
    const fixture =
        \\uint linea_f32_add(uint a, uint b) { return a; }
        \\uint linea_f32_sub(uint a, uint b) { return a; }
        \\uint linea_f32_mul(uint a, uint b) { return a; }
        \\uint linea_dev7(uint a, uint b, uint c) { return a; }
        \\kernel void linea_zip() { linea_dev7(0, 0, 0); }
    ;
    const result = (try source(t.allocator, fixture, 7)).?;
    defer t.allocator.free(result);
    try t.expect(std.mem.containsAtLeast(u8, result, 1, "return linea_dev7(incoming, probability, dot);"));
    try t.expectEqual(@as(usize, 1), std.mem.count(u8, result, "kernel void "));
    try t.expect(std.mem.containsAtLeast(u8, result, 1, "kernel void linea_softmax_adjoint("));
    const launch = std.mem.indexOf(u8, result, "kernel void ").?;
    const signature = std.mem.sliceTo(result[launch..], '\n');
    try t.expectEqual(@as(usize, 4), std.mem.count(u8, signature, "[[buffer("));
    for ([_][]const u8{ "_input [[buffer(0)]]", "_output [[buffer(1)]]", "right [[buffer(2)]]", "count [[buffer(3)]]" }) |binding|
        try t.expect(std.mem.indexOf(u8, signature, binding) != null);
    try t.expectEqual(null, try source(t.allocator, fixture, 8));
    try t.expectEqual(null, try source(t.allocator, "kernel void linea_zip() {}", 7));
}
