//! Numerical proofs that hold while the speculative invocation stays exact.
const std = @import("std");
const mir = @import("../../mir/mir.zig");
const arithmetic = @import("arithmetic.zig");

const InstId = mir.InstId;
const BlockId = mir.BlockId;
const LocalId = mir.LocalId;

pub const CheckedOperands = enum(u2) { none, left, right, both };

pub const Proof = struct {
    operands: CheckedOperands = .none,
    product_sign: arithmetic.ProductSign = .unknown,
};

pub const ExactBits = struct {
    operand: InstId,
    negate: bool = false,
    positive_zero: bool = false,
};

/// With round-to-nearest, an exact zero sum is positive unless both addends
/// are negative zero. Subtraction first changes the sign of its subtrahend.
/// These operations preserve magnitude, including subnormals, for every
/// non-NaN input. The emitter canonicalizes NaNs when observed.
pub fn exactBitsOf(f: *const mir.Mir, inst: InstId) ?ExactBits {
    const pair = f.binaryOf(inst);
    const op = f.tagOf(inst);
    for ([_][2]InstId{ .{ pair.lhs, pair.rhs }, .{ pair.rhs, pair.lhs } }, 0..) |operands, side| {
        const literal, const operand = operands;
        const bits = constantBits(f, literal) orelse continue;
        const negative = bits & 0x80000000 != 0;
        switch (op) {
            .mul => if (bits & magnitude_mask == 0x3f800000)
                return .{ .operand = operand, .negate = negative },
            .add => if (bits & magnitude_mask == 0)
                return .{ .operand = operand, .positive_zero = !negative },
            .sub => if (bits & magnitude_mask == 0) {
                const negate = side == 0;
                return .{ .operand = operand, .negate = negate, .positive_zero = negative != negate };
            },
            else => unreachable,
        }
    }
    return null;
}

pub const Scale = struct {
    literal: InstId,
    other: InstId,
    threshold: u32,
    grows_magnitude: bool,
};

pub fn scaleOf(f: *const mir.Mir, inst: InstId) ?Scale {
    const pair = f.binaryOf(inst);
    for ([_][2]InstId{ .{ pair.lhs, pair.rhs }, .{ pair.rhs, pair.lhs } }) |operands| {
        const literal, const other = operands;
        const bits = constantBits(f, literal) orelse continue;
        const threshold = arithmetic.scaleThreshold(bits) orelse continue;
        return .{
            .literal = literal,
            .other = other,
            .threshold = threshold,
            .grows_magnitude = bits & magnitude_mask >= 0x3f800000,
        };
    }
    return null;
}

const magnitude_mask: u32 = 0x7fffffff;
const normal_minimum: u32 = 0x00800000;
const cancellation_minimum: u32 = 0x0c800000; // 2^-102, with a predecessor gap of 2^-126.
pub const qualified_addend_minimum: u32 = 0x32800000; // 2^-26.

fn floorExponent(minimum: u32) i32 {
    return @as(i32, @intCast(@min(minimum >> 23, 254)));
}

fn cancellationFloor(minimum: u32) u32 {
    return @as(u32, @intCast(floorExponent(minimum) - 24)) << 23;
}

fn productFloor(left: u32, right: u32) u32 {
    const product = floorExponent(left) + floorExponent(right) - 127;
    return @as(u32, @intCast(std.math.clamp(product, 1, 254))) << 23;
}

// Both directions include either sign of zero. NaNs are unordered, so their
// sign never constrains an arithmetic or comparison proof here.
const Sign = enum {
    unknown,
    nonnegative,
    nonpositive,

    fn negated(self: Sign) Sign {
        return switch (self) {
            .unknown => .unknown,
            .nonnegative => .nonpositive,
            .nonpositive => .nonnegative,
        };
    }
};

const Bound = struct {
    minimum: u32 = 0,
    sign: Sign = .unknown,
    sign_bit: arithmetic.ProductSign = .unknown,
};

