//! Explicit vector entry code for independently admitted source loop regions.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const control_flow = @import("../mir/control_flow.zig");
const index_loops = @import("../mir/index_loops.zig");
const regions = @import("lane_regions.zig");
const lanes = @import("lane_functions.zig");
const bulk = @import("bulk.zig");
const floating = @import("floating.zig");
const address_bounds = @import("address_bounds.zig");
const boolean_reduce = @import("boolean_reduce.zig");
const Allocator = std.mem.Allocator;
const TypeId = @import("../sema/types.zig").TypeId;

/// Call-scoped input: the immutable MIR and region reports outlive emission.
/// Target planning supplies the shape; this representation chooses no width.
pub const Selection = struct {
    function: mir.FunctionId,
    report: *const regions.Report,
    width: u32,
    or_packets: u32 = 1,
    stages: ?Stages = null,
    interleave_divergent: bool = false,
    scalar_affine: bool = false,
    packet_interleave: u32 = 1,
    exact_count: ?ExactCount = null,
    paired_reduction: vector.PairedReduction = .{},
};

/// Direct loads let each OR recurrence stay in a separate native packet.
/// More general contributions continue through the ordinary lane emitter.
fn streamingOrAccess(region: regions.Region) ?regions.Access {
    const fold = region.reduction orelse return null;
    if (region.accesses.len != 1) return null;
    const access = region.accesses[0];
    if (access.instruction != fold.contribution or access.origin != .readonly_parameter or
        access.writes or access.guarded or access.borrowed != null or access.indexed != null or
        access.firstBorrowedIndex(region.first, region.count) == null) return null;
    return access;
}

pub fn orPacketCount(selection: Selection, maximum: u32) u32 {
    const region = selection.report.outcome.accepted;
    if (streamingOrAccess(region) == null) return 1;
    // Bound the number of emitted loads and live values even if a target
    // advertises a larger interleave allowance.
    const available = @min(region.count / selection.width, maximum, 8);
    return if (available >= 8) 8 else if (available >= 4) 4 else if (available >= 2) 2 else 1;
}

fn packetUnrollCount(selection: *const Selection, packets: u64) u32 {
    const region = selection.report.outcome.accepted;
    if (selection.packet_interleave < 2 or packets < 2 or region.runtime_bound != null or
        region.conditional or region.requiresReplay() or selection.stages != null or
        region.calls.len != 0 or region.accesses.len < 2 or region.accesses.len > 4) return 1;

    // A few contiguous streams can use the target's packet interleave
    // allowance. Keep one destination to bound the live packet state.
    // Guarded and indexed accesses need separate cost estimates.
    var writes: usize = 0;
    for (region.accesses) |access| {
        if (access.stride != access.bytes or access.borrowed != null or
            access.indexed != null or access.guarded) return 1;
        if (access.writes) writes += 1;
    }
    if (writes != 1) return 1;
    return @intCast(@min(packets, selection.packet_interleave, std.math.maxInt(i32)));
}

pub fn canInterleaveDivergent(module: *const mir.Module, selection: Selection) bool {
    if (!supportsInterleaving(module, selection)) return false;
    const region = selection.report.outcome.accepted;
    if (selection.width > std.math.maxInt(u32) / 2 or selection.width < 2) return false;
    const group_width = selection.width * 2;
    if (region.count < group_width) return false;
    // A runtime bound supplies the packet count after the interval guard.
    // Its certified maximum cannot predict the scalar remainder.
    return region.runtime_bound != null or region.count % group_width < selection.width;
}

pub fn supportsInterleaving(module: *const mir.Module, selection: Selection) bool {
    const region = selection.report.outcome.accepted;
    if (selection.stages != null or region.conditional or
        !region.checked_calls or region.calls.len != 1) return false;
    const function = module.functionOf(selection.function);
    for (region.checked) |id| switch (function.tagOf(id)) {
        .float_to_int => {},
        .check => if (function.checkOf(id).kind != .index_out_of_bounds) return false,
        else => return false,
    };
    // Rollback can repeat the first packet if the second exhausts its
    // budget. Fresh writes stay private, and a borrowed destination reaches
    // paired execution only after the whole written interval is guarded.
    for (region.accesses) |access| {
        if (access.guarded) return false;
        if (access.borrowed != null) {
            if (!access.writes or access.origin != .mutable_parameter) return false;
        } else if (access.origin != (if (access.writes) regions.Access.Origin.fresh_local else .readonly_parameter)) return false;
    }
    const functions = selection.report.functions orelse return false;
    if (functions.roots.len != 1) return false;
    const root = functions.roots[0];
    return functions.recipes[root.index()].result == .varying and vector.canPairDivergent(module, &functions, root);
}

pub const ExactCount = struct {
    conversion: mir.InstId,
    range: floating.ExactCountRange,

    pub fn provesIndex(self: ExactCount, f: *const mir.Mir, region: regions.Region, check: mir.InstId) bool {
        const effect = f.checkOf(check);
        return effect.kind == .index_out_of_bounds and self.provesComparison(f, region, effect.value);
    }

    pub fn provesComparison(self: ExactCount, f: *const mir.Mir, region: regions.Region, id: mir.InstId) bool {
        const comparison = address_bounds.UnsignedLimit.fromComparison(f, id) orelse return false;
        const index = region.loads[comparison.operand.index()] orelse comparison.operand;
        return index == self.conversion and self.range.max < comparison.exclusive;
    }
};

pub fn exactCount(module: *const mir.Module, selection: Selection) ?ExactCount {
    if (!supportsInterleaving(module, selection)) return null;
    const region = selection.report.outcome.accepted;
    const call = region.calls[0];
    const f = module.functionOf(selection.function);
    var count_cast: ?mir.InstId = null;
    for (region.checked) |id| {
        if (f.tagOf(id) != .float_to_int) continue;
        if (count_cast != null) return null;
        count_cast = id;
    }
    const conversion = count_cast orelse return null;
    if (f.unaryOf(conversion) != call) return null;
    for (region.blocks) |block| for (f.instsOf(block)) |id| {
        if (id == conversion) continue;
        var scratch: [6]mir.InstId = undefined;
        const refs = f.operandRefs(id, &scratch);
        if (std.mem.indexOfScalar(mir.InstId, refs.fixed, call) != null or
            std.mem.indexOfScalar(mir.InstId, refs.args, call) != null) return null;
    };
    const functions = &selection.report.functions.?;
    const range = vector.pairedCountRange(module, functions, functions.roots[0]) orelse return null;
    if (!range.fitsInteger(f.typeOf(conversion))) return null;
    return .{ .conversion = conversion, .range = range };
}

pub const Stages = struct {
    leaf: lanes.RecipeId,
    count: u64,

    /// The existing composition proof may change the schedule of an
    /// admitted region when its only memory effects are elements updated
    /// by this composition. An independent source and destination would
    /// need a different first pass.
    pub fn plan(module: *const mir.Module, selection: Selection, chains: []const ?bulk.Chain) ?Stages {
        const region = selection.report.outcome.accepted;
        if (region.runtime_bound != null or region.conditional or region.requiresReplay()) return null;
        const root = recurrenceRoot(module, selection) orelse return null;
        const functions = &selection.report.functions.?;
        const chain = chains[functions.recipes[root.index()].function.index()] orelse return null;
        // Repeated sweeps add memory traffic. Restrict the initial policy to
        // deep compositions with enough packets to hide the leaf's latency.
        const packets = region.count / selection.width;
        if (chain.repetitions < 32 or packets < chain.repetitions) return null;
        var leaf = root;
        while (functions.recipes[leaf.index()].function != chain.leaf) {
            const recipe = functions.recipes[leaf.index()];
            const plan_row = functions.plans[recipe.plan.index()];
            const first_call = plan_row.selected_calls[0];
            leaf = functions.calls[recipe.call_ids[first_call.instruction.index()].?.index()].callee;
        }
        const recipe = functions.recipes[leaf.index()];
        if (recipe.parameters.len != 1 or recipe.parameters[0] != .varying or recipe.result != .varying) return null;
        return .{ .leaf = leaf, .count = chain.repetitions };
    }
};

fn snapshot(f: *const mir.Mir, region: regions.Region, start: mir.InstId) mir.InstId {
    var id = start;
    while (f.tagOf(id) == .load) id = region.loads[id.index()] orelse break;
    return id;
}

fn recurrenceRoot(module: *const mir.Module, selection: Selection) ?lanes.RecipeId {
    const region = selection.report.outcome.accepted;
    if (region.accesses.len != 2 or region.calls.len != 1) return null;
    const read, const write = .{ region.accesses[0], region.accesses[1] };
    if (read.writes or !write.writes or read.origin != .fresh_local or write.origin != .fresh_local or
        read.storage != write.storage or read.offset != write.offset or read.stride != write.stride or
        read.bytes != write.bytes) return null;
    const f = module.functionOf(selection.function);
    const call = region.calls[0];
    if (snapshot(f, region, f.binaryOf(write.instruction).rhs) != call) return null;
    const args = if (f.tagOf(call) == .call) f.callOf(call).args else f.indirectCallOf(call).args;
    if (args.len != 1 or snapshot(f, region, args[0]) != read.instruction) return null;
    const functions = selection.report.functions orelse return null;
    const root = functions.roots[0];
    const recipe = functions.recipes[root.index()];
    if (recipe.parameters.len != 1 or recipe.parameters[0] != .varying or recipe.result != .varying) return null;
    return root;
}

/// Sparse module index, constructed once rather than scanning every requested
/// region for every function. Linked rows preserve each function's input order.
pub const Index = struct {
    const Entry = struct { function: mir.FunctionId, block: mir.BlockId };
    selections: []const Selection,
    entries: std.AutoHashMapUnmanaged(Entry, usize) = .empty,
    headers: std.AutoHashMapUnmanaged(Entry, usize) = .empty,
    returned_arrays: std.AutoHashMapUnmanaged(mir.FunctionId, ReturnedArray) = .empty,
    duplicate: ?usize = null,
    first: std.AutoHashMapUnmanaged(mir.FunctionId, usize) = .empty,
    next: []?usize = &.{},
    pub fn init(gpa: Allocator, selections: []const Selection) Allocator.Error!Index {
        var index: Index = .{ .selections = selections };
        errdefer index.deinit(gpa);
        index.next = try gpa.alloc(?usize, selections.len);
        @memset(index.next, null);
        var i = selections.len;
        while (i != 0) {
            i -= 1;
            const slot = try index.first.getOrPut(gpa, selections[i].function);
            if (slot.found_existing) index.next[i] = slot.value_ptr.*;
            slot.value_ptr.* = i;
            if (selections[i].report.outcome == .accepted) {
                if (selections[i].report.outcome.accepted.entry) |entry| {
                    const held = try index.entries.getOrPut(gpa, .{ .function = selections[i].function, .block = entry });
                    if (held.found_existing) index.duplicate = i;
                    held.value_ptr.* = i;
                }
                const held = try index.headers.getOrPut(gpa, .{ .function = selections[i].function, .block = selections[i].report.outcome.accepted.header });
                if (held.found_existing) index.duplicate = i;
                held.value_ptr.* = i;
            }
        }
        return index;
    }
    /// Compute each producer's information once for both its definition
    /// and every call site that can supply the caller's destination.
    pub fn planReturnedArrays(self: *Index, gpa: Allocator, module: *const mir.Module) !void {
        var initializers: InitializerProofs = .empty;
        defer initializers.deinit(gpa);
        var owners = self.first.keyIterator();
        while (owners.next()) |owner| {
            if (try returnedArraySlot(gpa, module, owner.*, self, &initializers)) |proof|
                try self.returned_arrays.put(gpa, owner.*, proof);
        }
    }

    pub fn deinit(self: *Index, gpa: Allocator) void {
        self.returned_arrays.deinit(gpa);
        self.first.deinit(gpa);
        self.entries.deinit(gpa);
        self.headers.deinit(gpa);
        gpa.free(self.next);
        self.* = undefined;
    }
    pub const Iterator = struct {
        index: *const Index,
        row: ?usize,
        pub fn next(self: *Iterator) ?*const Selection {
            const row = self.row orelse return null;
            self.row = self.index.next[row];
            return &self.index.selections[row];
        }
    };
    pub fn handles(self: *const Index, function: mir.FunctionId, header: mir.BlockId) bool {
        return self.headers.contains(.{ .function = function, .block = header });
    }
    pub fn at(self: *const Index, function: mir.FunctionId, block: mir.BlockId) ?*const Selection {
        const row = self.entries.get(.{ .function = function, .block = block }) orelse return null;
        return &self.selections[row];
    }
    pub fn of(self: *const Index, function: mir.FunctionId) Iterator {
        return .{ .index = self, .row = self.first.get(function) };
    }
};

/// Bind a private, completely overwritten numerical result to its ABI
/// destination. Returning early, observable addresses, and ordered replay
/// all keep the ordinary result slot and its final copy.
pub const ReturnedArray = struct {
    slot: mir.LocalId,
    direct: bool = false,
    initializer: ?struct { call: mir.InstId, transfer: mir.InstId } = null,
};

