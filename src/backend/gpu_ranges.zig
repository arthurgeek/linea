//! Exact representability facts for device integer values. Source UInt64
//! arithmetic remains UInt64; only values proved to fit may use device i32.
const std = @import("std");
const mir_mod = @import("../mir/mir.zig");
const loops_mod = @import("../mir/index_loops.zig");
const control_flow = @import("../mir/control_flow.zig");
const count_ranges = @import("gpu/count_ranges.zig");
const integers = @import("integer_intervals.zig");
const InstId = mir_mod.InstId;
const Mir = mir_mod.Mir;
const TypeId = @import("../sema/types.zig").TypeId;
const IntegerInterval = integers.Bounds(i128);

pub const Interval = struct {
    min: u32,
    max: u32,
    /// Guaranteed zero low bits, capped at the widest device element's alignment.
    alignment: u2 = 0,
    empty: bool = false,

    pub fn constant(value: u32) Interval {
        return .{ .min = value, .max = value, .alignment = @intCast(@min(@ctz(value), 3)) };
    }
};

pub const SignedInterval = struct {
    min: i32,
    max: i32,

    const full: SignedInterval = .{ .min = std.math.minInt(i32), .max = std.math.maxInt(i32) };

    fn constant(value: i32) SignedInterval {
        return .{ .min = value, .max = value };
    }

    fn contains(self: SignedInterval, value: i32) bool {
        return self.min <= value and value <= self.max;
    }
};

const SlotDefinition = union(enum) {
    unseen,
    definition: InstId,
    unknown,
    addressed,
};

/// A single direct store fixes the range of a scalar's value wherever it
/// can be loaded. Parameters, addressed slots and slots with multiple
/// writers keep their full range.
fn slotDefinitions(gpa: std.mem.Allocator, mir: *const Mir) ![]SlotDefinition {
    const slots = try gpa.alloc(SlotDefinition, mir.locals.len);
    @memset(slots, .unseen);
    for (slots[0..mir.param_count]) |*slot| slot.* = .unknown;
    for (mir.insts.items(.tag), 0..) |tag, i| {
        const inst = InstId.at(@intCast(i));
        switch (tag) {
            .addr_of => slots[mir.localOf(inst).index()] = .addressed,
            .store => {
                const store = mir.storeOf(inst);
                const slot = &slots[store.local.index()];
                if (slot.* != .addressed)
                    slot.* = if (slot.* == .unseen) .{ .definition = store.value } else .unknown;
            },
            else => {},
        }
    }
    return slots;
}

/// A true edge from a word comparison bounds subsequent reads of the
/// same local until its next assignment. An alternate incoming edge or
/// an address escape would invalidate that fact. Visit each block once.
fn guardedLoads(gpa: std.mem.Allocator, mir: *const Mir, slots: []const SlotDefinition, items: []?Interval) !void {
    var flow = try control_flow.analyze(gpa, mir);
    defer flow.deinit(gpa);
    for (flow.reversePostorder()) |header| {
        const term = mir.terminatorOf(header);
        if (mir.tagOf(term) != .branch) continue;
        const branch = mir.branchOf(term);
        if (mir.tagOf(branch.cond) != .cmp_lt) continue;
        const comparison = mir.binaryOf(branch.cond);
        if (mir.tagOf(comparison.lhs) != .load or mir.typeOf(comparison.lhs) != .u32 or
            mir.tagOf(comparison.rhs) != .constant or mir.typeOf(comparison.rhs) != .u32) continue;
        const limit = mir.constantOf(comparison.rhs);
        if (limit <= 0 or limit > std.math.maxInt(u32)) continue;
        const local = mir.localOf(comparison.lhs);
        if (slots[local.index()] == .addressed or branch.then_block == mir.entry) continue;
        var incoming = flow.predecessors(branch.then_block);
        if (incoming.next() != header or incoming.next() != null) continue;
        const instructions = mir.instsOf(header);
        const position = std.mem.indexOfScalar(InstId, instructions, comparison.lhs) orelse continue;
        for (instructions[position + 1 ..]) |inst| {
            if (mir.tagOf(inst) == .store and mir.storeOf(inst).local == local) break;
        } else {
            for (mir.instsOf(branch.then_block)) |inst| {
                if (mir.tagOf(inst) == .store and mir.storeOf(inst).local == local) break;
                if (mir.tagOf(inst) == .load and mir.localOf(inst) == local)
                    items[inst.index()] = .{ .min = 0, .max = @intCast(limit - 1) };
            }
        }
    }
}

/// A checked conversion may consume an Int64 literal stored as a single
/// word. Only its low bits are emitted, and the destination has to prove
/// representability before using them. Dynamic Int64 values stay unavailable.
pub fn literalWord(mir: *const Mir, id: InstId) ?i128 {
    if (mir.tagOf(id) != .constant or mir.typeOf(id) != .i64 or mir.resultRoleOf(id) != .value) return null;
    const value = mir.constantOf(id);
    return if (value >= std.math.minInt(i32) and value <= std.math.maxInt(u32)) value else null;
}

