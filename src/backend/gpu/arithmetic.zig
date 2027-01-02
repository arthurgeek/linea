//! Strict binary32 shader helpers. Qualified arithmetic carries Float32 values.
//! Integer words cross the storage ABI and enter classification, sign repair
//! and the exact software implementation.
const std = @import("std");

pub const Profile = enum(u64) { software, guarded, preserve };

const positive_product = @import("symbols.zig").positive_product;

pub fn writePositiveProduct(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\spirv.func @
    ++ positive_product ++
        \\(%x: f32, %y: f32) -> f32 "None" attributes {sym_visibility = "private"} {
        \\  %rounded = spirv.FMul %x, %y {no_contraction} : f32
        \\  %bits = spirv.Bitcast %rounded : f32 to i32
        \\  %mask = spirv.Constant 2147483647 : i32
        \\  %positive_bits = spirv.BitwiseAnd %bits, %mask : i32
        \\  %positive = spirv.Bitcast %positive_bits : i32 to f32
        \\  spirv.ReturnValue %positive : f32
        \\}
        \\
    );
}

pub const Observation = @import("../floating.zig").Observation;

pub fn observationSuffix(observation: Observation) []const u8 {
    return switch (observation) {
        .none => "_unobserved",
        .zero_sign => "_unobserved_nan",
        .all => "",
    };
}

pub const ProductSign = enum {
    unknown,
    positive,
    negative,

    pub fn negated(self: ProductSign) ProductSign {
        return switch (self) {
            .unknown => .unknown,
            .positive => .negative,
            .negative => .positive,
        };
    }

    pub fn suffix(self: ProductSign, observation: Observation) []const u8 {
        return switch (self) {
            .unknown => observationSuffix(observation),
            .positive => if (observation == .all) "_positive" else "_unobserved_nan_positive",
            .negative => if (observation == .all) "_negative" else "_unobserved_nan_negative",
        };
    }
};

pub fn capabilitiesWithInt64(profile: Profile) []const u8 {
    return capabilitiesFor(true, profile);
}

pub fn capabilities(profile: Profile) []const u8 {
    return capabilitiesFor(false, profile);
}

fn capabilitiesFor(comptime int64: bool, profile: Profile) []const u8 {
    const shader = if (int64) "Shader, Int64" else "Shader";
    return switch (profile) {
        .software => "#spirv.vce<v1.3, [" ++ shader ++ "], []>",
        .guarded => "#spirv.vce<v1.3, [" ++ shader ++ ", RoundingModeRTE, SignedZeroInfNanPreserve], [SPV_KHR_float_controls]>",
        .preserve => "#spirv.vce<v1.3, [" ++ shader ++ ", RoundingModeRTE, SignedZeroInfNanPreserve, DenormPreserve], [SPV_KHR_float_controls]>",
    };
}

pub fn writeModes(w: *std.Io.Writer, profile: Profile, entry: []const u8) !void {
    if (profile == .software) return;
    for ([_][]const u8{ "RoundingModeRTE", "SignedZeroInfNanPreserve" }) |mode|
        try w.print("  spirv.ExecutionMode @{s} \"{s}\", 32\n", .{ entry, mode });
    if (profile == .preserve)
        try w.print("  spirv.ExecutionMode @{s} \"DenormPreserve\", 32\n", .{entry});
}

// At or above 2^-95 even the spacing to the predecessor of an exact power
// of two is >= 2^-119. A subnormal is below half that spacing. Adding or
// subtracting it therefore gives the same answer if it flushes. Cancellation
// with another normal either gives zero or at least that predecessor spacing.
// The mask implements this conservative threshold in one integer instruction.
pub const sum_exponent_mask: u32 = 0x70000000;
const exponent_mask: u32 = 0x7f800000;
const magnitude_mask: u32 = 0x7fffffff;
pub const multiplication_operand_minimum: u32 = 0x20000000; // 2^-63, whose square is the least normal.

