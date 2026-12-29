//! Ordered native row normalization reuses the guarded scalar callback.
const std = @import("std");

pub const entry = "linea_row_softmax";

pub fn source(gpa: std.mem.Allocator, guarded: []const u8, callback_id: u32) !?[]u8 {
    const launch = "kernel void linea_zip(";
    if (std.mem.count(u8, guarded, launch) != 1) return null;
    const begin = std.mem.indexOf(u8, guarded, launch).?;
    const prefix = guarded[0..begin];
    const callback = try std.fmt.allocPrint(gpa, "linea_dev{d}(", .{callback_id});
    defer gpa.free(callback);
    if (std.mem.count(u8, prefix, callback) != 2 or
        std.mem.indexOf(u8, prefix, "uint linea_native_entry(") == null) return null;
    for ([_][]const u8{ "linea_soft_f32_add(", "linea_soft_f32_sub(", "linea_f32_div(" }) |name| {
        if (std.mem.indexOf(u8, prefix, name) == null) return null;
    }
    return try std.fmt.allocPrint(gpa, "{s}\n{s}", .{ prefix, @embedFile("softmax_forward.metal") });
}

test "native row softmax requires the guarded scalar callback and matching ABI" {
    const t = std.testing;
    const fixture =
        \\uint linea_soft_f32_add(uint a, uint b) { return a; }
        \\uint linea_soft_f32_sub(uint a, uint b) { return a; }
        \\uint linea_f32_div(uint a, uint b) { return a; }
        \\float linea_dev7(float a, float b, float c) { return a; }
        \\uint linea_native_entry(uint a, uint b, uint c) { return as_type<uint>(linea_dev7(as_type<float>(a), as_type<float>(b), as_type<float>(c))); }
        \\kernel void linea_zip() { linea_native_entry(0,0,0); }
    ;
    const result = (try source(t.allocator, fixture, 7)).?;
    defer t.allocator.free(result);
    try t.expectEqual(@as(usize, 1), std.mem.count(u8, result, "kernel void "));
    const launch = std.mem.indexOf(u8, result, "kernel void ").?;
    const signature = std.mem.sliceTo(result[launch..], '\n');
    try t.expect(std.mem.startsWith(u8, signature, "kernel void " ++ entry));
    try t.expectEqual(@as(usize, 4), std.mem.count(u8, signature, "[[buffer("));
    for ([_][]const u8{ "_input [[buffer(0)]]", "_output [[buffer(1)]]", "right [[buffer(2)]]", "count [[buffer(3)]]" }) |binding| {
        try t.expect(std.mem.indexOf(u8, signature, binding) != null);
    }
    // A callback with ordinary native arithmetic but without the exact
    // software fallback helpers cannot execute the exceptional row recurrence.
    const no_software_sub = try std.mem.replaceOwned(u8, t.allocator, fixture, "linea_soft_f32_sub(", "linea_guarded_f32_sub(");
    defer t.allocator.free(no_software_sub);
    try t.expectEqual(null, try source(t.allocator, no_software_sub, 7));
    try t.expectEqual(null, try source(t.allocator, fixture, 8));
    try t.expectEqual(null, try source(t.allocator, "kernel void linea_zip() {}", 7));
}