fn constantBits(f: *const mir.Mir, value: InstId) ?u32 {
    const negated = f.tagOf(value) == .neg;
    const literal = if (negated) f.unaryOf(value) else value;
    if (f.tagOf(literal) != .constant) return null;
    const bits: u32 = @bitCast(@as(f32, @floatCast(f.floatConstantOf(literal))));
    return if (negated) bits ^ 0x80000000 else bits;
}

/// Division and multiplication by its exact reciprocal round the same real
/// result. Admit signed powers of two whose reciprocal is finite and normal.
pub fn exactDivisionReciprocal(f: *const mir.Mir, divisor: InstId) ?u32 {
    const bits = constantBits(f, divisor) orelse return null;
    const exponent = (bits & 0x7f800000) >> 23;
    if (bits & 0x007fffff != 0 or exponent == 0 or exponent > 253) return null;
    return (bits & 0x80000000) | ((254 - exponent) << 23);
}

/// A replay body owns private scalar slots. A load from an unchanged
/// parameter slot carries the entry operand's exact bit representation.
pub fn addendParam(f: *const mir.Mir, inst: InstId, parameters: []const bool) ?usize {
    const pair = f.binaryOf(inst);
    for ([_]InstId{ pair.lhs, pair.rhs }) |value| {
        if (f.tagOf(value) != .load) continue;
        const i = f.localOf(value).index();
        if (i < parameters.len and parameters[i]) return i;
    }
    return null;
}

/// Pick one set of entry predicates for a counted recurrence. Each
/// selected parameter must be unchanged on every path, including paths
/// reached only after a failed speculative operation.
pub fn invariantAddends(gpa: std.mem.Allocator, f: *const mir.Mir, blocks: []const BlockId, inside: []const bool) ![]const bool {
    if (f.param_count == 0) return &.{};
    const unchanged = try gpa.alloc(bool, f.param_count);
    defer gpa.free(unchanged);
    for (unchanged, f.locals[0..f.param_count]) |*keep, ty| keep.* = ty == .f32;
    for (blocks) |block| for (f.instsOf(block)) |inst| {
        const written = switch (f.tagOf(inst)) {
            .store => f.storeOf(inst).local,
            .addr_of => f.localOf(inst),
            else => continue,
        };
        if (written.index() < unchanged.len) unchanged[written.index()] = false;
    };

    const selected = try gpa.alloc(bool, f.param_count);
    errdefer gpa.free(selected);
    @memset(selected, false);
    var checks: usize = 0;
    for (blocks) |block| {
        if (!inside[block.index()]) continue;
        for (f.instsOf(block)) |inst| {
            const tag = f.tagOf(inst);
            if ((tag != .add and tag != .sub) or f.typeOf(inst) != .f32 or exactBitsOf(f, inst) != null) continue;
            const pair = f.binaryOf(inst);
            for ([_]InstId{ pair.lhs, pair.rhs }) |value| {
                if (constantBits(f, value)) |bits| {
                    if (bits & arithmetic.sum_exponent_mask != 0) break;
                }
            } else {
                if (addendParam(f, inst, unchanged)) |i| {
                    selected[i] = true;
                    checks += 1;
                }
            }
        }
    }
    if (checks >= 2) return selected;
    gpa.free(selected);
    return &.{};
}

/// A slot may seed every control-flow entry only when every write proves
/// its bound, including initialization and exits. For a known nonzero
/// additive operand, a nonzero sum is at least the gap below its magnitude.
fn slotMinimums(gpa: std.mem.Allocator, f: *const mir.Mir, blocks: []const BlockId, parameters: []const bool) ![]?u32 {
    const slots = try gpa.alloc(?u32, f.locals.len);
    @memset(slots, null);
    for (parameters, 0..) |qualified, i| if (qualified) {
        slots[i] = qualified_addend_minimum;
    };
    for (blocks) |block| for (f.instsOf(block)) |inst| {
        if (f.tagOf(inst) != .store) continue;
        const store = f.storeOf(inst);
        if (f.typeOf(store.value) != .f32) continue;
        const value = store.value;
        const tag = f.tagOf(value);
        const minimum: u32 = if (constantBits(f, value)) |bits|
            if (bits & magnitude_mask == 0) magnitude_mask else bits & magnitude_mask
        else if ((tag == .add or tag == .sub) and addendParam(f, value, parameters) != null)
            cancellationFloor(qualified_addend_minimum)
        else
            0;
        const entry = &slots[store.local.index()];
        entry.* = @min(entry.* orelse minimum, minimum);
    };
    return slots;
}