fn returnedArraySlot(gpa: Allocator, module: *const mir.Module, function: mir.FunctionId, index: *const Index, initializers: *InitializerProofs) Allocator.Error!?ReturnedArray {
    var selections = index.of(function);
    if (selections.row == null or module.exportedNameOf(function) != null) return null;
    const f = module.functionOf(function);
    if (module.types.get(f.return_type) != .array) return null;
    var local: ?mir.LocalId = null;
    for (0..f.blocks.len) |raw_block| {
        const terminal = f.terminatorOf(.at(@intCast(raw_block)));
        if (f.tagOf(terminal) != .ret) continue;
        const value = f.unaryOf(terminal);
        if (f.tagOf(value) != .addr_of) return null;
        const slot = f.localOf(value);
        if (slot.index() < f.param_count or f.slotRoleOf(slot) != .value or f.locals[slot.index()] != f.return_type) return null;
        if (local != null and local.? != slot) return null;
        local = slot;
    }
    const result = local orelse return null;
    var coverage: ?struct { region: regions.Region, write: regions.Access } = null;
    while (selections.next()) |selection| {
        const region = selection.report.outcome.accepted;
        if (region.entry == null or region.first != 0 or region.runtime_bound != null or region.conditional or
            region.requiresReplay() or region.count == 0 or selection.stages != null) continue;
        for (region.accesses) |access| {
            if (access.borrowed != null or access.indexed != null or access.guarded) return null;
            if (!access.writes) continue;
            if (access.storage != result or coverage != null or access.origin != .fresh_local or access.offset != 0 or
                access.bytes == 0 or access.stride != access.bytes or access.extent % access.bytes != 0 or
                region.count != access.extent / access.bytes) return null;
            coverage = .{ .region = region, .write = access };
        }
    }
    const whole = coverage orelse return null;
    var destination: ReturnedArray = .{ .slot = result };
    var flow = try control_flow.analyze(gpa, f);
    defer flow.deinit(gpa);
    if (!flow.dominates(whole.region.header, whole.region.exit)) return null;
    for (flow.reversePostorder()) |block| {
        const term = f.terminatorOf(block);
        if (f.tagOf(term) == .ret and !flow.dominates(whole.region.exit, block)) return null;
        for (f.instsOf(block)) |id| {
            if (f.tagOf(id) == .load and f.localOf(id) == result) return null;
            var storage: [6]mir.InstId = undefined;
            const refs = f.operandRefs(id, &storage);
            for (refs.fixed, 0..) |operand, ordinal| {
                if (!returnStorageOperand(f, operand, result, whole.write.address)) continue;
                if (ordinal == 0 and (id == whole.write.address or id == whole.write.instruction)) continue;
                if (ordinal == 1 and f.tagOf(operand) == .call and f.callOf(operand).initializes == id) continue;
                // A fresh initialization transfer already passes its address
                // through the internal result ABI, preserving eval order.
                if (ordinal == 0 and block == whole.region.entry.? and f.tagOf(id) == .move_value) {
                    const init = f.binaryOf(id).rhs;
                    if (f.tagOf(init) == .call and f.callOf(init).initializes == id and
                        !module.isExternal(f.callOf(init).func))
                    {
                        if (destination.initializer == null) {
                            const callee = f.callOf(init).func;
                            const proof = try initializers.getOrPut(gpa, callee);
                            if (!proof.found_existing) proof.value_ptr.* = try InitializerEffect.prove(gpa, module, callee);
                            if (proof.value_ptr.* != null)
                                destination.initializer = .{ .call = init, .transfer = id };
                        }
                        continue;
                    }
                }
                return null;
            }
            for (refs.args) |operand| if (returnStorageOperand(f, operand, result, whole.write.address)) return null;
        }
    }
    destination.direct = try transparentProducer(gpa, module, function, index, whole.region, destination, &flow);
    return destination;
}

fn returnStorageOperand(f: *const mir.Mir, operand: mir.InstId, result: mir.LocalId, projection: mir.InstId) bool {
    if (operand == .none) return false;
    return operand == projection or switch (f.tagOf(operand)) {
        .addr_of => f.localOf(operand) == result,
        .call => f.callInitializationSlot(operand) == result,
        else => false,
    };
}

const InitializerProofs = std.AutoHashMapUnmanaged(mir.FunctionId, ?InitializerEffect);

/// A removable call returns after executing only non-failing operations
/// on scalar values and its own frame. The callee proof is independent of
/// which caller's initializer uses it.
const InitializerEffect = union(enum) {
    acyclic,
    counted: mir.IndexLoopId,

    fn prove(gpa: Allocator, module: *const mir.Module, target: mir.FunctionId) Allocator.Error!?InitializerEffect {
        const f = module.functionOf(target);
        for (0..f.param_count) |i| {
            if (module.arrivesByAddress(f, i) or !lanes.scalarValue(f.locals[i])) return null;
        }
        var flow = try control_flow.analyze(gpa, f);
        defer flow.deinit(gpa);
        var proof: InitializerEffect = .acyclic;
        for (flow.reversePostorder()) |block| {
            const terminal = f.terminatorOf(block);
            switch (f.tagOf(terminal)) {
                .branch, .jump, .ret => {},
                else => return null,
            }
            for (f.successorsOf(terminal)) |maybe| {
                const successor = maybe orelse continue;
                if (!flow.isBackwardEdge(block, successor)) continue;
                // MIR verification proves a private counter initialized on
                // entry and advanced by one on this very edge, with a
                // constant limit. Any other cycle could delay observable work.
                if (proof != .acyclic or f.index_loops.len != 1) return null;
                const loop = f.index_loops[0];
                if (successor != loop.header or !index_loops.entersHeaderAfterWrite(f, block, loop.header, loop.step)) return null;
                proof = .{ .counted = .at(0) };
            }
            for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
                .constant, .load, .store, .addr_of, .field_addr, .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .neg, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge, .bit_cast => {},
                .load_indirect => if (address_bounds.privateProjectedValueSlot(f, f.unaryOf(id)) == null) return null,
                .store_indirect => if (address_bounds.privateProjectedValueSlot(f, f.binaryOf(id).lhs) == null) return null,
                else => return null,
            };
        }
        return proof;
    }
};

pub const BorrowedCopy = struct {
    source: regions.Access,
    destination: regions.Access,
    destination_first_byte: u64,
    entry: mir.BlockId,
    header: mir.BlockId,
    exit: mir.BlockId,
    count: u64,
    runtime_bound: ?@import("lane_induction.zig").RuntimeBound,
    producer: mir.InstId,
    direct: bool = false,
};

/// Recognize a finished numerical array whose consumer has no observable
/// operation except copying the selected prefix into a checked borrowed view.
pub fn borrowedCopy(gpa: Allocator, module: *const mir.Module, function: mir.FunctionId, index: *const Index) Allocator.Error!?BorrowedCopy {
    const f = module.functionOf(function);
    if (f.return_type != .unit or index.first.count() == 0) return null;
    for (f.insts.items(.tag), 0..) |tag, i| {
        if (tag != .call) continue;
        const id = mir.InstId.at(@intCast(i));
        const call = f.callOf(id);
        if (call.initializes != .none and index.first.contains(call.func)) break;
    } else return null;
    var selections = index.of(function);
    while (selections.next()) |selection| {
        if (copyRegion(f, index, selection.report.outcome.accepted)) |plan|
            return withDirectDestination(module, f, index, plan);
    }
    if (index.first.contains(function)) return null;
    var flow = try @import("../mir/control_flow.zig").analyze(gpa, f);
    defer flow.deinit(gpa);
    const edge = flow.cycle_edge orelse return null;
    var report = try regions.analyze(gpa, module, function, &flow, .{ .header = edge.to, .latch = edge.from }, .{});
    defer report.deinit();
    if (report.outcome != .accepted) return null;
    const plan = copyRegion(f, index, report.outcome.accepted) orelse return null;
    return withDirectDestination(module, f, index, plan);
}

fn copyRegion(f: *const mir.Mir, index: *const Index, region: regions.Region) ?BorrowedCopy {
    const entry = region.entry orelse return null;
    if (region.first != 0 or region.count == 0 or region.conditional or
        region.requiresReplay() or region.calls.len != 0 or region.accesses.len != 2) return null;
    if (!unitContinuation(f, region.exit)) return null;
    const read, const write = if (region.accesses[0].writes)
        .{ region.accesses[1], region.accesses[0] }
    else
        .{ region.accesses[0], region.accesses[1] };
    if (read.writes or !write.writes or read.origin != .fresh_local or write.borrowed == null or
        read.borrowed != null or read.indexed != null or read.guarded or write.guarded or write.record_field or
        f.binaryOf(write.instruction).rhs != read.instruction or
        read.bytes != write.bytes or read.offset != 0 or read.stride != read.bytes or
        (f.typeOf(read.instruction).integerInfo() == null and !f.typeOf(read.instruction).isFloat())) return null;
    const first = write.firstBorrowedIndex(region.first, region.count) orelse return null;
    if (first + region.count > std.math.maxInt(u64) / write.bytes) return null;
    for (f.instsOf(entry)) |id| {
        if (f.tagOf(id) != .call or f.callInitializationSlot(id) != read.storage) continue;
        if (!index.first.contains(f.callOf(id).func)) return null;
        return .{
            .source = read,
            .destination = write,
            .destination_first_byte = first * write.bytes,
            .entry = entry,
            .header = region.header,
            .exit = region.exit,
            .count = region.count,
            .runtime_bound = region.runtime_bound,
            .producer = id,
        };
    }
    return null;
}

/// A complete direct write also needs a transparent producer and no
/// observable operation between the result and the original traversal.
fn withDirectDestination(module: *const mir.Module, caller: *const mir.Mir, index: *const Index, plan: BorrowedCopy) BorrowedCopy {
    var selected = plan;
    if (plan.runtime_bound != null or plan.destination.borrowed.?.shift != null or
        plan.source.bytes == 0 or plan.source.extent % plan.source.bytes != 0 or
        plan.count != plan.source.extent / plan.source.bytes) return selected;
    const call = caller.callOf(plan.producer);
    const output = index.returned_arrays.get(call.func) orelse return selected;
    if (!output.direct) return selected;
    var produced = false;
    for (caller.instsOf(plan.entry)) |id| {
        if (id == plan.producer) {
            produced = true;
            continue;
        }
        if (produced and id != call.initializes and !privateSetup(module, caller, id, plan.source.storage)) return selected;
    }
    selected.direct = true;
    return selected;
}

fn transparentProducer(gpa: Allocator, module: *const mir.Module, function: mir.FunctionId, index: *const Index, region: regions.Region, output: ReturnedArray, flow: *const control_flow.Facts) !bool {
    const producer = module.functionOf(function);
    const signature = module.types.get(producer.signature).callable;
    for (module.types.callableParams(signature), 0..) |parameter, i| {
        if (!module.arrivesByAddress(producer, i)) continue;
        if (parameter.convention != .read or module.types.get(producer.locals[i]) != .array) return false;
    }
    const selection = index.at(function, region.entry.?) orelse return false;
    if (selection.report.functions) |graph| {
        for (graph.plans) |body| if (body.may_iterate) return false;
    }
    const inside = try gpa.alloc(bool, producer.blockCount());
    defer gpa.free(inside);
    @memset(inside, false);
    for (region.blocks) |block| inside[block.index()] = true;
    for (flow.reversePostorder()) |block| {
        const terminator = producer.terminatorOf(block);
        for (producer.successorsOf(terminator)) |maybe| if (maybe) |successor| {
            if (flow.isBackwardEdge(block, successor) and
                (!inside[block.index()] or !inside[successor.index()])) return false;
        };
        if (inside[block.index()]) continue;
        if (producer.tagOf(terminator) != .jump and producer.tagOf(terminator) != .ret) return false;
        for (producer.instsOf(block)) |id| {
            if (output.initializer) |dead| if (id == dead.call or id == dead.transfer) continue;
            if (!privateSetup(module, producer, id, output.slot)) return false;
        }
    }
    return true;
}

/// Work outside the numerical traversal may initialize private iterator
/// state. A write to the completed array would change the copied result.
fn privateSetup(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId, result: mir.LocalId) bool {
    return switch (f.tagOf(id)) {
        .constant, .addr_of, .field_addr => true,
        .store_indirect, .move_value, .copy_value => blk: {
            const destination = address_bounds.privateProjectedValueSlot(f, f.binaryOf(id).lhs) orelse break :blk false;
            break :blk destination != result;
        },
        .check => @import("state_intervals.zig").safeConstantCheck(f, id),
        .call => blk: {
            if (f.callInitializationSlot(id) == result) break :blk false;
            const callee = f.callOf(id).func;
            if (module.isExternal(callee)) break :blk false;
            const body = module.functionOf(callee);
            // An identity transfer of its first argument may construct the
            // iterator's private initial state. No runtime work is skipped.
            if (body.blocks.len != 1 or body.param_count != 1 or body.instsOf(body.entry).len != 1) break :blk false;
            const exit = body.terminatorOf(body.entry);
            if (body.tagOf(exit) != .ret) break :blk false;
            const value = body.unaryOf(exit);
            break :blk body.tagOf(value) == .addr_of and body.localOf(value).index() == 0;
        },
        else => false,
    };
}

fn unitContinuation(f: *const mir.Mir, start: mir.BlockId) bool {
    var block = start;
    for (0..f.blocks.len) |_| {
        for (f.instsOf(block)) |id| if (f.tagOf(id) != .constant) return false;
        const terminator = f.terminatorOf(block);
        switch (f.tagOf(terminator)) {
            .ret => return f.tagOf(f.unaryOf(terminator)) == .constant and f.typeOf(f.unaryOf(terminator)) == .unit,
            .jump => block = f.targetOf(terminator),
            else => return false,
        }
    }
    return false;
}

pub fn emitBorrowedDestination(gpa: Allocator, emitter: anytype, plan: BorrowedCopy) (Allocator.Error || std.Io.Writer.Error)![]const u8 {
    const w = emitter.w;
    const f = emitter.mir;
    const module = emitter.module;
    const n: u32 = @intCast(f.blockCount());
    const id = plan.destination.instruction.index();
    var temporary: u64 = 0;
    var operations: vector.Operations = .{ .w = w, .width = 1, .temporary = &temporary, .prefix = .at(n) };
    const count = (try guardedIncomingCount(gpa, null, &operations, &.{plan.destination}, 0, plan.count, null, n)).?;
    try w.print(
        \\    %direct_first = arith.constant {d} : i64
        \\    %direct_target = llvm.getelementptr %l{d}_slice_base{d}[%direct_first] : (!llvm.ptr, i64) -> !llvm.ptr, i8
        \\    %direct_base = llvm.ptrtoint %direct_target : !llvm.ptr to i64
        \\    %direct_alignment = arith.constant {d} : i64
        \\    %direct_low = arith.andi %direct_base, %direct_alignment : i64
        \\    %direct_zero = arith.constant 0 : i64
        \\    %direct_aligned = arith.cmpi eq, %direct_low, %direct_zero : i64
        \\    %direct_bounded = arith.cmpi ne, {s}, %direct_zero : i64
        \\    %direct_valid = arith.andi %direct_bounded, %direct_aligned : i1
        \\
    , .{ plan.destination_first_byte, n, id, module.layoutOf(f.typeOf(plan.producer)).alignment - 1, count.text() });
    var condition = vector.Value.named("%direct_valid", .{}, .bool_, .uniform);
    const output = ByteRange{
        .start = vector.Value.named("%direct_base", .{}, .u64, .uniform),
        .size = try guardConstant(&operations, plan.source.extent),
    };
    const call = f.callOf(plan.producer);
    const callee = module.functionOf(call.func);
    for (call.args, 0..) |arg, i| {
        if (!module.arrivesByAddress(callee, i)) continue;
        const address = operations.fresh(.u64, .uniform);
        try w.print("    {s} = llvm.ptrtoint ", .{address.text()});
        try emitter.writeValue(arg);
        try w.writeAll(" : !llvm.ptr to i64\n");
        const disjoint = try guardDisjoint(&operations, output, .{
            .start = address,
            .size = try guardConstant(&operations, module.layoutOfStorage(callee.slotStorageOf(.at(@intCast(i)))).size),
        });
        condition = try joinGuard(&operations, condition, disjoint);
    }
    try w.print("    cf.cond_br {s}, ^direct_result, ^private_result\n  ^direct_result:\n", .{condition.text()});
    return "%direct_target";
}

