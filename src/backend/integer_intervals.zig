//! Bounds valid for any independently chosen members of two integer intervals.
const std = @import("std");
const Tag = @import("../mir/mir.zig").Inst.Tag;

pub fn Bounds(comptime Int: type) type {
    return struct { min: Int, max: Int };
}

/// Evaluates common integer operations in the caller's proof width. Callers
/// separately prove that the result fits their source or device representation.
pub fn operation(comptime Int: type, tag: Tag, a: Bounds(Int), b: Bounds(Int)) ?Bounds(Int) {
    return switch (tag) {
        .add => checked(Int, @addWithOverflow(a.min, b.min), @addWithOverflow(a.max, b.max)),
        .sub => checked(Int, @subWithOverflow(a.min, b.max), @subWithOverflow(a.max, b.min)),
        .mul => if (@typeInfo(Int).int.signedness == .unsigned)
            checked(Int, @mulWithOverflow(a.min, b.min), @mulWithOverflow(a.max, b.max))
        else blk: {
            const endpoints = .{
                @mulWithOverflow(a.min, b.min),
                @mulWithOverflow(a.min, b.max),
                @mulWithOverflow(a.max, b.min),
                @mulWithOverflow(a.max, b.max),
            };
            var result: Bounds(Int) = .{ .min = std.math.maxInt(Int), .max = std.math.minInt(Int) };
            inline for (endpoints) |endpoint| {
                if (endpoint[1] != 0) break :blk null;
                result.min = @min(result.min, endpoint[0]);
                result.max = @max(result.max, endpoint[0]);
            }
            break :blk result;
        },
        .cmp_lt => comparison(Int, a.max < b.min, a.min >= b.max),
        .cmp_le => comparison(Int, a.max <= b.min, a.min > b.max),
        .cmp_gt => comparison(Int, a.min > b.max, a.max <= b.min),
        .cmp_ge => comparison(Int, a.min >= b.max, a.max < b.min),
        .cmp_eq, .cmp_ne => blk: {
            const equal = a.min == a.max and b.min == b.max and a.min == b.min;
            const disjoint = a.max < b.min or b.max < a.min;
            break :blk if (tag == .cmp_eq) comparison(Int, equal, disjoint) else comparison(Int, disjoint, equal);
        },
        else => null,
    };
}

fn checked(comptime Int: type, lower: struct { Int, u1 }, upper: struct { Int, u1 }) ?Bounds(Int) {
    if (lower[1] != 0 or upper[1] != 0) return null;
    return .{ .min = lower[0], .max = upper[0] };
}

fn comparison(comptime Int: type, always: bool, never: bool) Bounds(Int) {
    return .{ .min = @intFromBool(always), .max = @intFromBool(!never) };
}

test "shared integer intervals check host and device endpoint arithmetic" {
    const testing = std.testing;
    try testing.expectEqual(Bounds(i64){ .min = -18, .max = 12 }, operation(i64, .mul, .{ .min = -3, .max = 2 }, .{ .min = -4, .max = 6 }).?);
    try testing.expect(operation(i128, .mul, .{ .min = std.math.minInt(i128), .max = 0 }, .{ .min = -1, .max = 0 }) == null);
    try testing.expect(operation(u64, .sub, .{ .min = 2, .max = 8 }, .{ .min = 1, .max = 3 }) == null);
    try testing.expectEqual(Bounds(i128){ .min = 0, .max = 1 }, operation(i128, .cmp_eq, .{ .min = 2, .max = 8 }, .{ .min = 8, .max = 9 }).?);
}
