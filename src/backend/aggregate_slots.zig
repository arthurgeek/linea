//! Share storage across a branch join that only transfers fresh array results.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const control_flow = @import("../mir/control_flow.zig");

const Site = struct {
    block: mir.BlockId,
    position: u32,
};

const Candidate = struct {
    instruction: mir.InstId,
    source: mir.LocalId,
    destination: mir.LocalId,
    site: Site,
    address_prefix: bool,
};

const Use = struct {
    instruction: mir.InstId,
    site: Site,
    ordinal: usize,
    fixed: bool,
    next: ?usize,
};

const OperandUse = union(enum) {
    unused,
    once: Use,
    shared,

    fn single(self: OperandUse) ?Use {
        return if (self == .once) self.once else null;
    }
};

pub const Plan = struct {
    aliases: []?mir.LocalId,
    transfers: []bool,

    pub fn deinit(self: Plan, gpa: std.mem.Allocator) void {
        gpa.free(self.aliases);
        gpa.free(self.transfers);
    }
};

fn localAddress(f: *const mir.Mir, id: mir.InstId) ?mir.LocalId {
    if (f.tagOf(id) != .addr_of) return null;
    const local = f.localOf(id);
    if (local.index() < f.param_count or f.slotRoleOf(local) != .value) return null;
    return local;
}

fn arraySlot(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) ?mir.LocalId {
    const local = localAddress(f, id) orelse return null;
    const element = switch (module.types.get(f.locals[local.index()])) {
        .array => |array| array.element,
        else => return null,
    };
    if (!element.isFloat() and element.integerInfo() == null) return null;
    return local;
}

fn operandSlot(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) ?mir.LocalId {
    if (f.tagOf(id) == .call and !module.isExternal(f.callOf(id).func) and module.returnsIndirectly(f.callOf(id).func)) {
        _ = f.callInitializationSlot(id) orelse return null;
        return arraySlot(module, f, f.binaryOf(f.callOf(id).initializes).lhs);
    }
    return localAddress(f, id);
}

fn candidateAt(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId, site: Site, address_prefix: bool) ?Candidate {
    if (f.tagOf(id) != .move_value) return null;
    const pair = f.binaryOf(id);
    const destination = arraySlot(module, f, pair.lhs) orelse return null;
    const source = arraySlot(module, f, pair.rhs) orelse return null;
    if (source == destination or f.locals[destination.index()] != f.locals[source.index()]) return null;
    return .{ .instruction = id, .source = source, .destination = destination, .site = site, .address_prefix = address_prefix };
}

fn appendUses(gpa: std.mem.Allocator, module: *const mir.Module, f: *const mir.Mir, id: mir.InstId, site: Site, first: []?usize, uses: *std.ArrayList(Use), operands_used: ?[]OperandUse) !void {
    var scratch: [6]mir.InstId = undefined;
    const refs = f.operandRefs(id, &scratch);
    for ([_][]const mir.InstId{ refs.fixed, refs.args }, 0..) |operands, group| {
        for (operands, 0..) |operand, ordinal| {
            if (operand == .none) continue;
            const use: Use = .{ .instruction = id, .site = site, .ordinal = ordinal, .fixed = group == 0, .next = null };
            if (operands_used) |index| {
                const entry = &index[operand.index()];
                entry.* = if (entry.* == .unused) .{ .once = use } else .shared;
            }
            const local = operandSlot(module, f, operand) orelse continue;
            // The destination address already records this initialization.
            if (f.tagOf(operand) == .call and f.callOf(operand).initializes == id) continue;
            const head = &first[local.index()];
            const index = uses.items.len;
            var linked = use;
            linked.next = head.*;
            try uses.append(gpa, linked);
            head.* = index;
        }
    }
}

fn isDirectInitialization(module: *const mir.Module, f: *const mir.Mir, transfer: mir.InstId, source: mir.LocalId) bool {
    if (f.tagOf(transfer) != .move_value) return false;
    const initializer = f.binaryOf(transfer).rhs;
    if (f.tagOf(initializer) != .call) return false;
    const call = f.callOf(initializer);
    return !module.isExternal(call.func) and module.returnsIndirectly(call.func) and
        f.callInitializationSlot(initializer) == source and call.initializes == transfer;
}