pub const Ranges = struct {
    items: []?Interval,
    signed: []?SignedInterval,
    native: []?IntegerInterval = &.{},
    loops: loops_mod.Facts,
    mir: *const Mir,

    pub const Conversions = struct { counts: *count_ranges.Counts, function: mir_mod.FunctionId };

    pub fn init(gpa: std.mem.Allocator, mir: *const Mir, conversions: ?Conversions, native_integers: bool) !?Ranges {
        var loops = switch (try loops_mod.analyze(gpa, mir)) {
            .valid => |facts| facts,
            .invalid => return null,
        };
        errdefer loops.deinit(gpa);
        const items = try gpa.alloc(?Interval, mir.insts.len);
        errdefer gpa.free(items);
        @memset(items, null);
        const has_signed = std.mem.indexOfScalar(TypeId, mir.insts.items(.ty), .i32) != null;
        const signed: []?SignedInterval = if (has_signed) try gpa.alloc(?SignedInterval, mir.insts.len) else &.{};
        errdefer gpa.free(signed);
        @memset(signed, null);
        const has_unsigned_locals = std.mem.indexOfScalar(TypeId, mir.locals, .u32) != null;
        const slots = if (has_signed or has_unsigned_locals or native_integers) try slotDefinitions(gpa, mir) else &.{};
        defer gpa.free(slots);
        var result: Ranges = .{ .items = items, .signed = signed, .loops = loops, .mir = mir };
        if (has_unsigned_locals) try guardedLoads(gpa, mir, slots, items);
        for (items, 0..) |*item, i| {
            if (item.* != null) continue;
            const id = InstId.at(@intCast(i));
            const ty = mir.typeOf(id);
            if (ty == .i32) {
                signed[i] = result.deriveSigned(id, slots);
                continue;
            }
            if (conversions) |proof| {
                if (mir.tagOf(id) == .float_to_int and (ty == .u32 or ty == .u64)) {
                    if (try proof.counts.operand(proof.function, mir.unaryOf(id))) |range| {
                        if (range.fitsInteger(ty)) {
                            item.* = if (range.min == range.max) Interval.constant(range.min) else .{ .min = range.min, .max = range.max };
                        }
                    }
                    continue;
                }
            }
            item.* = result.derive(id, slots);
        }
        // Full source-width scalar facts depend on the completed address
        // bounds, but never make a pointer offset fit the device index.
        if (native_integers) {
            result.native = try gpa.alloc(?IntegerInterval, mir.insts.len);
            @memset(result.native, null);
            for (result.native, 0..) |*fact, i| {
                fact.* = result.deriveNative(InstId.at(@intCast(i)), slots);
            }
        }
        return result;
    }

    pub fn deinit(self: *Ranges, gpa: std.mem.Allocator) void {
        gpa.free(self.items);
        gpa.free(self.signed);
        gpa.free(self.native);
        self.loops.deinit(gpa);
        self.* = undefined;
    }

    pub fn nativeAt(self: *const Ranges, id: InstId, use: InstId) ?IntegerInterval {
        if (self.native[id.index()]) |range| return range;
        const range = self.at(id, use) orelse return null;
        return if (range.empty) null else .{ .min = range.min, .max = range.max };
    }

    fn deriveNative(self: *const Ranges, id: InstId, slots: []const SlotDefinition) ?IntegerInterval {
        const mir = self.mir;
        const ty = mir.typeOf(id);
        if (mir.resultRoleOf(id) != .value or !(ty == .i32 or ty == .u32 or ty == .i64 or ty == .u64)) return null;
        const bounds = ty.bounds().?;
        const full: IntegerInterval = .{ .min = bounds.min, .max = bounds.max };
        const result = switch (mir.tagOf(id)) {
            .constant => IntegerInterval{ .min = mir.constantOf(id), .max = mir.constantOf(id) },
            .load => blk: {
                if (self.at(id, id)) |known| {
                    if (!known.empty and (ty == .u64 or ty == .u32) and
                        mir.slotRoleOf(mir.localOf(id)) == .value and self.loops.counterBound(id, id) != null)
                        break :blk IntegerInterval{ .min = known.min, .max = known.max };
                }
                break :blk switch (slots[mir.localOf(id).index()]) {
                    .definition => |value| self.nativeAt(value, id) orelse full,
                    else => full,
                };
            },
            .call, .load_indirect, .bit_cast, .bit_and, .bit_or, .bit_xor => full,
            .neg => integers.operation(i128, .sub, .{ .min = 0, .max = 0 }, self.nativeAt(mir.unaryOf(id), id) orelse return null) orelse return null,
            .add, .sub, .mul, .div, .rem => blk: {
                const pair = mir.binaryOf(id);
                const left = self.nativeAt(pair.lhs, id) orelse return null;
                const right = self.nativeAt(pair.rhs, id) orelse return null;
                break :blk (if (mir.tagOf(id) == .div or mir.tagOf(id) == .rem)
                    quotientBounds(mir.tagOf(id), left, right, if (full.min < 0) full.min else null)
                else
                    integers.operation(i128, mir.tagOf(id), left, right)) orelse return null;
            },
            .check => blk: {
                const check = mir.checkOf(id);
                if (mir.resultRoleOf(check.value) != .value) return null;
                const value = self.nativeAt(check.value, id) orelse return null;
                break :blk switch (check.kind) {
                    .conversion_out_of_range, .overflow => value,
                    .division_by_zero => if (contains(value, 0)) return null else value,
                    else => return null,
                };
            },
            else => return null,
        };
        return if (result.min >= full.min and result.max <= full.max) result else null;
    }

    pub fn at(self: *const Ranges, value: InstId, use: InstId) ?Interval {
        if (self.loops.counterBound(value, use)) |bound| {
            if (bound.max > std.math.maxInt(u32)) return null;
            return .{ .min = 0, .max = @intCast(bound.max), .empty = bound.empty };
        }
        return self.items[value.index()];
    }

    pub fn signedAt(self: *const Ranges, value: InstId) ?SignedInterval {
        if (self.mir.typeOf(value) != .i32 or self.mir.resultRoleOf(value) != .value) return null;
        return self.signed[value.index()];
    }

    fn deriveSigned(self: *const Ranges, id: InstId, slots: []const SlotDefinition) ?SignedInterval {
        const mir = self.mir;
        if (mir.resultRoleOf(id) != .value) return null;
        return switch (mir.tagOf(id)) {
            .constant => if (std.math.cast(i32, mir.constantOf(id))) |value| SignedInterval.constant(value) else null,
            .load => switch (slots[mir.localOf(id).index()]) {
                .definition => |value| self.signedAt(value) orelse SignedInterval.full,
                else => SignedInterval.full,
            },
            .call, .load_indirect => SignedInterval.full,
            .neg => signedOperation(.sub, SignedInterval.constant(0), self.signedAt(mir.unaryOf(id)) orelse return null),
            .add, .sub, .mul, .div, .rem => blk: {
                const pair = mir.binaryOf(id);
                const left = self.signedAt(pair.lhs) orelse break :blk null;
                const right = self.signedAt(pair.rhs) orelse break :blk null;
                break :blk signedOperation(mir.tagOf(id), left, right);
            },
            .check => blk: {
                const check = mir.checkOf(id);
                const source = mir.typeOf(check.value);
                if (check.kind == .conversion_out_of_range and source == .i64) {
                    const literal = literalWord(mir, check.value) orelse break :blk null;
                    const narrowed = std.math.cast(i32, literal) orelse break :blk null;
                    break :blk SignedInterval.constant(narrowed);
                }
                if (check.kind == .conversion_out_of_range and (source == .u32 or source == .u64)) {
                    const value = self.at(check.value, id) orelse break :blk null;
                    if (value.empty or value.max > std.math.maxInt(i32)) break :blk null;
                    break :blk .{ .min = @intCast(value.min), .max = @intCast(value.max) };
                }
                const value = self.signedAt(check.value) orelse break :blk null;
                break :blk switch (check.kind) {
                    .overflow, .conversion_out_of_range => value,
                    .division_by_zero => if (!value.contains(0)) value else null,
                    else => null,
                };
            },
            else => null,
        };
    }

    pub fn knownBranch(self: *const Ranges, terminal: InstId) ?mir_mod.BlockId {
        const branch = self.mir.branchOf(terminal);
        const condition = self.at(branch.cond, terminal) orelse return null;
        if (condition.empty or condition.min != condition.max) return null;
        return if (condition.min == 0) branch.else_block else branch.then_block;
    }

    fn derive(self: *const Ranges, id: InstId, slots: []const SlotDefinition) ?Interval {
        const mir = self.mir;
        const ty = mir.typeOf(id);
        if (ty != .u32 and ty != .u64 and ty != .bool_) return null;
        const word: Interval = .{ .min = 0, .max = std.math.maxInt(u32) };
        return switch (mir.tagOf(id)) {
            .constant => if (mir.constantOf(id) >= 0 and mir.constantOf(id) <= std.math.maxInt(u32)) Interval.constant(@intCast(mir.constantOf(id))) else null,
            .load => if (self.loops.counterBound(id, id)) |bound|
                if (bound.max <= std.math.maxInt(u32)) .{ .min = 0, .max = @intCast(bound.max) } else null
            else if (ty == .u32) switch (slots[mir.localOf(id).index()]) {
                .definition => |value| self.at(value, id) orelse word,
                else => word,
            } else null,
            .bit_cast, .call, .load_indirect, .bit_and, .bit_or, .bit_xor => if (ty == .u32) word else null,
            .add,
            .sub,
            .mul,
            .div,
            .rem,
            .cmp_eq,
            .cmp_ne,
            .cmp_lt,
            .cmp_le,
            .cmp_gt,
            .cmp_ge,
            => blk: {
                const pair = mir.binaryOf(id);
                if (mir.typeOf(pair.lhs) == .i32 and ty == .bool_) {
                    const unknown: Interval = .{ .min = 0, .max = 1 };
                    const left = self.signedAt(pair.lhs) orelse break :blk unknown;
                    const right = self.signedAt(pair.rhs) orelse break :blk unknown;
                    break :blk compareBounds(mir.tagOf(id), left.min, left.max, right.min, right.max);
                }
                const left = self.at(pair.lhs, id) orelse break :blk if (ty == .bool_) .{ .min = 0, .max = 1 } else null;
                const right = self.at(pair.rhs, id) orelse break :blk if (ty == .bool_) .{ .min = 0, .max = 1 } else null;
                break :blk operation(mir.tagOf(id), left, right);
            },
            .check => blk: {
                const check = mir.checkOf(id);
                if (mir.resultRoleOf(check.value) != .value) break :blk null;
                if (check.kind == .conversion_out_of_range and (ty == .u32 or ty == .u64) and mir.typeOf(check.value) == .i64) {
                    const literal = literalWord(mir, check.value) orelse break :blk null;
                    const narrowed = std.math.cast(u32, literal) orelse break :blk null;
                    break :blk Interval.constant(narrowed);
                }
                if (check.kind == .conversion_out_of_range and ty == .u64 and mir.typeOf(check.value) == .u32) {
                    // A UInt32-to-UInt64 conversion is exact in one device word.
                    if (self.at(check.value, id)) |known| break :blk known;
                    if (mir.tagOf(check.value) == .constant) break :blk Interval.constant(@intCast(mir.constantOf(check.value)));
                    break :blk .{ .min = 0, .max = std.math.maxInt(u32) };
                }
                if (check.kind == .conversion_out_of_range and ty == .u32 and mir.typeOf(check.value) == .u64) {
                    // A proved narrow device word already fits the destination.
                    const known = self.at(check.value, id) orelse break :blk null;
                    break :blk if (known.empty) null else known;
                }
                if (check.kind == .conversion_out_of_range and (ty == .u32 or ty == .u64) and mir.typeOf(check.value) == .i32) {
                    const bounds = self.signedAt(check.value) orelse break :blk null;
                    if (bounds.min < 0) break :blk null;
                    if (bounds.min == bounds.max) break :blk Interval.constant(@intCast(bounds.min));
                    break :blk .{ .min = @intCast(bounds.min), .max = @intCast(bounds.max) };
                }
                const value = self.at(check.value, id) orelse break :blk null;
                if (value.empty or ty != mir.typeOf(check.value)) break :blk null;
                const proven = switch (check.kind) {
                    // An exact UInt32 interval is also an exact UInt64 result.
                    .overflow, .conversion_out_of_range => ty == .u64 or ty == .u32,
                    .division_by_zero => (ty == .u64 or ty == .u32) and value.min > 0,
                    .index_out_of_bounds, .misaligned_access => ty == .bool_ and value.min == 1 and value.max == 1,
                    else => false,
                };
                break :blk if (proven) value else null;
            },
            else => null,
        };
    }
};