const Operation = enum {
    add,
    sub,
    mul,
    eq,
    ne,
    lt,
    le,
    gt,
    ge,

    fn opcode(op: Operation) []const u8 {
        return switch (op) {
            .add => "FAdd",
            .sub => "FSub",
            .mul => "FMul",
            .eq => "FOrdEqual",
            .ne => "FUnordNotEqual",
            .lt => "FOrdLessThan",
            .le => "FOrdLessThanEqual",
            .gt => "FOrdGreaterThan",
            .ge => "FOrdGreaterThanEqual",
        };
    }

    fn comparison(op: Operation) bool {
        return switch (op) {
            .add, .sub, .mul => false,
            else => true,
        };
    }

    // A normal, infinity or NaN compares identically with any subnormal and
    // with either sign of zero substituted for that subnormal.
    fn eitherOperandMask(op: Operation) ?u32 {
        return switch (op) {
            .add, .sub => sum_exponent_mask,
            .mul => null,
            else => exponent_mask,
        };
    }
};

/// A known operand on either side may establish the whole native guard.
/// Vulkan's division accuracy bound does not establish correctly rounded RTE.
pub fn canUseNativeWithOperand(profile: Profile, name: []const u8, bits: u32) bool {
    if (profile == .software) return false;
    const op = std.meta.stringToEnum(Operation, name) orelse return false;
    if (profile == .preserve) return true;
    const mask = op.eitherOperandMask() orelse return false;
    return bits & mask != 0;
}

/// The magnitude of a normal literal is at least 2^e. With a positive e,
/// the other operand need only be normal. With a negative e it needs at least
/// exponent -126-e, so its finite product is normal before rounding.
/// Signed zeros are independently exact, and subnormals still use software.
pub fn scaleThreshold(bits: u32) ?u32 {
    const exponent = (bits & exponent_mask) >> 23;
    if (exponent == 0 or exponent == 255) return null;
    return (if (exponent < 127) 128 - exponent else 1) << 23;
}

