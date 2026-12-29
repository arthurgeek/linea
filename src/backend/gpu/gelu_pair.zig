//! Native image construction for the resolved standard-library Gaussian-CDF
//! value/slope operation. Generic split callbacks keep their original image.
const std = @import("std");

pub const entry = "linea_gelu_pair";

/// A separate native entry preserves the original translated fallback and
/// binding identities. Refuse an unexpected translator shape rather than
/// rewriting an arbitrary shader or submitting an incompatible launch.
pub fn source(gpa: std.mem.Allocator, strict: []const u8) !?[]u8 {
    const launch = "kernel void linea_map_split(";
    const fallback = "linea_split_entry(";
    const component = "linea_gelu_pair_value_slope(";
    if (std.mem.count(u8, strict, launch) != 1 or
        std.mem.indexOf(u8, strict, entry) != null) return null;
    const begin = std.mem.indexOf(u8, strict, launch).?;
    const before = strict[0..begin];
    const after = strict[begin + launch.len ..];
    if (std.mem.count(u8, before, fallback) != 1 or
        std.mem.count(u8, after, fallback) != 1) return null;
    const replaced = try std.mem.replaceOwned(u8, gpa, after, fallback, component);
    defer gpa.free(replaced);
    return try std.fmt.allocPrint(gpa, "{s}\n{s}\nkernel void {s}({s}", .{
        before, @embedFile("gelu_pair.metal"), entry, replaced,
    });
}

const fixture =
    \\uint2 linea_split_entry(uint bits) { return uint2(bits); }
    \\kernel void linea_map_split(device uint *input [[buffer(0)]])
    \\{
    \\    uint2 pair = linea_split_entry(input[0]);
    \\}
;

test "native GELU pair retains the strict fallback and adapts one translated launch" {
    const t = std.testing;
    const result = (try source(t.allocator, fixture)).?;
    defer t.allocator.free(result);
    try t.expect(std.mem.startsWith(u8, result, "uint2 linea_split_entry(uint bits)"));
    try t.expect(std.mem.containsAtLeast(u8, result, 1, "return linea_split_entry(bits);"));
    try t.expect(std.mem.containsAtLeast(u8, result, 1, "kernel void linea_gelu_pair("));
    try t.expect(std.mem.containsAtLeast(u8, result, 1, "linea_gelu_pair_value_slope(input[0])"));
    try t.expect(!std.mem.containsAtLeast(u8, result, 1, "kernel void linea_map_split("));
}

test "native GELU pair refuses unrecognized translated split launches" {
    const t = std.testing;
    try t.expectEqual(null, try source(t.allocator, "kernel void linea_map_split() {}"));
    try t.expectEqual(null, try source(t.allocator, fixture ++ "\nlinea_split_entry(0);"));
    try t.expectEqual(null, try source(t.allocator, fixture ++ "\n" ++ fixture));
    try t.expectEqual(null, try source(t.allocator, fixture ++ "\nuint2 linea_gelu_pair_value_slope(uint bits);"));
}
