//! Magnitude proofs that hold while the speculative invocation stays exact.
const std = @import("std");
const mir = @import("../../mir/mir.zig");
const arithmetic = @import("arithmetic.zig");

const InstId = mir.InstId;
const BlockId = mir.BlockId;
const LocalId = mir.LocalId;

pub const CheckedOperands = enum(u2) { none, left, right, both };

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

fn constantBits(f: *const mir.Mir, value: InstId) ?u32 {
    const negated = f.tagOf(value) == .neg;
    const literal = if (negated) f.unaryOf(value) else value;
    if (f.tagOf(literal) != .constant) return null;
    const bits: u32 = @bitCast(@as(f32, @floatCast(f.floatConstantOf(literal))));
    return if (negated) bits ^ 0x80000000 else bits;
}

const Undo = union(enum) {
    slot: struct { at: LocalId, old: InstId },
    threshold: struct { at: InstId, old: u32 },
};

const Facts = struct {
    allocator: std.mem.Allocator,
    slots: []InstId,
    origins: []InstId,
    thresholds: []u32,
    undo: std.ArrayList(Undo) = .empty,

    fn origin(self: Facts, value: InstId) InstId {
        const source = self.origins[value.index()];
        return if (source == .none) value else source;
    }

    fn threshold(self: Facts, f: *const mir.Mir, value: InstId) u32 {
        const source = self.origin(value);
        if (constantBits(f, source)) |bits| {
            const magnitude = bits & magnitude_mask;
            return if (magnitude == 0) magnitude_mask else magnitude;
        }
        return self.thresholds[source.index()];
    }

    fn record(self: *Facts, value: InstId, minimum: u32) !void {
        const source = self.origin(value);
        const entry = &self.thresholds[source.index()];
        if (entry.* >= minimum) return;
        try self.undo.append(self.allocator, .{ .threshold = .{ .at = source, .old = entry.* } });
        entry.* = minimum;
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
            .threshold => |undo| self.thresholds[undo.at.index()] = undo.old,
        };
    }

    fn multiply(self: *Facts, f: *const mir.Mir, inst: InstId) !CheckedOperands {
        const pair = f.binaryOf(inst);
        // Passing either guard gives a normal result, zero, infinity or NaN.
        // Scaling by at least one also retains the operand's lower bound.
        var result_floor = normal_minimum;
        const proven: CheckedOperands = if (scaleOf(f, inst)) |scale| blk: {
            const previous = self.threshold(f, scale.other);
            try self.record(scale.other, scale.threshold);
            if (scale.grows_magnitude) result_floor = @max(previous, result_floor);
            break :blk if (previous >= scale.threshold) .both else .none;
        } else blk: {
            const minimum = arithmetic.multiplication_operand_minimum;
            const left = self.threshold(f, pair.lhs) >= minimum;
            const right = self.threshold(f, pair.rhs) >= minimum;
            try self.record(pair.lhs, minimum);
            try self.record(pair.rhs, minimum);
            break :blk if (left) (if (right) .both else .left) else (if (right) .right else .none);
        };
        try self.record(inst, result_floor);
        return proven;
    }
};

/// Replay is admitted only for scalar locals with no addressable aliases.
/// Follow unique incoming edges, stopping at joins and loop headers.
/// Each block and instruction is visited once, with an undo log restoring
/// path facts before visiting a sibling. Facts rely on the exact flag
/// staying true. An earlier failed check already commits to exact replay.
pub fn analyze(gpa: std.mem.Allocator, f: *const mir.Mir, blocks: []const BlockId) ![]CheckedOperands {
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
    const thresholds = try gpa.alloc(u32, f.insts.len);
    defer gpa.free(thresholds);
    @memset(thresholds, 0);
    const proven = try gpa.alloc(CheckedOperands, f.insts.len);
    errdefer gpa.free(proven);
    @memset(proven, .none);
    var facts: Facts = .{ .allocator = gpa, .slots = slots, .origins = origins, .thresholds = thresholds };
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
                        if (source == .none) try facts.setSlot(slot, inst) else origins[inst.index()] = source;
                    },
                    .store => {
                        const store = f.storeOf(inst);
                        if (f.typeOf(store.value) == .f32) try facts.setSlot(store.local, facts.origin(store.value));
                    },
                    .add, .sub, .mul => if (f.typeOf(inst) == .f32) {
                        if (exactBitsOf(f, inst)) |exact| {
                            // The bit operation accepts subnormals, so it proves no new bound.
                            try facts.record(inst, facts.threshold(f, exact.operand));
                        } else if (f.tagOf(inst) == .mul) {
                            proven[inst.index()] = try facts.multiply(f, inst);
                        }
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