/// Use the stronger entry predicate only when it removes additional
/// arithmetic guards from the recurrence. Both analyses are linear walks.
pub fn qualifyLoop(gpa: std.mem.Allocator, f: *const mir.Mir, blocks: []const BlockId, inside: []const bool, parameters: []const bool) ![]Proof {
    if (parameters.len == 0) return &.{};
    const slots = try slotMinimums(gpa, f, blocks, parameters);
    defer gpa.free(slots);
    const generic = try analyze(gpa, f, blocks, &.{});
    defer gpa.free(generic);
    const qualified = try analyze(gpa, f, blocks, slots);
    var removed: usize = 0;
    for (blocks) |block| {
        if (!inside[block.index()]) continue;
        for (f.instsOf(block)) |inst| {
            if (qualified[inst.index()].operands != .both or generic[inst.index()].operands == .both) continue;
            switch (f.tagOf(inst)) {
                .mul => removed += 1,
                .add, .sub => if (addendParam(f, inst, parameters) == null) {
                    removed += 1;
                },
                else => {},
            }
        }
    }
    if (removed >= 2) return qualified;
    gpa.free(qualified);
    return &.{};
}

const Undo = union(enum) {
    slot: struct { at: LocalId, old: InstId },
    bound: struct { at: InstId, old: Bound },
};