/// Every accepted arithmetic result is exact for the Cartesian product of
/// the operand intervals. The same rule proves comparisons used to prune
/// branches. Admission refuses unknown or overflowing ranges.
pub fn operation(tag: mir_mod.Inst.Tag, left: Interval, right: Interval) ?Interval {
    if (left.empty or right.empty) return .{ .min = 0, .max = 0, .empty = true };
    const a: u64 = left.min;
    const b: u64 = left.max;
    const c: u64 = right.min;
    const d: u64 = right.max;
    var min: u64 = 0;
    var max: u64 = 0;
    var alignment: u2 = 0;
    switch (tag) {
        .add, .sub, .mul => {
            const bounds = integers.operation(u64, tag, .{ .min = a, .max = b }, .{ .min = c, .max = d }) orelse return null;
            min = bounds.min;
            max = bounds.max;
            alignment = if (tag == .mul)
                @intCast(@min(@as(u3, left.alignment) + right.alignment, 3))
            else
                @min(left.alignment, right.alignment);
        },
        .div => {
            if (c == 0) return null;
            min = a / d;
            max = b / c;
            if (c == 1 and d == 1) alignment = left.alignment;
        },
        .rem => {
            if (c == 0) return null;
            max = @min(b, d - 1);
            // x % y = x - (x / y) * y retains every factor of two
            // shared by x and y.
            alignment = @min(left.alignment, right.alignment);
        },
        .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge, .cmp_eq, .cmp_ne => return compareBounds(tag, @intCast(a), @intCast(b), @intCast(c), @intCast(d)),
        else => return null,
    }
    if (max > std.math.maxInt(u32)) return null;
    if (min == max) return Interval.constant(@intCast(min));
    return .{ .min = @intCast(min), .max = @intCast(max), .alignment = alignment };
}

