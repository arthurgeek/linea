//! Shared strict floating semantics and NaN canonicalization text.
const std = @import("std");
const Writer = std.Io.Writer;
const TypeId = @import("../sema/types.zig").TypeId;
const Instruction = @import("../mir/mir.zig").Inst;

pub const Observation = enum {
    none,
    zero_sign,
    all,

    pub fn strengthens(self: Observation, previous: Observation) bool {
        return @intFromEnum(self) > @intFromEnum(previous);
    }
};

pub const RepresentationUse = enum {
    transport,
    arithmetic,
    comparison,
    observe_bits,
};

/// Arithmetic creates a new canonical NaN. Comparisons observe neither its
/// representation nor the sign of a zero. Transport propagates demand from
/// later uses; callers recover its sources from their own storage analysis.
pub fn representationUse(tag: Instruction.Tag) RepresentationUse {
    return switch (tag) {
        .load, .store, .neg => .transport,
        .add, .sub, .mul, .div, .rem, .float_extend, .float_truncate => .arithmetic,
        .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => .comparison,
        else => .observe_bits,
    };
}

pub const Shape = union(enum) { scalar, vector: u32 };
/// SSA names without a leading percent sign; consumed synchronously.
pub const Names = struct { result: []const u8, raw: []const u8, unordered: []const u8, quiet: []const u8 };
pub const SelectTypes = enum { value_only, predicate_and_value };
pub const Options = struct {
    shape: Shape = .scalar,
    /// Controls legacy scalar spelling; vector predicates always name both types.
    select_types: SelectTypes = .value_only,
};
/// The float constant's own-width bits. Float32 values arrive as the double
/// holding that exact value, just as in the scalar emitter before extraction.
pub fn constantBits(value: f64, bits: u8) u64 {
    return switch (bits) {
        32 => @as(u32, @bitCast(@as(f32, @floatCast(value)))),
        64 => @bitCast(value),
        else => std.debug.panic("compiler defect: a float is {d} bits wide", .{bits}),
    };
}
pub fn canonicalNanBits(bits: u8) u64 {
    return switch (bits) {
        32 => 0x7FC00000,
        64 => 0x7FF8000000000000,
        else => std.debug.panic("compiler defect: a float is {d} bits wide", .{bits}),
    };
}

/// Both Float32 and Float64 represent every integer in this range.
pub fn exactCount(value: f64) ?u32 {
    if (!(value >= 0 and value <= 0x1p24) or @trunc(value) != value) return null;
    return @intFromFloat(value);
}
/// Count storage must reconstruct the source bit pattern, including a
/// possible return before the first increment. Integer zero cannot round-trip
/// a negative-zero initializer even though it compares equal to zero.
pub fn exactStoredCount(value: f64) ?u32 {
    if (@as(u64, @bitCast(value)) >> 63 != 0) return null;
    return exactCount(value);
}
/// A closed interval of exactly representable nonnegative Float32
/// integers. Separate backends establish the same numerical fact from
/// their control-flow and storage proofs.
pub const ExactCountRange = struct {
    min: u32,
    max: u32,

    pub fn singleton(value: u32) ExactCountRange {
        return .{ .min = value, .max = value };
    }

    pub fn counter(initial: u32, limit: u32) ExactCountRange {
        return .{ .min = initial, .max = @max(initial, limit) };
    }

    pub fn join(left: ExactCountRange, right: ExactCountRange) ExactCountRange {
        return .{ .min = @min(left.min, right.min), .max = @max(left.max, right.max) };
    }

    /// The source values are already integral. Check that truncation leaves
    /// them unchanged in the destination's mathematical integer domain.
    pub fn fitsInteger(self: ExactCountRange, target: TypeId) bool {
        const bounds = target.bounds() orelse return false;
        return self.min >= bounds.min and self.max <= bounds.max;
    }
};
pub fn floatType(bits: u8) []const u8 {
    return switch (bits) {
        32 => "f32",
        64 => "f64",
        else => std.debug.panic("compiler defect: a float is {d} bits wide", .{bits}),
    };
}
/// Formats a scalar or fixed vector of an internal primitive element type.
/// Shape describes emitted SSA, never an architectural register-width policy.
pub fn shapedType(buffer: *[40]u8, element: []const u8, shape: Shape) []const u8 {
    return switch (shape) {
        .scalar => element,
        .vector => |lanes| blk: {
            std.debug.assert(lanes != 0);
            break :blk std.fmt.bufPrint(buffer, "vector<{d}x{s}>", .{ lanes, element }) catch @panic("bounded floating type exceeded its buffer");
        },
    };
}
pub fn valueType(buffer: *[40]u8, bits: u8, shape: Shape) []const u8 {
    return shapedType(buffer, floatType(bits), shape);
}
pub fn newline(writer: *Writer, context: void) Writer.Error!void {
    _ = context;
    try writer.writeByte('\n');
}
/// Canonicalizes an already computed raw float without changing arithmetic.
/// Every callback is synchronous; no names, writer or location context escapes.
/// Negation/bitcasts bypass this producer at their existing call sites.
pub fn writeCanonicalNan(writer: *Writer, names: Names, bits: u8, options: Options, location: anytype, comptime finishLine: anytype) Writer.Error!void {
    var type_buffer: [40]u8 = undefined;
    const ty = valueType(&type_buffer, bits, options.shape);
    const vector = options.shape == .vector;
    try writer.print("    %{s} = arith.cmpf uno, %{s}, %{s} : {s}", .{ names.unordered, names.raw, names.raw, ty });
    try finishLine(writer, location);
    try writer.print("    %{s} = arith.constant {s}0x{X}{s} : {s}", .{ names.quiet, if (vector) "dense<" else "", canonicalNanBits(bits), if (vector) ">" else "", ty });
    try finishLine(writer, location);
    try writer.print("    %{s} = arith.select %{s}, %{s}, %{s} : ", .{ names.result, names.unordered, names.quiet, names.raw });
    if (vector or options.select_types == .predicate_and_value) {
        var predicate_buffer: [40]u8 = undefined;
        const predicate = shapedType(&predicate_buffer, "i1", options.shape);
        try writer.print("{s}, ", .{predicate});
    }
    try writer.writeAll(ty);
    try finishLine(writer, location);
}