fn runtimeBoundValue(bound: @import("lane_induction.zig").RuntimeBound) vector.Value {
    return switch (bound) {
        .parameter => |parameter| vector.Value.named("%a{d}", .{parameter.index()}, .u64, .uniform),
        .preheader_value => |value| vector.Value.named("%v{d}", .{value.index()}, .u64, .uniform),
    };
}

pub fn emitBorrowedCopy(gpa: Allocator, w: *std.Io.Writer, plan: BorrowedCopy) (Allocator.Error || std.Io.Writer.Error)!void {
    const n = plan.header.index();
    const id = plan.destination.instruction.index();
    var temporary: u64 = 0;
    var operations: vector.Operations = .{ .w = w, .width = 1, .temporary = &temporary, .prefix = plan.header };
    const runtime: ?IterationInterval = if (plan.runtime_bound) |bound| interval: {
        const count = runtimeBoundValue(bound);
        break :interval .{ .end = count, .count = count };
    } else null;
    const elements = (try guardedIncomingCount(gpa, null, &operations, &.{plan.destination}, 0, plan.count, runtime, n)).?;
    try w.print(
        \\    %copy_empty{0d} = arith.constant 0 : i64
        \\    %copy_nonempty{0d} = arith.cmpi ne, {1s}, %copy_empty{0d} : i64
        \\    cf.cond_br %copy_nonempty{0d}, ^copy_view{0d}, ^b{0d}
        \\  ^copy_view{0d}:
        \\    %copy_stride{0d} = arith.constant {2d} : i64
        \\    %copied_bytes{0d} = arith.muli {1s}, %copy_stride{0d} : i64
        \\    %copy_first{0d} = arith.constant {3d} : i64
        \\    %copy_target{0d} = llvm.getelementptr %l{0d}_slice_base{4d}[%copy_first{0d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8
        \\    "llvm.intr.memcpy"(%copy_target{0d}, %s{5d}, %copied_bytes{0d}) <{{isVolatile = false}}> : (!llvm.ptr, !llvm.ptr, i64) -> ()
        \\    cf.br ^b{6d}
        \\
    , .{ n, elements.text(), plan.destination.bytes, plan.destination_first_byte, id, plan.source.storage.index(), plan.exit.index() });
}

pub const Invalid = struct { row: usize, reason: enum { duplicate, shape, source, entry, access, helper } };

/// Validates the emission capability before any selected function is written.
/// This consumes memory/loop proofs; it does not infer independence from cost.
pub fn invalid(module: *const mir.Module, index: *const Index) ?Invalid {
    if (index.duplicate) |row| return .{ .row = row, .reason = .duplicate };
    for (index.selections, 0..) |selection, row| {
        if (selection.width < 2 or !std.math.isPowerOfTwo(selection.width)) return .{ .row = row, .reason = .shape };
        if (selection.function.index() >= module.functions.len or selection.report.function != selection.function or selection.report.outcome != .accepted) return .{ .row = row, .reason = .source };
        const region = selection.report.outcome.accepted;
        if (region.requiresReplay() and selection.stages != null) return .{ .row = row, .reason = .shape };
        const f = module.functionOf(selection.function);
        if (region.entry == null or region.entry.?.index() >= f.blocks.len or region.header.index() >= f.blocks.len or region.roles.len != f.insts.len or region.loads.len != f.insts.len) return .{ .row = row, .reason = .entry };
        const jump = f.terminatorOf(region.entry.?);
        if (f.tagOf(jump) != .jump or f.targetOf(jump) != region.header) return .{ .row = row, .reason = .entry };
        if (region.state_counter) |state| {
            if (state.local.index() >= f.locals.len or f.locals[state.local.index()] != state.root_type or state.ty != .u64 or f.slotRoleOf(state.local) != .value or @as(u64, state.offset) + 8 > module.layoutOf(state.root_type).size) return .{ .row = row, .reason = .entry };
        } else if (region.counter == null) return .{ .row = row, .reason = .entry };
        if (region.runtime_bound) |bound| {
            const proof = selection.report.induction orelse return .{ .row = row, .reason = .entry };
            if (proof.outcome != .accepted or proof.outcome.accepted.limit != .runtime or
                !std.meta.eql(proof.outcome.accepted.limit.runtime, bound) or selection.stages != null)
                return .{ .row = row, .reason = .shape };
            const certified = proof.outcome.accepted;
            switch (bound) {
                .parameter => |parameter| if (parameter.index() >= f.param_count or
                    f.locals[parameter.index()] != .u64 or f.slotRoleOf(parameter) != .value)
                    return .{ .row = row, .reason = .shape },
                .preheader_value => |value| if (certified.preheader != region.entry.? or
                    value.index() >= f.insts.len or f.typeOf(value) != .u64 or f.resultRoleOf(value) != .value or
                    std.mem.indexOfScalar(mir.InstId, f.instsOf(region.entry.?), value) == null)
                    return .{ .row = row, .reason = .shape },
            }
            const maximum = certified.runtime_max orelse return .{ .row = row, .reason = .shape };
            if (certified.first != region.first or maximum < region.first or maximum - region.first != region.count)
                return .{ .row = row, .reason = .shape };
        }
        // A target plan cannot replace nontrivial explicit SIMD with an
        // all-scalar cleanup merely because it chose an over-wide shape.
        if (region.count >= 2 and selection.width > region.count) return .{ .row = row, .reason = .shape };
        for (region.accesses) |access| {
            if (access.guarded and !region.conditional) return .{ .row = row, .reason = .access };
            if (access.instruction.index() >= f.insts.len or access.address.index() >= f.insts.len or access.storage.index() >= f.locals.len) return .{ .row = row, .reason = .access };
            if (access.borrowed) |fields| {
                const size = module.layoutOfStorage(f.slotStorageOf(access.storage)).size;
                if (access.origin != (if (access.writes) regions.Access.Origin.mutable_parameter else .readonly_parameter) or access.guarded or
                    selection.stages != null or access.firstBorrowedIndex(region.first, region.count) == null or
                    module.layoutOf(f.typeOf(access.instruction)).size != access.bytes or !lanes.scalarValue(f.typeOf(access.instruction)) or
                    access.storage.index() >= f.param_count or size < 8 or fields.descriptor_bytes != size or fields.base_offset > size - 8 or fields.length_offset > size - 8 or
                    (fields.backing_extent_offset orelse 0) > size - 8 or
                    f.slotRoleOf(access.storage) != .managed_address) return .{ .row = row, .reason = .access };
                if (access.record_field) {
                    if (!selection.report.matchesBorrowedRecord(region, module, f, access)) return .{ .row = row, .reason = .access };
                } else if (access.borrowed_field_offset != null or access.stride != access.bytes or f.tagOf(access.address) != .storage_addr)
                    return .{ .row = row, .reason = .access };
                if (fields.shift) |shift| {
                    if (shift.index() >= f.param_count or f.locals[shift.index()] != .u64 or f.slotRoleOf(shift) != .value)
                        return .{ .row = row, .reason = .access };
                }
                if (access.writes) {
                    if (f.tagOf(access.instruction) != .store_indirect or f.binaryOf(access.instruction).lhs != access.address) return .{ .row = row, .reason = .access };
                } else if (f.tagOf(access.instruction) != .load_indirect or f.unaryOf(access.instruction) != access.address) return .{ .row = row, .reason = .access };
                continue;
            }
            if (access.record_field) {
                const field = regions.fixedRecordField(module, f, access.address) orelse return .{ .row = row, .reason = .access };
                if (access.storage != field.storage or access.stride != field.stride or
                    access.record_column != field.column or
                    access.origin != .mutable_parameter or access.indexed != null or
                    f.typeOf(access.instruction) != f.typeOf(access.address) or
                    access.bytes != module.layoutOf(f.typeOf(access.instruction)).size or
                    access.extent != module.layoutOfStorage(f.slotStorageOf(access.storage)).size or
                    !selection.report.matchesRecordOffset(region, field, access))
                    return .{ .row = row, .reason = .access };
                if (access.writes) {
                    if (f.tagOf(access.instruction) != .store_indirect or f.binaryOf(access.instruction).lhs != access.address) return .{ .row = row, .reason = .access };
                } else if (f.tagOf(access.instruction) != .load_indirect or f.unaryOf(access.instruction) != access.address) return .{ .row = row, .reason = .access };
                continue;
            }
            const storage_type = module.types.get(f.locals[access.storage.index()]);
            if (storage_type != .array or storage_type.array.element != f.typeOf(access.instruction)) return .{ .row = row, .reason = .access };
            const uniform = access.uniformRead(f);
            if (access.indexed) |indexed| {
                if (access.checkedIndex(f) == null or indexed.checked_ordinal >= region.checked.len or
                    region.checked[indexed.checked_ordinal] != indexed.check or selection.stages != null)
                    return .{ .row = row, .reason = .access };
            }
            if ((access.stride != access.bytes and !uniform and access.indexed == null) or access.bytes == 0 or @rem(access.offset, @as(i128, access.bytes)) != 0 or !lanes.scalarValue(f.typeOf(access.instruction))) return .{ .row = row, .reason = .access };
            if (!access.writes and region.roles[access.instruction.index()] != null and
                region.roles[access.instruction.index()] != (if (uniform) @as(lanes.Role, .uniform) else .varying)) return .{ .row = row, .reason = .access };
            if (module.layoutOf(f.typeOf(access.instruction)).size != access.bytes or module.layoutOf(f.locals[access.storage.index()]).size != access.extent or module.layoutOf(f.locals[access.storage.index()]).alignment < access.bytes) return .{ .row = row, .reason = .access };
            if (f.tagOf(access.address) != .field_addr) return .{ .row = row, .reason = .access };
            const projection = f.fieldAddrOf(access.address);
            if (f.tagOf(projection.base) != .addr_of and f.tagOf(projection.base) != .load) return .{ .row = row, .reason = .access };
            if (f.localOf(projection.base) != access.storage) return .{ .row = row, .reason = .access };
            if (regions.fixedArrayOrigin(module, f, projection.base, access.writes) != access.origin) return .{ .row = row, .reason = .access };
            if (access.writes) {
                if (f.tagOf(access.instruction) != .store_indirect or f.binaryOf(access.instruction).lhs != access.address) return .{ .row = row, .reason = .access };
            } else if (f.tagOf(access.instruction) != .load_indirect or f.unaryOf(access.instruction) != access.address) return .{ .row = row, .reason = .access };
        }
        if (region.reduction) |fold| {
            if (fold.local.index() >= f.locals.len or fold.contribution.index() >= f.insts.len or
                f.slotRoleOf(fold.local) != .value or !f.locals[fold.local.index()].isUnsignedInteger() or
                f.typeOf(fold.contribution) != f.locals[fold.local.index()] or region.roles[fold.contribution.index()] == null or
                region.conditional or region.requiresReplay() or selection.stages != null or selection.interleave_divergent)
                return .{ .row = row, .reason = .shape };
        }
        if (selection.report.functions) |*functions| {
            if (functions.outcome != .accepted or functions.roots.len != region.calls.len or @import("lane_vector.zig").unsupported(module, functions) != null) return .{ .row = row, .reason = .helper };
        } else if (region.calls.len != 0) return .{ .row = row, .reason = .helper };
        if (selection.or_packets != 1 and (region.reduction == null or orPacketCount(selection, selection.or_packets) != selection.or_packets))
            return .{ .row = row, .reason = .shape };
        if (selection.interleave_divergent and !canInterleaveDivergent(module, selection)) return .{ .row = row, .reason = .shape };
        if (selection.exact_count != null and !std.meta.eql(selection.exact_count, exactCount(module, selection))) return .{ .row = row, .reason = .shape };
    }
    return null;
}

pub fn emitClones(gpa: Allocator, writer: *std.Io.Writer, module: *const mir.Module, selection: *const Selection) (Allocator.Error || std.Io.Writer.Error)!void {
    if (selection.report.functions) |*functions| {
        const region = selection.report.outcome.accepted;
        const scope: vector.Namespace = .{ .function = selection.function, .header = region.header };
        const emitted = if (selection.interleave_divergent)
            vector.emitPairedScoped(gpa, writer, module, functions, functions.roots[0], selection.width, scope, selection.exact_count != null, selection.paired_reduction)
        else
            vector.emitScoped(gpa, writer, module, functions, selection.width, scope, region.requiresReplay());
        emitted catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.WriteFailed => return error.WriteFailed,
            error.InvalidShape, error.RefusedRecipe, error.UnsupportedRecipe => @panic("compiler defect: a preflighted loop lost its vector helper admission"),
        };
    }
}

const vector = @import("lane_vector.zig");

fn openPacketCommit(operations: *vector.Operations, header: u32, failed: vector.Value) std.Io.Writer.Error!void {
    var buffer: [40]u8 = undefined;
    try operations.w.print("    %l{d}_failed = vector.reduction <or>, {s} : {s} into i1\n", .{ header, failed.text(), operations.valueType(&buffer, failed) });
    try operations.w.print("    %l{0d}_valid = arith.xori %l{0d}_failed, %l{0d}_true : i1\n    scf.if %l{0d}_valid {{\n", .{header});
}

const StagedValue = struct {
    value: vector.Value,
    /// Null means every lane has a value.
    mask: ?vector.Value,
};

fn accessType(buffer: *[40]u8, width: ?u32, value: vector.Value, bytes: u64) std.Io.Writer.Error![]const u8 {
    var writer = std.Io.Writer.fixed(buffer);
    if (width) |lanes_per_packet| try writer.print("vector<{d}x", .{lanes_per_packet});
    try writer.print("{c}{d}", .{ if (value.ty.isFloat()) @as(u8, 'f') else 'i', bytes * 8 });
    if (width != null) try writer.writeByte('>');
    return writer.buffered();
}

fn loadIndexed(operations: *vector.Operations, access: regions.Access, header: u32, values: []const ?vector.Value, mask: ?vector.Value, result: vector.Value, storage_type: []const u8) vector.ComputationError!void {
    const indexed = access.indexed.?;
    const base = vector.Value.named("%l{d}_base{d}", .{ header, access.storage.index() }, .u64, .uniform);
    try vector.checkedGather(operations, base.text(), values[indexed.index.index()].?, values[indexed.check.index()].?, mask, result, access.bytes, access.indexedOffsetBits(), storage_type);
}

fn affineLaneAddress(w: *std.Io.Writer, header: u32, access: regions.Access, lane: usize) std.Io.Writer.Error!void {
    const id = access.instruction.index();
    try w.print("    %l{d}_lane_delta{d}_{d} = arith.constant {d} : i64\n", .{ header, id, lane, @as(i128, @intCast(lane)) * access.stride });
    try w.print("    %l{d}_lane_pointer{d}_{d} = llvm.getelementptr %l{d}_pointer{d}[%l{d}_lane_delta{d}_{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{
        header, id, lane, header, id, header, id, lane,
    });
}

