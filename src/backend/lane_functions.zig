//! Target-width-independent recipes over verified scalar MIR. Operations keep
//! their original IDs, operand order, types and strict floating semantics.
//! This analysis neither emits vectors nor proves a surrounding memory region.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const control_flow = @import("../mir/control_flow.zig");
const address_bounds = @import("address_bounds.zig");
const local_values = @import("../mir/local_values.zig");
const induction = @import("lane_induction.zig");
const transfer = @import("state_transfer.zig");
const TypeId = @import("../sema/types.zig").TypeId;
const Allocator = std.mem.Allocator;

pub const Role = enum { uniform, varying };
fn joined(a: Role, b: Role) Role {
    return if (a == .varying or b == .varying) .varying else .uniform;
}
pub const RecipeId = enum(u32) {
    _,
    pub fn at(i: usize) RecipeId {
        return @enumFromInt(i);
    }
    pub fn index(self: RecipeId) u32 {
        return @intFromEnum(self);
    }
};
pub const CallId = enum(u32) {
    _,
    pub fn at(i: usize) CallId {
        return @enumFromInt(i);
    }
    pub fn index(self: CallId) u32 {
        return @intFromEnum(self);
    }
};
pub const PlanId = enum(u32) {
    _,
    pub fn at(i: usize) PlanId {
        return @enumFromInt(i);
    }
    pub fn index(self: PlanId) u32 {
        return @intFromEnum(self);
    }
};
pub const JoinId = local_values.JoinId;

comptime {
    if (RecipeId == CallId or RecipeId == PlanId or RecipeId == JoinId or
        CallId == PlanId or CallId == JoinId or PlanId == JoinId)
        @compileError("lane recipe, call, plan and join references must be distinct typed IDs");
}

pub const RequestId = enum(u32) {
    _,
    pub fn at(i: usize) RequestId {
        return @enumFromInt(i);
    }
    pub fn index(self: RequestId) u32 {
        return @intFromEnum(self);
    }
};
pub const Request = struct { function: mir.FunctionId, parameters: []const Role };

pub const Reason = enum { unsupported_operation, unsupported_abi, opaque_call, unsupported_memory, trapping_operation, recursive_call, cyclic_control_flow, varying_loop_control, missing_definition, incompatible_target };
pub const CallSite = struct { function: mir.FunctionId, instruction: mir.InstId, target: mir.FunctionId };
pub const Refusal = struct { reason: Reason, function: mir.FunctionId, instruction: mir.InstId, call_chain: []const CallSite = &.{} };
/// A scalar snapshot, not a new numerical operation. Join IDs are local to
/// one FunctionPlan; parameter slots keep the original physical ABI identity.
pub const SourceValue = local_values.SourceValue;
pub const Incoming = local_values.Incoming;
pub const Join = local_values.Join;
pub const CountedLoop = struct {
    header: mir.BlockId,
    latch: mir.BlockId,
    first: u64,
    limit: union(enum) { known: u64, parameter: mir.LocalId },
    payloads: []const mir.InstId,
    omitted: []const bool,
};
pub const CheckedArrayIndex = struct {
    index: mir.InstId,
    check: mir.InstId,
};

/// Recover one index checked against precisely the same immutable extent
/// from which the load reads. The check must execute before the byte address
/// and use the same unscaled ordinal as the address calculation.
pub fn checkedArrayIndex(f: *const mir.Mir, instructions: []const mir.InstId, position: usize, address: mir.InstId, bytes: u64, extent: u64) ?CheckedArrayIndex {
    if (position == 0 or position >= instructions.len or instructions[position - 1] != address) return null;
    return checkedArrayAddress(f, instructions, position - 1, address, bytes, extent);
}

fn checkedArrayAddress(f: *const mir.Mir, instructions: []const mir.InstId, position: usize, address: mir.InstId, bytes: u64, extent: u64) ?CheckedArrayIndex {
    if (position < 3 or bytes == 0 or !address_bounds.fitsByteInterval(0, bytes, extent) or
        @rem(extent, bytes) != 0 or f.tagOf(address) != .field_addr) return null;
    const check_id = instructions[position - 3];
    if (!boundsCheck(f, check_id)) return null;
    const comparison = address_bounds.UnsignedLimit.fromComparison(f, f.checkOf(check_id).value) orelse return null;
    if (comparison.exclusive != extent / bytes) return null;
    const offset = f.fieldAddrOf(address).offset;
    if (instructions[position - 1] != offset or f.tagOf(offset) != .mul or f.typeOf(offset) != .u64) return null;
    const scale = f.binaryOf(offset);
    if (scale.lhs != comparison.operand or f.tagOf(scale.rhs) != .constant or f.typeOf(scale.rhs) != .u64 or
        f.constantOf(scale.rhs) != bytes) return null;
    return .{ .index = comparison.operand, .check = check_id };
}

pub fn boundsCheck(f: *const mir.Mir, id: mir.InstId) bool {
    if (f.tagOf(id) != .check or f.typeOf(id) != .bool_) return false;
    const check = f.checkOf(id);
    return check.kind == .index_out_of_bounds and f.typeOf(check.value) == .bool_;
}

pub const StaticRead = struct {
    checked: CheckedArrayIndex,
    table: u32,
    bytes: u64,
    offset_bits: u8,
};

pub const FunctionPlan = struct {
    function: mir.FunctionId,
    /// Reachable blocks in emission order, with the certified backedge cut.
    blocks: []const mir.BlockId,
    /// Shared reachable/predecessor/dominance facts, owned once per function.
    flow: control_flow.Facts,
    /// Shared named snapshots; the slices below borrow these owned arrays.
    snapshots: local_values.Snapshot,
    /// Exact reaching snapshot for each scalar load; other entries are null.
    loads: []const ?SourceValue,
    joins: []const Join,
    incoming: []const Incoming,
    join_offsets: []const u32,
    block_joins: []const JoinId,
    selected_calls: []const CallSite,
    static_reads: []const ?StaticRead = &.{},
    static_addresses: []const bool = &.{},
    targets: []const mir.FunctionId,
    counted: ?CountedLoop = null,
    divergent: ?local_values.Loop = null,
    may_fail: bool = false,
    may_iterate: bool = false,

    pub fn omits(self: *const FunctionPlan, instruction: mir.InstId) bool {
        if (self.static_addresses.len != 0 and self.static_addresses[instruction.index()]) return true;
        return if (self.counted) |loop| loop.omitted[instruction.index()] else false;
    }

    pub fn staticRead(self: *const FunctionPlan, instruction: mir.InstId) ?StaticRead {
        if (self.static_reads.len == 0) return null;
        return self.static_reads[instruction.index()];
    }
};

fn instructionSource(f: *const mir.Mir, plan: *const FunctionPlan, id: mir.InstId) SourceValue {
    return if (f.tagOf(id) == .load) plan.loads[id.index()].? else .{ .instruction = id };
}

fn floatLiteral(f: *const mir.Mir, value: SourceValue) ?f64 {
    if (value != .instruction or f.tagOf(value.instruction) != .constant or !f.typeOf(value.instruction).isFloat()) return null;
    return f.floatConstantOf(value.instruction);
}

/// Read a literal or the literal returned by a selected nullary helper.
pub fn selectedFloatLiteral(module: *const mir.Module, plan: *const FunctionPlan, id: mir.InstId) ?f64 {
    const f = module.functionOf(plan.function);
    const source = instructionSource(f, plan, id);
    if (floatLiteral(f, source)) |value| return value;
    if (source != .instruction or f.tagOf(source.instruction) != .call) return null;
    const target = plan.targets[source.instruction.index()];
    if (target == .none) return null;
    const callee = module.functionOf(target);
    const ret = callee.terminatorOf(callee.entry);
    if (callee.param_count != 0 or callee.blocks.len != 1 or f.typeOf(id) != callee.return_type or callee.tagOf(ret) != .ret) return null;
    return floatLiteral(callee, .{ .instruction = callee.unaryOf(ret) });
}

pub const exactCount = @import("floating.zig").exactCount;

/// Bound the emitted divergent steps, including the final visit to the
/// header which records a lane's exit. Every taken backedge must increment
/// the same exact counter by one, and the false edge must leave the loop.
pub const DivergentInduction = struct {
    counter: JoinId,
    update: mir.InstId,
    guard: mir.InstId,
    limit: u32,
    steps: u32,
    count_result: ?CountResult,

    pub const CountResult = struct {
        initial: u32,
        increment_on: Increment,
    };

    const Increment = enum { backedge, entry };
};