test "shared floating IEEE constants preserve exact width signs and subnormals" {
    for ([_]struct { value: f64, bits: u8, expected: u64 }{
        .{ .value = 0.0, .bits = 32, .expected = 0 },
        .{ .value = -0.0, .bits = 32, .expected = 0x80000000 },
        .{ .value = 0x1p-149, .bits = 32, .expected = 1 },
        .{ .value = 0x1p-126, .bits = 32, .expected = 0x00800000 },
        .{ .value = 0x1.fffffep127, .bits = 32, .expected = 0x7F7FFFFF },
        .{ .value = std.math.inf(f64), .bits = 32, .expected = 0x7F800000 },
        .{ .value = -std.math.inf(f64), .bits = 32, .expected = 0xFF800000 },
        .{ .value = -0.0, .bits = 64, .expected = 0x8000000000000000 },
        .{ .value = 0x1p-1074, .bits = 64, .expected = 1 },
        .{ .value = 0x1p-1022, .bits = 64, .expected = 0x0010000000000000 },
        .{ .value = 0x1.fffffffffffffp1023, .bits = 64, .expected = 0x7FEFFFFFFFFFFFFF },
        .{ .value = std.math.inf(f64), .bits = 64, .expected = 0x7FF0000000000000 },
    }) |case| try std.testing.expectEqual(case.expected, constantBits(case.value, case.bits));
    try std.testing.expectEqual(@as(u64, 0x7FC00000), canonicalNanBits(32));
    try std.testing.expectEqual(@as(u64, 0x7FF8000000000000), canonicalNanBits(64));
}