const Facts = struct {
    allocator: std.mem.Allocator,
    slots: []InstId,
    origins: []InstId,
    bounds: []Bound,
    undo: std.ArrayList(Undo) = .empty,

    fn origin(self: Facts, value: InstId) InstId {
        const source = self.origins[value.index()];
        return if (source == .none) value else source;
    }

    fn bound(self: Facts, f: *const mir.Mir, value: InstId) Bound {
        const source = self.origin(value);
        if (constantBits(f, source)) |bits| {
            const magnitude = bits & magnitude_mask;
            return .{
                .minimum = if (magnitude == 0) magnitude_mask else magnitude,
                .sign = if (bits & 0x80000000 == 0) .nonnegative else .nonpositive,
                .sign_bit = if (bits & 0x80000000 == 0) .positive else .negative,
            };
        }
        return self.bounds[source.index()];
    }

    fn record(self: *Facts, value: InstId, known: Bound) !void {
        const source = self.origin(value);
        const entry = &self.bounds[source.index()];
        const minimum = @max(entry.minimum, known.minimum);
        const sign = if (known.sign == .unknown) entry.sign else known.sign;
        const sign_bit = if (known.sign_bit == .unknown) entry.sign_bit else known.sign_bit;
        if (entry.minimum == minimum and entry.sign == sign and entry.sign_bit == sign_bit) return;
        try self.undo.append(self.allocator, .{ .bound = .{ .at = source, .old = entry.* } });
        entry.* = .{ .minimum = minimum, .sign = sign, .sign_bit = sign_bit };
    }

    fn setSlot(self: *Facts, slot: LocalId, source: InstId) !void {
        const entry = &self.slots[slot.index()];
        if (entry.* == source) return;
        try self.undo.append(self.allocator, .{ .slot = .{ .at = slot, .old = entry.* } });
        entry.* = source;
    }

    fn restore(self: *Facts, mark: usize) void {
        while (self.undo.items.len > mark) switch (self.undo.pop().?) {
            .slot => |undo| self.slots[undo.at.index()] = undo.old,
            .bound => |undo| self.bounds[undo.at.index()] = undo.old,
        };
    }

    fn multiply(self: *Facts, f: *const mir.Mir, inst: InstId) !Proof {
        const pair = f.binaryOf(inst);
        const lhs = self.bound(f, pair.lhs);
        const rhs = self.bound(f, pair.rhs);
        // Passing either guard gives a normal result, zero, infinity or NaN.
        // Scaling by at least one also retains the operand's lower bound.
        var result_floor = normal_minimum;
        const proven: CheckedOperands = if (scaleOf(f, inst)) |scale| blk: {
            const previous = self.bound(f, scale.other).minimum;
            try self.record(scale.other, .{ .minimum = scale.threshold });
            if (scale.grows_magnitude) result_floor = @max(previous, result_floor);
            if (previous < scale.threshold) break :blk .none;
            result_floor = @max(result_floor, productFloor(lhs.minimum, rhs.minimum));
            break :blk .both;
        } else blk: {
            const minimum = arithmetic.multiplication_operand_minimum;
            const left = lhs.minimum >= minimum;
            const right = rhs.minimum >= minimum;
            try self.record(pair.lhs, .{ .minimum = minimum });
            try self.record(pair.rhs, .{ .minimum = minimum });
            if (left and right) result_floor = productFloor(lhs.minimum, rhs.minimum);
            break :blk if (left) (if (right) .both else .left) else (if (right) .right else .none);
        };
        const result_sign: Sign = if (self.origin(pair.lhs) == self.origin(pair.rhs))
            .nonnegative
        else if (lhs.sign == .unknown or rhs.sign == .unknown)
            .unknown
        else if (lhs.sign == rhs.sign)
            .nonnegative
        else
            .nonpositive;
        // A product's non-NaN sign is the XOR of its operand sign bits,
        // including when the result rounds to zero. The sign of a NaN
        // follows the separate canonicalization rule.
        const sign_bit: arithmetic.ProductSign = if (self.origin(pair.lhs) == self.origin(pair.rhs))
            .positive
        else if (lhs.sign_bit == .unknown or rhs.sign_bit == .unknown)
            .unknown
        else if (lhs.sign_bit == rhs.sign_bit)
            .positive
        else
            .negative;
        try self.record(inst, .{ .minimum = result_floor, .sign = result_sign, .sign_bit = sign_bit });
        return .{ .operands = proven, .product_sign = sign_bit };
    }

    /// Normal-or-zero operands moving in the same direction cannot cancel
    /// into the subnormal range. The bound also holds on the rounded sum.
    fn sum(self: *Facts, f: *const mir.Mir, inst: InstId) !CheckedOperands {
        const pair = f.binaryOf(inst);
        const left = self.bound(f, pair.lhs);
        const right = self.bound(f, pair.rhs);
        const minimum = @min(left.minimum, right.minimum);
        const right_sign = if (f.tagOf(inst) == .sub) right.sign.negated() else right.sign;
        if (minimum >= normal_minimum and left.sign != .unknown and left.sign == right_sign) {
            try self.record(inst, .{ .minimum = minimum, .sign = left.sign });
            return .both;
        }
        // Either both inputs are zero, or any nonzero operand supplies
        // enough spacing that the smallest nonzero difference is normal.
        if (minimum < cancellation_minimum) return .none;
        try self.record(inst, .{ .minimum = cancellationFloor(minimum) });
        return .both;
    }
};