pub fn divergentInduction(module: *const mir.Module, plan: *const FunctionPlan, loop: local_values.Loop) ?DivergentInduction {
    const f = module.functionOf(plan.function);
    const terminal = f.terminatorOf(loop.header);
    if (f.tagOf(terminal) != .branch) return null;
    const branch = f.branchOf(terminal);
    if (f.tagOf(f.terminatorOf(branch.else_block)) != .ret or f.tagOf(branch.cond) != .cmp_lt) return null;
    const comparison = f.binaryOf(branch.cond);
    const counter = instructionSource(f, plan, comparison.lhs);
    if (counter != .join or !f.typeOf(comparison.lhs).isFloat()) return null;
    const join = plan.joins[counter.join.index()];
    if (join.block != loop.header or join.end != join.start + 2) return null;
    const initial = plan.incoming[join.start];
    const back = plan.incoming[join.start + 1];
    if (initial.predecessor != f.entry or back.predecessor != loop.latch) return null;
    const initial_float = floatLiteral(f, initial.value) orelse return null;
    const first = exactCount(initial_float) orelse return null;
    if (back.value != .instruction or f.tagOf(back.value.instruction) != .add) return null;
    const update = f.binaryOf(back.value.instruction);
    const lhs = instructionSource(f, plan, update.lhs);
    const rhs = instructionSource(f, plan, update.rhs);
    const increment = if (lhs == .join and lhs.join == counter.join) rhs else if (rhs == .join and rhs.join == counter.join) lhs else return null;
    if ((floatLiteral(f, increment) orelse return null) != 1.0) return null;
    const limit = selectedFloatLiteral(module, plan, comparison.rhs) orelse return null;
    const end = exactCount(limit) orelse return null;
    return .{
        .counter = counter.join,
        .update = back.value.instruction,
        .guard = branch.cond,
        .limit = end,
        .steps = (end -| first) + 1,
        .count_result = if (@import("floating.zig").exactStoredCount(initial_float)) |stored|
            countResult(f, plan, loop.header, branch.else_block, counter.join, back.value.instruction, stored)
        else
            null,
    };
}

fn countResult(f: *const mir.Mir, plan: *const FunctionPlan, header: mir.BlockId, limit_exit: mir.BlockId, counter: JoinId, update: mir.InstId, initial: u32) ?DivergentInduction.CountResult {
    var increment: ?DivergentInduction.Increment = null;
    for (plan.blocks) |block| {
        const terminal = f.terminatorOf(block);
        if (f.tagOf(terminal) != .ret) continue;
        const source = instructionSource(f, plan, f.unaryOf(terminal));
        const current = source == .join and source.join == counter;
        if (block == limit_exit) {
            if (!current) return null;
            continue;
        }
        const on: DivergentInduction.Increment = if (current)
            .backedge
        else if (source == .instruction and source.instruction == update)
            .entry
        else
            return null;
        if (increment != null and increment.? != on) return null;
        increment = on;
    }
    const on = increment orelse .backedge;
    if (on == .entry) {
        // The only exit returning the old count must be taken directly
        // from the limit guard. Every lane that enters the body increments
        // exactly once, even when it leaves before the backedge.
        var incoming = plan.flow.predecessors(limit_exit);
        while (incoming.next()) |predecessor| if (predecessor != header) return null;
    }
    return .{ .initial = initial, .increment_on = on };
}

pub const Recipe = struct {
    function: mir.FunctionId,
    plan: PlanId,
    parameters: []const Role,
    instructions: []const Role,
    call_ids: []const ?CallId,
    block_controls: []const Role,
    join_roles: []const Role,
    result: Role,
};
pub const Call = struct { caller: RecipeId, instruction: mir.InstId, callee: RecipeId };
/// One selected source path through already materialized role contexts.
/// Edges index this report's immutable Call rows; no target is resolved again.
pub const SourceTrace = struct {
    request: RequestId,
    root: RecipeId,
    rejected: RecipeId,
    edges: []const CallId,

    pub fn deinit(self: *SourceTrace, gpa: Allocator) void {
        gpa.free(self.edges);
        self.* = undefined;
    }
};
pub const Stats = struct { functions: usize = 0, contexts: usize = 0, reaching_queries: usize = 0, predecessor_visits: usize = 0, instruction_visits: usize = 0 };
pub const Report = struct {
    outcome: union(enum) { accepted: RecipeId, refused: Refusal },
    /// All roots are published together. First refusal publishes no recipes.
    roots: []const RecipeId = &.{},
    failed_request: ?RequestId = null,
    plans: []const FunctionPlan = &.{},
    recipes: []const Recipe = &.{},
    calls: []const Call = &.{},
    stats: Stats = .{},
    // No allocator handles escape this producer. Moving the owned arena is
    // safe: consumers only read slices, and teardown uses its retained state.
    arena: std.heap.ArenaAllocator,

    pub fn callSite(self: *const Report, call: CallId) ?CallSite {
        if (call.index() >= self.calls.len) return null;
        const edge = self.calls[call.index()];
        if (edge.caller.index() >= self.recipes.len or edge.callee.index() >= self.recipes.len) return null;
        return .{ .function = self.recipes[edge.caller.index()].function, .instruction = edge.instruction, .target = self.recipes[edge.callee.index()].function };
    }

    /// The source-owned rejection site and this selected path together explain
    /// a capability refusal without substituting symbol spellings for identity.
    pub fn sourceTrace(self: *const Report, gpa: Allocator, rejected: RecipeId) Allocator.Error!?SourceTrace {
        if (self.outcome != .accepted or rejected.index() >= self.recipes.len or self.roots.len == 0) return null;
        for (self.roots) |root| if (root.index() >= self.recipes.len) return null;
        for (self.roots, 0..) |root, ordinal| if (root == rejected) return .{ .request = .at(ordinal), .root = root, .rejected = rejected, .edges = &.{} };
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const temporary = scratch.allocator();
        // Adjacency and discovery are indexed by this report's materialized
        // recipes and calls. Each context is queued once, including shared
        // callees reached from more than one requested root.
        const offsets = try temporary.alloc(usize, self.recipes.len + 1);
        @memset(offsets, 0);
        for (self.calls) |edge| {
            if (edge.caller.index() >= self.recipes.len or edge.callee.index() >= self.recipes.len) return null;
            offsets[@as(usize, edge.caller.index()) + 1] += 1;
        }
        for (1..offsets.len) |i| offsets[i] += offsets[i - 1];
        const adjacency = try temporary.alloc(CallId, self.calls.len);
        const insertion = try temporary.dupe(usize, offsets);
        for (self.calls, 0..) |edge, ordinal| {
            adjacency[insertion[edge.caller.index()]] = .at(ordinal);
            insertion[edge.caller.index()] += 1;
        }
        const Mark = struct { request: ?RequestId = null, via: ?CallId = null };
        const discovered = try temporary.alloc(Mark, self.recipes.len);
        @memset(discovered, .{});
        const queue = try temporary.alloc(RecipeId, self.recipes.len);
        var head: usize = 0;
        var tail: usize = 0;
        for (self.roots, 0..) |root, ordinal| if (discovered[root.index()].request == null) {
            discovered[root.index()].request = .at(ordinal);
            queue[tail] = root;
            tail += 1;
        };
        search: while (head < tail) : (head += 1) {
            const caller = queue[head];
            for (adjacency[offsets[caller.index()]..offsets[@as(usize, caller.index()) + 1]]) |call_id| {
                const edge = self.calls[call_id.index()];
                if (discovered[edge.callee.index()].request != null) continue;
                discovered[edge.callee.index()] = .{ .request = discovered[caller.index()].request, .via = call_id };
                queue[tail] = edge.callee;
                tail += 1;
                if (edge.callee == rejected) break :search;
            }
        }
        const request = discovered[rejected.index()].request orelse return null;
        var length: usize = 0;
        var current = rejected;
        while (discovered[current.index()].via) |via| {
            length += 1;
            current = self.calls[via.index()].caller;
        }
        const edges = try gpa.alloc(CallId, length);
        current = rejected;
        while (length != 0) {
            length -= 1;
            const via = discovered[current.index()].via.?;
            edges[length] = via;
            current = self.calls[via.index()].caller;
        }
        return .{ .request = request, .root = current, .rejected = rejected, .edges = edges };
    }

    pub fn deinit(self: *Report) void {
        self.arena.deinit();
        self.* = undefined;
    }
};
/// Already selected callable evidence supplied by a future region producer.
/// This query does not infer source targets. Results are ABI checked and their
/// actual bodies receive the same purity proof as direct calls.
pub const KnownCalls = struct {
    context: ?*const anyopaque = null,
    resolve: ?*const fn (?*const anyopaque, mir.FunctionId, mir.InstId) ?mir.FunctionId = null,
};