fn loadAffinePacket(operations: *vector.Operations, header: u32, access: regions.Access, result: vector.Value, storage_type: []const u8) std.Io.Writer.Error!void {
    const id = access.instruction.index();
    var scalar_buffer: [40]u8 = undefined;
    const scalar_type = try accessType(&scalar_buffer, null, result, access.bytes);
    var assembled = operations.fresh(result.ty, .varying);
    try operations.w.print("    {s} = llvm.mlir.undef : {s}\n", .{ assembled.text(), storage_type });
    for (0..operations.width) |lane| {
        try affineLaneAddress(operations.w, header, access, lane);
        const element = operations.fresh(result.ty, .uniform);
        try operations.w.print("    {s} = llvm.load %l{d}_lane_pointer{d}_{d} {{alignment = {d} : i64}} : !llvm.ptr -> {s}\n", .{
            element.text(), header, id, lane, if (access.borrowed != null) @as(u64, 1) else access.bytes, scalar_type,
        });
        const combined = if (lane + 1 == operations.width) result else operations.fresh(result.ty, .varying);
        try operations.w.print("    {s} = vector.insert {s}, {s}[{d}] : {s} into {s}\n", .{
            combined.text(), element.text(), assembled.text(), lane, scalar_type, storage_type,
        });
        assembled = combined;
    }
}

pub fn adjacentStoreBase(f: *const mir.Mir, first: regions.Access, second: regions.Access) ?regions.Access {
    const ty = f.typeOf(first.instruction);
    if (!ty.isFloat() or ty != f.typeOf(second.instruction) or first.bytes != second.bytes) return null;
    const lower, const upper = if (first.offset < second.offset) .{ first, second } else .{ second, first };
    if (upper.offset - lower.offset != lower.bytes or
        @divFloor(lower.offset, lower.stride) != @divFloor(upper.offset, upper.stride)) return null;
    return lower;
}

pub fn groupsAdjacentStores(f: *const mir.Mir, region: regions.Region) bool {
    if (region.conditional or region.requiresReplay() or region.calls.len != 0 or region.accesses.len < 2) return false;
    const first = region.accesses[0];
    var previous: ?regions.Access = null;
    var pair = false;
    for (region.accesses) |access| {
        // These are verified scalar fields of one AoS record array.
        // Different offsets therefore name disjoint fields. Reads of staged
        // fields continue to use the packet's most recent written value.
        if (!access.record_field or access.record_column != null or access.storage != first.storage or
            access.stride != first.stride or access.stride == access.bytes or
            access.borrowed != null or access.guarded or access.indexed != null) return false;
        if (!access.writes) continue;
        if (previous) |prior| pair = pair or adjacentStoreBase(f, prior, access) != null;
        previous = access;
    }
    return pair;
}

fn storeAdjacentFields(w: *std.Io.Writer, header: u32, base: regions.Access, lower: vector.Value, upper: vector.Value, width: u32) std.Io.Writer.Error!void {
    var packet_buffer: [40]u8 = undefined;
    var pair_buffer: [40]u8 = undefined;
    const packet_type = try accessType(&packet_buffer, width, lower, base.bytes);
    const pair_type = try accessType(&pair_buffer, 2, lower, base.bytes);
    const id = base.instruction.index();
    for (0..width) |lane| {
        try affineLaneAddress(w, header, base, lane);
        try w.print("    %l{d}_lane_pair{d}_{d} = vector.shuffle {s}, {s} [{d}, {d}] : {s}, {s}\n", .{
            header, id, lane, lower.text(), upper.text(), lane, lane + width, packet_type, packet_type,
        });
        try w.print("    llvm.store %l{d}_lane_pair{d}_{d}, %l{d}_lane_pointer{d}_{d} {{alignment = {d} : i64}} : {s}, !llvm.ptr\n", .{
            header, id, lane, header, id, lane, base.bytes, pair_type,
        });
    }
}

fn storePacket(w: *std.Io.Writer, header: u32, access: regions.Access, stored: StagedValue, width: u32, mask_type: []const u8, scalar_affine: bool) std.Io.Writer.Error!void {
    var buffer: [40]u8 = undefined;
    const ty = try accessType(&buffer, width, stored.value, access.bytes);
    const alignment = if (access.borrowed != null) 1 else access.bytes;
    if (access.record_field and access.stride != access.bytes) {
        const id = access.instruction.index();
        if (scalar_affine) {
            std.debug.assert(stored.mask == null);
            var scalar_buffer: [40]u8 = undefined;
            const scalar_type = try accessType(&scalar_buffer, null, stored.value, access.bytes);
            for (0..width) |lane| {
                try affineLaneAddress(w, header, access, lane);
                try w.print("    %l{d}_lane_store{d}_{d} = vector.extract {s}[{d}] : {s} from {s}\n", .{
                    header, id, lane, stored.value.text(), lane, scalar_type, ty,
                });
                try w.print("    llvm.store %l{d}_lane_store{d}_{d}, %l{d}_lane_pointer{d}_{d} {{alignment = {d} : i64}} : {s}, !llvm.ptr\n", .{
                    header, id, lane, header, id, lane, alignment, scalar_type,
                });
            }
            return;
        }
        const mask = try stridedMask(w, header, id, stored.mask, mask_type);
        try w.print("    \"llvm.intr.masked.scatter\"({s}, %l{d}_pointers{d}, {s}) {{alignment = {d} : i32}} : ({s}, vector<{d}x!llvm.ptr>, {s}) -> ()\n", .{
            stored.value.text(), header, id, mask.text(), alignment, ty, width, mask_type,
        });
        return;
    }
    if (stored.mask) |mask| {
        try w.print("    llvm.intr.masked.store {s}, %l{d}_pointer{d}, {s} {{alignment = {d} : i32}} : {s}, {s} into !llvm.ptr\n", .{ stored.value.text(), header, access.instruction.index(), mask.text(), alignment, ty, mask_type });
    } else {
        try w.print("    llvm.store {s}, %l{d}_pointer{d} {{alignment = {d} : i64}} : {s}, !llvm.ptr\n", .{ stored.value.text(), header, access.instruction.index(), alignment, ty });
    }
}

fn stridedMask(w: *std.Io.Writer, header: u32, id: usize, mask: ?vector.Value, mask_type: []const u8) std.Io.Writer.Error!vector.Value {
    if (mask) |active| return active;
    const all = vector.Value.named("%l{d}_strided_live{d}", .{ header, id }, .bool_, .varying);
    try w.print("    {s} = arith.constant dense<true> : {s}\n", .{ all.text(), mask_type });
    return all;
}

fn selectStored(operations: *vector.Operations, mask: vector.Value, written: vector.Value, prior: vector.Value, storage_type: []const u8, mask_type: []const u8) std.Io.Writer.Error!vector.Value {
    var result = operations.fresh(written.ty, .varying);
    result.integer_bits = written.integer_bits;
    try operations.w.print("    {s} = arith.select {s}, {s}, {s} : {s}, {s}\n", .{ result.text(), mask.text(), written.text(), prior.text(), mask_type, storage_type });
    return result;
}

fn stageStore(gpa: Allocator, operations: *vector.Operations, cells: *std.AutoHashMapUnmanaged(regions.Access.Cell, StagedValue), cell: regions.Access.Cell, store: StagedValue, storage_type: []const u8, mask_type: []const u8) vector.ComputationError!void {
    const entry = try cells.getOrPut(gpa, cell);
    if (entry.found_existing and store.mask != null) {
        const prior = entry.value_ptr.*;
        entry.value_ptr.* = .{
            .value = try selectStored(operations, store.mask.?, store.value, prior.value, storage_type, mask_type),
            .mask = if (prior.mask) |mask| try vector.combineMask(operations, "ori", store.mask.?, mask) else null,
        };
    } else {
        entry.value_ptr.* = store;
    }
}

// The region proves that affine cells cannot overlap across iterations. Keep
// conditional writes to private cells in SSA until packet end when no check
// or call can observe settlement before then. Same-cell reads use forwarding.
fn canMergeStores(region: regions.Region) bool {
    if (!region.conditional or region.requiresReplay() or region.calls.len != 0) return false;
    for (region.accesses) |access| {
        if (access.writes and (access.origin != .fresh_local or access.borrowed != null or
            access.indexed != null or access.stride != access.bytes)) return false;
    }
    return true;
}

/// The guarded vector path may return directly when it covers every element
/// of a private mask and the scalar exit does nothing except reduce it.
fn returnedReduction(module: *const mir.Module, f: *const mir.Mir, selection: *const Selection, width: u32) ?boolean_reduce.Kind {
    const region = selection.report.outcome.accepted;
    if (region.first != 0 or region.runtime_bound != null or region.count % width != 0 or
        selection.stages != null or region.requiresReplay() or region.calls.len != 0 or f.return_type != .bool_) return null;

    var mask: ?mir.LocalId = null;
    for (region.accesses) |access| {
        if (!access.writes) continue;
        if (access.origin != .fresh_local or access.offset != 0 or access.stride != 1 or access.bytes != 1 or
            access.extent != region.count or f.typeOf(access.instruction) != .bool_) return null;
        if (mask) |prior| if (prior != access.storage) return null;
        mask = access.storage;
    }
    const storage = mask orelse return null;
    for (region.accesses) |access| if (!access.writes and access.storage == storage) return null;

    var exit = region.exit;
    if (f.instsOf(exit).len == 0 and f.tagOf(f.terminatorOf(exit)) == .jump)
        exit = f.successorsOf(f.terminatorOf(exit))[0].?;
    const ret = f.terminatorOf(exit);
    if (f.tagOf(ret) != .ret) return null;
    const result = f.unaryOf(ret);
    if (f.tagOf(result) != .call) return null;
    const call = f.callOf(result);
    if (call.args.len != 1) return null;
    const address = call.args[0];
    if (f.tagOf(address) != .addr_of or f.localOf(address) != storage) return null;
    var saw_call = false;
    for (f.instsOf(exit)) |id| {
        if (id == result) saw_call = true else if (id != address and f.tagOf(id) != .constant) return null;
    }
    if (!saw_call) return null;
    return boolean_reduce.kind(module, call.func);
}

fn foldStoredMask(operations: *vector.Operations, kind: boolean_reduce.Kind, header: u32, access: regions.Access, staged: StagedValue, all: ?vector.Value, mask_type: []const u8) vector.ComputationError!void {
    var storage_buffer: [40]u8 = undefined;
    const storage_type = try accessType(&storage_buffer, operations.width, staged.value, 1);
    const zero = operations.fresh(.bool_, .varying);
    const w = operations.w;
    try w.print("    {s} = arith.constant dense<0> : {s}\n", .{ zero.text(), storage_type });
    // Read the initial bytes only for lanes the packet leaves untouched.
    const bytes = if (staged.mask) |written| merged: {
        const uncovered = try vector.combineMask(operations, "xori", written, all.?);
        const prior = operations.fresh(.bool_, .varying);
        try w.print("    {s} = llvm.intr.masked.load %l{d}_pointer{d}, {s}, {s} {{alignment = 1 : i32}} : (!llvm.ptr, {s}, {s}) -> {s}\n", .{ prior.text(), header, access.instruction.index(), uncovered.text(), zero.text(), mask_type, storage_type, storage_type });
        break :merged try selectStored(operations, written, staged.value, prior, storage_type, mask_type);
    } else staged.value;
    const bits = operations.fresh(.bool_, .varying);
    var bits_buffer: [40]u8 = undefined;
    try w.print("    {s} = arith.cmpi ne, {s}, {s} : {s}\n", .{ bits.text(), bytes.text(), zero.text(), storage_type });
    const combine = if (kind == .all) "and" else "or";
    try w.print("    %l{d}_packet_fold = vector.reduction <{s}>, {s} : {s} into i1\n", .{ header, combine, bits.text(), operations.valueType(&bits_buffer, bits) });
    try w.print("    %l{0d}_next_fold = arith.{1s}i %l{0d}_fold, %l{0d}_packet_fold : i1\n", .{ header, combine });
}