fn writeScaleHelper(w: *std.Io.Writer, replay: bool, suffix: []const u8) !void {
    try w.print("spirv.func @linea_{s}f32_mul_scale{s}", .{ if (replay) "replay_" else "", suffix });
    try w.writeAll(
        \\(%other: f32, %literal: f32, %threshold: i32) -> f32 "None" attributes {sym_visibility = "private"} {
        \\  %other_bits = spirv.Bitcast %other : f32 to i32
        \\  %mask = spirv.Constant 2147483647 : i32
        \\  %one = spirv.Constant 1 : i32
        \\  %abs = spirv.BitwiseAnd %other_bits, %mask : i32
        \\  %lowered = spirv.ISub %abs, %one : i32
        \\  %minimum = spirv.ISub %threshold, %one : i32
        \\  %safe = spirv.UGreaterThanEqual %lowered, %minimum : i32
        \\
    );
    if (replay) {
        try writeReplayFailure(w, "safe");
    } else {
        try w.writeAll(
            \\  spirv.mlir.selection {
            \\    spirv.BranchConditional %safe, ^merge, ^software
            \\  ^software:
            \\    %literal_bits = spirv.Bitcast %literal : f32 to i32
            \\    %slow_bits = spirv.FunctionCall @linea_soft_f32_mul(%other_bits, %literal_bits) : (i32, i32) -> i32
            \\    %slow = spirv.Bitcast %slow_bits : i32 to f32
            \\    spirv.ReturnValue %slow : f32
            \\  ^merge:
            \\    spirv.mlir.merge
            \\  }
            \\
        );
    }
    try w.print("  %computed = spirv.FunctionCall @linea_native_f32_mul{s}(%other, %literal) : (f32, f32) -> f32\n", .{suffix});
    try w.writeAll("  spirv.ReturnValue %computed : f32\n}\n");
}

pub fn writeHelpers(w: *std.Io.Writer, profile: Profile) !void {
    const software = @embedFile("float32.mlir");
    if (profile == .software) return w.writeAll(software);
    // The reference functions call each other (sub calls add, for example).
    // Keep those calls within the reference implementation. DCE keeps only
    // the software bodies each entry point can reach.
    var pieces = std.mem.splitSequence(u8, software, "@linea_f32_");
    try w.writeAll(pieces.first());
    while (pieces.next()) |piece| {
        try w.writeAll("@linea_soft_f32_");
        try w.writeAll(piece);
    }

    try w.writeAll(
        \\spirv.func @linea_f32_div(%a: i32, %b: i32) -> i32 "None" attributes {sym_visibility = "private"} {
        \\  %result = spirv.FunctionCall @linea_soft_f32_div(%a, %b) : (i32, i32) -> i32
        \\  spirv.ReturnValue %result : i32
        \\}
        \\
    );
    for (std.enums.values(Operation)) |op| {
        try writeNativeOperation(w, op, .all, .unknown);
        if (profile == .guarded) try writeGuardedOperation(w, op, "");
        try writeWordAdapter(w, profile, op);
    }
    if (profile == .guarded) try writeScaleHelper(w, false, "");
}

const operation_signature = "(%x: f32, %y: f32) -> {s} \"None\" attributes {{sym_visibility = \"private\"}} {{\n";

fn writeNativeOperation(w: *std.Io.Writer, op: Operation, observation: Observation, product_sign: ProductSign) !void {
    const result = if (op.comparison()) "i1" else "f32";
    try w.print("spirv.func @linea_native_f32_{s}{s}" ++ operation_signature, .{ @tagName(op), product_sign.suffix(observation), result });
    var returned: []const u8 = "result";
    if (op.comparison()) {
        try w.print("  %result = spirv.{s} %x, %y : f32\n", .{op.opcode()});
    } else {
        if (product_sign == .positive) {
            try w.writeAll("  %rounded = spirv.FunctionCall @" ++ positive_product ++ "(%x, %y) : (f32, f32) -> f32\n");
        } else {
            try w.print("  %rounded = spirv.{s} %x, %y {{no_contraction}} : f32\n", .{op.opcode()});
        }
        returned = "rounded";
        if (op == .mul and observation != .none and product_sign != .positive) {
            // Some drivers lose the sign of a zero product. Set it
            // directly when proven, otherwise reconstruct the XOR sign.
            if (product_sign == .negative) {
                try w.writeAll(
                    \\  %bits = spirv.Bitcast %rounded : f32 to i32
                    \\  %mask = spirv.Constant -2147483648 : i32
                    \\  %product_bits = spirv.BitwiseOr %bits, %mask : i32
                    \\  %product = spirv.Bitcast %product_bits : i32 to f32
                    \\
                );
            } else {
                try writeOperandBits(w);
                try w.writeAll(
                    \\  %bits = spirv.Bitcast %rounded : f32 to i32
                    \\  %sign_mask = spirv.Constant -2147483648 : i32
                    \\  %mag_mask = spirv.Constant 2147483647 : i32
                    \\  %signs = spirv.BitwiseXor %a, %b : i32
                    \\  %sign = spirv.BitwiseAnd %signs, %sign_mask : i32
                    \\  %magnitude = spirv.BitwiseAnd %bits, %mag_mask : i32
                    \\  %product_bits = spirv.BitwiseOr %magnitude, %sign : i32
                    \\  %product = spirv.Bitcast %product_bits : i32 to f32
                    \\
                );
            }
            returned = "product";
        }
        if (observation == .all) {
            try w.writeAll(
                \\  %nan = spirv.IsNan %rounded : f32
                \\  %canonical_bits = spirv.Constant 2143289344 : i32
                \\  %canonical = spirv.Bitcast %canonical_bits : i32 to f32
                \\
            );
            try w.print("  %result = spirv.Select %nan, %canonical, %{s} : i1, f32\n", .{returned});
            returned = "result";
        }
    }
    try w.print("  spirv.ReturnValue %{s} : {s}\n}}\n", .{ returned, result });
}

fn writeGuardedOperation(w: *std.Io.Writer, op: Operation, suffix: []const u8) !void {
    const result = if (op.comparison()) "i1" else "f32";
    try w.print("spirv.func @linea_guarded_f32_{s}{s}" ++ operation_signature, .{ @tagName(op), suffix, result });
    try writeGuard(w, op);
    try w.writeAll("  spirv.mlir.selection {\n    spirv.BranchConditional %safe, ^merge, ^software\n  ^software:\n");
    try w.print("    %{s} = spirv.FunctionCall @linea_soft_f32_{s}(%a, %b) : (i32, i32) -> {s}\n", .{
        if (op.comparison()) "slow" else "slow_bits", @tagName(op), if (op.comparison()) "i1" else "i32",
    });
    if (!op.comparison()) try w.writeAll("    %slow = spirv.Bitcast %slow_bits : i32 to f32\n");
    try w.print("    spirv.ReturnValue %slow : {s}\n  ^merge:\n    spirv.mlir.merge\n  }}\n", .{result});
    try w.print("  %fast = spirv.FunctionCall @linea_native_f32_{s}{s}(%x, %y) : (f32, f32) -> {s}\n", .{ @tagName(op), suffix, result });
    try w.print("  spirv.ReturnValue %fast : {s}\n}}\n", .{result});
}

// The built-in kernels and standalone arithmetic probes use the word ABI.
fn writeWordAdapter(w: *std.Io.Writer, profile: Profile, op: Operation) !void {
    const word_result = if (op.comparison()) "i1" else "i32";
    try w.print("spirv.func @linea_f32_{s}(%a: i32, %b: i32) -> {s} \"None\" attributes {{sym_visibility = \"private\"}} {{\n", .{ @tagName(op), word_result });
    try w.writeAll("  %x = spirv.Bitcast %a : i32 to f32\n  %y = spirv.Bitcast %b : i32 to f32\n");
    try w.print("  %value = spirv.FunctionCall @linea_{s}_f32_{s}(%x, %y) : (f32, f32) -> {s}\n", .{
        if (profile == .guarded) "guarded" else "native", @tagName(op), if (op.comparison()) "i1" else "f32",
    });
    if (!op.comparison()) try w.writeAll("  %bits = spirv.Bitcast %value : f32 to i32\n");
    try w.print("  spirv.ReturnValue %{s} : {s}\n}}\n", .{ if (op.comparison()) "value" else "bits", word_result });
}

fn writeOperandBits(w: *std.Io.Writer) !void {
    try w.writeAll("  %a = spirv.Bitcast %x : f32 to i32\n  %b = spirv.Bitcast %y : f32 to i32\n");
}

pub fn writeReplayHelpers(w: *std.Io.Writer) !void {
    try w.writeAll(
        \\spirv.GlobalVariable @linea_replay_failures : !spirv.ptr<i32, Private>
        \\spirv.func @linea_replay_begin() "None" attributes {sym_visibility = "private"} {
        \\  %flag = spirv.mlir.addressof @linea_replay_failures : !spirv.ptr<i32, Private>
        \\  %initial = spirv.Constant 0 : i32
        \\  spirv.Store "Private" %flag, %initial : i32
        \\  spirv.Return
        \\}
        \\spirv.func @linea_replay_can_continue() -> i1 "None" attributes {sym_visibility = "private"} {
        \\  %flag = spirv.mlir.addressof @linea_replay_failures : !spirv.ptr<i32, Private>
        \\  %failed = spirv.Load "Private" %flag : i32
        \\  %zero = spirv.Constant 0 : i32
        \\  %valid = spirv.IEqual %failed, %zero : i32
        \\  spirv.ReturnValue %valid : i1
        \\}
        \\
    );
    for (std.enums.values(Operation)) |op| try writeReplayOperation(w, op, "");
    try writeScaleHelper(w, true, "");
}

/// A rejected predicate contributes a bit which later operations cannot clear.
fn writeReplayFailure(w: *std.Io.Writer, predicate: []const u8) !void {
    try w.print(
        \\  %replay_zero = spirv.Constant 0 : i32
        \\  %replay_one = spirv.Constant 1 : i32
        \\  %failure = spirv.Select %{s}, %replay_zero, %replay_one : i1, i32
        \\  %flag = spirv.mlir.addressof @linea_replay_failures : !spirv.ptr<i32, Private>
        \\  %before = spirv.Load "Private" %flag : i32
        \\  %after = spirv.BitwiseOr %before, %failure : i32
        \\  spirv.Store "Private" %flag, %after : i32
        \\
    , .{predicate});
}

fn writeReplayOperation(w: *std.Io.Writer, op: Operation, suffix: []const u8) !void {
    const name = @tagName(op);
    const result = if (op.comparison()) "i1" else "f32";
    try w.print("spirv.func @linea_replay_f32_{s}{s}" ++ operation_signature, .{ name, suffix, result });
    try writeGuard(w, op);
    // Two positive zeroes also give exact sums, differences and
    // comparisons. This keeps zero initial states on the fast path.
    const mask_guard = op.eitherOperandMask() != null;
    if (mask_guard) try w.writeAll(
        \\  %both_zero = spirv.IEqual %either, %zero : i32
        \\  %accepted = spirv.LogicalOr %safe, %both_zero : i1
        \\
    );
    try writeReplayFailure(w, if (mask_guard) "accepted" else "safe");
    try w.print("  %computed = spirv.FunctionCall @linea_native_f32_{s}{s}(%x, %y) : (f32, f32) -> {s}\n", .{ name, suffix, result });
    try w.print("  spirv.ReturnValue %computed : {s}\n}}\n", .{result});
}

/// Denormal guards and exact fallback also apply when the result's NaN
/// payload or zero sign is unobservable.
pub fn writeSpecializedHelpers(w: *std.Io.Writer, profile: Profile, operation: []const u8, replay: bool, observation: Observation, product_sign: ProductSign) !void {
    const op = std.meta.stringToEnum(Operation, operation).?;
    std.debug.assert(profile != .software and !op.comparison());
    std.debug.assert(observation != .all or product_sign != .unknown);
    std.debug.assert(product_sign == .unknown or (op == .mul and observation != .none));
    const suffix = product_sign.suffix(observation);
    try writeNativeOperation(w, op, observation, product_sign);
    if (profile == .guarded) try writeGuardedOperation(w, op, suffix);
    if (replay) try writeReplayOperation(w, op, suffix);
    if (profile == .guarded and op == .mul) {
        try writeScaleHelper(w, false, suffix);
        if (replay) try writeScaleHelper(w, true, suffix);
    }
}

fn writeGuard(w: *std.Io.Writer, op: Operation) !void {
    try writeOperandBits(w);
    if (op.eitherOperandMask()) |mask| {
        try w.print("  %mask = spirv.Constant {d} : i32\n", .{mask});
        try w.writeAll(
            \\  %zero = spirv.Constant 0 : i32
            \\  %either = spirv.BitwiseOr %a, %b : i32
            \\  %large = spirv.BitwiseAnd %either, %mask : i32
            \\  %safe = spirv.INotEqual %large, %zero : i32
            \\
        );
    } else {
        // Each operand must be zero or have magnitude >= 2^-63. Their exact
        // finite product is then signed zero or normal before rounding. The
        // unsigned subtraction wraps for zero, admitting both signs of zero.
        try w.print("  %mask = spirv.Constant {d} : i32\n  %threshold = spirv.Constant {d} : i32\n", .{ magnitude_mask, multiplication_operand_minimum - 1 });
        try w.writeAll(
            \\  %one = spirv.Constant 1 : i32
            \\  %abs_a = spirv.BitwiseAnd %a, %mask : i32
            \\  %abs_b = spirv.BitwiseAnd %b, %mask : i32
            \\  %lo_a = spirv.ISub %abs_a, %one : i32
            \\  %lo_b = spirv.ISub %abs_b, %one : i32
            \\  %safe_a = spirv.UGreaterThanEqual %lo_a, %threshold : i32
            \\  %safe_b = spirv.UGreaterThanEqual %lo_b, %threshold : i32
            \\  %safe = spirv.LogicalAnd %safe_a, %safe_b : i1
            \\
        );
    }
}

test "guarded shader folds only operand facts sufficient for a strict native operation" {
    // 0x00800001 - 0x00800000 is the smallest positive subnormal.
    try std.testing.expect(!canUseNativeWithOperand(.guarded, "sub", 0x00800001));
    try std.testing.expect(!canUseNativeWithOperand(.guarded, "add", 0x0fffffff));
    try std.testing.expect(canUseNativeWithOperand(.guarded, "add", 0x10000000));
    try std.testing.expect(!canUseNativeWithOperand(.guarded, "gt", 0x007fffff));
    try std.testing.expect(canUseNativeWithOperand(.guarded, "sub", 0x40000000));
    try std.testing.expect(canUseNativeWithOperand(.guarded, "add", 0xbf800000));
    try std.testing.expect(canUseNativeWithOperand(.guarded, "lt", 0x00800000));
    try std.testing.expect(!canUseNativeWithOperand(.guarded, "ne", 0x80000000));
    try std.testing.expect(!canUseNativeWithOperand(.guarded, "mul", 0x40000000));
    try std.testing.expect(!canUseNativeWithOperand(.preserve, "div", 0x40000000));
    try std.testing.expect(!canUseNativeWithOperand(.software, "add", 0x40000000));
}

test "guarded shader additive and comparison proofs tolerate a flushed subnormal" {
    // Check each binade at the power of two (where downward spacing halves)
    // and at its last significand. Either the operand or its negation may be
    // the subnormal flushed by the hardware.
    const subnormal_bits = [_]u32{ 1, 0x007fffff, 0x80000001, 0x807fffff };
    for (0..255) |exponent| {
        for ([_]u32{ 0, 0x007fffff, 0x80000000, 0x807fffff }) |edge| {
            const known_bits = (@as(u32, @intCast(exponent)) << 23) | edge;
            const known: f32 = @bitCast(known_bits);
            for (subnormal_bits) |tiny_bits| {
                const tiny: f32 = @bitCast(tiny_bits);
                if (canUseNativeWithOperand(.guarded, "add", known_bits)) {
                    try std.testing.expectEqual(known_bits, @as(u32, @bitCast(known + tiny)));
                    try std.testing.expectEqual(known_bits, @as(u32, @bitCast(known - tiny)));
                    try std.testing.expectEqual(known_bits ^ 0x80000000, @as(u32, @bitCast(tiny - known)));
                    // Near cancellation with the closest distinct magnitude
                    // must yield a normal difference before rounding.
                    const previous: f32 = @bitCast(known_bits - 1);
                    try std.testing.expect(@abs(known - previous) >= std.math.floatMin(f32));
                }
                if (canUseNativeWithOperand(.guarded, "lt", known_bits)) {
                    try std.testing.expectEqual(known < 0.0, known < tiny);
                    try std.testing.expectEqual(known > 0.0, known > tiny);
                    try std.testing.expectEqual(known == 0.0, known == tiny);
                }
            }
        }
    }
}

test "literal multiplication threshold admits normal products without flushing their input" {
    const testing = std.testing;
    try testing.expectEqual(@as(?u32, 0x00800000), scaleThreshold(0x40000000));
    try testing.expectEqual(@as(?u32, 0x01000000), scaleThreshold(0xbf000000));
    try testing.expectEqual(@as(?u32, null), scaleThreshold(0x007fffff));
    try testing.expectEqual(@as(?u32, null), scaleThreshold(0x7f800000));
    for (1..255) |exponent| {
        const power: u32 = @as(u32, @intCast(exponent)) << 23;
        const threshold = scaleThreshold(power).?;
        const first: f32 = @bitCast(threshold);
        for ([_]u32{ power, power | 0x007fffff, power | 0x807fffff }) |bits| {
            const factor: f32 = @bitCast(bits);
            const positive = @as(f64, first) * @abs(@as(f64, factor));
            try testing.expect(positive >= std.math.floatMin(f32));
        }
        if (exponent < 127) {
            const below: f32 = @bitCast(threshold - 1);
            const factor: f32 = @bitCast(power);
            try testing.expect(@as(f64, below) * @as(f64, factor) < std.math.floatMin(f32));
        }
    }
}