pub fn knownTarget(module: *const mir.Module, owner: mir.FunctionId, id: mir.InstId, known: KnownCalls) ?mir.FunctionId {
    const f = module.functionOf(owner);
    if (f.tagOf(id) == .call) return f.callOf(id).func;
    std.debug.assert(f.tagOf(id) == .call_indirect);
    const resolve = known.resolve orelse return null;
    const callee = resolve(known.context, owner, id) orelse return null;
    if (callee == .none or callee.index() >= module.functions.len) return null;
    if (f.typeOf(f.indirectCallOf(id).callee) != module.functionOf(callee).signature) return null;
    return callee;
}

pub fn scalarValue(ty: TypeId) bool {
    return ty.isFloat() or ty.integerInfo() != null or ty == .bool_;
}
fn scalar(module: *const mir.Module, ty: TypeId) bool {
    return scalarValue(ty) or ty == .unit or module.types.get(ty) == .callable;
}
fn abi(module: *const mir.Module, f: *const mir.Mir) bool {
    const signature = switch (module.types.get(f.signature)) {
        .callable => |s| s,
        else => return false,
    };
    if (signature.invocation != .read or signature.param_count != f.param_count or
        !scalarValue(f.return_type) or
        module.types.erased(signature.result) != f.return_type or module.returnsByAddress(signature.result)) return false;
    for (module.types.callableParams(signature), 0..) |parameter, i| {
        const ty = module.types.erased(parameter.ty);
        if ((!scalarValue(ty) and module.types.get(ty) != .callable) or
            parameter.stable_address or (parameter.convention != .read and parameter.convention != .sink) or
            module.parameterByAddress(parameter) or f.slotRoleOf(.at(@intCast(i))) != .value or f.locals[i] != ty) return false;
    }
    return true;
}
fn refusal(reason: Reason, function: mir.FunctionId, instruction: mir.InstId) Refusal {
    return .{ .reason = reason, .function = function, .instruction = instruction };
}
pub fn integerArithmetic(f: *const mir.Mir, id: mir.InstId) bool {
    const ty = f.typeOf(id);
    if (ty.integerInfo() == null) return false;
    switch (f.tagOf(id)) {
        .neg => return f.typeOf(f.unaryOf(id)) == ty,
        .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right => return ty.isUnsignedInteger() and f.typeOf(f.binaryOf(id).lhs) == ty and f.typeOf(f.binaryOf(id).rhs) == ty,
        .add, .sub, .mul, .div, .rem => {},
        else => return false,
    }
    const pair = f.binaryOf(id);
    if (f.typeOf(pair.lhs) != ty or f.typeOf(pair.rhs) != ty) return false;
    return switch (f.tagOf(id)) {
        .div, .rem => f.tagOf(pair.rhs) == .check and f.checkOf(pair.rhs).kind == .division_by_zero,
        else => true,
    };
}

pub fn packetCheck(f: *const mir.Mir, id: mir.InstId) bool {
    const check = f.checkOf(id);
    if (f.typeOf(id).integerInfo() == null) return false;
    if (check.kind == .conversion_out_of_range) return f.typeOf(check.value).integerInfo() != null;
    if (f.typeOf(id) != f.typeOf(check.value)) return false;
    return switch (check.kind) {
        .division_by_zero => true,
        .overflow => integerArithmetic(f, check.value),
        else => false,
    };
}

pub fn checkedDivision(f: *const mir.Mir, id: mir.InstId) bool {
    const tag = f.tagOf(id);
    return (tag == .div or tag == .rem) and (f.typeOf(id).integerInfo() orelse return false).signed;
}

pub fn redundantConversionCheck(f: *const mir.Mir, id: mir.InstId) bool {
    const check = f.checkOf(id);
    if (check.kind != .conversion_out_of_range) return false;
    const source = f.typeOf(check.value).bounds() orelse return false;
    const target = f.typeOf(id).bounds() orelse return false;
    return source.min >= target.min and source.max <= target.max;
}

pub fn redundantDivisionCheck(f: *const mir.Mir, id: mir.InstId) bool {
    const check = f.checkOf(id);
    const tag = f.tagOf(check.value);
    return check.kind == .overflow and (tag == .div or tag == .rem) and packetCheck(f, id);
}

pub fn packetMayFail(f: *const mir.Mir, id: mir.InstId) bool {
    return f.tagOf(id) == .float_to_int or
        (f.tagOf(id) == .check and !redundantConversionCheck(f, id)) or checkedDivision(f, id);
}

fn operationReason(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) ?Reason {
    const ty = f.typeOf(id);
    return switch (f.tagOf(id)) {
        .load => if (f.slotRoleOf(f.localOf(id)) != .value or !scalar(module, ty)) .unsupported_memory else if (ty == .unit) .unsupported_operation else null,
        .store => if (f.slotRoleOf(f.storeOf(id).local) != .value or !scalar(module, ty)) .unsupported_memory else null,
        .constant => if (!scalar(module, ty)) .unsupported_operation else null,
        .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right => null,
        .add, .sub, .mul, .div, .rem, .neg => if ((ty.isFloat() and f.tagOf(id) != .rem) or integerArithmetic(f, id)) null else .trapping_operation,
        .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge, .float_extend, .float_truncate, .int_to_float, .bit_cast, .function_addr, .call, .call_indirect, .ret, .jump, .branch => null,
        .check => if (packetCheck(f, id)) null else .trapping_operation,
        .float_to_int => if (ty.integerInfo() == null) .trapping_operation else null,
        .float_math => if (f.floatMathOf(id).operation == .sqrt) null else .unsupported_operation,
        .trap, .call_noreturn, .call_indirect_noreturn => .trapping_operation,
        .addr_of, .borrow, .observe, .load_indirect, .store_indirect, .load_raw, .store_raw, .storage_addr, .field_addr, .copy_value, .move_value, .benchmark_barrier, .address_bits, .columnar_vec_range, .columnar_subspan, .columnar_split, .columnar_slice, .columnar_view, .columnar_read, .columnar_write, .columnar_field_addr => .unsupported_memory,
        else => .unsupported_operation,
    };
}

const Prepared = union(enum) { plan: FunctionPlan, refused: Refusal };

fn privateAddress(module: *const mir.Module, f: *const mir.Mir, start: mir.InstId) bool {
    const slot = address_bounds.privateProjectedValueSlot(f, start) orelse return false;
    return module.layoutOf(f.locals[slot.index()]).isAggregate();
}

pub const ObservationFailure = struct {
    root: mir.InstId,
    function: mir.FunctionId,
    instruction: mir.InstId,
    call_chain: []const CallSite = &.{},
};

const ObservationCall = struct {
    incoming: CallSite,
    parent: ?usize = null,

    fn fail(gpa: Allocator, calls: []const ObservationCall, current: usize, instruction: mir.InstId) !ObservationFailure {
        var edges: std.ArrayList(CallSite) = .empty;
        const function = calls[current].incoming.target;
        var index = current;
        while (calls[index].parent) |parent| : (index = parent)
            try edges.append(gpa, calls[index].incoming);
        std.mem.reverse(CallSite, edges.items);
        return .{
            .root = calls[index].incoming.instruction,
            .function = function,
            .instruction = instruction,
            .call_chain = try edges.toOwnedSlice(gpa),
        };
    }
};

