//! Native row normalization uses the already translated software inverse
//! callback. The same implementation supplies the strict scalar helpers
//! and the exact ordered fallback for inadmissible rows.
const std = @import("std");

pub const entries = [_][]const u8{ "linea_layer_norm_forward", "linea_layer_norm_backward", "linea_layer_norm_apply" };

pub fn source(gpa: std.mem.Allocator, strict: []const u8, callback_id: u32, entry: []const u8) !?[]u8 {
    const launch = "kernel void linea_zip(";
    if (std.mem.count(u8, strict, launch) != 1) return null;
    const begin = std.mem.indexOf(u8, strict, launch).?;
    const prefix = strict[0..begin];
    const callback = try std.fmt.allocPrint(gpa, "linea_dev{d}(", .{callback_id});
    defer gpa.free(callback);
    if (std.mem.count(u8, prefix, callback) != 1 or std.mem.count(u8, strict[begin..], callback) != 1) return null;
    for ([_][]const u8{ "linea_f32_add(", "linea_f32_sub(", "linea_f32_mul(", "linea_f32_div(", "linea_f32_eq(", "linea_f32_ne(", "linea_f32_lt(", "linea_f32_gt(", "linea_f32_le(", "linea_f32_ge(", "linea_u32_to_f32(" }) |name|
        if (std.mem.indexOf(u8, prefix, name) == null) return null;
    const body = if (std.mem.eql(u8, entry, entries[0])) @embedFile("layer_norm_forward.metal") else if (std.mem.eql(u8, entry, entries[1])) @embedFile("layer_norm_backward.metal") else if (std.mem.eql(u8, entry, entries[2])) @embedFile("layer_norm_apply.metal") else return null;
    return try std.fmt.allocPrint(gpa, "{s}\nstatic inline uint linea_layer_inverse(uint variance, uint anchor, uint epsilon) {{ return {s}variance, anchor, epsilon); }}\n{s}\n{s}", .{ prefix, callback, @embedFile("layer_norm_common.metal"), body });
}

test "native layer normalization refuses an unrecognized software callback" {
    const t = std.testing;
    try t.expectEqual(null, try source(t.allocator, "kernel void linea_zip() {}", 7, entries[0]));
    try t.expectEqual(null, try source(t.allocator, "uint linea_dev7(uint a, uint b, uint c) { return a; }\nkernel void linea_zip() { linea_dev7(0,0,0); }", 7, entries[0]));
}

const fixture =
    \\uint linea_f32_add(uint a, uint b) { return a; }
    \\uint linea_f32_sub(uint a, uint b) { return a; }
    \\uint linea_f32_mul(uint a, uint b) { return a; }
    \\uint linea_f32_div(uint a, uint b) { return a; }
    \\bool linea_f32_eq(uint a, uint b) { return a == b; }
    \\bool linea_f32_ne(uint a, uint b) { return a != b; }
    \\bool linea_f32_lt(uint a, uint b) { return a < b; }
    \\bool linea_f32_gt(uint a, uint b) { return a > b; }
    \\bool linea_f32_le(uint a, uint b) { return a <= b; }
    \\bool linea_f32_ge(uint a, uint b) { return a >= b; }
    \\uint linea_u32_to_f32(uint value) { return value; }
    \\uint linea_dev7(uint a, uint b, uint c) { return a; }
    \\kernel void linea_zip() { linea_dev7(0, 0, 0); }
;

test "native layer normalization emits only the requested entry with the original callback" {
    const t = std.testing;
    for (entries) |entry| {
        const result = (try source(t.allocator, fixture, 7, entry)).?;
        defer t.allocator.free(result);
        try t.expect(std.mem.startsWith(u8, result, "uint linea_f32_add("));
        try t.expect(std.mem.containsAtLeast(u8, result, 1, "return linea_dev7(variance, anchor, epsilon);"));
        try t.expectEqual(@as(usize, 1), std.mem.count(u8, result, "kernel void "));
        const launch = std.mem.indexOf(u8, result, "kernel void ").?;
        try t.expect(std.mem.startsWith(u8, result[launch + "kernel void ".len ..], entry));
    }
    try t.expectEqual(null, try source(t.allocator, fixture, 8, entries[0]));
    try t.expectEqual(null, try source(t.allocator, fixture, 7, "unknown"));
}