fn compareBounds(tag: mir_mod.Inst.Tag, a: i64, b: i64, c: i64, d: i64) Interval {
    const result = integers.operation(i64, tag, .{ .min = a, .max = b }, .{ .min = c, .max = d }).?;
    if (result.min == result.max) return Interval.constant(@intCast(result.min));
    return .{ .min = 0, .max = 1 };
}

fn contains(interval: IntegerInterval, value: i128) bool {
    return interval.min <= value and value <= interval.max;
}

fn quotientBounds(tag: mir_mod.Inst.Tag, left: IntegerInterval, right: IntegerInterval, signed_min: ?i128) ?IntegerInterval {
    const a, const b = .{ left.min, left.max };
    const c, const d = .{ right.min, right.max };
    if (contains(right, 0)) return null;
    if (signed_min) |min| {
        // Both signed operations trap on MIN/-1 in the source width.
        if (contains(left, min) and contains(right, -1)) return null;
    }
    if (tag == .div) {
        const ac = @divTrunc(a, c);
        const ad = @divTrunc(a, d);
        const bc = @divTrunc(b, c);
        const bd = @divTrunc(b, d);
        return .{ .min = @min(ac, ad, bc, bd), .max = @max(ac, ad, bc, bd) };
    }
    if (a == b and c == d) {
        const exact = a - @divTrunc(a, c) * c;
        return .{ .min = exact, .max = exact };
    }
    const magnitude: i128 = @intCast(@max(@abs(c), @abs(d)) - 1);
    return .{ .min = @min(0, @max(a, -magnitude)), .max = @max(0, @min(b, magnitude)) };
}