fn confinedObservationInstruction(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) bool {
    return switch (f.tagOf(id)) {
        // Named stores modify a frame slot. A write through an address
        // instead needs to prove the origin of the destination storage.
        .store_indirect, .copy_value, .move_value => privateAddress(module, f, f.binaryOf(id).lhs),
        .store_raw, .benchmark_barrier, .columnar_vec_range, .columnar_subspan, .columnar_split, .columnar_slice, .columnar_view, .columnar_read, .columnar_write, .columnar_field_addr, .trap, .call_noreturn, .call_indirect_noreturn => false,
        .call, .call_indirect => unreachable,
        .constant, .bytes_addr, .source_site, .static_addr, .address_bits, .load, .store, .addr_of, .borrow, .observe, .load_indirect, .load_raw, .storage_addr, .field_addr, .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .neg, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast, .float_math, .check, .function_addr, .foreign_function_addr, .ret, .jump, .branch => true,
    };
}

/// Ordered scans retain the original scalar calls and checks. Prove that
/// every reachable helper confines its writes to private storage and calls
/// only bodies whose effects this same walk accounts for. A MIR call produces
/// a fresh result, and placing that result in a caller's existing storage is
/// a separate store or copy. ABI tail forwarding only forwards a return slot.
/// This lets us visit each callee once, including mutually recursive bodies.
pub fn proveObservationEffects(gpa: Allocator, scratch: Allocator, module: *const mir.Module, owner: mir.FunctionId, aggregate_calls: []const mir.InstId, known: KnownCalls) Allocator.Error!?ObservationFailure {
    var visited: std.AutoHashMapUnmanaged(mir.FunctionId, void) = .empty;
    defer visited.deinit(scratch);
    var pending: std.ArrayList(ObservationCall) = .empty;
    defer pending.deinit(scratch);
    for (aggregate_calls) |id| {
        const target = knownTarget(module, owner, id, known) orelse return .{ .root = id, .function = owner, .instruction = id };
        if (module.isExternal(target)) return .{ .root = id, .function = owner, .instruction = id };
        if (!(try visited.getOrPut(scratch, target)).found_existing)
            try pending.append(scratch, .{ .incoming = .{ .function = owner, .instruction = id, .target = target } });
    }

    var cursor: usize = 0;
    while (cursor < pending.items.len) : (cursor += 1) {
        const function = pending.items[cursor].incoming.target;
        const f = module.functionOf(function);
        var cfg = try control_flow.analyze(scratch, f);
        defer cfg.deinit(scratch);
        for (cfg.reversePostorder()) |block| {
            for (f.instsOf(block)) |id| {
                switch (f.tagOf(id)) {
                    .call, .call_indirect => {
                        const target = knownTarget(module, function, id, known) orelse return try ObservationCall.fail(gpa, pending.items, cursor, id);
                        if (module.isExternal(target)) return try ObservationCall.fail(gpa, pending.items, cursor, id);
                        if (!(try visited.getOrPut(scratch, target)).found_existing)
                            try pending.append(scratch, .{ .incoming = .{ .function = function, .instruction = id, .target = target }, .parent = cursor });
                    },
                    else => if (!confinedObservationInstruction(module, f, id))
                        return try ObservationCall.fail(gpa, pending.items, cursor, id),
                }
            }
            const terminal = f.terminatorOf(block);
            if (!confinedObservationInstruction(module, f, terminal))
                return try ObservationCall.fail(gpa, pending.items, cursor, terminal);
        }
    }
    return null;
}

/// Removing the iterator initialization requires more than a recurrence
/// proof. Its remaining memory traffic must be confined to private aggregates
/// and its calls must be free of incoming writes and outstanding checks.
fn removableSetup(scratch: Allocator, module: *const mir.Module, owner: mir.FunctionId, id: mir.InstId) Allocator.Error!bool {
    const f = module.functionOf(owner);
    return switch (f.tagOf(id)) {
        .addr_of, .field_addr => privateAddress(module, f, id),
        .store_indirect, .copy_value, .move_value => privateAddress(module, f, f.binaryOf(id).lhs),
        .check => @import("state_intervals.zig").safeConstantCheck(f, id),
        .call => blk: {
            if (!module.layoutOf(f.typeOf(id)).isAggregate()) break :blk false;
            var report = try transfer.analyze(scratch, module, .{ .caller = owner, .call = id });
            defer report.deinit();
            if (report.outcome != .accepted) break :blk false;
            for (report.summaries) |summary| {
                if (summary.writes.len != 0 or summary.obligations.len != 0) break :blk false;
            }
            break :blk true;
        },
        else => false,
    };
}

fn countedLoop(gpa: Allocator, scratch: Allocator, module: *const mir.Module, owner: mir.FunctionId, flow: *const control_flow.Facts, omitted: []bool) Allocator.Error!?struct { loop: CountedLoop, order: []const mir.BlockId } {
    const edge = flow.cycle_edge orelse return null;
    const f = module.functionOf(owner);
    var report = try induction.analyze(scratch, module, owner, flow, .{ .header = edge.to, .latch = edge.from });
    defer report.deinit();
    if (report.outcome != .accepted) return null;
    const proof = report.outcome.accepted;
    const limit: @FieldType(CountedLoop, "limit") = switch (proof.limit) {
        .known => |bound| .{ .known = bound },
        .runtime => |bound| switch (bound) {
            .parameter => |parameter| .{ .parameter = parameter },
            // A lifted helper needs a proof that its computed bound is
            // uniform across lanes.
            .preheader_value => return null,
        },
    };
    if (proof.preheader != f.entry or proof.header == proof.latch) return null;
    const branch = f.branchOf(f.terminatorOf(proof.header));
    if (branch.then_block != proof.latch and branch.else_block != proof.latch) return null;
    const order = try gpa.alloc(mir.BlockId, flow.reversePostorder().len);
    if (order.len < 4) return null;
    order[0..3].* = .{ proof.preheader, proof.header, proof.latch };
    var exit = proof.exit;
    for (order[3..], 3..) |*slot, i| {
        if (exit == proof.preheader or exit == proof.header or exit == proof.latch) return null;
        slot.* = exit;
        const terminator = f.terminatorOf(exit);
        if (i + 1 == order.len) {
            if (f.tagOf(terminator) != .ret) return null;
        } else {
            if (f.tagOf(terminator) != .jump) return null;
            const next = f.targetOf(terminator);
            if (flow.isBackwardEdge(exit, next)) return null;
            exit = next;
        }
    }
    for (proof.control) |id| omitted[id.index()] = true;
    const cursors = try scratch.alloc(bool, f.insts.len);
    @memset(cursors, false);
    for (proof.payloads) |id| {
        cursors[id.index()] = true;
        omitted[id.index()] = true;
    }
    for (f.instsOf(proof.preheader)) |id| {
        if (try removableSetup(scratch, module, owner, id)) omitted[id.index()] = true;
    }
    for (f.instsOf(proof.header)) |id| if (!omitted[id.index()]) return null;
    const loop: CountedLoop = .{
        .header = proof.header,
        .latch = proof.latch,
        .first = proof.first,
        .limit = limit,
        .payloads = try gpa.dupe(mir.InstId, proof.payloads),
        .omitted = omitted,
    };
    // Values supplied by the omitted instructions cannot feed the numerical
    // recipe, apart from the certified cursor payload.
    for (order) |block| {
        for (f.instsOf(block)) |id| {
            if (omitted[id.index()]) continue;
            const uses: []const mir.InstId = switch (f.tagOf(id).payload()) {
                .unary => &.{f.unaryOf(id)},
                .check => &.{f.checkOf(id).value},
                .binary => &.{ f.binaryOf(id).lhs, f.binaryOf(id).rhs },
                .store => &.{f.storeOf(id).value},
                .call => f.callOf(id).args,
                .indirect_call => args: {
                    const call = f.indirectCallOf(id);
                    if (omitted[call.callee.index()] and !cursors[call.callee.index()]) return null;
                    break :args call.args;
                },
                else => &.{},
            };
            for (uses) |used| if (used != .none and omitted[used.index()] and !cursors[used.index()]) return null;
        }
        const terminal = f.terminatorOf(block);
        if (f.tagOf(terminal) == .ret) {
            const value = f.unaryOf(terminal);
            if (value != .none and omitted[value.index()] and !cursors[value.index()]) return null;
        }
    }
    return .{ .loop = loop, .order = order };
}