/// An admitted loop can overwrite a private entry store before any read.
/// Replaying the first packet on failure still reaches the same first store
/// on every completing path. The MIR store continues to mark the new lifetime.
pub fn overwrittenEntryStore(f: *const mir.Mir, selection: *const Selection, block: mir.BlockId) ?mir.InstId {
    const region = selection.report.outcome.accepted;
    if (region.entry != block or region.first != 0 or region.runtime_bound != null or
        region.count < selection.width or selection.stages != null) return null;
    const counter = region.counter orelse return null;
    const instructions = f.instsOf(block);
    if (instructions.len < 3) return null;
    const reset = instructions[instructions.len - 1];
    const zero = instructions[instructions.len - 2];
    const store = instructions[instructions.len - 3];
    if (f.tagOf(reset) != .store or f.storeOf(reset).local != counter or f.storeOf(reset).value != zero or
        f.tagOf(zero) != .constant or f.constantOf(zero) != 0 or f.tagOf(store) != .store_indirect) return null;
    const address = f.binaryOf(store).lhs;
    if (f.tagOf(address) != .field_addr) return null;
    const field = f.fieldAddrOf(address);
    if (f.tagOf(field.base) != .addr_of or f.tagOf(field.offset) != .constant or f.constantOf(field.offset) != 0) return null;
    const local = f.localOf(field.base);
    var overwritten = false;
    for (region.accesses) |access| {
        if (access.storage != local) continue;
        if (access.origin != .fresh_local or !access.writes) return null;
        if (!access.guarded and access.offset == 0 and f.typeOf(access.instruction) == f.typeOf(store)) overwritten = true;
    }
    return if (overwritten) store else null;
}

fn bindUniforms(context: anytype, region: regions.Region, values: []?vector.Value, loaded_slots: []bool) std.Io.Writer.Error!void {
    const f = context.mir;
    const n = region.header.index();
    for (region.blocks) |body| for (f.instsOf(body)) |id| {
        if (f.tagOf(id) != .load or region.roles[id.index()] != .uniform or
            region.loads[id.index()] != null or !lanes.scalarValue(f.typeOf(id))) continue;
        const local = f.localOf(id);
        const uniform = vector.Value.named("%l{d}_uniform{d}", .{ n, local.index() }, f.typeOf(id), .uniform);
        if (!loaded_slots[local.index()]) {
            try context.loadLoopUniform(id, local, uniform.text());
            loaded_slots[local.index()] = true;
        }
        values[id.index()] = uniform;
    };
}

const IterationInterval = struct { end: vector.Value, count: vector.Value };
const ByteRange = struct { start: vector.Value, size: vector.Value };

fn guardConstant(operations: *vector.Operations, value: u64) std.Io.Writer.Error!vector.Value {
    const word = operations.fresh(.u64, .uniform);
    try operations.w.print("    {s} = arith.constant {d} : i64\n", .{ word.text(), @as(i64, @bitCast(value)) });
    return word;
}

fn joinGuard(operations: *vector.Operations, prior: ?vector.Value, next: vector.Value) std.Io.Writer.Error!vector.Value {
    const held = prior orelse return next;
    const both = operations.fresh(.bool_, .uniform);
    try operations.w.print("    {s} = arith.andi {s}, {s} : i1\n", .{ both.text(), held.text(), next.text() });
    return both;
}

fn guardDisjoint(operations: *vector.Operations, left: ByteRange, right: ByteRange) std.Io.Writer.Error!vector.Value {
    const before = operations.fresh(.bool_, .uniform);
    const forward = operations.fresh(.u64, .uniform);
    const backward = operations.fresh(.u64, .uniform);
    const distance = operations.fresh(.u64, .uniform);
    const required = operations.fresh(.u64, .uniform);
    const disjoint = operations.fresh(.bool_, .uniform);
    const w = operations.w;
    // Compare the distance from the lower start with its extent. This
    // avoids constructing a possibly overflowing address at either end.
    try w.print("    {s} = arith.cmpi ule, {s}, {s} : i64\n", .{ before.text(), left.start.text(), right.start.text() });
    try w.print("    {s} = arith.subi {s}, {s} : i64\n", .{ forward.text(), right.start.text(), left.start.text() });
    try w.print("    {s} = arith.subi {s}, {s} : i64\n", .{ backward.text(), left.start.text(), right.start.text() });
    try w.print("    {s} = arith.select {s}, {s}, {s} : i64\n", .{ distance.text(), before.text(), forward.text(), backward.text() });
    try w.print("    {s} = arith.select {s}, {s}, {s} : i64\n", .{ required.text(), before.text(), left.size.text(), right.size.text() });
    try w.print("    {s} = arith.cmpi uge, {s}, {s} : i64\n", .{ disjoint.text(), distance.text(), required.text() });
    return disjoint;
}

/// A failed descriptor guard leaves the cursor untouched. The scalar loop
/// keeps its original check and failure order in that case.
fn guardedIncomingCount(gpa: Allocator, context: anytype, operations: *vector.Operations, accesses: []const regions.Access, first_index: u64, iteration_count: u64, runtime: ?IterationInterval, header: u32) (Allocator.Error || std.Io.Writer.Error)!?vector.Value {
    const w = operations.w;
    var interval = runtime;
    var all_fit: ?vector.Value = null;
    var incoming_writes = false;
    for (accesses) |access| incoming_writes = incoming_writes or (access.origin == .mutable_parameter and (access.borrowed != null or !access.record_field));
    if (incoming_writes and interval == null) {
        const count = try guardConstant(operations, iteration_count);
        const end = if (first_index == 0) count else try guardConstant(operations, first_index + iteration_count);
        interval = .{ .end = end, .count = count };
    }
    const ranges = try gpa.alloc(?ByteRange, if (incoming_writes) accesses.len else 0);
    defer gpa.free(ranges);
    @memset(ranges, null);
    const descriptors = try gpa.alloc(?ByteRange, ranges.len);
    defer gpa.free(descriptors);
    @memset(descriptors, null);
    for (accesses, 0..) |access, ordinal| {
        const fields = access.borrowed orelse {
            if (incoming_writes and access.origin != .fresh_local) {
                const start = operations.fresh(.u64, .uniform);
                try w.print("    {s} = llvm.ptrtoint %l{d}_base{d} : !llvm.ptr to i64\n", .{ start.text(), header, access.storage.index() });
                ranges[ordinal] = .{ .start = start, .size = try guardConstant(operations, access.extent) };
            }
            continue;
        };
        const id = access.instruction.index();
        if (interval == null) {
            const count = try guardConstant(operations, iteration_count);
            const end = if (first_index == 0) count else try guardConstant(operations, first_index + iteration_count);
            interval = .{ .end = end, .count = count };
        }
        const actual = interval.?;
        const first = access.firstBorrowedIndex(first_index, iteration_count).?;
        var end = if (first == first_index) actual.end else end: {
            const start = try guardConstant(operations, first);
            const exclusive = operations.fresh(.u64, .uniform);
            try w.print("    {s} = arith.addi {s}, {s} : i64\n", .{ exclusive.text(), start.text(), actual.count.text() });
            break :end exclusive;
        };
        var shift: ?vector.Value = null;
        if (fields.shift) |local| {
            // Read the slot at entry, as the replaced loop loads would.
            const value = operations.fresh(.u64, .uniform);
            try w.print("    {s} = llvm.load %s{d} : !llvm.ptr -> i64\n", .{ value.text(), local.index() });
            const shifted_end = operations.fresh(.u64, .uniform);
            const index_fits = operations.fresh(.bool_, .uniform);
            try w.print("    {s} = arith.addi {s}, {s} : i64\n", .{ shifted_end.text(), value.text(), end.text() });
            try w.print("    {s} = arith.cmpi uge, {s}, {s} : i64\n", .{ index_fits.text(), shifted_end.text(), end.text() });
            all_fit = try joinGuard(operations, all_fit, index_fits);
            end = shifted_end;
            shift = value;
        }
        const descriptor = operations.fresh(.u64, .uniform);
        const base = operations.fresh(.u64, .uniform);
        const length = operations.fresh(.u64, .uniform);
        const limit = operations.fresh(.u64, .uniform);
        const extent_fits = operations.fresh(.bool_, .uniform);
        const end_fits = operations.fresh(.bool_, .uniform);
        const fits = vector.Value.named("%l{d}_slice_fits{d}", .{ header, id }, .bool_, .uniform);
        try w.print("    {s} = llvm.load %s{d} : !llvm.ptr -> !llvm.ptr\n", .{ descriptor.text(), access.storage.index() });
        if (@TypeOf(context) != @TypeOf(null) and access.record_column != null) {
            try context.borrowedColumnWords(access.instruction, access.address, header, descriptor.text(), base.text(), length.text(), access.record_column.?);
        } else {
            try borrowedWord(operations, descriptor, base, fields.base_offset);
            try borrowedWord(operations, descriptor, length, fields.length_offset);
        }
        const row_stride: u64 = @intCast(access.stride);
        try w.print("    {s} = arith.constant {d} : i64\n", .{ limit.text(), @as(i64, @bitCast(std.math.maxInt(u64) / row_stride)) });
        try w.print("    {s} = arith.cmpi ule, {s}, {s} : i64\n", .{ extent_fits.text(), length.text(), limit.text() });
        try w.print("    {s} = arith.cmpi ule, {s}, {s} : i64\n", .{ end_fits.text(), end.text(), length.text() });
        try w.print("    {s} = arith.andi {s}, {s} : i1\n", .{ fits.text(), extent_fits.text(), end_fits.text() });
        all_fit = try joinGuard(operations, all_fit, fits);
        // Reject a wrapped byte interval before using integer addresses for
        // overlap checks or issuing vector accesses.
        const stride = try guardConstant(operations, row_stride);
        const end_bytes = operations.fresh(.u64, .uniform);
        const final_base = operations.fresh(.u64, .uniform);
        const no_wrap = operations.fresh(.bool_, .uniform);
        const max = try guardConstant(operations, std.math.maxInt(u64));
        try w.print("    {s} = arith.muli {s}, {s} : i64\n", .{ end_bytes.text(), end.text(), stride.text() });
        if (fields.backing_extent_offset) |offset| {
            const backing = operations.fresh(.u64, .uniform);
            const within_backing = operations.fresh(.bool_, .uniform);
            try borrowedWord(operations, descriptor, backing, offset);
            try w.print("    {s} = arith.cmpi ule, {s}, {s} : i64\n", .{ within_backing.text(), end_bytes.text(), backing.text() });
            all_fit = try joinGuard(operations, all_fit, within_backing);
        }
        try w.print("    {s} = arith.subi {s}, {s} : i64\n", .{ final_base.text(), max.text(), end_bytes.text() });
        try w.print("    {s} = arith.cmpi ule, {s}, {s} : i64\n", .{ no_wrap.text(), base.text(), final_base.text() });
        all_fit = try joinGuard(operations, all_fit, no_wrap);
        const shifted_base = if (shift) |value| address: {
            const bytes = operations.fresh(.u64, .uniform);
            const address = operations.fresh(.u64, .uniform);
            try w.print("    {s} = arith.muli {s}, {s} : i64\n", .{ bytes.text(), value.text(), stride.text() });
            try w.print("    {s} = arith.addi {s}, {s} : i64\n", .{ address.text(), base.text(), bytes.text() });
            break :address address;
        } else base;
        try w.print("    %l{d}_slice_base{d} = llvm.inttoptr {s} : i64 to !llvm.ptr\n", .{ header, id, shifted_base.text() });
        if (incoming_writes) {
            const size = operations.fresh(.u64, .uniform);
            const descriptor_start = operations.fresh(.u64, .uniform);
            const start = if (first == 0) shifted_base else start: {
                const address = operations.fresh(.u64, .uniform);
                const first_bytes = try guardConstant(operations, first *% row_stride);
                try w.print("    {s} = arith.addi {s}, {s} : i64\n", .{ address.text(), shifted_base.text(), first_bytes.text() });
                break :start address;
            };
            try w.print("    {s} = arith.muli {s}, {s} : i64\n", .{ size.text(), actual.count.text(), stride.text() });
            try w.print("    {s} = llvm.ptrtoint {s} : !llvm.ptr to i64\n", .{ descriptor_start.text(), descriptor.text() });
            ranges[ordinal] = .{ .start = start, .size = size };
            descriptors[ordinal] = .{ .start = descriptor_start, .size = try guardConstant(operations, fields.descriptor_bytes) };
        }
    }
    if (incoming_writes) for (accesses, ranges) |writer, range| {
        if (writer.origin != .mutable_parameter or range == null) continue;
        for (accesses, ranges, descriptors) |other, other_range, descriptor| {
            if (descriptor) |metadata| {
                const disjoint = try guardDisjoint(operations, range.?, metadata);
                all_fit = try joinGuard(operations, all_fit, disjoint);
            }
            if (writer.storage == other.storage) continue;
            if (other_range) |data| {
                const disjoint = try guardDisjoint(operations, range.?, data);
                all_fit = try joinGuard(operations, all_fit, disjoint);
            }
        }
    };
    const fits = all_fit orelse return null;
    const zero = operations.fresh(.u64, .uniform);
    const count = operations.fresh(.u64, .uniform);
    try w.print("    {s} = arith.constant 0 : i64\n", .{zero.text()});
    try w.print("    {s} = arith.select {s}, {s}, {s} : i64\n", .{ count.text(), fits.text(), interval.?.count.text(), zero.text() });
    return count;
}