/// Analyze a body with private scalar slots.
/// Follow unique incoming edges, stopping at joins and loop headers.
/// Each block and instruction is visited once, with an undo log restoring
/// path facts before visiting a sibling. Operand bounds rely on the exact
/// flag staying true. Product signs hold independently of the guards.
pub fn analyze(gpa: std.mem.Allocator, f: *const mir.Mir, blocks: []const BlockId, seed_minimums: []const ?u32) ![]Proof {
    const parents = try gpa.alloc(?BlockId, f.blocks.len);
    defer gpa.free(parents);
    @memset(parents, null);
    const Incoming = enum { excluded, first, seen };
    const incoming = try gpa.alloc(Incoming, f.blocks.len);
    defer gpa.free(incoming);
    @memset(incoming, .excluded);
    for (blocks) |block| incoming[block.index()] = .first;
    for (blocks) |block| {
        for (f.successorsOf(f.terminatorOf(block))) |successor| {
            const target = successor orelse continue;
            const state = &incoming[target.index()];
            if (target == f.entry or state.* == .excluded) continue;
            parents[target.index()] = if (state.* == .first) block else null;
            state.* = .seen;
        }
    }

    const slots = try gpa.alloc(InstId, f.locals.len);
    defer gpa.free(slots);
    @memset(slots, .none);
    const origins = try gpa.alloc(InstId, f.insts.len);
    defer gpa.free(origins);
    @memset(origins, .none);
    const bounds = try gpa.alloc(Bound, f.insts.len);
    defer gpa.free(bounds);
    @memset(bounds, .{});
    const proven = try gpa.alloc(Proof, f.insts.len);
    errdefer gpa.free(proven);
    @memset(proven, .{});
    var facts: Facts = .{ .allocator = gpa, .slots = slots, .origins = origins, .bounds = bounds };
    defer facts.undo.deinit(gpa);

    const Work = union(enum) { visit: BlockId, restore: usize };
    var pending: std.ArrayList(Work) = .empty;
    defer pending.deinit(gpa);
    for (blocks) |root| {
        if (parents[root.index()] != null) continue;
        try pending.append(gpa, .{ .visit = root });
        while (pending.pop()) |work| switch (work) {
            .restore => |mark| facts.restore(mark),
            .visit => |block| {
                try pending.append(gpa, .{ .restore = facts.undo.items.len });
                for (f.instsOf(block)) |inst| switch (f.tagOf(inst)) {
                    .load => if (f.typeOf(inst) == .f32) {
                        const slot = f.localOf(inst);
                        const source = slots[slot.index()];
                        if (source == .none) {
                            try facts.setSlot(slot, inst);
                            if (slot.index() < seed_minimums.len) {
                                if (seed_minimums[slot.index()]) |minimum| try facts.record(inst, .{ .minimum = minimum });
                            }
                        } else {
                            origins[inst.index()] = source;
                        }
                    },
                    .store => {
                        const store = f.storeOf(inst);
                        if (f.typeOf(store.value) == .f32) try facts.setSlot(store.local, facts.origin(store.value));
                    },
                    .add, .sub, .mul => if (f.typeOf(inst) == .f32) {
                        if (exactBitsOf(f, inst)) |exact| {
                            // The bit operation accepts subnormals, so it proves no new bound.
                            var known = facts.bound(f, exact.operand);
                            if (exact.negate) {
                                known.sign = known.sign.negated();
                                known.sign_bit = known.sign_bit.negated();
                            }
                            if (exact.positive_zero and known.sign_bit == .negative) known.sign_bit = .unknown;
                            try facts.record(inst, known);
                        } else if (f.tagOf(inst) == .mul) {
                            proven[inst.index()] = try facts.multiply(f, inst);
                        } else {
                            proven[inst.index()].operands = try facts.sum(f, inst);
                        }
                    },
                    .neg => if (f.typeOf(inst) == .f32) {
                        var known = facts.bound(f, f.unaryOf(inst));
                        known.sign = known.sign.negated();
                        known.sign_bit = known.sign_bit.negated();
                        try facts.record(inst, known);
                    },
                    .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                        const pair = f.binaryOf(inst);
                        if (f.typeOf(pair.lhs) == .f32 and facts.bound(f, pair.lhs).minimum >= normal_minimum and
                            facts.bound(f, pair.rhs).minimum >= normal_minimum) proven[inst.index()].operands = .both;
                    },
                    else => {},
                };
                for (f.successorsOf(f.terminatorOf(block))) |successor| {
                    const target = successor orelse continue;
                    if (parents[target.index()] == block) try pending.append(gpa, .{ .visit = target });
                }
            },
        };
    }
    return proven;
}