/// Callable carrier resolution shares retained scalar load/join definitions.
/// Each source value is memoized once per function, including unknown answers.
const Targets = struct {
    gpa: Allocator,
    f: *const mir.Mir,
    loads: []const ?SourceValue,
    joins: []const Join,
    incoming: []const Incoming,
    memo: std.AutoHashMapUnmanaged(SourceValue, ?mir.FunctionId) = .empty,
    const Frame = struct { value: SourceValue, next: usize = 0 };
    fn dependency(self: *const Targets, value: SourceValue, next: usize) ?SourceValue {
        return switch (value) {
            .parameter => null,
            .instruction => |id| if (next == 0 and self.f.tagOf(id) == .load) self.loads[id.index()] else null,
            .join => |id| if (self.joins[id.index()].start + next < self.joins[id.index()].end) self.incoming[self.joins[id.index()].start + next].value else null,
        };
    }
    fn get(self: *Targets, value: SourceValue) !?mir.FunctionId {
        if (self.memo.getEntry(value)) |entry| return entry.value_ptr.*;
        var stack: std.ArrayList(Frame) = .empty;
        try stack.append(self.gpa, .{ .value = value });
        while (stack.items.len != 0) {
            const at = stack.items.len - 1;
            const current = stack.items[at].value;
            if (self.memo.contains(current)) {
                _ = stack.pop();
                continue;
            }
            if (self.dependency(current, stack.items[at].next)) |child| {
                if (!self.memo.contains(child)) {
                    try stack.append(self.gpa, .{ .value = child });
                    continue;
                }
                stack.items[at].next += 1;
                continue;
            }
            const target: ?mir.FunctionId = switch (current) {
                .parameter => null,
                .instruction => |id| switch (self.f.tagOf(id)) {
                    .function_addr => self.f.functionOf(id),
                    .load => if (self.loads[id.index()]) |source| self.memo.getEntry(source).?.value_ptr.* else null,
                    else => null,
                },
                .join => |id| join: {
                    var selected: ?mir.FunctionId = null;
                    for (self.incoming[self.joins[id.index()].start..self.joins[id.index()].end]) |input| {
                        const candidate = self.memo.getEntry(input.value).?.value_ptr.* orelse break :join null;
                        if (selected) |prior| {
                            if (prior != candidate) break :join null;
                        } else selected = candidate;
                    }
                    break :join selected;
                },
            };
            try self.memo.put(self.gpa, current, target);
            _ = stack.pop();
        }
        return self.memo.getEntry(value).?.value_ptr.*;
    }
};

const StaticReads = struct {
    loads: []?StaticRead = &.{},
    addresses: []bool = &.{},
    guards: []bool = &.{},
};

fn proveStaticReads(gpa: Allocator, scratch: Allocator, module: *const mir.Module, f: *const mir.Mir, order: []const mir.BlockId, flow: *const control_flow.Facts) !StaticReads {
    const Source = struct {
        read: StaticRead,
        block: mir.BlockId,
        position: usize,
    };
    var result: StaticReads = .{};
    var sources: []?Source = &.{};
    for (order) |block| {
        const instructions = f.instsOf(block);
        for (instructions, 0..) |address, position| {
            if (f.tagOf(address) != .field_addr) continue;
            const ty = f.typeOf(address);
            if (ty.integerInfo() == null and !ty.isFloat()) continue;
            const base = f.fieldAddrOf(address).base;
            const table = address_bounds.staticObject(module, f, base) orelse continue;
            const array = module.types.get(table.ty);
            if (array != .array or array.array.element != ty) continue;
            const bytes = module.layoutOf(ty).size;
            const extent = module.layoutOf(table.ty).size;
            const checked = checkedArrayAddress(f, instructions, position, address, bytes, extent) orelse continue;
            if (extent - bytes > std.math.maxInt(i64)) continue;
            if (sources.len == 0) {
                sources = try scratch.alloc(?Source, f.insts.len);
                @memset(sources, null);
            }
            sources[address.index()] = .{
                .read = .{
                    .checked = checked,
                    .table = table.index,
                    .bytes = bytes,
                    .offset_bits = if (extent - bytes <= std.math.maxInt(i32)) 32 else 64,
                },
                .block = block,
                .position = position,
            };
        }
    }
    if (sources.len == 0) return result;
    for (order) |block| for (f.instsOf(block), 0..) |id, position| {
        if (f.tagOf(id) != .load_indirect) continue;
        const address = f.unaryOf(id);
        const source = sources[address.index()] orelse continue;
        if (f.typeOf(id) != f.typeOf(address)) continue;
        // The check precedes the address in its defining block. Require
        // that definition to dominate this read, including across blocks.
        if (source.block == block) {
            if (position <= source.position) continue;
        } else if (!flow.dominates(source.block, block)) continue;
        if (result.loads.len == 0) {
            result.loads = try gpa.alloc(?StaticRead, f.insts.len);
            @memset(result.loads, null);
            result.addresses = try gpa.alloc(bool, f.insts.len);
            @memset(result.addresses, false);
            result.guards = try scratch.alloc(bool, f.insts.len);
            @memset(result.guards, false);
        }
        result.loads[id.index()] = source.read;
        const field = f.fieldAddrOf(address);
        result.addresses[field.base.index()] = true;
        result.addresses[address.index()] = true;
        result.addresses[field.offset.index()] = true;
        result.guards[source.read.checked.check.index()] = true;
    };
    if (result.loads.len == 0) return result;

    // A gather replaces the load's raw address use. Every other operand
    // use keeps its definition, including calls and terminators. Each
    // retained address operand then keeps its own dependency chain. An
    // omission bit is cleared once, which bounds the walk by operand uses.
    var live: std.ArrayList(mir.InstId) = .empty;
    defer live.deinit(scratch);
    for (order) |block| {
        for (f.instsOf(block)) |id| {
            if (!result.addresses[id.index()] and result.loads[id.index()] == null)
                try keepAddressOperands(f, id, result.addresses, &live, scratch);
        }
        try keepAddressOperands(f, f.terminatorOf(block), result.addresses, &live, scratch);
    }
    while (live.pop()) |id| try keepAddressOperands(f, id, result.addresses, &live, scratch);
    return result;
}

fn keepAddressOperands(f: *const mir.Mir, id: mir.InstId, omitted: []bool, live: *std.ArrayList(mir.InstId), scratch: Allocator) !void {
    var storage: [6]mir.InstId = undefined;
    const refs = f.operandRefs(id, &storage);
    for ([_][]const mir.InstId{ refs.fixed, refs.args }) |operands| {
        for (operands) |operand| {
            if (operand == .none or !omitted[operand.index()]) continue;
            omitted[operand.index()] = false;
            try live.append(scratch, operand);
        }
    }
}

