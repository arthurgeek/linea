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
};

const Use = struct {
    instruction: mir.InstId,
    site: Site,
    ordinal: usize,
    fixed: bool,
    next: ?usize,
};

pub const Plan = struct {
    aliases: []?mir.LocalId,
    transfers: []bool,

    pub fn deinit(self: Plan, gpa: std.mem.Allocator) void {
        gpa.free(self.aliases);
        gpa.free(self.transfers);
    }
};

fn arraySlot(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) ?mir.LocalId {
    if (f.tagOf(id) != .addr_of) return null;
    const local = f.localOf(id);
    if (local.index() < f.param_count or f.slotRoleOf(local) != .value) return null;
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
    return arraySlot(module, f, id);
}

fn candidateAt(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId, site: Site) ?Candidate {
    if (f.tagOf(id) != .move_value) return null;
    const pair = f.binaryOf(id);
    const destination = arraySlot(module, f, pair.lhs) orelse return null;
    const source = arraySlot(module, f, pair.rhs) orelse return null;
    if (source == destination or f.locals[destination.index()] != f.locals[source.index()]) return null;
    return .{ .instruction = id, .source = source, .destination = destination, .site = site };
}

fn appendUses(gpa: std.mem.Allocator, module: *const mir.Module, f: *const mir.Mir, id: mir.InstId, site: Site, first: []?usize, uses: *std.ArrayList(Use)) !void {
    var scratch: [6]mir.InstId = undefined;
    const refs = f.operandRefs(id, &scratch);
    for ([_][]const mir.InstId{ refs.fixed, refs.args }, 0..) |operands, group| {
        for (operands, 0..) |operand, ordinal| {
            if (operand == .none) continue;
            const local = operandSlot(module, f, operand) orelse continue;
            // The destination address already records this initialization.
            if (f.tagOf(operand) == .call and f.callOf(operand).initializes == id) continue;
            const head = &first[local.index()];
            const use = uses.items.len;
            try uses.append(gpa, .{ .instruction = id, .site = site, .ordinal = ordinal, .fixed = group == 0, .next = head.* });
            head.* = use;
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

fn sourceIsPrivate(module: *const mir.Module, f: *const mir.Mir, flow: *const control_flow.Facts, candidate: Candidate, first: []const ?usize, uses: []const Use) bool {
    var first_initializer: ?mir.BlockId = null;
    var separate_arms = false;
    var next = first[candidate.source.index()];
    while (next) |at| {
        const use = uses[at];
        next = use.next;
        if (!use.fixed) return false;
        if (use.instruction == candidate.instruction and use.ordinal == 1) continue;
        if (use.ordinal != 0 or !isDirectInitialization(module, f, use.instruction, candidate.source)) return false;
        const block = use.site.block;
        // Each initializer must be reachable without the transfer. Combined
        // with destination-use dominance, this makes every path from a
        // renamed initializer to a destination observation cross a transfer.
        if (flow.dominates(candidate.site.block, block)) return false;
        if (first_initializer == null) first_initializer = block else if (block != first_initializer.?) {
            separate_arms = true;
        }
    }
    return separate_arms;
}

fn destinationIsFresh(flow: *const control_flow.Facts, candidate: Candidate, first: []const ?usize, uses: []const Use) bool {
    var next = first[candidate.destination.index()];
    while (next) |at| {
        const use = uses[at];
        next = use.next;
        if (use.instruction == candidate.instruction and use.fixed and use.ordinal == 0) continue;
        if (use.site.block == candidate.site.block) {
            if (use.site.position <= candidate.site.position) return false;
        } else if (!flow.dominates(candidate.site.block, use.site.block)) return false;
    }
    return true;
}

/// A private slot may be renamed to another fresh slot when it has only
/// direct initializers and a final transfer, and the transfer dominates
/// all observations of the destination. No call or failure is reordered.
pub fn analyze(gpa: std.mem.Allocator, module: *const mir.Module, f: *const mir.Mir) !?Plan {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const arena = scratch.allocator();
    var candidates: std.ArrayList(Candidate) = .empty;
    for (0..f.blockCount()) |i| {
        const block = mir.BlockId.at(@intCast(i));
        for (f.instsOf(block), 0..) |id, position| {
            const candidate = candidateAt(module, f, id, .{ .block = block, .position = @intCast(position) }) orelse continue;
            try candidates.append(arena, candidate);
        }
    }
    if (candidates.items.len == 0) return null;
    var flow = try control_flow.analyze(arena, f);
    defer flow.deinit(arena);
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
        for (instructions, 0..) |id, position| try appendUses(arena, module, f, id, .{ .block = block, .position = @intCast(position) }, first, &uses);
        try appendUses(arena, module, f, f.terminatorOf(block), .{ .block = block, .position = @intCast(instructions.len) }, first, &uses);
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
        if (!sourceIsPrivate(module, f, &flow, candidate, first, uses.items) or !destinationIsFresh(&flow, candidate, first, uses.items)) continue;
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