test "device wide integer quotient proofs use the source minimum" {
    const testing = std.testing;
    const one_below_zero: IntegerInterval = .{ .min = -1, .max = -1 };
    const narrow: IntegerInterval = .{ .min = std.math.minInt(i32), .max = std.math.maxInt(i32) };
    try testing.expectEqual(IntegerInterval{ .min = 0, .max = 0 }, quotientBounds(.rem, narrow, one_below_zero, std.math.minInt(i64)).?);
    try testing.expect(quotientBounds(.rem, narrow, one_below_zero, std.math.minInt(i32)) == null);
    try testing.expect(quotientBounds(.div, .{ .min = std.math.minInt(i64), .max = std.math.maxInt(i64) }, one_below_zero, std.math.minInt(i64)) == null);
    try testing.expectEqual(IntegerInterval{ .min = 0, .max = 16 }, quotientBounds(.rem, .{ .min = 0, .max = std.math.maxInt(u64) }, .{ .min = 17, .max = 17 }, null).?);
}

/// Evaluate endpoints in a host type that contains products of two Int32
/// values. The result is valid for independently chosen operands, including
/// values reached only during speculative device execution.
fn signedOperation(tag: mir_mod.Inst.Tag, left: SignedInterval, right: SignedInterval) ?SignedInterval {
    const a: i64 = left.min;
    const b: i64 = left.max;
    const c: i64 = right.min;
    const d: i64 = right.max;
    const min, const max = switch (tag) {
        .add, .sub, .mul => blk: {
            const bounds = integers.operation(i64, tag, .{ .min = a, .max = b }, .{ .min = c, .max = d }) orelse return null;
            break :blk .{ bounds.min, bounds.max };
        },
        .div, .rem => blk: {
            const range = quotientBounds(tag, .{ .min = a, .max = b }, .{ .min = c, .max = d }, std.math.minInt(i32)) orelse return null;
            break :blk .{ @as(i64, @intCast(range.min)), @as(i64, @intCast(range.max)) };
        },
        else => unreachable,
    };
    return .{ .min = std.math.cast(i32, min) orelse return null, .max = std.math.cast(i32, max) orelse return null };
}

test "device index ranges reject narrowing overflow and preserve word alignment" {
    const testing = std.testing;
    const max = Interval.constant(std.math.maxInt(u32));
    try testing.expect(operation(.add, max, Interval.constant(1)) == null);
    try testing.expect(operation(.mul, max, Interval.constant(2)) == null);
    try testing.expect(operation(.sub, Interval.constant(0), Interval.constant(1)) == null);
    try testing.expect(operation(.div, max, Interval.constant(0)) == null);
    try testing.expect(operation(.rem, max, Interval.constant(0)) == null);
    const position: Interval = .{ .min = 0, .max = 63 };
    const bytes = operation(.mul, position, Interval.constant(4)).?;
    try testing.expectEqual(@as(u32, 252), bytes.max);
    try testing.expectEqual(@as(u2, 2), bytes.alignment);
    try testing.expectEqual(Interval.constant(1), operation(.cmp_lt, position, Interval.constant(64)).?);
    try testing.expectEqual(Interval.constant(0), operation(.cmp_ge, position, Interval.constant(64)).?);
}

// Check the operation on concrete members, including low bits that the
// interval bounds alone cannot express.
fn checkMembers(tag: mir_mod.Inst.Tag, left: Interval, right: Interval) !void {
    const interval = operation(tag, left, right) orelse return;
    try std.testing.expectEqual(left.empty or right.empty, interval.empty);
    if (interval.empty) return;
    var x: u64 = left.min;
    while (x <= left.max) : (x += 1) {
        if (x % (@as(u64, 1) << left.alignment) != 0) continue;
        var y: u64 = right.min;
        while (y <= right.max) : (y += 1) {
            if (y % (@as(u64, 1) << right.alignment) != 0) continue;
            const actual = switch (tag) {
                .add => x + y,
                .sub => try std.math.sub(u64, x, y),
                .mul => x * y,
                .div, .rem => blk: {
                    try std.testing.expect(y > 0);
                    break :blk if (tag == .div) x / y else x % y;
                },
                .cmp_eq => @intFromBool(x == y),
                .cmp_ne => @intFromBool(x != y),
                .cmp_lt => @intFromBool(x < y),
                .cmp_le => @intFromBool(x <= y),
                .cmp_gt => @intFromBool(x > y),
                .cmp_ge => @intFromBool(x >= y),
                else => unreachable,
            };
            try std.testing.expect(actual >= interval.min and actual <= interval.max);
            try std.testing.expectEqual(@as(u64, 0), actual % (@as(u64, 1) << interval.alignment));
        }
    }
}