fn prepare(gpa: Allocator, scratch_parent: Allocator, module: *const mir.Module, function: mir.FunctionId, known: KnownCalls, stats: *Stats) !Prepared {
    const f = module.functionOf(function);
    if (module.external[function.index()]) return .{ .refused = refusal(.opaque_call, function, .none) };
    if (!abi(module, f)) return .{ .refused = refusal(.unsupported_abi, function, .none) };
    const flow = try control_flow.analyze(gpa, f);
    var scratch_arena = std.heap.ArenaAllocator.init(scratch_parent);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();
    var order = flow.reversePostorder();
    var counted: ?CountedLoop = null;
    var divergent: ?local_values.Loop = null;
    if (!flow.acyclic()) {
        const omitted = try gpa.alloc(bool, f.insts.len);
        @memset(omitted, false);
        if (try countedLoop(gpa, scratch, module, function, &flow, omitted)) |proof| {
            counted = proof.loop;
            order = proof.order;
        } else {
            divergent = divergentLoop(f, &flow) orelse return .{ .refused = refusal(.cyclic_control_flow, function, f.terminatorOf(flow.cycle_edge.?.from)) };
        }
    }
    const statics = try proveStaticReads(gpa, scratch, module, f, order, &flow);
    // Classify effects before scalar reaching queries; address-based valid
    // MIR is outside this proof rather than an undefined scalar definition.
    // Divergent work needs a bounded packet even if its arithmetic cannot
    // fail. A slow or infinite lane must not delay an earlier scalar effect.
    var may_fail = divergent != null;
    for (order) |block| {
        for (f.instsOf(block)) |id| {
            if (counted) |loop| if (loop.omitted[id.index()]) continue;
            if (statics.addresses.len != 0 and statics.addresses[id.index()]) continue;
            if (statics.loads.len != 0 and statics.loads[id.index()] != null) continue;
            if (statics.guards.len == 0 or !statics.guards[id.index()]) {
                if (operationReason(module, f, id)) |reason| return .{ .refused = refusal(reason, function, id) };
            }
            may_fail = may_fail or packetMayFail(f, id);
        }
        const terminator = f.terminatorOf(block);
        if (operationReason(module, f, terminator)) |reason| return .{ .refused = refusal(reason, function, terminator) };
    }
    const cut: ?local_values.Loop = if (counted) |loop| .{ .header = loop.header, .latch = loop.latch } else divergent;
    const normalized = try local_values.analyzeWithLoop(gpa, scratch, f, &flow, cut);
    if (normalized == .refused) return .{ .refused = refusal(switch (normalized.refused.reason) {
        .cyclic_control_flow => .cyclic_control_flow,
        .missing_definition => .missing_definition,
    }, function, normalized.refused.instruction) };
    const snapshots = normalized.accepted;
    if (cut) |loop| for (snapshots.joins) |join| {
        if (join.block == loop.header and !scalarValue(f.locals[join.local.index()]))
            return .{ .refused = refusal(.unsupported_abi, function, f.terminatorOf(loop.header)) };
    };
    const loads = snapshots.loads;
    stats.reaching_queries += snapshots.stats.reaching_queries;
    stats.predecessor_visits += snapshots.stats.predecessor_visits;
    var calls: std.ArrayList(CallSite) = .empty;
    const targets = try gpa.alloc(mir.FunctionId, f.insts.len);
    @memset(targets, .none);
    var selected: Targets = .{ .gpa = scratch, .f = f, .loads = loads, .joins = snapshots.joins, .incoming = snapshots.incoming };
    for (order) |block| for (f.instsOf(block)) |id| {
        if (counted) |loop| if (loop.omitted[id.index()]) continue;
        const tag = f.tagOf(id);
        if (tag != .call and tag != .call_indirect) continue;
        const target = if (tag == .call) f.callOf(id).func else pick: {
            if (known.resolve) |query| if (query(known.context, function, id)) |answer| break :pick answer;
            break :pick (try selected.get(.{ .instruction = f.indirectCallOf(id).callee })) orelse return .{ .refused = refusal(.opaque_call, function, id) };
        };
        if (target == .none or target.index() >= module.functions.len) return .{ .refused = refusal(.opaque_call, function, id) };
        if (tag == .call_indirect and f.typeOf(f.indirectCallOf(id).callee) != module.functionOf(target).signature) return .{ .refused = refusal(.incompatible_target, function, id) };
        targets[id.index()] = target;
        try calls.append(gpa, .{ .function = function, .instruction = id, .target = target });
    };
    stats.functions += 1;
    return .{ .plan = .{ .function = function, .blocks = order, .flow = flow, .snapshots = snapshots, .loads = loads, .joins = snapshots.joins, .incoming = snapshots.incoming, .join_offsets = snapshots.join_offsets, .block_joins = snapshots.block_joins, .selected_calls = try calls.toOwnedSlice(gpa), .static_reads = statics.loads, .static_addresses = statics.addresses, .targets = targets, .counted = counted, .divergent = divergent, .may_fail = may_fail, .may_iterate = cut != null } };
}

/// Entry supplies the initial state; one dominated latch supplies the next
/// active lanes. Snapshot analysis verifies that cutting this edge leaves a
/// DAG, including any exit paths that deliver each lane's result.
fn divergentLoop(f: *const mir.Mir, flow: *const control_flow.Facts) ?local_values.Loop {
    const edge = flow.cycle_edge.?;
    const entry = f.terminatorOf(f.entry);
    const order = flow.reversePostorder();
    if (order.len < 2 or order[1] != edge.to or !flow.dominates(edge.to, edge.from) or
        f.tagOf(entry) != .jump or f.targetOf(entry) != edge.to) return null;
    var predecessors = flow.predecessors(edge.to);
    while (predecessors.next()) |predecessor|
        if (predecessor != f.entry and predecessor != edge.from) return null;
    return .{ .header = edge.to, .latch = edge.from, .join_writes = true };
}

const State = enum { active, done };
const Graph = struct {
    gpa: Allocator,
    scratch: Allocator,
    module: *const mir.Module,
    known: KnownCalls,
    stats: *Stats,
    plans: std.ArrayList(FunctionPlan) = .empty,
    states: std.ArrayList(State) = .empty,
    index: std.AutoHashMapUnmanaged(mir.FunctionId, PlanId) = .empty,
    const Frame = struct { plan: PlanId, next: usize = 0, through: ?CallSite = null };
    fn add(self: *Graph, plan: FunctionPlan) !PlanId {
        const id: PlanId = .at(self.plans.items.len);
        try self.plans.append(self.gpa, plan);
        try self.states.append(self.gpa, .active);
        try self.index.put(self.gpa, plan.function, id);
        return id;
    }
    fn trace(self: *Graph, stack: []const Frame, failure: Refusal, edge: ?CallSite) !Refusal {
        var chain: std.ArrayList(CallSite) = .empty;
        for (stack) |frame| if (frame.through) |through| try chain.append(self.gpa, through);
        if (edge) |through| try chain.append(self.gpa, through);
        var answer = failure;
        // A bodyless target has no instruction. Its selected callsite is the
        // actionable source location, while the trace retains the target ID.
        if (answer.instruction == .none and edge != null) {
            answer.function = edge.?.function;
            answer.instruction = edge.?.instruction;
        }
        answer.call_chain = try chain.toOwnedSlice(self.gpa);
        return answer;
    }
    /// Schedule from the ready frontier of the DAG. Non-iterating blocks
    /// can accumulate failures before independent iterative branches run.
    fn scheduleCheckedBranches(self: *Graph, plan: *FunctionPlan) !void {
        if (plan.counted != null or plan.divergent != null or plan.blocks.len < 3 or !plan.may_fail or !plan.may_iterate) return;
        const f = self.module.functionOf(plan.function);
        const iterative = try self.scratch.alloc(bool, f.blockCount());
        defer self.scratch.free(iterative);
        @memset(iterative, false);
        for (plan.blocks) |block| for (f.instsOf(block)) |id| {
            const callee = plan.targets[id.index()];
            if (callee != .none and self.plans.items[self.index.get(callee).?.index()].may_iterate) {
                iterative[block.index()] = true;
                break;
            }
        };
        const pending = try self.scratch.alloc(usize, f.blockCount());
        defer self.scratch.free(pending);
        @memset(pending, 0);
        for (plan.blocks) |block| for (f.successorsOf(f.terminatorOf(block))) |edge| {
            if (edge) |to| pending[to.index()] += 1;
        };
        var ready: [2]std.ArrayList(mir.BlockId) = .{ .empty, .empty };
        defer for (&ready) |*queue| queue.deinit(self.scratch);
        try ready[@intFromBool(iterative[f.entry.index()])].append(self.scratch, f.entry);
        const order = try self.gpa.alloc(mir.BlockId, plan.blocks.len);
        for (order) |*row| {
            const block = ready[0].pop() orelse ready[1].pop().?;
            row.* = block;
            for (f.successorsOf(f.terminatorOf(block))) |edge| if (edge) |to| {
                pending[to.index()] -= 1;
                if (pending[to.index()] == 0)
                    try ready[@intFromBool(iterative[to.index()])].append(self.scratch, to);
            };
        }
        plan.blocks = order;
    }

    fn prove(self: *Graph, root: mir.FunctionId) !?Refusal {
        if (self.index.get(root)) |id| {
            // Requests are processed serially; a previous successful root
            // closed its entire reachable graph. First failure stops producer.
            std.debug.assert(self.states.items[id.index()] == .done);
            return null;
        }
        const prepared = try prepare(self.gpa, self.scratch, self.module, root, self.known, self.stats);
        if (prepared == .refused) return prepared.refused;
        const first = try self.add(prepared.plan);
        var stack: std.ArrayList(Frame) = .empty;
        try stack.append(self.gpa, .{ .plan = first });
        while (stack.items.len != 0) {
            const at = stack.items.len - 1;
            const id = stack.items[at].plan;
            const calls = self.plans.items[id.index()].selected_calls;
            if (stack.items[at].next == calls.len) {
                const plan = &self.plans.items[id.index()];
                for (calls) |call| {
                    const child = self.index.get(call.target).?;
                    const callee = &self.plans.items[child.index()];
                    plan.may_fail = plan.may_fail or callee.may_fail;
                    plan.may_iterate = plan.may_iterate or callee.may_iterate;
                }
                try self.scheduleCheckedBranches(plan);
                self.states.items[id.index()] = .done;
                _ = stack.pop();
                continue;
            }
            const call = calls[stack.items[at].next];
            stack.items[at].next += 1;
            if (self.index.get(call.target)) |target| {
                if (self.states.items[target.index()] == .active) return try self.trace(stack.items, refusal(.recursive_call, call.function, call.instruction), call);
                continue;
            }
            const child = try prepare(self.gpa, self.scratch, self.module, call.target, self.known, self.stats);
            if (child == .refused) return try self.trace(stack.items, child.refused, call);
            const target = try self.add(child.plan);
            try stack.append(self.gpa, .{ .plan = target, .through = call });
        }
        return null;
    }
};

