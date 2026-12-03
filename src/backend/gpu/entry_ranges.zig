//! Entry qualification for a small, counted device call graph.
const std = @import("std");
const mir = @import("../../mir/mir.zig");
const control_flow = @import("../../mir/control_flow.zig");
const Count = @import("replay_induction.zig").Count;

const entry_exponent: i16 = 0;
pub const entry_minimum: u32 = @as(u32, entry_exponent + 127) << 23;

const max_rounds = 64;
const max_functions = 16;
const max_parameters = 8;
const max_slot_cells = 8192;
const max_instructions = 65536;

const FloatClass = enum {
    finite,
    non_nan,
    unknown,
};

pub const NaNResult = enum {
    unseen,
    excluded,
    possible,
};

/// Every finite value is a multiple of 2^grid. A nonzero finite value has
/// magnitude at least 2^minimum. The class tracks exceptional values
/// independently of the lattice and does not constrain the sign of zero.
const Fact = struct {
    grid: i16,
    minimum: i16,
    class: FloatClass = .unknown,

    const unrestricted: Fact = .{ .grid = -149, .minimum = -149 };
    const special: Fact = .{ .grid = 127, .minimum = 127 };
    const entry: Fact = .{ .grid = entry_exponent - 23, .minimum = entry_exponent };

    fn literal(bits: u32) Fact {
        const exponent: i16 = @intCast((bits >> 23) & 255);
        const fraction = bits & 0x7fffff;
        if (exponent == 255) {
            return if (fraction == 0) .{ .grid = special.grid, .minimum = special.minimum, .class = .non_nan } else special;
        }
        if (exponent == 0 and fraction == 0) return .{ .grid = special.grid, .minimum = special.minimum, .class = .finite };
        const significand = if (exponent == 0) fraction else fraction | 0x800000;
        const low: i16 = @intCast(@ctz(significand));
        const high: i16 = 31 - @as(i16, @intCast(@clz(significand)));
        const biased: i16 = @max(exponent, 1);
        const unit: i16 = biased - 150;
        return .{ .grid = unit + low, .minimum = unit + high, .class = .finite };
    }

    fn join(a: Fact, b: Fact) Fact {
        return .{
            .grid = @min(a.grid, b.grid),
            .minimum = @min(a.minimum, b.minimum),
            .class = @enumFromInt(@max(@intFromEnum(a.class), @intFromEnum(b.class))),
        };
    }

    // Rounding an exact multiple of a power of two to binary32 keeps
    // it on the same lattice. A proven power-of-two lower bound remains
    // valid because that bound itself is a representable value.
    fn rounded(grid: i16, minimum: i16) Fact {
        const floor: i16 = @min(127, @max(grid, minimum));
        return .{ .grid = @min(127, @max(-149, grid, floor - 23)), .minimum = floor };
    }

    fn normal(a: Fact) bool {
        return a.minimum >= -126;
    }
};

const Loop = struct {
    header: mir.BlockId,
    exit: mir.BlockId,
    rounds: u32,
};

const State = struct {
    f: *const mir.Mir,
    flow: control_flow.Facts,
    values: []Fact,
    incoming: []Fact,
    reached: []bool,
    backedge: []Fact,
    nan_results: []NaNResult,
    saw_backedge: bool = false,

    fn slots(state: State, block: mir.BlockId) []Fact {
        const n = state.f.locals.len;
        const at = block.index() * n;
        return state.incoming[at..][0..n];
    }

    fn reach(state: State, target: mir.BlockId, values: []const Fact) void {
        merge(state.slots(target), values, &state.reached[target.index()]);
    }
};

fn merge(destination: []Fact, values: []const Fact, reached: *bool) void {
    if (reached.*) {
        for (destination, values) |*current, value| current.* = current.join(value);
    } else {
        @memcpy(destination, values);
        reached.* = true;
    }
}

/// The counter store must dominate every backedge. An increment inside the
/// true arm alone does not bound the loop when a continue bypasses it.
fn boundedLoop(state: State, header: mir.BlockId, count: Count) ?Loop {
    const f = state.f;
    var increment: ?mir.BlockId = null;
    for (state.flow.reversePostorder()) |block| for (f.instsOf(block)) |inst| {
        if (f.tagOf(inst) != .store) continue;
        const store = f.storeOf(inst);
        if (store.local == count.local and store.value == count.update) increment = block;
    };
    const step = increment orelse return null;
    for (state.flow.reversePostorder()) |block| {
        for (f.successorsOf(f.terminatorOf(block))) |successor| {
            const target = successor orelse continue;
            if (state.flow.rpo_index[target.index()] > state.flow.rpo_index[block.index()]) continue;
            if (target != header or !state.flow.dominates(step, block)) return null;
        }
    }
    return .{ .header = header, .exit = f.branchOf(f.terminatorOf(header)).else_block, .rounds = count.limit -| count.initial };
}