test "device index interval operations contain every aligned scalar result" {
    const ops = [_]mir_mod.Inst.Tag{ .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge };
    // Bounds need not be members: a remainder with aligned operands can
    // have an upper bound of three while its only represented value is zero.
    for (0..8) |a| for (a..8) |b| for (0..3) |al| {
        const left: Interval = .{ .min = @intCast(a), .max = @intCast(b), .alignment = @intCast(al) };
        if (std.mem.alignForward(usize, a, @as(usize, 1) << @intCast(al)) > b) continue;
        for (0..8) |c| for (c..8) |d| for (0..3) |ar| {
            const right: Interval = .{ .min = @intCast(c), .max = @intCast(d), .alignment = @intCast(ar) };
            if (std.mem.alignForward(usize, c, @as(usize, 1) << @intCast(ar)) > d) continue;
            for (ops) |tag| try checkMembers(tag, left, right);
        };
    };
    const empty: Interval = .{ .min = 0, .max = 0, .empty = true };
    const high: Interval = .{ .min = std.math.maxInt(u32) - 7, .max = std.math.maxInt(u32), .alignment = 2 };
    for (ops) |tag| {
        try checkMembers(tag, high, high);
        try checkMembers(tag, high, Interval.constant(4));
        try checkMembers(tag, empty, high);
        try checkMembers(tag, high, empty);
        try std.testing.expect(operation(tag, empty, high).?.empty);
        try std.testing.expect(operation(tag, high, empty).?.empty);
    }
    const scaled = operation(.mul, .{ .min = 0, .max = 5 }, Interval.constant(4)).?;
    const remainder = operation(.rem, scaled, Interval.constant(8)).?;
    try std.testing.expectEqual(@as(u2, 2), remainder.alignment);
    const base = Interval.constant(std.math.maxInt(u32) - 7);
    const address = operation(.add, remainder, base).?;
    for (0..6) |lane| {
        const byte = @as(u64, base.min) + (lane * 4) % 8;
        try std.testing.expect(byte >= address.min and byte <= address.max);
        try std.testing.expectEqual(@as(u64, 0), byte % (@as(u64, 1) << address.alignment));
    }
    try checkMembers(.add, remainder, base);
    try std.testing.expect(operation(.add, remainder, high) == null);
}

test "device index ranges consume verified loop witnesses without truncation" {
    const testing = std.testing;
    const gpa = testing.allocator;
    for ([_]u64{ 0, 4, std.math.maxInt(u32), @as(u64, std.math.maxInt(u32)) + 1, std.math.maxInt(u64) }) |count| {
        var mir = try loops_mod.Test.counted(gpa, count);
        defer mir.deinit(gpa);
        var ranges = (try Ranges.init(gpa, &mir, null, false)).?;
        defer ranges.deinit(gpa);
        const loop = mir.index_loops[0];
        const header = ranges.at(loop.position, loop.position);
        const next = ranges.at(mir.storeOf(loop.step).value, loop.step);
        if (count > std.math.maxInt(u32)) {
            try testing.expect(header == null);
            try testing.expect(next == null);
        } else {
            try testing.expectEqual(@as(u32, @intCast(count)), header.?.max);
            try testing.expectEqual(count == 0, next.?.empty);
            if (count != 0) try testing.expectEqual(@as(u32, @intCast(count)), next.?.max);
        }
    }
}

test "device nested index ranges preserve guarded bounds and empty derived facts" {
    const gpa = std.testing.allocator;
    for ([_]u64{ 0, 1, 4 }) |outer_count| {
        for ([_]u64{ 0, 1, 3 }) |inner_count| {
            var mir = try loops_mod.Test.nested(gpa, outer_count, inner_count);
            defer mir.deinit(gpa);
            var ranges = (try Ranges.init(gpa, &mir, null, false)).?;
            defer ranges.deinit(gpa);
            const outer = mir.index_loops[0];
            const inner = mir.index_loops[1];
            const outer_in_inner = ranges.at(outer.position, inner.position).?;
            try std.testing.expectEqual(outer_count == 0, outer_in_inner.empty);
            try std.testing.expectEqual(@as(u32, @intCast(outer_count -| 1)), outer_in_inner.max);
            // Exiting only the inner loop retains the enclosing guard. The
            // outer exit, in contrast, permits the final counter value.
            const inner_exit = mir.terminatorOf(inner.exit);
            try std.testing.expectEqual(outer_in_inner, ranges.at(outer.position, inner_exit).?);
            const outer_exit = ranges.at(outer.position, mir.terminatorOf(outer.exit)).?;
            try std.testing.expect(!outer_exit.empty);
            try std.testing.expectEqual(@as(u32, @intCast(outer_count)), outer_exit.max);
            var checked: usize = 0;
            for (mir.instsOf(inner.body)) |inst| {
                if (mir.tagOf(inst) != .check) continue;
                checked += 1;
                const sum = mir.checkOf(inst).value;
                const derived = ranges.at(sum, inst).?;
                const empty = outer_count == 0 or inner_count == 0;
                try std.testing.expectEqual(empty, derived.empty);
                if (empty) {
                    // An unreachable arithmetic result is never an ordinary
                    // zero value that can discharge an executable check.
                    try std.testing.expect(ranges.at(inst, inst) == null);
                } else {
                    try std.testing.expectEqual(@as(u32, @intCast(outer_count + inner_count - 2)), derived.max);
                    try std.testing.expectEqual(derived, ranges.at(inst, inst).?);
                }
            }
            try std.testing.expectEqual(@as(usize, 1), checked);
        }
    }
}