const RecipeKey = struct { function: mir.FunctionId, parameters: []const Role };
const RecipeContext = struct {
    pub fn hash(_: @This(), key: RecipeKey) u64 {
        var hasher = std.hash.Wyhash.init(key.function.index());
        for (key.parameters) |parameter| hasher.update(&.{@intFromEnum(parameter)});
        return hasher.final();
    }
    pub fn eql(_: @This(), a: RecipeKey, b: RecipeKey) bool {
        return a.function == b.function and std.mem.eql(Role, a.parameters, b.parameters);
    }
};
const MutableRecipe = struct {
    function: mir.FunctionId,
    plan: PlanId,
    parameters: []const Role,
    instructions: []Role,
    call_ids: []?CallId,
    controls: []Role,
    joins: []Role,
    result: Role = .uniform,
    block: usize = 0,
    instruction: usize = 0,
    started: bool = false,
    done: bool = false,
    awaiting: ?RecipeId = null,
};
const Contexts = struct {
    gpa: Allocator,
    graph: *const Graph,
    rows: std.ArrayList(MutableRecipe) = .empty,
    calls: std.ArrayList(Call) = .empty,
    index: std.HashMapUnmanaged(RecipeKey, RecipeId, RecipeContext, 80) = .empty,
    fn intern(self: *Contexts, function: mir.FunctionId, parameters: []const Role) !RecipeId {
        const key: RecipeKey = .{ .function = function, .parameters = parameters };
        if (self.index.get(key)) |id| return id;
        const plan = self.graph.index.get(function).?;
        const f = self.graph.module.functionOf(function);
        const owned = try self.gpa.dupe(Role, parameters);
        const instructions = try self.gpa.alloc(Role, f.insts.len);
        const call_ids = try self.gpa.alloc(?CallId, f.insts.len);
        const controls = try self.gpa.alloc(Role, f.blockCount());
        const joins = try self.gpa.alloc(Role, self.graph.plans.items[plan.index()].joins.len);
        @memset(instructions, .uniform);
        @memset(call_ids, null);
        @memset(controls, .uniform);
        @memset(joins, .uniform);
        const divergent = self.graph.plans.items[plan.index()].divergent;
        if (divergent) |loop| controls[loop.header.index()] = .varying;
        const id: RecipeId = .at(self.rows.items.len);
        try self.rows.append(self.gpa, .{ .function = function, .plan = plan, .parameters = owned, .instructions = instructions, .call_ids = call_ids, .controls = controls, .joins = joins, .result = if (divergent != null) .varying else .uniform });
        try self.index.put(self.gpa, .{ .function = function, .parameters = owned }, id);
        return id;
    }
    fn sourceRole(row: *const MutableRecipe, source: SourceValue) Role {
        return switch (source) {
            .parameter => |id| row.parameters[id.index()],
            .instruction => |id| row.instructions[id.index()],
            .join => |id| row.joins[id.index()],
        };
    }
    fn evaluate(self: *Contexts, root: RecipeId, stats: *Stats) !?Refusal {
        if (self.rows.items[root.index()].done) return null;
        var stack: std.ArrayList(RecipeId) = .empty;
        try stack.append(self.gpa, root);
        while (stack.items.len != 0) {
            const id = stack.items[stack.items.len - 1];
            // No pointer into rows survives intern(): its append may relocate.
            const plan = &self.graph.plans.items[self.rows.items[id.index()].plan.index()];
            const f = self.graph.module.functionOf(plan.function);
            const block = plan.blocks[self.rows.items[id.index()].block];
            if (!self.rows.items[id.index()].started) {
                const row = &self.rows.items[id.index()];
                const counted_header = if (plan.counted) |loop| loop.header == block else false;
                const divergent_header = if (plan.divergent) |loop| loop.header == block else false;
                if (counted_header and plan.counted.?.limit == .parameter and row.parameters[plan.counted.?.limit.parameter.index()] == .varying)
                    return refusal(.varying_loop_control, plan.function, f.terminatorOf(block));
                for (plan.block_joins[plan.join_offsets[block.index()]..plan.join_offsets[block.index() + 1]]) |join_id| {
                    const join = plan.joins[join_id.index()];
                    var role: Role = if (counted_header or divergent_header) .varying else row.controls[block.index()];
                    for (plan.incoming[join.start..join.end]) |input| role = joined(role, sourceRole(row, input.value));
                    row.joins[join_id.index()] = role;
                }
                row.started = true;
            }
            const body = f.instsOf(block);
            if (self.rows.items[id.index()].instruction < body.len) {
                const inst = body[self.rows.items[id.index()].instruction];
                if (plan.omits(inst)) {
                    self.rows.items[id.index()].instruction += 1;
                    continue;
                }
                const tag = f.tagOf(inst);
                if (tag == .call or tag == .call_indirect) {
                    if (self.rows.items[id.index()].awaiting) |callee| {
                        std.debug.assert(self.rows.items[callee.index()].done);
                        self.rows.items[id.index()].instructions[inst.index()] = self.rows.items[callee.index()].result;
                        self.rows.items[id.index()].awaiting = null;
                    } else {
                        const args = if (tag == .call) f.callOf(inst).args else f.indirectCallOf(inst).args;
                        const roles = try self.gpa.alloc(Role, args.len);
                        for (args, roles) |arg, *role| role.* = self.rows.items[id.index()].instructions[arg.index()];
                        const callee = try self.intern(plan.targets[inst.index()], roles);
                        self.rows.items[id.index()].call_ids[inst.index()] = .at(self.calls.items.len);
                        try self.calls.append(self.gpa, .{ .caller = id, .instruction = inst, .callee = callee });
                        if (!self.rows.items[callee.index()].done) {
                            self.rows.items[id.index()].awaiting = callee;
                            try stack.append(self.gpa, callee);
                            continue;
                        }
                        self.rows.items[id.index()].instructions[inst.index()] = self.rows.items[callee.index()].result;
                    }
                } else {
                    const row = &self.rows.items[id.index()];
                    row.instructions[inst.index()] = switch (tag) {
                        .constant, .function_addr, .store => .uniform,
                        .load => sourceRole(row, plan.loads[inst.index()].?),
                        .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => binary: {
                            const pair = f.binaryOf(inst);
                            break :binary joined(row.instructions[pair.lhs.index()], row.instructions[pair.rhs.index()]);
                        },
                        .neg, .float_extend, .float_truncate, .int_to_float, .float_to_int, .bit_cast => row.instructions[f.unaryOf(inst).index()],
                        .float_math => row.instructions[f.floatMathOf(inst).lhs.index()],
                        .check => row.instructions[f.checkOf(inst).value.index()],
                        .load_indirect => .varying,
                        else => unreachable,
                    };
                }
                stats.instruction_visits += 1;
                self.rows.items[id.index()].instruction += 1;
                continue;
            }
            const row = &self.rows.items[id.index()];
            const terminator = f.terminatorOf(block);
            const control = row.controls[block.index()];
            const edge_role = if (f.tagOf(terminator) == .branch) joined(control, row.instructions[f.branchOf(terminator).cond.index()]) else control;
            for (f.successorsOf(terminator)) |maybe| if (maybe) |next| {
                row.controls[next.index()] = joined(row.controls[next.index()], edge_role);
            };
            if (f.tagOf(terminator) == .ret) row.result = joined(row.result, joined(control, row.instructions[f.unaryOf(terminator).index()]));
            row.block += 1;
            row.instruction = 0;
            row.started = false;
            if (row.block == plan.blocks.len) {
                row.done = true;
                _ = stack.pop();
            }
        }
        return null;
    }
};

