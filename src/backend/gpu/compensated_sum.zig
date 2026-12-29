//! Exact native prefixes for regular Float32 addition reductions.
const std = @import("std");

pub const entries = [_][]const u8{ "linea_compensated_sum", "linea_ordered_sum" };

pub fn source(gpa: std.mem.Allocator, guarded: []const u8, callback_id: u32, entry: []const u8) !?[]u8 {
    const launch = "kernel void linea_axis_reduce_regular(";
    if (std.mem.count(u8, guarded, launch) != 1) return null;
    const begin = std.mem.indexOf(u8, guarded, launch).?;
    const prefix = guarded[0..begin];
    const callback = try std.fmt.allocPrint(gpa, "linea_dev{d}(", .{callback_id});
    defer gpa.free(callback);
    if (std.mem.count(u8, prefix, callback) != 2 or std.mem.indexOf(u8, prefix, "uint linea_native_entry(") == null or
        std.mem.indexOf(u8, prefix, "linea_dispatch_index(") == null) return null;
    const body = if (std.mem.eql(u8, entry, entries[0])) @embedFile("compensated_sum.metal") else if (std.mem.eql(u8, entry, entries[1])) @embedFile("ordered_sum.metal") else return null;
    return try std.fmt.allocPrint(gpa, "{s}\n{s}{s}", .{ prefix, @embedFile("sum_prefix.metal"), body });
}

test "ordered sum prefixes require the recognized guarded addition callback and binding ABI" {
    const t = std.testing;
    const fixture =
        \\uint linea_dispatch_index(uint3 id, uint width, uint3 groups) { return id.x; }
        \\float linea_dev7(float a, float b) { return a+b; }
        \\uint linea_native_entry(uint a, uint b) { return as_type<uint>(linea_dev7(as_type<float>(a), as_type<float>(b))); }
        \\kernel void linea_axis_reduce_regular() { linea_native_entry(0,0); }
    ;
    for (entries) |entry| {
        const result = (try source(t.allocator, fixture, 7, entry)).?;
        defer t.allocator.free(result);
        try t.expectEqual(@as(usize, 1), std.mem.count(u8, result, "kernel void "));
        const launch = std.mem.indexOf(u8, result, "kernel void ").?;
        const signature = std.mem.sliceTo(result[launch..], '\n');
        try t.expect(std.mem.startsWith(u8, signature, "kernel void "));
        try t.expect(std.mem.indexOf(u8, signature, entry) != null);
        try t.expectEqual(@as(usize, 3), std.mem.count(u8, signature, "[[buffer("));
        for ([_][]const u8{ "_input [[buffer(0)]]", "_output [[buffer(1)]]", "axis_parameters [[buffer(2)]]" }) |binding|
            try t.expect(std.mem.indexOf(u8, signature, binding) != null);
        try t.expectEqual(null, try source(t.allocator, fixture, 8, entry));
        try t.expectEqual(null, try source(t.allocator, "kernel void linea_axis_reduce_regular() {}", 7, entry));
    }
    try t.expectEqual(null, try source(t.allocator, fixture, 7, "unknown"));
}