/// An earlier write must run straight into the transfer. The initializing
/// call is followed only by its placement move, the jump, and addresses
/// used by the transfer. In particular, a check, call, or early exit between
/// those operations prevents moving the write.
fn entersTransfer(f: *const mir.Mir, use: Use, transfer: Site) bool {
    const arm = f.instsOf(use.site.block);
    const position = use.site.position;
    if (position == 0 or position + 1 != arm.len or arm[position - 1] != f.binaryOf(use.instruction).rhs)
        return false;
    const edge = f.terminatorOf(use.site.block);
    return f.tagOf(edge) == .jump and f.targetOf(edge) == transfer.block;
}

const Lifetime = enum { ends_at_join, scoped_observations };

fn sourceLifetime(module: *const mir.Module, f: *const mir.Mir, ranks: []const u32, candidate: Candidate, first: []const ?usize, uses: []const Use) ?Lifetime {
    var first_initializer: ?mir.BlockId = null;
    var separate_arms = false;
    var lifetime: Lifetime = .ends_at_join;
    var next = first[candidate.source.index()];
    while (next) |at| {
        const use = uses[at];
        next = use.next;
        if (!use.fixed) return null;
        if (use.instruction == candidate.instruction and use.ordinal == 1) continue;
        if (use.ordinal != 0 or !isDirectInitialization(module, f, use.instruction, candidate.source)) return null;
        const block = use.site.block;
        if (ranks[block.index()] >= ranks[candidate.site.block.index()]) {
            if (!candidate.address_prefix or !entersTransfer(f, use, candidate.site)) return null;
            lifetime = .scoped_observations;
        }
        if (first_initializer == null) first_initializer = block else if (block != first_initializer.?) {
            separate_arms = true;
        }
    }
    return if (separate_arms) lifetime else null;
}

/// Find an environment initialized and lent to exactly one ordinary call
/// in one block. A field address can only initialize that environment, so
/// neither the address nor the captured borrow is loaded by the caller.
/// The callee returns Unit and has no retention contract.
fn scopedEnvironment(module: *const mir.Module, f: *const mir.Mir, first: ?usize, uses: []const Use, operands_used: []const OperandUse) ?Site {
    var call_site: ?Site = null;
    var last_store: ?Site = null;
    var next = first;
    while (next) |at| {
        const use = uses[at];
        next = use.next;
        switch (f.tagOf(use.instruction)) {
            .field_addr => {
                if (!use.fixed or use.ordinal != 0) return null;
                const store = operands_used[use.instruction.index()].single() orelse return null;
                if (!store.fixed or store.ordinal != 0 or f.tagOf(store.instruction) != .store_indirect) return null;
                if (last_store) |other| {
                    if (other.block != store.site.block) return null;
                    if (other.position >= store.site.position) continue;
                }
                last_store = store.site;
            },
            .call => {
                if (use.fixed or call_site != null) return null;
                const callee = f.callOf(use.instruction).func;
                if (module.isExternal(callee)) return null;
                const signature = module.types.get(module.functionOf(callee).signature).callable;
                if (signature.result != .unit or signature.contracts.len != 0) return null;
                if (module.types.callableParams(signature)[use.ordinal].convention != .inout) return null;
                call_site = use.site;
            },
            else => return null,
        }
    }
    const call = call_site orelse return null;
    const store = last_store orelse return null;
    return if (call.block == store.block and store.position < call.position) call else null;
}

fn scopedCapture(f: *const mir.Mir, use: Use, operands_used: []const OperandUse, environments: []const ?Site) bool {
    if (!use.fixed or use.ordinal != 0 or f.tagOf(use.instruction) != .borrow) return false;
    const store = operands_used[use.instruction.index()].single() orelse return false;
    if (!store.fixed or store.ordinal != 1 or f.tagOf(store.instruction) != .store_indirect) return false;
    const field = f.binaryOf(store.instruction).lhs;
    if (f.tagOf(field) != .field_addr) return false;
    const environment = localAddress(f, f.binaryOf(field).lhs) orelse return false;
    const call = environments[environment.index()] orelse return false;
    return use.site.block == call.block and store.site.block == call.block and
        use.site.position < store.site.position and store.site.position < call.position;
}