/// Inputs already pass MIR verification. One fixed selected-call evidence
/// snapshot serves the reachable union. No target policy or scalar fallback.
pub fn analyzeMany(parent: Allocator, module: *const mir.Module, requests: []const Request, known: KnownCalls) !Report {
    var arena = std.heap.ArenaAllocator.init(parent);
    errdefer arena.deinit();
    const gpa = arena.allocator();
    var stats: Stats = .{};
    if (requests.len == 0) return .{ .arena = arena, .outcome = .{ .refused = refusal(.unsupported_abi, .none, .none) } };
    var graph: Graph = .{ .gpa = gpa, .scratch = parent, .module = module, .known = known, .stats = &stats };
    for (requests, 0..) |request, ordinal| {
        const function = request.function;
        const failed: ?Refusal = if (function == .none or function.index() >= module.functions.len)
            refusal(.unsupported_abi, function, .none)
        else if (module.external[function.index()])
            refusal(.opaque_call, function, .none)
        else if (request.parameters.len != module.functionOf(function).param_count)
            refusal(.unsupported_abi, function, .none)
        else
            try graph.prove(function);
        if (failed) |answer| return .{ .arena = arena, .outcome = .{ .refused = answer }, .failed_request = .at(ordinal), .stats = stats };
    }
    var contexts: Contexts = .{ .gpa = gpa, .graph = &graph };
    const roots = try gpa.alloc(RecipeId, requests.len);
    for (requests, roots, 0..) |request, *root, ordinal| {
        root.* = try contexts.intern(request.function, request.parameters);
        if (try contexts.evaluate(root.*, &stats)) |answer|
            return .{ .arena = arena, .outcome = .{ .refused = answer }, .failed_request = .at(ordinal), .stats = stats };
    }
    const recipes = try gpa.alloc(Recipe, contexts.rows.items.len);
    for (contexts.rows.items, recipes) |row, *recipe| recipe.* = .{ .function = row.function, .plan = row.plan, .parameters = row.parameters, .instructions = row.instructions, .call_ids = row.call_ids, .block_controls = row.controls, .join_roles = row.joins, .result = row.result };
    stats.contexts = recipes.len;
    const plans = try graph.plans.toOwnedSlice(gpa);
    const calls = try contexts.calls.toOwnedSlice(gpa);
    // Complete all allocations before moving the arena's owning state.
    return .{ .arena = arena, .outcome = .{ .accepted = roots[0] }, .roots = roots, .plans = plans, .recipes = recipes, .calls = calls, .stats = stats };
}
pub fn analyze(parent: Allocator, module: *const mir.Module, function: mir.FunctionId, parameters: []const Role, known: KnownCalls) !Report {
    return analyzeMany(parent, module, &.{.{ .function = function, .parameters = parameters }}, known);
}

test "a static gather omits only its private byte scale" {
    const Harness = @import("../mir/verify.zig").Harness;
    const span = @import("../support/span.zig").Span.empty;
    const Consumer = enum { address_only, shared_load, successor_load, sibling_load, second_address, address_argument, arithmetic, terminator };
    for (std.enums.values(Consumer)) |consumer| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var builder = mir.Mir.Builder.init(gpa);
        defer builder.deinit();
        builder.return_type = if (consumer == .terminator) .u64 else .f32;
        builder.param_count = 1;
        const entry = try builder.addBlock();
        const block = if (consumer == .sibling_load) try builder.addBlock() else entry;
        const parameter = try builder.addLocal(.u64, .value);
        const index = try builder.addInst(block, .{ .tag = .load, .ty = .u64, .span = span, .data = .{ .local = parameter } });
        const base = try builder.addInst(block, .{ .tag = .static_addr, .ty = Harness.float_pair, .result_role = .managed_address, .span = span, .data = .{ .static = 0 } });
        const count = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = span, .data = .{ .constant = 2 } });
        const within = try builder.addInst(block, .{ .tag = .cmp_lt, .ty = .bool_, .span = span, .data = .{ .binary = .{ .lhs = index, .rhs = count } } });
        _ = try builder.addInst(block, .{ .tag = .check, .ty = .bool_, .span = span, .data = .{ .check = .{ .kind = .index_out_of_bounds, .value = within } } });
        const width = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = span, .data = .{ .constant = 4 } });
        const scale = try builder.addInst(block, .{ .tag = .mul, .ty = .u64, .span = span, .data = .{ .binary = .{ .lhs = index, .rhs = width } } });
        const address = try builder.addInst(block, .{ .tag = .field_addr, .ty = .f32, .result_role = .managed_address, .span = span, .data = .{ .field = .{ .base = base, .offset = scale } } });
        const element = try builder.addInst(block, .{ .tag = .load_indirect, .ty = .f32, .span = span, .data = .{ .unary = address } });
        const consumer_block = if (consumer == .successor_load) blk: {
            const next = try builder.addBlock();
            _ = try builder.setTerminator(block, .{ .tag = .jump, .ty = .unit, .span = span, .data = .{ .target = next } });
            break :blk next;
        } else if (consumer == .sibling_load) blk: {
            const sibling = try builder.addBlock();
            const condition = try builder.addInst(entry, .{ .tag = .constant, .ty = .bool_, .span = span, .data = .{ .constant = 1 } });
            _ = try builder.setTerminator(entry, .{ .tag = .branch, .ty = .unit, .span = span, .data = .{ .branch = .{ .cond = condition, .then_block = block, .else_block = sibling } } });
            _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = element } });
            break :blk sibling;
        } else block;
        var shared: ?mir.InstId = null;
        const result = switch (consumer) {
            .address_only => element,
            .shared_load, .successor_load, .sibling_load => blk: {
                const second = try builder.addInst(consumer_block, .{ .tag = .load_indirect, .ty = .f32, .span = span, .data = .{ .unary = address } });
                shared = second;
                if (consumer == .sibling_load) break :blk second;
                break :blk try builder.addInst(consumer_block, .{ .tag = .add, .ty = .f32, .span = span, .data = .{ .binary = .{ .lhs = element, .rhs = second } } });
            },
            .address_argument => blk: {
                _ = try builder.addCall(consumer_block, .value, .f32, span, .at(0), &.{address});
                break :blk element;
            },
            .terminator => scale,
            .second_address => blk: {
                const other = try builder.addInst(block, .{ .tag = .field_addr, .ty = .f32, .result_role = .managed_address, .span = span, .data = .{ .field = .{ .base = base, .offset = scale } } });
                const second = try builder.addInst(block, .{ .tag = .load_indirect, .ty = .f32, .span = span, .data = .{ .unary = other } });
                break :blk try builder.addInst(block, .{ .tag = .add, .ty = .f32, .span = span, .data = .{ .binary = .{ .lhs = element, .rhs = second } } });
            },
            .arithmetic => blk: {
                const converted = try builder.addInst(block, .{ .tag = .int_to_float, .ty = .f32, .span = span, .data = .{ .unary = scale } });
                break :blk try builder.addInst(block, .{ .tag = .add, .ty = .f32, .span = span, .data = .{ .binary = .{ .lhs = element, .rhs = converted } } });
            },
        };
        _ = try builder.setTerminator(consumer_block, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = result } });
        const functions = try gpa.alloc(mir.Mir, 1);
        functions[0] = try builder.finish(entry, .none);
        var harness = try Harness.initShaped(gpa, functions, &.{});
        defer harness.deinit();
        harness.module.statics = try gpa.dupe(mir.Static, &.{.{ .ty = Harness.float_pair, .parts = &.{} }});
        var flow = try control_flow.analyze(gpa, &functions[0]);
        defer flow.deinit(gpa);
        const proof = try proveStaticReads(gpa, gpa, &harness.module, &functions[0], flow.reversePostorder(), &flow);
        const raw_address = consumer == .address_argument or consumer == .sibling_load;
        try std.testing.expect(proof.loads[element.index()] != null);
        if (shared) |second| try std.testing.expectEqual(!raw_address, proof.loads[second.index()] != null);
        try std.testing.expectEqual(!raw_address, proof.addresses[address.index()]);
        try std.testing.expectEqual(!raw_address and consumer != .second_address, proof.addresses[base.index()]);
        try std.testing.expectEqual(!raw_address and (consumer == .address_only or shared != null), proof.addresses[scale.index()]);
    }
}