pub const Qualification = struct {
    states: std.AutoHashMapUnmanaged(mir.FunctionId, State),

    pub fn nanResults(self: Qualification, id: mir.FunctionId) []const NaNResult {
        return self.states.get(id).?.nan_results;
    }
};

pub fn prove(arena: std.mem.Allocator, module: *const mir.Module, bodies: []const mir.FunctionId, root: mir.FunctionId, header: mir.BlockId, count: Count) !?Qualification {
    const rounds = count.limit -| count.initial;
    if (rounds < 8 or rounds > max_rounds or bodies.len > max_functions) return null;
    var proof: Interpreter = .{};
    var cells: usize = 0;
    for (bodies) |id| {
        const f = module.functionOf(id);
        if (f.param_count > max_parameters or f.insts.len > max_instructions or
            f.blocks.len > max_slot_cells or f.locals.len > max_slot_cells) return null;
        cells += f.blocks.len * f.locals.len;
        if (cells > max_slot_cells) return null;
        const flow = try control_flow.analyze(arena, f);
        if (flow.irreducible or (id != root and !flow.acyclic())) return null;
        const nan_results = try arena.alloc(NaNResult, f.insts.len);
        @memset(nan_results, .unseen);
        try proof.states.put(arena, id, .{
            .f = f,
            .flow = flow,
            .values = try arena.alloc(Fact, f.insts.len),
            .incoming = try arena.alloc(Fact, f.blocks.len * f.locals.len),
            .reached = try arena.alloc(bool, f.blocks.len),
            .backedge = try arena.alloc(Fact, f.locals.len),
            .nan_results = nan_results,
        });
    }
    const state = proof.states.getPtr(root).?;
    const loop = boundedLoop(state.*, header, count) orelse return null;
    const input = [_]Fact{Fact.entry} ** max_parameters;
    _ = proof.evaluate(state, input[0..state.f.param_count], loop) orelse return null;
    return .{ .states = proof.states };
}