fn destinationIsFresh(f: *const mir.Mir, flow: *const control_flow.Facts, candidate: Candidate, first: []const ?usize, uses: []const Use, lifetime: Lifetime, operands_used: ?[]const OperandUse, environments: []const ?Site) bool {
    var next = first[candidate.destination.index()];
    while (next) |at| {
        const use = uses[at];
        next = use.next;
        if (use.instruction == candidate.instruction and use.fixed and use.ordinal == 0) continue;
        if (use.site.block == candidate.site.block) {
            if (use.site.position <= candidate.site.position) return false;
        } else if (!flow.dominates(candidate.site.block, use.site.block)) return false;
        if (lifetime == .scoped_observations and !scopedCapture(f, use, operands_used.?, environments)) return false;
    }
    return true;
}

/// A private slot may be renamed to another fresh slot when it has only
/// direct initializers and the transfer dominates destination observations.
/// In a cycle, the initializer must lead directly to the transfer and every
/// observation must end within its closure call. Calls keep their order.
pub fn analyze(gpa: std.mem.Allocator, module: *const mir.Module, f: *const mir.Mir) !?Plan {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const arena = scratch.allocator();
    var candidates: std.ArrayList(Candidate) = .empty;
    for (0..f.blockCount()) |i| {
        const block = mir.BlockId.at(@intCast(i));
        var address_prefix = true;
        for (f.instsOf(block), 0..) |id, position| {
            const site: Site = .{ .block = block, .position = @intCast(position) };
            if (candidateAt(module, f, id, site, address_prefix)) |candidate| try candidates.append(arena, candidate);
            address_prefix = address_prefix and f.tagOf(id) == .addr_of;
        }
    }
    if (candidates.items.len == 0) return null;
    var flow = try control_flow.analyze(arena, f);
    defer flow.deinit(arena);
    const acyclic = flow.acyclic();
    const ranks = if (acyclic) flow.rpo_index else try flow.componentRanks(arena);
    const operands_used = if (acyclic) null else try arena.alloc(OperandUse, f.insts.len);
    if (operands_used) |index| @memset(index, .unused);
    const first = try arena.alloc(?usize, f.locals.len);
    const seen = try arena.alloc(u8, f.locals.len);
    @memset(first, null);
    @memset(seen, 0);
    var uses: std.ArrayList(Use) = .empty;
    for (f.insts.items(.tag), 0..) |tag, i| {
        const id = mir.InstId.at(@intCast(i));
        const local = switch (tag) {
            .store => f.storeOf(id).local,
            .load => f.localOf(id),
            else => continue,
        };
        seen[local.index()] = std.math.maxInt(u8);
    }
    for (flow.reversePostorder()) |block| {
        const instructions = f.instsOf(block);
        for (instructions, 0..) |id, position| try appendUses(arena, module, f, id, .{ .block = block, .position = @intCast(position) }, first, &uses, operands_used);
        try appendUses(arena, module, f, f.terminatorOf(block), .{ .block = block, .position = @intCast(instructions.len) }, first, &uses, operands_used);
    }
    const environments: []?Site = if (acyclic) &.{} else try arena.alloc(?Site, f.locals.len);
    if (operands_used) |index| {
        for (f.locals, environments, 0..) |ty, *scope, local| {
            scope.* = if (seen[local] == 0 and module.types.get(ty) == .closure)
                scopedEnvironment(module, f, first[local], uses.items, index)
            else
                null;
        }
    }
    for (candidates.items) |candidate| {
        seen[candidate.source.index()] +|= 1;
        seen[candidate.destination.index()] +|= 1;
    }
    var result: ?Plan = null;
    errdefer if (result) |plan| plan.deinit(gpa);
    for (candidates.items) |candidate| {
        if (!flow.reachable(candidate.site.block)) continue;
        if (seen[candidate.source.index()] != 1 or seen[candidate.destination.index()] != 1) continue;
        const lifetime = sourceLifetime(module, f, ranks, candidate, first, uses.items) orelse continue;
        if (!destinationIsFresh(f, &flow, candidate, first, uses.items, lifetime, operands_used, environments)) continue;
        if (result == null) {
            const aliases = try gpa.alloc(?mir.LocalId, f.locals.len);
            errdefer gpa.free(aliases);
            const transfers = try gpa.alloc(bool, f.insts.len);
            @memset(aliases, null);
            @memset(transfers, false);
            result = .{ .aliases = aliases, .transfers = transfers };
        }
        result.?.aliases[candidate.source.index()] = candidate.destination;
        result.?.transfers[candidate.instruction.index()] = true;
    }
    return result;
}
