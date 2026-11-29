//! Cross-iteration byte conflicts for affine accesses to one storage object.
//! Callers separately prove storage identity, bounds, lifetimes, effects and
//! the correspondence of these coefficients to their source instructions.
const std = @import("std");

pub const Access = struct {
    offset: i128,
    stride: i128,
    bytes: u64,
    writes: bool,
};
pub const Witness = struct { first: u64, second: u64 };
pub const Result = union(enum) {
    independent,
    conflict: Witness,
    unknown: enum { different_stride, arithmetic_range },
};

/// Answers only cross-iteration conflicts; intra-iteration ordering and all
/// other execution obligations remain with the caller. Unknown is not proof
/// of a genuine sequential dependency. A conflict still needs dependence and
/// scheduling analysis; it does not prove that sequential execution is required.
pub fn analyze(count: u64, first: Access, second: Access) Result {
    if (count < 2 or first.bytes == 0 or second.bytes == 0 or (!first.writes and !second.writes)) return .independent;
    if (first.stride != second.stride) return .{ .unknown = .different_stride };
    const difference = subtract(second.offset, first.offset) orelse return .{ .unknown = .arithmetic_range };
    // Half-open intervals overlap exactly when
    // 1-second.bytes <= stride*(j-i)+difference <= first.bytes-1.
    const minimum = @as(i128, 1) - @as(i128, second.bytes);
    var lower = subtract(minimum, difference) orelse return .{ .unknown = .arithmetic_range };
    var upper = subtract(@as(i128, first.bytes) - 1, difference) orelse return .{ .unknown = .arithmetic_range };
    var stride = first.stride;
    if (stride == 0) return if (lower <= 0 and upper >= 0) .{ .conflict = .{ .first = 0, .second = 1 } } else .independent;
    if (stride < 0) {
        stride = subtract(0, stride) orelse return .{ .unknown = .arithmetic_range };
        const negative_lower = subtract(0, upper) orelse return .{ .unknown = .arithmetic_range };
        upper = subtract(0, lower) orelse return .{ .unknown = .arithmetic_range };
        lower = negative_lower;
    }
    const low = ceilPositive(lower, stride);
    const high = @divFloor(upper, stride);
    const limit = @as(i128, count) - 1;
    const positive = @max(low, 1);
    if (positive <= @min(high, limit)) return .{ .conflict = .{ .first = 0, .second = @intCast(positive) } };
    const negative = @min(high, -1);
    if (negative >= @max(low, -limit)) return .{ .conflict = .{ .first = @intCast(-negative), .second = 0 } };
    return .independent;
}

fn subtract(a: i128, b: i128) ?i128 {
    const result = @subWithOverflow(a, b);
    return if (result[1] == 0) result[0] else null;
}

fn ceilPositive(numerator: i128, denominator: i128) i128 {
    std.debug.assert(denominator > 0);
    const quotient = @divTrunc(numerator, denominator);
    // A positive remainder implies denominator>1 or quotient<maxInt, so
    // rounding this quotient up cannot overflow.
    return quotient + @as(i128, @intFromBool(@rem(numerator, denominator) > 0));
}

test "affine accesses distinguish same-element work from an actual prefix dependency" {
    const cell: Access = .{ .offset = 0, .stride = 4, .bytes = 4, .writes = true };
    try std.testing.expect(analyze(5, cell, cell) == .independent);
    const next: Access = .{ .offset = 4, .stride = 4, .bytes = 4, .writes = true };
    const prior: Access = .{ .offset = 0, .stride = 4, .bytes = 4, .writes = false };
    const result = analyze(4, next, prior);
    try std.testing.expect(result == .conflict);
    try std.testing.expectEqual(@as(u64, 0), result.conflict.first);
    try std.testing.expectEqual(@as(u64, 1), result.conflict.second);
}

test "affine accesses preserve empty singleton and read-only domains" {
    const shared: Access = .{ .offset = 0, .stride = 0, .bytes = 8, .writes = true };
    try std.testing.expect(analyze(0, shared, shared) == .independent);
    try std.testing.expect(analyze(1, shared, shared) == .independent);
    const read: Access = .{ .offset = 0, .stride = 0, .bytes = 8, .writes = false };
    try std.testing.expect(analyze(20, read, read) == .independent);
}

fn overlaps(first: Access, i: u64, second: Access, j: u64) bool {
    const a = first.offset + first.stride * @as(i128, i);
    const b = second.offset + second.stride * @as(i128, j);
    return a < b + second.bytes and b < a + first.bytes;
}

test "affine accesses agree with exhaustive small-domain byte overlap" {
    for (0..7) |count| for ([_]i128{ -8, -4, -1, 0, 1, 4, 8 }) |stride| {
        for (0..8) |a| for (0..8) |b| for ([_]u64{ 1, 4 }) |width_a| for ([_]u64{ 1, 4 }) |width_b| {
            const first: Access = .{ .offset = @intCast(a), .stride = stride, .bytes = width_a, .writes = true };
            const second: Access = .{ .offset = @intCast(b), .stride = stride, .bytes = width_b, .writes = false };
            var expected = false;
            for (0..count) |i| for (0..count) |j| {
                if (i != j and overlaps(first, i, second, j)) expected = true;
            };
            const actual = analyze(count, first, second);
            try std.testing.expect(actual != .unknown);
            try std.testing.expectEqual(expected, actual == .conflict);
            if (actual == .conflict) {
                const witness = actual.conflict;
                try std.testing.expect(witness.first < count and witness.second < count and witness.first != witness.second);
                try std.testing.expect(overlaps(first, witness.first, second, witness.second));
            }
        };
    };
}

test "affine accesses bound huge domains without enumeration and retain unsupported cases" {
    const maximum = std.math.maxInt(u64);
    const first: Access = .{ .offset = @as(i128, maximum) - 1, .stride = 1, .bytes = 1, .writes = true };
    const second: Access = .{ .offset = 0, .stride = 1, .bytes = 1, .writes = false };
    const result = analyze(maximum, first, second);
    try std.testing.expect(result == .conflict);
    try std.testing.expectEqual(maximum - 1, result.conflict.second);
    const cell: Access = .{ .offset = 0, .stride = 8, .bytes = 8, .writes = true };
    try std.testing.expect(analyze(maximum, cell, cell) == .independent);
    var changed = cell;
    changed.stride = 4;
    try std.testing.expectEqual(Result{ .unknown = .different_stride }, analyze(5, cell, changed));
    changed = cell;
    changed.offset = std.math.minInt(i128);
    var far = cell;
    far.offset = std.math.maxInt(i128);
    try std.testing.expectEqual(Result{ .unknown = .arithmetic_range }, analyze(5, changed, far));
    changed = cell;
    changed.stride = std.math.minInt(i128);
    try std.testing.expectEqual(Result{ .unknown = .arithmetic_range }, analyze(5, changed, changed));
}