const Interpreter = struct {
    states: std.AutoHashMapUnmanaged(mir.FunctionId, State) = .empty,
    remaining: usize = max_instructions,
    const Answer = struct { returned: ?Fact };

    fn evaluate(self: *Interpreter, state: *State, args: []const Fact, loop: ?Loop) ?Answer {
        const f = state.f;
        @memset(state.reached, false);
        @memset(state.values, .unrestricted);
        const entry = state.slots(f.entry);
        @memset(entry, .unrestricted);
        @memcpy(entry[0..args.len], args);
        state.reached[f.entry.index()] = true;
        var returned: ?Fact = null;
        var round: u32 = 0;
        while (true) : (round += 1) {
            state.saw_backedge = false;
            for (state.flow.reversePostorder()) |block| {
                if (!state.reached[block.index()]) continue;
                const instructions = f.instsOf(block);
                if (self.remaining <= instructions.len) return null;
                self.remaining -= instructions.len + 1;
                const locals = state.slots(block);
                for (instructions) |inst| if (!self.instruction(state, locals, inst)) return null;
                const term = f.terminatorOf(block);
                if (f.tagOf(term) == .ret and f.return_type == .f32) {
                    const result = state.values[f.unaryOf(term).index()];
                    returned = if (returned) |earlier| earlier.join(result) else result;
                }
                if (loop) |bounded| {
                    if (block == bounded.header and round == bounded.rounds) {
                        state.reach(bounded.exit, locals);
                        continue;
                    }
                }
                for (f.successorsOf(term)) |successor| {
                    const target = successor orelse continue;
                    if (state.flow.rpo_index[target.index()] <= state.flow.rpo_index[block.index()]) {
                        if (loop == null or target != loop.?.header) return null;
                        merge(state.backedge, locals, &state.saw_backedge);
                    } else {
                        state.reach(target, locals);
                    }
                }
            }
            if (!state.saw_backedge) return .{ .returned = returned };
            if (round >= loop.?.rounds) return null;
            @memset(state.reached, false);
            state.reach(loop.?.header, state.backedge);
        }
    }

    fn instruction(self: *Interpreter, state: *State, locals: []Fact, inst: mir.InstId) bool {
        const f = state.f;
        const values = state.values;
        switch (f.tagOf(inst)) {
            .constant => if (f.typeOf(inst) == .f32) {
                const literal: f32 = @floatCast(f.floatConstantOf(inst));
                values[inst.index()] = .literal(@bitCast(literal));
            },
            .load => if (f.typeOf(inst) == .f32) {
                values[inst.index()] = locals[f.localOf(inst).index()];
            },
            .store => {
                const store = f.storeOf(inst);
                if (f.typeOf(store.value) == .f32) locals[store.local.index()] = values[store.value.index()];
            },
            .neg => values[inst.index()] = values[f.unaryOf(inst).index()],
            .bit_cast => if (f.typeOf(inst) == .f32) return false,
            .add, .sub, .mul => if (f.typeOf(inst) == .f32) {
                const operands = f.binaryOf(inst);
                const a = values[operands.lhs.index()];
                const b = values[operands.rhs.index()];
                const product = f.tagOf(inst) == .mul;
                var result: Fact = if (product)
                    .rounded(a.grid + b.grid, a.minimum + b.minimum)
                else
                    .rounded(@min(a.grid, b.grid), -149);
                if (!a.normal() or !b.normal() or !result.normal()) return false;
                // Finite products may overflow to infinity but cannot
                // produce NaN. For sums with a finite addend, an infinity
                // on the other side likewise cannot cancel.
                if (product) {
                    if (a.class == .finite and b.class == .finite) result.class = .non_nan;
                } else if (a.class != .unknown and b.class != .unknown and
                    (a.class == .finite or b.class == .finite))
                {
                    result.class = .non_nan;
                }
                // A shared helper may be evaluated at multiple call sites
                // or loop iterations. One possible NaN keeps the check.
                const nan = &state.nan_results[inst.index()];
                if (result.class == .unknown) {
                    nan.* = .possible;
                } else if (nan.* == .unseen) {
                    nan.* = .excluded;
                }
                values[inst.index()] = result;
            },
            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                const pair = f.binaryOf(inst);
                if (f.typeOf(pair.lhs) == .f32 and (!values[pair.lhs.index()].normal() or !values[pair.rhs.index()].normal()))
                    return false;
            },
            .call => {
                const call = f.callOf(inst);
                const called = self.states.getPtr(call.func) orelse return false;
                var args: [max_parameters]Fact = undefined;
                for (call.args, 0..) |arg, i| args[i] = values[arg.index()];
                const answer = self.evaluate(called, args[0..call.args.len], null) orelse return false;
                if (f.typeOf(inst) == .f32) values[inst.index()] = answer.returned orelse return false;
            },
            else => return false,
        }
        return true;
    }
};

test "entry lattice keeps all finite nonzero results normal through a counted affine update" {
    const scale = Fact.literal(@bitCast(@as(f32, 0.875)));
    const offset = Fact.literal(@bitCast(@as(f32, 0.0625)));
    var value = Fact.entry;
    for (0..32) |_| {
        value = .rounded(value.grid + scale.grid, value.minimum + scale.minimum);
        try std.testing.expect(value.normal());
        value = .rounded(@min(value.grid, offset.grid), -149);
        try std.testing.expect(value.normal());
    }
    try std.testing.expect(value.grid >= -119);
    const product = Fact.rounded(value.grid + Fact.entry.grid, value.minimum + Fact.entry.minimum);
    try std.testing.expect(product.normal());
    try std.testing.expect(!Fact.rounded(product.grid, -149).normal());
}

test "entry Float32 lattice contains randomized strict scalar recurrence results" {
    const scale: f32 = 0.875;
    const offset: f32 = 0.0625;
    const scale_fact = Fact.literal(@bitCast(scale));
    const offset_fact = Fact.literal(@bitCast(offset));
    var prng = std.Random.DefaultPrng.init(0x031b_3a7e);
    const random = prng.random();
    for (0..2048) |_| {
        const exponent: u32 = @as(u32, random.uintLessThan(u8, 129)) + 127;
        const mask = random.int(u32) & 0x807fffff;
        const bits = (exponent << 23) | mask;
        var value: f32 = @bitCast(bits);
        var fact = Fact.entry;
        for (0..32) |_| {
            value *= scale;
            fact = .rounded(fact.grid + scale_fact.grid, fact.minimum + scale_fact.minimum);
            value += offset;
            fact = .rounded(@min(fact.grid, offset_fact.grid), -149);
            try std.testing.expect(fact.normal());

            const actual_bits: u32 = @bitCast(value);
            const actual = Fact.literal(actual_bits);
            try std.testing.expect(actual.grid >= fact.grid);
            try std.testing.expect(actual.minimum >= fact.minimum);
        }
    }
}