test "device index checks require exact values and satisfied predicates" {
    const span = @import("../support/span.zig").Span.empty;
    const gpa = std.testing.allocator;
    const cases = [_]struct { kind: mir_mod.TrapKind, ty: TypeId, source: ?TypeId = null, input: i128, accepted: bool }{
        .{ .kind = .overflow, .ty = .u64, .input = std.math.maxInt(u32), .accepted = true },
        .{ .kind = .overflow, .ty = .u64, .input = -1, .accepted = false },
        .{ .kind = .conversion_out_of_range, .ty = .u64, .input = std.math.maxInt(u32), .accepted = true },
        .{ .kind = .conversion_out_of_range, .ty = .u64, .input = @as(i128, 1) << 32, .accepted = false },
        .{ .kind = .conversion_out_of_range, .ty = .u32, .source = .u64, .input = std.math.maxInt(u32), .accepted = true },
        .{ .kind = .conversion_out_of_range, .ty = .u32, .source = .u64, .input = @as(i128, 1) << 32, .accepted = false },
        .{ .kind = .division_by_zero, .ty = .u64, .input = 1, .accepted = true },
        .{ .kind = .division_by_zero, .ty = .u64, .input = 0, .accepted = false },
        .{ .kind = .index_out_of_bounds, .ty = .bool_, .input = 1, .accepted = true },
        .{ .kind = .index_out_of_bounds, .ty = .bool_, .input = 0, .accepted = false },
        .{ .kind = .misaligned_access, .ty = .bool_, .input = 1, .accepted = true },
        .{ .kind = .misaligned_access, .ty = .bool_, .input = 0, .accepted = false },
        .{ .kind = .assertion_failed, .ty = .bool_, .input = 1, .accepted = false },
    };
    for (cases) |case| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        const block = try builder.addBlock();
        const operand = try builder.addInst(block, .{ .tag = .constant, .ty = case.source orelse case.ty, .span = span, .data = .{ .constant = case.input } });
        const check = try builder.addInst(block, .{ .tag = .check, .ty = case.ty, .span = span, .data = .{ .check = .{ .value = operand, .kind = case.kind } } });
        _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = check } });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        var ranges = (try Ranges.init(gpa, &mir, null, false)).?;
        defer ranges.deinit(gpa);
        const result = ranges.at(check, check);
        try std.testing.expectEqual(case.accepted, result != null);
        if (result) |interval| try std.testing.expectEqual(Interval.constant(@intCast(case.input)), interval);
    }
}

test "device guarded word loads stop at reassignment and reject alternate entry" {
    const gpa = std.testing.allocator;
    const Variant = enum { guarded, reassign, escape, alternate };
    for (std.enums.values(Variant)) |variant| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        const local = try builder.addLocal(.u32, .value);
        builder.param_count = 1;
        const header = try builder.addBlock();
        const body = try builder.addBlock();
        const exit = try builder.addBlock();
        const load = try builder.addInst(header, .{ .tag = .load, .ty = .u32, .span = .empty, .data = .{ .local = local } });
        const limit = try builder.addInst(header, .{ .tag = .constant, .ty = .u32, .span = .empty, .data = .{ .constant = 10 } });
        const less = try builder.addInst(header, .{ .tag = .cmp_lt, .ty = .bool_, .span = .empty, .data = .{ .binary = .{ .lhs = load, .rhs = limit } } });
        _ = try builder.setTerminator(header, .{ .tag = .branch, .ty = .unit, .span = .empty, .data = .{ .branch = .{ .cond = less, .then_block = body, .else_block = if (variant == .alternate) body else exit } } });
        if (variant == .escape)
            _ = try builder.addInst(body, .{ .tag = .addr_of, .ty = .u32, .span = .empty, .data = .{ .local = local } });
        if (variant == .reassign)
            _ = try builder.addInst(body, .{ .tag = .store, .ty = .u32, .span = .empty, .data = .{ .store = .{ .local = local, .value = limit } } });
        const read = try builder.addInst(body, .{ .tag = .load, .ty = .u32, .span = .empty, .data = .{ .local = local } });
        const one = try builder.addInst(body, .{ .tag = .constant, .ty = .u32, .span = .empty, .data = .{ .constant = 1 } });
        const step = try builder.addInst(body, .{ .tag = .add, .ty = .u32, .span = .empty, .data = .{ .binary = .{ .lhs = read, .rhs = one } } });
        _ = try builder.setTerminator(body, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = step } });
        _ = try builder.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = load } });
        var mir = try builder.finish(header, .from(0));
        defer mir.deinit(gpa);
        var ranges = (try Ranges.init(gpa, &mir, null, false)).?;
        defer ranges.deinit(gpa);
        const interval = ranges.at(step, step);
        if (variant == .guarded) {
            try std.testing.expectEqual(@as(u32, 10), interval.?.max);
        } else try std.testing.expect(interval == null);
    }
}

test "device unsigned scalar ranges retain a sole stored divisor" {
    const gpa = std.testing.allocator;
    for ([_]bool{ false, true }) |multiple_writers| {
        var builder = Mir.Builder.init(gpa);
        defer builder.deinit();
        const block = try builder.addBlock();
        const local = try builder.addLocal(.u32, .value);
        const divisor = try builder.addInst(block, .{ .tag = .constant, .ty = .u32, .span = .empty, .data = .{ .constant = 2147483648 } });
        _ = try builder.addInst(block, .{ .tag = .store, .ty = .u32, .span = .empty, .data = .{ .store = .{ .local = local, .value = divisor } } });
        if (multiple_writers) {
            const zero = try builder.addInst(block, .{ .tag = .constant, .ty = .u32, .span = .empty, .data = .{ .constant = 0 } });
            _ = try builder.addInst(block, .{ .tag = .store, .ty = .u32, .span = .empty, .data = .{ .store = .{ .local = local, .value = zero } } });
        }
        const loaded = try builder.addInst(block, .{ .tag = .load, .ty = .u32, .span = .empty, .data = .{ .local = local } });
        const checked = try builder.addInst(block, .{ .tag = .check, .ty = .u32, .span = .empty, .data = .{ .check = .{ .value = loaded, .kind = .division_by_zero } } });
        _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = checked } });
        var mir = try builder.finish(block, .from(0));
        defer mir.deinit(gpa);
        var ranges = (try Ranges.init(gpa, &mir, null, false)).?;
        defer ranges.deinit(gpa);
        const proven = ranges.at(checked, checked);
        if (multiple_writers) {
            try std.testing.expect(proven == null);
        } else {
            try std.testing.expect(proven != null);
            try std.testing.expectEqual(Interval.constant(2147483648), proven.?);
        }
    }
}