test "shared floating types preserve scalar and odd vector shapes" {
    var buffer: [40]u8 = undefined;
    try std.testing.expectEqualStrings("f32", floatType(32));
    try std.testing.expectEqualStrings("f64", floatType(64));
    try std.testing.expectEqualStrings("f32", valueType(&buffer, 32, .scalar));
    try std.testing.expectEqualStrings("vector<3xf64>", valueType(&buffer, 64, .{ .vector = 3 }));
    try std.testing.expectEqualStrings("vector<3xi1>", shapedType(&buffer, "i1", .{ .vector = 3 }));
}
const fixture_names: Names = .{ .raw = "raw", .result = "answer", .unordered = "unordered", .quiet = "quiet" };
const Location = struct {
    calls: usize = 0,
    fn finish(writer: *Writer, context: *Location) Writer.Error!void {
        context.calls += 1;
        try writer.writeAll(" loc(#original)\n");
    }
};
test "shared floating scalar canonicalization preserves names locations and select spelling" {
    var output: Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    var location: Location = .{};
    try writeCanonicalNan(&output.writer, fixture_names, 32, .{}, &location, Location.finish);
    try std.testing.expectEqualStrings("    %unordered = arith.cmpf uno, %raw, %raw : f32 loc(#original)\n" ++
        "    %quiet = arith.constant 0x7FC00000 : f32 loc(#original)\n" ++
        "    %answer = arith.select %unordered, %quiet, %raw : f32 loc(#original)\n", output.written());
    try std.testing.expectEqual(@as(usize, 3), location.calls);
    output.clearRetainingCapacity();
    try writeCanonicalNan(&output.writer, fixture_names, 64, .{ .select_types = .predicate_and_value }, {}, newline);
    try std.testing.expectEqualStrings("    %unordered = arith.cmpf uno, %raw, %raw : f64\n" ++
        "    %quiet = arith.constant 0x7FF8000000000000 : f64\n" ++
        "    %answer = arith.select %unordered, %quiet, %raw : i1, f64\n", output.written());
}
test "shared floating vector canonicalization uses exact dense quiet bits and predicate type" {
    var output: Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeCanonicalNan(&output.writer, fixture_names, 32, .{ .shape = .{ .vector = 3 } }, {}, newline);
    try std.testing.expectEqualStrings("    %unordered = arith.cmpf uno, %raw, %raw : vector<3xf32>\n" ++
        "    %quiet = arith.constant dense<0x7FC00000> : vector<3xf32>\n" ++
        "    %answer = arith.select %unordered, %quiet, %raw : vector<3xi1>, vector<3xf32>\n", output.written());
    output.clearRetainingCapacity();
    try writeCanonicalNan(&output.writer, fixture_names, 64, .{ .shape = .{ .vector = 5 } }, {}, newline);
    try std.testing.expect(std.mem.indexOf(u8, output.written(), "dense<0x7FF8000000000000> : vector<5xf64>") != null);
    try std.testing.expect(std.mem.indexOf(u8, output.written(), "fastmath") == null);
}
test "shared floating canonicalization propagates writer and location failures" {
    var empty: [0]u8 = .{};
    var writer = Writer.fixed(&empty);
    try std.testing.expectError(error.WriteFailed, writeCanonicalNan(&writer, fixture_names, 32, .{}, {}, newline));
    const Broken = struct {
        fn finish(_: *Writer, _: void) Writer.Error!void {
            return error.WriteFailed;
        }
    };
    var bytes: [256]u8 = undefined;
    writer = Writer.fixed(&bytes);
    try std.testing.expectError(error.WriteFailed, writeCanonicalNan(&writer, fixture_names, 64, .{}, {}, Broken.finish));
}

/// The values a float of `float_bits` bits truncates into an integer type
/// from, as two exclusive bounds: the conversion traps at or above `upper`, and
/// below `lower` -- or at it, unless `lower_inclusive`, where `lower` is the
/// type's minimum itself because the value one below it is not exact.
pub const FloatToIntBounds = struct {
    upper: f64,
    lower: f64,
    lower_inclusive: bool,

    pub fn of(signed: bool, integer_bits: u8, float_bits: u8) FloatToIntBounds {
        const limits = TypeId.boundsOf(signed, integer_bits);
        // `max + 1` and `min` are powers of two (or zero), so both are exact.
        const upper: f64 = @floatFromInt(limits.max + 1);
        const min: f64 = @floatFromInt(limits.min);
        const significand_bits: u8 = if (float_bits == 32) 24 else 53;
        // `min - 1` needs as many significant bits as the integer's magnitude.
        const below_is_exact = !signed or integer_bits <= significand_bits;
        return if (below_is_exact)
            .{ .upper = upper, .lower = min - 1.0, .lower_inclusive = false }
        else
            .{ .upper = upper, .lower = min, .lower_inclusive = true };
    }
};

test "shared floating stored counts preserve an early initializer's bits" {
    try std.testing.expectEqual(@as(?u32, 0), exactCount(-0.0));
    try std.testing.expectEqual(@as(?u32, null), exactStoredCount(-0.0));
    try std.testing.expectEqual(@as(?u32, 0), exactStoredCount(0.0));
    try std.testing.expectEqual(@as(?u32, 16777216), exactStoredCount(0x1p24));
    try std.testing.expectEqual(@as(?u32, null), exactStoredCount(0x1p24 + 1.0));
    try std.testing.expectEqual(@as(?u32, null), exactStoredCount(0.5));
    try std.testing.expectEqual(ExactCountRange.singleton(6), ExactCountRange.counter(6, 3));
    try std.testing.expectEqual(ExactCountRange{ .min = 2, .max = 6 }, ExactCountRange.counter(3, 6).join(.singleton(2)));
}

test "shared floating exact count range must fit the conversion target" {
    const exact = ExactCountRange{ .min = 0, .max = 255 };
    try std.testing.expect(exact.fitsInteger(.u8));
    try std.testing.expect(!exact.fitsInteger(.i8));
    try std.testing.expect(exact.fitsInteger(.u32));
    try std.testing.expect(exact.fitsInteger(.u64));
    try std.testing.expect(!exact.fitsInteger(.f32));
    try std.testing.expect(!ExactCountRange.singleton(256).fitsInteger(.u8));
    try std.testing.expect(ExactCountRange.singleton(127).fitsInteger(.i8));
}
