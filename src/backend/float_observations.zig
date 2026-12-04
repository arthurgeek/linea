//! Floating-point representation demand over verified MIR.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const floating = @import("floating.zig");
const Observation = floating.Observation;

pub const Function = struct {
    id: mir.FunctionId,
    body: *const mir.Mir,
    blocks: []const mir.BlockId,
};

const Slot = struct {
    first_store: mir.InstId = .none,
    observed: Observation = .none,
};

const Caller = struct {
    function: mir.FunctionId,
    arguments: []const mir.InstId,
};

const State = struct {
    function: Function,
    observed: []Observation,
    slots: []Slot,
    next_store: []mir.InstId,
    callers: std.ArrayList(Caller) = .empty,
    returned: Observation = .none,
};

const Use = struct {
    function: mir.FunctionId,
    place: union(enum) { value: mir.InstId, slot: mir.LocalId },
    observation: Observation,
};

pub const Results = std.AutoHashMapUnmanaged(mir.FunctionId, []const Observation);

/// Ordinary emission observes the ABI of every call and return. Addressed
/// locals are observed through their addresses, including aliased accesses.
pub fn analyzeLocal(gpa: std.mem.Allocator, f: *const mir.Mir) !?[]const Observation {
    for (0..f.insts.len) |index| {
        const inst = mir.InstId.at(@intCast(index));
        if (f.typeOf(inst).isFloat() and floating.representationUse(f.tagOf(inst)) == .arithmetic) break;
    } else return null;

    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const arena = scratch.allocator();
    const blocks = try arena.alloc(mir.BlockId, f.blockCount());
    for (blocks, 0..) |*block, index| block.* = mir.BlockId.at(@intCast(index));
    const id = mir.FunctionId.at(0);
    const result = try analyze(arena, &.{.{ .id = id, .body = f, .blocks = blocks }}, id, true);
    return try gpa.dupe(Observation, result.get(id).?);
}

/// All storage is sized by the admitted bodies and belongs to the caller's
/// analysis arena. A call shares its callee with every other use in the image,
/// so each return and parameter conservatively joins the demands on it.
pub fn analyze(arena: std.mem.Allocator, functions: []const Function, root: mir.FunctionId, external_calls: bool) !Results {
    return analyzeRoots(arena, functions, &.{root}, external_calls);
}

/// Observe each function called by the generated entry.
pub fn analyzeRoots(arena: std.mem.Allocator, functions: []const Function, roots: []const mir.FunctionId, external_calls: bool) !Results {
    var graph: Graph = .{ .arena = arena, .external_calls = external_calls };
    var result: Results = .empty;
    for (functions) |function| {
        const observed = try arena.alloc(Observation, function.body.insts.len);
        const slots = try arena.alloc(Slot, function.body.locals.len);
        @memset(observed, .none);
        @memset(slots, .{});
        try graph.states.put(arena, function.id, .{
            .function = function,
            .observed = observed,
            .slots = slots,
            .next_store = try arena.alloc(mir.InstId, function.body.insts.len),
        });
        try result.put(arena, function.id, observed);
    }
    for (functions) |function| {
        const state = graph.states.getPtr(function.id).?;
        for (function.blocks) |block| for (function.body.instsOf(block)) |inst| {
            try graph.seed(state, inst);
        };
        if (external_calls) try graph.observeReturn(state, .all);
    }
    for (roots) |root| {
        if (graph.states.getPtr(root)) |state| try graph.observeReturn(state, .all);
    }
    while (graph.pending.pop()) |use| try graph.visit(use);
    return result;
}

const Graph = struct {
    arena: std.mem.Allocator,
    external_calls: bool,
    states: std.AutoHashMapUnmanaged(mir.FunctionId, State) = .empty,
    pending: std.ArrayList(Use) = .empty,

    fn value(self: *Graph, function: mir.FunctionId, inst: mir.InstId, observation: Observation) !void {
        try self.pending.append(self.arena, .{ .function = function, .place = .{ .value = inst }, .observation = observation });
    }

    fn slot(self: *Graph, function: mir.FunctionId, local: mir.LocalId, observation: Observation) !void {
        try self.pending.append(self.arena, .{ .function = function, .place = .{ .slot = local }, .observation = observation });
    }

    fn observeReturn(self: *Graph, state: *State, observation: Observation) !void {
        if (!state.function.body.return_type.isFloat() or !observation.strengthens(state.returned)) return;
        state.returned = observation;
        const f = state.function.body;
        for (state.function.blocks) |block| {
            const term = f.terminatorOf(block);
            if (f.tagOf(term) == .ret) try self.value(state.function.id, f.unaryOf(term), observation);
        }
    }

    fn seedOperands(self: *Graph, function: Function, inst: mir.InstId, observation: Observation) !void {
        var scratch: [6]mir.InstId = undefined;
        const operands = function.body.operandRefs(inst, &scratch);
        for ([_][]const mir.InstId{ operands.fixed, operands.args }) |run|
            for (run) |operand| {
                if (operand != .none and function.body.typeOf(operand).isFloat())
                    try self.value(function.id, operand, observation);
            };
    }

    fn seed(self: *Graph, state: *State, inst: mir.InstId) !void {
        const function = state.function;
        const f = function.body;
        switch (f.tagOf(inst)) {
            .addr_of => {
                const local = f.localOf(inst);
                if (f.locals[local.index()].isFloat()) try self.slot(function.id, local, .all);
            },
            .store => {
                const store = f.storeOf(inst);
                if (!f.typeOf(store.value).isFloat()) return;
                const destination = &state.slots[store.local.index()];
                state.next_store[inst.index()] = destination.first_store;
                destination.first_store = inst;
            },
            .call => {
                if (self.external_calls) return self.seedOperands(function, inst, .all);
                const call = f.callOf(inst);
                const callee = self.states.getPtr(call.func).?;
                try callee.callers.append(self.arena, .{ .function = function.id, .arguments = call.args });
            },
            .div => try self.seedOperands(function, inst, .zero_sign),
            else => if (floating.representationUse(f.tagOf(inst)) == .observe_bits)
                try self.seedOperands(function, inst, .all),
        }
    }

    fn visit(self: *Graph, use: Use) !void {
        const state = self.states.getPtr(use.function).?;
        const f = state.function.body;
        const demand = use.observation;
        switch (use.place) {
            .value => |inst| {
                const previous = &state.observed[inst.index()];
                if (!demand.strengthens(previous.*)) return;
                previous.* = demand;
                switch (f.tagOf(inst)) {
                    .neg => try self.value(use.function, f.unaryOf(inst), demand),
                    .add, .sub, .mul => {
                        // A new arithmetic result canonicalizes NaNs again, but
                        // its inputs' zero signs can affect the answer.
                        const pair = f.binaryOf(inst);
                        try self.value(use.function, pair.lhs, .zero_sign);
                        try self.value(use.function, pair.rhs, .zero_sign);
                    },
                    .load => try self.slot(use.function, f.localOf(inst), demand),
                    .call => if (!self.external_calls)
                        try self.observeReturn(self.states.getPtr(f.callOf(inst).func).?, demand),
                    else => {},
                }
            },
            .slot => |local| {
                const entry = &state.slots[local.index()];
                if (!demand.strengthens(entry.observed)) return;
                entry.observed = demand;
                var store = entry.first_store;
                while (store != .none) : (store = state.next_store[store.index()])
                    try self.value(use.function, f.storeOf(store).value, demand);
                if (local.index() < f.param_count) {
                    for (state.callers.items) |caller|
                        try self.value(caller.function, caller.arguments[local.index()], demand);
                }
            },
        }
    }
};