test "device index intervals retain independently sampled full-width members" {
    const ops = [_]mir_mod.Inst.Tag{ .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge };
    var prng = std.Random.DefaultPrng.init(0x6a7e_2bac);
    const random = prng.random();
    for (0..1024) |_| {
        var inputs: [2]Interval = undefined;
        for (&inputs) |*input| {
            const low = switch (random.int(u2)) {
                0 => @as(u32, random.int(u8)),
                1 => @as(u32, random.int(u16)),
                2 => std.math.maxInt(u32) - @as(u32, random.int(u8)),
                else => random.int(u32),
            };
            input.* = .{
                .min = low,
                .max = low +| @as(u32, random.int(u3)),
                .alignment = random.uintLessThan(u2, 3),
            };
        }
        for (ops) |tag| try checkMembers(tag, inputs[0], inputs[1]);
    }
}

test "device signed ranges reject unsafe checked arithmetic at both extrema" {
    const testing = std.testing;
    const full = SignedInterval.full;
    const minimum = SignedInterval.constant(std.math.minInt(i32));
    const maximum = SignedInterval.constant(std.math.maxInt(i32));
    const zero = SignedInterval.constant(0);
    const one = SignedInterval.constant(1);
    const minus_one = SignedInterval.constant(-1);

    try testing.expect(signedOperation(.add, maximum, one) == null);
    try testing.expect(signedOperation(.sub, minimum, one) == null);
    try testing.expect(signedOperation(.mul, minimum, minus_one) == null);
    try testing.expect(signedOperation(.div, full, zero) == null);
    try testing.expect(signedOperation(.div, full, minus_one) == null);
    try testing.expect(signedOperation(.rem, full, minus_one) == null);
    try testing.expectEqual(full, signedOperation(.add, full, zero).?);
    try testing.expectEqual(SignedInterval.constant(-1), signedOperation(.rem, SignedInterval.constant(-17), SignedInterval.constant(2)).?);
    try testing.expectEqual(SignedInterval{ .min = -16, .max = 16 }, signedOperation(.rem, full, SignedInterval.constant(-17)).?);
}

test "device signed ranges contain every result for independent operands" {
    const ops = [_]mir_mod.Inst.Tag{ .add, .sub, .mul, .div, .rem };
    const values = [_]i32{ std.math.minInt(i32), -32, -3, -2, -1, 0, 1, 2, 3, 32, std.math.maxInt(i32) };
    for (values, 0..) |a, start_left| for (values[start_left..], start_left..) |b, end_left| {
        const left: SignedInterval = .{ .min = a, .max = b };
        for (values, 0..) |c, start_right| for (values[start_right..], start_right..) |d, end_right| {
            const right: SignedInterval = .{ .min = c, .max = d };
            for (ops) |tag| {
                const result = signedOperation(tag, left, right) orelse continue;
                for (values[start_left .. end_left + 1]) |x| for (values[start_right .. end_right + 1]) |y| {
                    if (tag == .div or tag == .rem) {
                        try std.testing.expect(y != 0);
                        try std.testing.expect(x != std.math.minInt(i32) or y != -1);
                    }
                    const actual = signedRangeOracle(tag, x, y);
                    try std.testing.expect(actual >= result.min and actual <= result.max);
                };
            }
        };
    };
}

// Keep the oracle outside the nested traversal: Zig 0.16's x86-64 Debug
// backend can reuse the wrong operand register for subtraction in that switch.
noinline fn signedRangeOracle(tag: mir_mod.Inst.Tag, x: i64, y: i64) i64 {
    switch (tag) {
        .add => return x + y,
        .sub => return x - y,
        .mul => return x * y,
        .div => return @divTrunc(x, y),
        .rem => return x - @divTrunc(x, y) * y,
        else => unreachable,
    }
}

test "device bitwise word ranges preserve all UInt32 values" {
    const gpa = std.testing.allocator;
    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    const block = try builder.addBlock();
    const lhs = try builder.addInst(block, .{ .tag = .constant, .ty = .u32, .span = .empty, .data = .{ .constant = 2147483648 } });
    const rhs = try builder.addInst(block, .{ .tag = .constant, .ty = .u32, .span = .empty, .data = .{ .constant = 2147483647 } });
    const ops = [_]mir_mod.Inst.Tag{ .bit_and, .bit_or, .bit_xor };
    var results: [ops.len]InstId = undefined;
    for (ops, &results) |tag, *result| {
        result.* = try builder.addInst(block, .{ .tag = tag, .ty = .u32, .span = .empty, .data = .{ .binary = .{ .lhs = lhs, .rhs = rhs } } });
    }
    _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = results[2] } });
    var mir = try builder.finish(block, .from(0));
    defer mir.deinit(gpa);
    var ranges = (try Ranges.init(gpa, &mir, null, true)).?;
    defer ranges.deinit(gpa);
    for (results) |result| {
        try std.testing.expectEqual(Interval{ .min = 0, .max = std.math.maxInt(u32) }, ranges.at(result, result).?);
        try std.testing.expectEqual(IntegerInterval{ .min = 0, .max = std.math.maxInt(u32) }, ranges.nativeAt(result, result).?);
    }
}