fn borrowedWord(operations: *vector.Operations, descriptor: vector.Value, result: vector.Value, offset: u64) std.Io.Writer.Error!void {
    const displacement = try guardConstant(operations, offset);
    const address = operations.fresh(.u64, .uniform);
    try operations.w.print("    {s} = llvm.getelementptr {s}[{s}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ address.text(), descriptor.text(), displacement.text() });
    try operations.w.print("    {s} = llvm.load {s} {{alignment = 1 : i64}} : !llvm.ptr -> i64\n", .{ result.text(), address.text() });
}

fn finishOrReduction(w: *std.Io.Writer, n: u32, fold: regions.OrReduction, accumulator: []const u8, packet_type: []const u8, element_type: []const u8) std.Io.Writer.Error!void {
    try w.print("    %l{d}_or_word = vector.reduction <or>, {s} : {s} into {s}\n", .{ n, accumulator, packet_type, element_type });
    try w.print("    %l{d}_or_initial = llvm.load %s{d} : !llvm.ptr -> {s}\n", .{ n, fold.local.index(), element_type });
    try w.print("    %l{0d}_or_tail = arith.ori %l{0d}_or_initial, %l{0d}_or_word : {1s}\n", .{ n, element_type });
    try w.print("    llvm.store %l{d}_or_tail, %s{d} : {s}, !llvm.ptr\n", .{ n, fold.local.index(), element_type });
}

fn resumeLoop(context: anytype, region: regions.Region) std.Io.Writer.Error!void {
    const value = vector.Value.named("%l{d}_cleanup", .{region.header.index()}, .u64, .uniform);
    if (region.state_counter) |state| {
        try context.storeLoopState(state, region.header, value.text());
    } else {
        try context.storeLoopCounter(region.counter.?, value.text());
    }
}

fn emitStreamingOr(context: anytype, selection: *const Selection) std.Io.Writer.Error!void {
    const region = selection.report.outcome.accepted;
    const access = streamingOrAccess(region).?;
    const fold = region.reduction.?;
    const element = context.mir.locals[fold.local.index()];
    const first = access.firstBorrowedIndex(region.first, region.count).?;
    const n = region.header.index();
    const width = selection.width;
    const group = selection.or_packets;
    const w = context.w;
    var word_buffer: [8]u8 = undefined;
    var packet_buffer: [40]u8 = undefined;
    var word = std.Io.Writer.fixed(&word_buffer);
    try word.print("i{d}", .{access.bytes * 8});
    const element_type = word.buffered();
    const packet_type = floating.shapedType(&packet_buffer, element_type, .{ .vector = width });

    try w.print("    %l{d}_or_base = llvm.load %s{d} : !llvm.ptr -> !llvm.ptr\n", .{ n, access.storage.index() });
    try w.print("    %l{d}_or_start = arith.constant {d} : i64\n", .{ n, @as(i64, @bitCast(first)) });
    try w.print("    %l{0d}_or_input = llvm.getelementptr %l{0d}_or_base[%l{0d}_or_start] : (!llvm.ptr, i64) -> !llvm.ptr, {1s}\n", .{ n, element_type });
    try w.print("    %l{0d}_first = arith.constant {1d} : i64\n    %l{0d}_width = arith.constant {2d} : i64\n", .{ n, @as(i64, @bitCast(region.first)), width });
    if (region.runtime_bound) |bound| {
        const end = runtimeBoundValue(bound);
        try w.print("    %l{0d}_or_count = arith.subi {1s}, %l{0d}_first : i64\n", .{ n, end.text() });
        try w.print("    %l{0d}_packets = arith.divui %l{0d}_or_count, %l{0d}_width : i64\n", .{n});
    } else {
        try w.print("    %l{d}_packets = arith.constant {d} : i64\n", .{ n, region.count / width });
    }
    try w.print("    %l{0d}_zero = arith.constant 0 : i64\n    %l{0d}_one = arith.constant 1 : i64\n", .{n});
    try w.print("    %l{0d}_or_step = arith.constant {1d} : i64\n    %l{0d}_or_group_mask = arith.constant {2d} : i64\n", .{ n, group, -@as(i64, group) });
    try w.print("    %l{0d}_or_group_end = arith.andi %l{0d}_packets, %l{0d}_or_group_mask : i64\n", .{n});
    try w.print("    %l{d}_or_zero = arith.constant dense<0> : {s}\n", .{ n, packet_type });
    try w.print("    %l{0d}_or_group:{1d} = scf.for %l{0d}_or_group_index = %l{0d}_zero to %l{0d}_or_group_end step %l{0d}_or_step iter_args(", .{ n, group });
    for (0..group) |packet| {
        if (packet != 0) try w.writeAll(", ");
        try w.print("%l{0d}_or_acc_{1d} = %l{0d}_or_zero", .{ n, packet });
    }
    try w.writeAll(") -> (");
    for (0..group) |packet| {
        if (packet != 0) try w.writeAll(", ");
        try w.writeAll(packet_type);
    }
    try w.writeAll(") : i64 {\n");
    try w.print("    %l{0d}_or_group_offset = arith.muli %l{0d}_or_group_index, %l{0d}_width : i64\n", .{n});
    try w.print("    %l{0d}_or_group_base = llvm.getelementptr %l{0d}_or_input[%l{0d}_or_group_offset] : (!llvm.ptr, i64) -> !llvm.ptr, {1s}\n", .{ n, element_type });
    for (0..group) |packet| {
        try w.print("    %l{0d}_or_ptr_{1d} = llvm.getelementptr %l{0d}_or_group_base[{2d}] : (!llvm.ptr) -> !llvm.ptr, {3s}\n", .{ n, packet, packet * width, element_type });
        try w.print("    %l{0d}_or_load_{1d} = llvm.load %l{0d}_or_ptr_{1d} {{alignment = {2d} : i64}} : !llvm.ptr -> {3s}\n", .{ n, packet, access.bytes, packet_type });
        try w.print("    %l{0d}_or_next_{1d} = arith.ori %l{0d}_or_acc_{1d}, %l{0d}_or_load_{1d} : {2s}\n", .{ n, packet, packet_type });
    }
    try w.writeAll("    scf.yield ");
    for (0..group) |packet| {
        if (packet != 0) try w.writeAll(", ");
        try w.print("%l{d}_or_next_{d}", .{ n, packet });
    }
    try w.writeAll(" : ");
    for (0..group) |packet| {
        if (packet != 0) try w.writeAll(", ");
        try w.writeAll(packet_type);
    }
    try w.writeAll("\n    }\n");

    var accumulated = vector.Value.named("%l{d}_or_group#0", .{n}, element, .varying);
    for (1..group) |packet| {
        const combined = vector.Value.named("%l{d}_or_combined_{d}", .{ n, packet }, element, .varying);
        try w.print("    {s} = arith.ori {s}, %l{d}_or_group#{d} : {s}\n", .{ combined.text(), accumulated.text(), n, packet, packet_type });
        accumulated = combined;
    }
    // Full packets left after grouping still run packed before the scalar tail.
    try w.print("    %l{0d}_or_result = scf.for %l{0d}_or_packet = %l{0d}_or_group_end to %l{0d}_packets step %l{0d}_one iter_args(%l{0d}_or_acc = {1s}) -> ({2s}) : i64 {{\n", .{ n, accumulated.text(), packet_type });
    try w.print("    %l{0d}_or_offset = arith.muli %l{0d}_or_packet, %l{0d}_width : i64\n", .{n});
    try w.print("    %l{0d}_or_ptr = llvm.getelementptr %l{0d}_or_input[%l{0d}_or_offset] : (!llvm.ptr, i64) -> !llvm.ptr, {1s}\n", .{ n, element_type });
    try w.print("    %l{0d}_or_load = llvm.load %l{0d}_or_ptr {{alignment = {1d} : i64}} : !llvm.ptr -> {2s}\n", .{ n, access.bytes, packet_type });
    try w.print("    %l{0d}_or_next = arith.ori %l{0d}_or_acc, %l{0d}_or_load : {1s}\n    scf.yield %l{0d}_or_next : {1s}\n    }}\n", .{ n, packet_type });
    const result = vector.Value.named("%l{d}_or_result", .{n}, element, .varying);
    try finishOrReduction(w, n, fold, result.text(), packet_type, element_type);
    try w.print("    %l{0d}_processed = arith.muli %l{0d}_packets, %l{0d}_width : i64\n    %l{0d}_cleanup = arith.addi %l{0d}_processed, %l{0d}_first : i64\n", .{n});
    try resumeLoop(context, region);
}

const SqrtMap = struct {
    source: regions.Access,
    destination: regions.Access,
    source_offset: u64,
    destination_offset: u64,
};

/// Recognize the whole admitted computation, not the source spelling of a
/// math method. A fresh, contiguous destination and a fixed readonly source
/// admit one packet spanning the complete interval, without a scratch copy.
/// All other region forms keep the general packet lowering.
fn contiguousSqrtMap(module: *const mir.Module, selection: *const Selection) ?SqrtMap {
    const region = selection.report.outcome.accepted;
    if (region.runtime_bound != null or region.conditional or region.requiresReplay() or region.reduction != null or
        selection.stages != null or region.calls.len != 1 or region.accesses.len != 2 or region.count < selection.width) return null;
    const functions = if (selection.report.functions) |*report| report else return null;
    const recipe = functions.recipes[functions.roots[0].index()];
    const plan = &functions.plans[recipe.plan.index()];
    const helper = module.functionOf(recipe.function);
    if (helper.param_count != 1 or helper.return_type != .f64 or plan.counted != null or plan.divergent != null or plan.blocks.len != 1) return null;
    const block = plan.blocks[0];
    const terminal = helper.terminatorOf(block);
    if (helper.tagOf(terminal) != .ret) return null;
    const root = helper.unaryOf(terminal);
    if (helper.tagOf(root) != .float_math or helper.floatMathOf(root).operation != .sqrt) return null;
    const input = helper.floatMathOf(root).lhs;
    if (helper.tagOf(input) != .load) return null;
    const reaching = plan.loads[input.index()] orelse return null;
    if (reaching != .parameter or reaching.parameter.index() != 0) return null;
    for (helper.instsOf(block)) |id| {
        if (plan.omits(id)) continue;
        if (id != root and id != input) return null;
    }

    const source = if (!region.accesses[0].writes) region.accesses[0] else region.accesses[1];
    const destination = if (region.accesses[0].writes) region.accesses[0] else region.accesses[1];
    if (source.writes or !destination.writes or source.origin != .readonly_parameter or (destination.origin != .fresh_local and destination.origin != .mutable_parameter) or source.storage == destination.storage) return null;
    for ([_]regions.Access{ source, destination }) |access| {
        if (access.borrowed != null or access.indexed != null or access.record_field or access.guarded or access.bytes != 8 or access.stride != 8) return null;
    }
    const f = module.functionOf(selection.function);
    const call = region.calls[0];
    if (f.tagOf(call) != .call or f.typeOf(source.instruction) != .f64 or f.typeOf(call) != .f64 or
        f.tagOf(destination.instruction) != .store_indirect or f.binaryOf(destination.instruction).rhs != call) return null;
    const args = f.callOf(call).args;
    if (args.len != 1 or args[0] != source.instruction) return null;
    const bytes, const overflow = @mulWithOverflow(region.count, @as(u64, 8));
    if (overflow != 0) return null;
    const start: i128 = @as(i128, region.first) * 8;
    const source_offset = std.math.cast(u64, source.offset + start) orelse return null;
    const destination_offset = std.math.cast(u64, destination.offset + start) orelse return null;
    if (source_offset > source.extent or bytes > source.extent - source_offset or
        destination_offset > destination.extent or bytes > destination.extent - destination_offset) return null;
    return .{ .source = source, .destination = destination, .source_offset = source_offset, .destination_offset = destination_offset };
}

fn emitSqrtMap(context: anytype, region: regions.Region, map: SqrtMap) std.Io.Writer.Error!void {
    const w = context.w;
    const n = region.header.index();
    try w.print("    %l{0d}_sqrt_input_base = llvm.load %s{1d} : !llvm.ptr -> !llvm.ptr\n", .{ n, map.source.storage.index() });
    try w.print("    %l{0d}_sqrt_source_offset = arith.constant {1d} : i64\n", .{ n, map.source_offset });
    try w.print("    %l{0d}_sqrt_source = llvm.getelementptr %l{0d}_sqrt_input_base[%l{0d}_sqrt_source_offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{n});
    try w.print("    %l{0d}_sqrt_destination_offset = arith.constant {1d} : i64\n", .{ n, map.destination_offset });
    const incoming = map.destination.origin == .mutable_parameter;
    if (incoming) try w.print("    %l{0d}_sqrt_output_base = llvm.load %s{1d} : !llvm.ptr -> !llvm.ptr\n", .{ n, map.destination.storage.index() });
    try w.print("    %l{0d}_sqrt_destination = llvm.getelementptr ", .{n});
    if (incoming) try w.print("%l{d}_sqrt_output_base", .{n}) else try context.writeValue(context.mir.fieldAddrOf(map.destination.address).base);
    try w.print("[%l{0d}_sqrt_destination_offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{n});
    try w.print("    %l{0d}_sqrt_count = arith.constant {1d} : i64\n", .{ n, region.count });
    var temporary: u64 = 0;
    var operations: vector.Operations = .{ .w = w, .width = 1, .temporary = &temporary, .prefix = region.header };
    const fits = if (incoming) guard: {
        const source = operations.fresh(.u64, .uniform);
        const destination = operations.fresh(.u64, .uniform);
        try w.print("    {s} = llvm.ptrtoint %l{d}_sqrt_source : !llvm.ptr to i64\n", .{ source.text(), n });
        try w.print("    {s} = llvm.ptrtoint %l{d}_sqrt_destination : !llvm.ptr to i64\n", .{ destination.text(), n });
        const size = try guardConstant(&operations, region.count * 8);
        const disjoint = try guardDisjoint(&operations, .{ .start = source, .size = size }, .{ .start = destination, .size = size });
        try w.print("    scf.if {s} {{\n", .{disjoint.text()});
        break :guard disjoint;
    } else null;
    const symbol = @import("../support/runtime_symbols.zig").math_sqrt_packet_signature.symbol;
    try w.print("    func.call @{s}(%l{d}_sqrt_source, %l{d}_sqrt_destination, %l{d}_sqrt_count) : (!llvm.ptr, !llvm.ptr, i64) -> ()\n", .{ symbol, n, n, n });
    if (fits) |valid| {
        try w.writeAll("    scf.yield\n    }\n");
        const first = try guardConstant(&operations, region.first);
        const end = try guardConstant(&operations, region.first + region.count);
        try w.print("    %l{d}_cleanup = arith.select {s}, {s}, {s} : i64\n", .{ n, valid.text(), end.text(), first.text() });
    } else try w.print("    %l{0d}_cleanup = arith.constant {1d} : i64\n", .{ n, @as(i64, @bitCast(region.first + region.count)) });
    try resumeLoop(context, region);
}

pub fn emitEntry(gpa: Allocator, context: anytype, selection: *const Selection, block: mir.BlockId) (Allocator.Error || std.Io.Writer.Error)!void {
    const region = selection.report.outcome.accepted;
    std.debug.assert(region.entry.? == block);
    if (selection.or_packets != 1) return emitStreamingOr(context, selection);
    if (contiguousSqrtMap(context.module, selection)) |map| return emitSqrtMap(context, region, map);
    const f = context.mir;
    const writer = context.w;
    const Value = vector.Value;
    const n = region.header.index();
    const width = if (selection.interleave_divergent) selection.width * 2 else selection.width;
    const packets = region.count / width;
    if (packets == 0) return;
    const values = try gpa.alloc(?Value, f.insts.len);
    defer gpa.free(values);
    @memset(values, null);
    const positions = try gpa.alloc(bool, f.insts.len);
    defer gpa.free(positions);
    @memset(positions, false);
    for (region.payloads) |payload| positions[payload.index()] = true;
    const accesses = try gpa.alloc(?usize, f.insts.len);
    defer gpa.free(accesses);
    @memset(accesses, null);
    for (region.accesses, 0..) |access, ordinal| accesses[access.instruction.index()] = ordinal;
    const roots = try gpa.alloc(?@import("lane_functions.zig").RecipeId, f.insts.len);
    defer gpa.free(roots);
    @memset(roots, null);
    if (selection.report.functions) |functions| {
        for (region.calls, functions.roots) |call, root| roots[call.index()] = root;
    }
    // Lane SSA supplies observable stores, control and checks.
    var temporary: u64 = 0;
    var operations: vector.Operations = .{ .w = writer, .width = width, .temporary = &temporary, .prefix = region.header };
    const loaded_slots = try gpa.alloc(bool, f.locals.len);
    defer gpa.free(loaded_slots);
    @memset(loaded_slots, false);
    for (region.accesses) |access| if ((access.origin != .fresh_local or access.record_field) and access.borrowed == null and !loaded_slots[access.storage.index()]) {
        loaded_slots[access.storage.index()] = true;
        try writer.print("    %l{d}_base{d} = llvm.load %s{d} : !llvm.ptr -> !llvm.ptr\n", .{ n, access.storage.index(), access.storage.index() });
    };
    if (region.runtime_bound == null) try bindUniforms(context, region, values, loaded_slots);
    try writer.print("    %l{d}_zero = arith.constant 0 : i64\n    %l{d}_one = arith.constant 1 : i64\n", .{ n, n });
    try writer.print("    %l{d}_width = arith.constant {d} : i64\n    %l{d}_first = arith.constant {d} : i64\n", .{ n, width, n, @as(i64, @bitCast(region.first)) });
    const runtime: ?IterationInterval = if (region.runtime_bound) |bound| interval: {
        const end = runtimeBoundValue(bound);
        const count = if (region.first == 0) end else count: {
            const size = operations.fresh(.u64, .uniform);
            try writer.print("    {s} = arith.subi {s}, %l{d}_first : i64\n", .{ size.text(), end.text(), n });
            break :count size;
        };
        break :interval .{ .end = end, .count = count };
    } else null;
    const borrowed_count = try guardedIncomingCount(gpa, context, &operations, region.accesses, region.first, region.count, runtime, n);
    const dynamic_count = borrowed_count orelse if (runtime) |interval| interval.count else null;
    if (dynamic_count) |count| {
        try writer.print("    %l{d}_packets = arith.divui {s}, %l{d}_width : i64\n", .{ n, count.text(), n });
    } else {
        try writer.print("    %l{d}_packets = arith.constant {d} : i64\n", .{ n, packets });
    }
    var reduction_type_buffer: [40]u8 = undefined;
    var reduction_word_buffer: [8]u8 = undefined;
    const reduction_word, const reduction_type = if (region.reduction) |fold| types: {
        const ty = f.locals[fold.local.index()];
        var word = std.Io.Writer.fixed(&reduction_word_buffer);
        try word.print("i{d}", .{ty.integerInfo().?.bits});
        const text = word.buffered();
        break :types .{ text, floating.shapedType(&reduction_type_buffer, text, .{ .vector = width }) };
    } else .{ "", "" };
    if (selection.stages) |stages| {
        try writer.print("    %l{d}_stages = arith.constant {d} : i64\n", .{ n, stages.count });
        try writer.print("    scf.for %l{d}_stage = %l{d}_zero to %l{d}_stages step %l{d}_one : i64 {{\n", .{ n, n, n, n });
    }
    // Every packet contains at least two elements, so the unsigned
    // quotient fits in a positive i64 or is zero.
    const replay = region.requiresReplay();
    const scalar_affine = selection.scalar_affine and !region.conditional and !selection.interleave_divergent;
    const group_stores = scalar_affine and groupsAdjacentStores(f, region);
    const reduction = returnedReduction(context.module, f, selection, width);
    const merge_stores = reduction != null or canMergeStores(region);
    if (replay) {
        try writer.print("    %l{0d}_true = arith.constant true\n", .{n});
        try writer.print("    %l{0d}_resume:2 = scf.while (%l{0d}_cursor = %l{0d}_zero, %l{0d}_ready = %l{0d}_true) : (i64, i1) -> (i64, i1) {{\n", .{n});
        try writer.print("      %l{0d}_has_packet = arith.cmpi ult, %l{0d}_cursor, %l{0d}_packets : i64\n", .{n});
        try writer.print("      %l{0d}_keep_going = arith.andi %l{0d}_has_packet, %l{0d}_ready : i1\n", .{n});
        try writer.print("      scf.condition(%l{0d}_keep_going) %l{0d}_cursor, %l{0d}_ready : i64, i1\n    }} do {{\n", .{n});
        try writer.print("    ^bb0(%l{0d}_packet: i64, %l{0d}_prior: i1):\n", .{n});
    } else if (region.reduction != null) {
        std.debug.assert(selection.stages == null);
        try writer.print("    %l{d}_or_zero = arith.constant dense<0> : {s}\n", .{ n, reduction_type });
        try writer.print("    %l{0d}_or_result = scf.for %l{0d}_packet = %l{0d}_zero to %l{0d}_packets step %l{0d}_one iter_args(%l{0d}_or_acc = %l{0d}_or_zero) -> ({1s}) : i64 {{\n", .{ n, reduction_type });
    } else if (reduction) |kind| {
        try writer.print("    %l{d}_identity = arith.constant {s}\n", .{ n, if (kind == .all) "true" else "false" });
        try writer.print("    %l{0d}_folded = scf.for %l{0d}_packet = %l{0d}_zero to %l{0d}_packets step %l{0d}_one iter_args(%l{0d}_fold = %l{0d}_identity) -> (i1) : i64 {{\n", .{n});
    } else try writer.print("    scf.for %l{d}_packet = %l{d}_zero to %l{d}_packets step %l{d}_one : i64 {{\n", .{ n, n, n, n });
    if (region.runtime_bound != null) try bindUniforms(context, region, values, loaded_slots);
    try writer.print("    %l{d}_relative = arith.muli %l{d}_packet, %l{d}_width : i64\n    %l{d}_index = arith.addi %l{d}_relative, %l{d}_first : i64\n", .{ n, n, n, n, n, n });
    const internal = try gpa.alloc(bool, f.insts.len);
    defer gpa.free(internal);
    @memset(internal, false);
    for (region.blocks) |body| for (f.instsOf(body)) |id| {
        internal[id.index()] = true;
    };
    for (region.roles, 0..) |role, ordinal| if (role != null and !internal[ordinal]) {
        const id: mir.InstId = .at(@intCast(ordinal));
        std.debug.assert(f.tagOf(id) == .constant);
        values[ordinal] = Value.named("%v{d}", .{ordinal}, f.typeOf(id), .uniform);
    };
    const masks = try gpa.alloc(?Value, if (region.conditional) f.blockCount() else 0);
    defer gpa.free(masks);
    @memset(masks, null);
    var mask_buffer: [40]u8 = undefined;
    const mask_shape: Value = .{ .len = 0, .ty = .bool_, .role = .varying };
    const mask_type = operations.valueType(&mask_buffer, mask_shape);
    const all = if (region.conditional) operations.fresh(.bool_, .varying) else null;
    if (all) |mask| {
        try writer.print("    {s} = arith.constant dense<true> : {s}\n", .{ mask.text(), mask_type });
        masks[region.header.index()] = mask;
    }
    // Cap counted work speculated before a checked packet can replay. This
    // is a work bound shared by the call graph, independent of target width.
    var budget: ?Value = null;
    if (replay) if (selection.report.functions) |functions| {
        for (functions.plans) |plan| {
            if (!plan.may_iterate) continue;
            const initial = operations.fresh(.u64, .uniform);
            try writer.print("    {s} = arith.constant {d} : i64\n", .{ initial.text(), vector.speculation_budget });
            budget = initial;
            break;
        }
    };
    var index_vector: ?Value = null;
    var arithmetic_failures: std.AutoHashMapUnmanaged(mir.InstId, ?Value) = .empty;
    defer arithmetic_failures.deinit(gpa);
    for (region.checked) |check| {
        if (f.tagOf(check) != .check) continue;
        const effect = f.checkOf(check);
        if (effect.kind != .overflow) continue;
        if (f.typeOf(check).integerInfo().?.bits == 64)
            try arithmetic_failures.put(gpa, effect.value, null);
    }
    var failed: ?Value = null;
    var next_check: usize = 0;
    const PendingStore = struct { access: usize, store: StagedValue };
    var pending: std.ArrayList(PendingStore) = .empty;
    defer pending.deinit(gpa);
    var cells: std.AutoHashMapUnmanaged(regions.Access.Cell, StagedValue) = .empty;
    defer cells.deinit(gpa);
    for (region.blocks) |body| {
        const active = if (region.conditional) masks[body.index()] else null;
        for (f.instsOf(body)) |id| {
            if (accesses[id.index()]) |ordinal| {
                const access = region.accesses[ordinal];
                if (!access.writes and region.roles[id.index()] == null) continue;
                if (access.indexed == null) {
                    // The guarded byte address uses the low word of the affine displacement.
                    try writer.print("    %l{d}_stride{d} = arith.constant {d} : i64\n    %l{d}_displacement{d} = arith.constant {d} : i64\n", .{ n, id.index(), access.stride, n, id.index(), @as(i64, @truncate(access.offset)) });
                    try writer.print("    %l{d}_scaled{d} = arith.muli %l{d}_index, %l{d}_stride{d} : i64\n    %l{d}_offset{d} = arith.addi %l{d}_scaled{d}, %l{d}_displacement{d} : i64\n", .{ n, id.index(), n, n, id.index(), n, id.index(), n, id.index(), n, id.index() });
                    try writer.print("    %l{d}_pointer{d} = llvm.getelementptr ", .{ n, id.index() });
                    if (access.borrowed != null) {
                        try writer.print("%l{d}_slice_base{d}", .{ n, id.index() });
                    } else if (access.origin != .fresh_local or access.record_field) {
                        try writer.print("%l{d}_base{d}", .{ n, access.storage.index() });
                    } else {
                        try context.writeValue(f.fieldAddrOf(access.address).base);
                    }
                    try writer.print("[%l{d}_offset{d}] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ n, id.index() });
                    if (access.record_field and access.stride != access.bytes and !scalar_affine) {
                        try writer.print("    %l{d}_deltas{d} = arith.constant dense<[", .{ n, id.index() });
                        for (0..width) |lane| {
                            if (lane != 0) try writer.writeAll(", ");
                            try writer.print("{d}", .{@as(i128, @intCast(lane)) * access.stride});
                        }
                        try writer.print("]> : vector<{d}xi64>\n", .{width});
                        try writer.print("    %l{d}_pointers{d} = llvm.getelementptr %l{d}_pointer{d}[%l{d}_deltas{d}] : (!llvm.ptr, vector<{d}xi64>) -> vector<{d}x!llvm.ptr>, i8\n", .{ n, id.index(), n, id.index(), n, id.index(), width, width });
                    }
                }
                const role: lanes.Role = if (access.uniformRead(f)) .uniform else .varying;
                var result = Value.named("%l{d}_v{d}", .{ n, id.index() }, f.typeOf(id), role);
                if (result.ty.integerInfo() != null) result.integer_bits = @intCast(access.bytes * 8);
                var storage_buffer: [40]u8 = undefined;
                const needs_conversion = result.ty == .bool_;
                const storage_type = try accessType(&storage_buffer, if (role == .varying) width else null, result, access.bytes);
                const mask = if (access.guarded) active.? else null;
                if (access.writes) {
                    const input = values[f.binaryOf(id).rhs.index()].?;
                    const value = try operations.promote(try operations.resizeInteger(input, result.integer_bits), .varying);
                    const stored = if (needs_conversion) converted: {
                        const temporary_store = operations.fresh(result.ty, .varying);
                        var value_buffer: [40]u8 = undefined;
                        try writer.print("    {s} = arith.extui {s} : {s} to {s}\n", .{ temporary_store.text(), value.text(), operations.valueType(&value_buffer, value), storage_type });
                        break :converted temporary_store;
                    } else value;
                    const store: StagedValue = .{ .value = stored, .mask = mask };
                    if (replay or group_stores or merge_stores) {
                        // Verified unit-stride, aligned accesses to the same
                        // array can overlap in one iteration only at one cell.
                        if (!merge_stores or !cells.contains(access.cell()))
                            try pending.append(gpa, .{ .access = ordinal, .store = store });
                        try stageStore(gpa, &operations, &cells, access.cell(), store, storage_type, mask_type);
                    } else {
                        try storePacket(writer, n, access, store, width, mask_type, scalar_affine);
                    }
                } else {
                    const forwarded = cells.get(access.cell());
                    const loaded = read: {
                        if (access.indexed != null) {
                            const gathered = if (needs_conversion) operations.fresh(result.ty, .varying) else result;
                            try loadIndexed(&operations, access, n, values, active, gathered, storage_type);
                            break :read gathered;
                        }
                        var memory_mask = mask;
                        if (forwarded) |prior| {
                            const written = prior.mask orelse break :read prior.value;
                            const uncovered = try vector.combineMask(&operations, "xori", written, all.?);
                            memory_mask = if (mask) |guard| try vector.combineMask(&operations, "andi", guard, uncovered) else uncovered;
                        }
                        var source = if (needs_conversion or forwarded != null) operations.fresh(result.ty, role) else result;
                        source.integer_bits = result.integer_bits;
                        if (access.record_field and access.stride != access.bytes and scalar_affine) {
                            std.debug.assert(memory_mask == null);
                            try loadAffinePacket(&operations, n, access, source, storage_type);
                        } else if (access.record_field and access.stride != access.bytes) {
                            const guard = try stridedMask(writer, n, id.index(), memory_mask, mask_type);
                            const passthrough = operations.fresh(result.ty, .varying);
                            try writer.print("    {s} = arith.constant dense<0x0> : {s}\n", .{ passthrough.text(), storage_type });
                            try writer.print("    {s} = llvm.intr.masked.gather %l{d}_pointers{d}, {s}, {s} {{alignment = {d} : i32}} : (vector<{d}x!llvm.ptr>, {s}, {s}) -> {s}\n", .{
                                source.text(), n, id.index(), guard.text(), passthrough.text(), if (access.borrowed != null) @as(u64, 1) else access.bytes, width, mask_type, storage_type, storage_type,
                            });
                        } else if (memory_mask) |guard| {
                            const passthrough = operations.fresh(result.ty, .varying);
                            try writer.print("    {s} = arith.constant dense<0x0> : {s}\n", .{ passthrough.text(), storage_type });
                            try writer.print("    {s} = llvm.intr.masked.load %l{d}_pointer{d}, {s}, {s} {{alignment = {d} : i32}} : (!llvm.ptr, {s}, {s}) -> {s}\n", .{ source.text(), n, id.index(), guard.text(), passthrough.text(), access.bytes, mask_type, storage_type, storage_type });
                        } else {
                            const alignment = if (access.borrowed != null) 1 else access.bytes;
                            try writer.print("    {s} = llvm.load %l{d}_pointer{d} {{alignment = {d} : i64}} : !llvm.ptr -> {s}\n", .{ source.text(), n, id.index(), alignment, storage_type });
                        }
                        if (forwarded) |prior|
                            break :read try selectStored(&operations, prior.mask.?, prior.value, source, storage_type, mask_type);
                        break :read source;
                    };
                    if (result.ty == .bool_) {
                        // A Bool in storage uses a byte. Match scalar loading's
                        // normalization of any nonzero byte to true.
                        const zero = operations.fresh(result.ty, role);
                        const literal = if (role == .varying) "dense<0>" else "0";
                        try writer.print("    {s} = arith.constant {s} : {s}\n    {s} = arith.cmpi ne, {s}, {s} : {s}\n", .{ zero.text(), literal, storage_type, result.text(), loaded.text(), zero.text(), storage_type });
                    }
                    values[id.index()] = if (needs_conversion) result else loaded;
                }
                continue;
            }
            if (region.roles[id.index()] == null) continue;
            if (positions[id.index()] or (f.tagOf(id) == .load and f.localOf(id) == region.counter)) {
                if (index_vector == null) {
                    const offsets = operations.fresh(.u64, .varying);
                    var buffer: [40]u8 = undefined;
                    try writer.print("    {s} = arith.constant dense<[", .{offsets.text()});
                    for (0..width) |lane| {
                        if (lane != 0) try writer.writeAll(", ");
                        try writer.print("{d}", .{lane});
                    }
                    try writer.print("]> : {s}\n", .{operations.valueType(&buffer, offsets)});
                    const scalar = Value.named("%l{d}_index", .{n}, .u64, .uniform);
                    const broadcast = try operations.promote(scalar, .varying);
                    const indices = operations.fresh(.u64, .varying);
                    try writer.print("    {s} = arith.addi {s}, {s} : {s}\n", .{ indices.text(), broadcast.text(), offsets.text(), operations.valueType(&buffer, indices) });
                    index_vector = indices;
                }
                values[id.index()] = index_vector.?;
                continue;
            }
            const result = Value.named("%l{d}_v{d}", .{ n, id.index() }, f.typeOf(id), region.roles[id.index()].?);
            if (selection.exact_count) |count| {
                if (count.conversion == id) {
                    const input = values[f.unaryOf(id).index()].?;
                    if (selection.interleave_divergent) {
                        values[id.index()] = input;
                        values[id.index()].?.ty = result.ty;
                    } else {
                        const failure = try vector.floatToInteger(&operations, result, input, true);
                        try vector.recordFailure(&operations, &failed, active, failure);
                        values[id.index()] = result;
                    }
                    std.debug.assert(region.checked[next_check] == id);
                    next_check += 1;
                    continue;
                }
                if (count.provesComparison(f, region, id)) {
                    values[id.index()] = try operations.allLanes();
                    continue;
                }
            }
            switch (f.tagOf(id)) {
                .check => {
                    const operand = f.checkOf(id).value;
                    const input = values[operand.index()].?;
                    const checked = next_check < region.checked.len and region.checked[next_check] == id;
                    const raw = if (checked or input.ty != result.ty) try operations.resizeInteger(input, 64) else input;
                    values[id.index()] = raw;
                    values[id.index()].?.ty = result.ty;
                    if (checked) {
                        const check = f.checkOf(id);
                        if (selection.exact_count == null or !selection.exact_count.?.provesIndex(f, region, id)) {
                            const tested = try vector.checkedValue(&operations, check.kind, raw, result.ty, if (arithmetic_failures.get(operand)) |flag| flag.? else null);
                            values[id.index()] = tested.value;
                            try vector.recordFailure(&operations, &failed, active, tested.failure);
                        }
                        next_check += 1;
                    }
                },
                .load => if (region.loads[id.index()]) |definition| {
                    values[id.index()] = values[definition.index()].?;
                } else std.debug.assert(values[id.index()] != null),
                .call, .call_indirect => {
                    const functions = &selection.report.functions.?;
                    const root = if (selection.stages) |stages| stages.leaf else roots[id.index()].?;
                    const callee = functions.recipes[root.index()];
                    const arguments = if (f.tagOf(id) == .call) f.callOf(id).args else f.indirectCallOf(id).args;
                    const supplied = try gpa.alloc(Value, arguments.len);
                    defer gpa.free(supplied);
                    for (arguments, supplied, callee.parameters) |argument, *value, role| {
                        const word = try operations.resizeInteger(values[argument.index()].?, 64);
                        value.* = try operations.promote(word, role);
                    }
                    const answer = Value.named("%l{d}_v{d}", .{ n, id.index() }, if (selection.interleave_divergent and selection.exact_count != null) .u64 else f.typeOf(id), callee.result);
                    const scope: vector.Namespace = .{ .function = selection.function, .header = region.header };
                    const invoked = if (selection.interleave_divergent)
                        try operations.pairedCall(gpa, root, scope, answer, supplied, budget.?)
                    else
                        try operations.call(root, scope, answer, supplied, &functions.plans[callee.plan.index()], active, failed, budget);
                    if (invoked.budget) |remaining| budget = remaining;
                    values[id.index()] = invoked.value;
                    if (invoked.failure) |failure| try vector.recordFailure(&operations, &failed, active, failure);
                },
                else => {
                    var operands: [2]?Value = switch (f.tagOf(id)) {
                        .constant => .{ null, null },
                        .neg, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast => .{ values[f.unaryOf(id).index()].?, null },
                        else => blk: {
                            const pair = f.binaryOf(id);
                            break :blk .{ values[pair.lhs.index()].?, values[pair.rhs.index()].? };
                        },
                    };
                    operations.observe_float_bits = context.canonicalizesArithmetic(id);
                    const bits = vector.integerComparisonBits(f, id) orelse 64;
                    for (&operands) |*operand| if (operand.*) |input| {
                        operand.* = try operations.resizeInteger(input, bits);
                    };
                    if (try vector.computation(&operations, f, id, result, operands, arithmetic_failures.getPtr(id))) |failure| {
                        std.debug.assert(region.checked[next_check] == id);
                        try vector.recordFailure(&operations, &failed, active, failure);
                        next_check += 1;
                    }
                    values[id.index()] = result;
                },
            }
        }
        if (!region.conditional) continue;
        const terminal = f.terminatorOf(body);
        const incoming = active.?;
        if (body == region.header or f.tagOf(terminal) == .jump) {
            for (f.successorsOf(terminal)) |successor| {
                const next = successor orelse continue;
                if (next != region.exit and next != region.header)
                    try vector.addIncomingMask(&operations, &masks[next.index()], incoming);
            }
        } else {
            const branch = f.branchOf(terminal);
            const condition = try operations.promote(values[branch.cond.index()].?, .varying);
            const inverse = try vector.combineMask(&operations, "xori", condition, all.?);
            const accepted = try vector.combineMask(&operations, "andi", incoming, condition);
            const rejected = try vector.combineMask(&operations, "andi", incoming, inverse);
            if (branch.then_block != region.header)
                try vector.addIncomingMask(&operations, &masks[branch.then_block.index()], accepted);
            if (branch.else_block != region.header)
                try vector.addIncomingMask(&operations, &masks[branch.else_block.index()], rejected);
        }
    }
    if (replay) {
        std.debug.assert(next_check == region.checked.len);
        try openPacketCommit(&operations, n, failed.?);
        for (pending.items) |entry| try storePacket(writer, n, region.accesses[entry.access], entry.store, width, mask_type, scalar_affine);
        try writer.writeAll("      scf.yield\n    }\n");
        try writer.print("    %l{0d}_next = arith.addi %l{0d}_packet, %l{0d}_one : i64\n", .{n});
        try writer.print("    %l{0d}_committed = arith.select %l{0d}_valid, %l{0d}_next, %l{0d}_packet : i64\n", .{n});
        try writer.print("    scf.yield %l{0d}_committed, %l{0d}_valid : i64, i1\n    }}\n", .{n});
        try writer.print("    %l{0d}_processed = arith.muli %l{0d}_resume#0, %l{0d}_width : i64\n", .{n});
        try writer.print("    %l{0d}_cleanup = arith.addi %l{0d}_processed, %l{0d}_first : i64\n", .{n});
    } else {
        if (reduction) |kind| {
            std.debug.assert(pending.items.len == 1);
            const access = region.accesses[pending.items[0].access];
            try foldStoredMask(&operations, kind, n, access, cells.get(access.cell()).?, all, mask_type);
            try writer.print("      scf.yield %l{0d}_next_fold : i1\n    }}\n", .{n});
            try writer.print("    %l{d}_full_packets = arith.constant {d} : i64\n", .{ n, packets });
            try writer.print("    %l{0d}_covered = arith.cmpi eq, %l{0d}_packets, %l{0d}_full_packets : i64\n    cf.cond_br %l{0d}_covered, ^l{0d}_fused_return, ^l{0d}_fused_scalar\n  ^l{0d}_fused_return:\n    func.return %l{0d}_folded : i1\n  ^l{0d}_fused_scalar:\n", .{n});
            return;
        }
        if (region.reduction) |fold| {
            const bits = f.locals[fold.local.index()].integerInfo().?.bits;
            const contribution = try operations.resizeInteger(values[fold.contribution.index()].?, bits);
            const word = try operations.promote(contribution, .varying);
            try writer.print("    %l{0d}_or_next = arith.ori %l{0d}_or_acc, {1s} : {2s}\n    scf.yield %l{0d}_or_next : {2s}\n    }}\n", .{ n, word.text(), reduction_type });
            const result = Value.named("%l{d}_or_result", .{n}, f.locals[fold.local.index()], .varying);
            try finishOrReduction(writer, n, fold, result.text(), reduction_type, reduction_word);
        } else {
            var next_store: usize = 0;
            while (next_store < pending.items.len) : (next_store += 1) {
                const entry = pending.items[next_store];
                const access = region.accesses[entry.access];
                if (merge_stores) {
                    try storePacket(writer, n, access, cells.get(access.cell()).?, width, mask_type, scalar_affine);
                    continue;
                }
                if (next_store + 1 < pending.items.len) {
                    const following = pending.items[next_store + 1];
                    const other = region.accesses[following.access];
                    if (adjacentStoreBase(f, access, other)) |base| {
                        const lower, const upper = if (base.instruction == access.instruction)
                            .{ entry.store.value, following.store.value }
                        else
                            .{ following.store.value, entry.store.value };
                        try storeAdjacentFields(writer, n, base, lower, upper, width);
                        next_store += 1;
                        continue;
                    }
                }
                try storePacket(writer, n, access, entry.store, width, mask_type, scalar_affine);
            }
            try writer.writeAll("      scf.yield\n    }");
            const unroll = packetUnrollCount(selection, packets);
            if (unroll > 1) {
                // LLVM can unroll and schedule a short multi-stream loop
                // as one region. A fixed count would force a residual loop
                // even where LLVM can do better with the whole body.
                if (region.accesses.len > 2 and packets <= 32) {
                    try writer.writeAll(" {loop_annotation = #llvm.loop_annotation<unroll = <disable = false>>}");
                } else {
                    try writer.print(" {{loop_annotation = #llvm.loop_annotation<unroll = <count = {d} : i32>>}}", .{unroll});
                }
            }
            try writer.writeByte('\n');
        }
        if (selection.stages != null) try writer.writeAll("      scf.yield\n    }\n");
        if (dynamic_count != null) {
            try writer.print("    %l{0d}_processed = arith.muli %l{0d}_packets, %l{0d}_width : i64\n", .{n});
            try writer.print("    %l{0d}_cleanup = arith.addi %l{0d}_processed, %l{0d}_first : i64\n", .{n});
        } else {
            const cleanup = region.first + packets * width;
            try writer.print("    %l{d}_cleanup = arith.constant {d} : i64\n", .{ n, @as(i64, @bitCast(cleanup)) });
        }
    }
    try resumeLoop(context, region);
}
