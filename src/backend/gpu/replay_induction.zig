//! Proof for integer storage of an exact Float32 counter in guarded replay.
const std = @import("std");
const mir = @import("../../mir/mir.zig");
const Flow = @import("../../mir/control_flow.zig").Facts;
const floating = @import("../floating.zig");

pub const Count = struct {
    local: mir.LocalId,
    initial_store: mir.InstId,
    initial: u32,
    update: mir.InstId,
    previous: mir.InstId,
    condition: mir.InstId,
    tested: mir.InstId,
    limit: u32,
};

/// A single natural loop whose backedges all return through its bound.
pub fn guardedHeader(f: *const mir.Mir, cfg: Flow) ?mir.BlockId {
    if (cfg.irreducible) return null;
    const header = (cfg.cycle_edge orelse return null).to;
    if (f.tagOf(f.terminatorOf(header)) != .branch) return null;
    for (cfg.reversePostorder()) |block| {
        for (f.successorsOf(f.terminatorOf(block))) |successor| {
            const target = successor orelse continue;
            if (cfg.rpo_index[target.index()] <= cfg.rpo_index[block.index()] and target != header) return null;
        }
    }
    return header;
}

fn literal(f: *const mir.Mir, id: mir.InstId) ?f64 {
    if (id == .none or f.tagOf(id) != .constant or f.typeOf(id) != .f32) return null;
    return f.floatConstantOf(id);
}

fn limitLiteral(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) ?f64 {
    if (literal(f, id)) |value| return value;
    if (f.tagOf(id) != .call) return null;
    const call = f.callOf(id);
    if (call.args.len != 0 or module.isExternal(call.func)) return null;
    const callee = module.functionOf(call.func);
    if (callee.param_count != 0 or callee.blockCount() != 1 or callee.instsOf(callee.entry).len != 1) return null;
    const term = callee.terminatorOf(callee.entry);
    return if (callee.tagOf(term) == .ret) literal(callee, callee.unaryOf(term)) else null;
}

fn reads(f: *const mir.Mir, id: mir.InstId, local: mir.LocalId) bool {
    return f.tagOf(id) == .load and f.localOf(id) == local;
}

fn previousValue(f: *const mir.Mir, block: mir.BlockId, update: mir.InstId, local: mir.LocalId) ?mir.InstId {
    if (f.tagOf(update) != .add or f.typeOf(update) != .f32) return null;
    const pair = f.binaryOf(update);
    const previous = if (reads(f, pair.lhs, local) and literal(f, pair.rhs) == 1.0)
        pair.lhs
    else if (reads(f, pair.rhs, local) and literal(f, pair.lhs) == 1.0)
        pair.rhs
    else
        return null;
    // A counter load captured on an earlier iteration could exceed the
    // current bound. Require the actual increment to read this iteration.
    var found = false;
    for (f.instsOf(block)) |id| {
        if (id == previous) found = true;
        if (id == update) return if (found) previous else null;
    }
    return null;
}

/// The caller has proved that every cycle returns through this replay
/// header. The initial store runs once, and the only update executes under
/// the true bound. Both the comparison and `n + 1` then agree exactly, and
/// every load can reconstruct the source Float32 value without rounding.
pub fn prove(module: *const mir.Module, f: *const mir.Mir, cfg: Flow, header: mir.BlockId, inside: []const bool) ?Count {
    const branch = f.branchOf(f.terminatorOf(header));
    if (f.tagOf(branch.cond) != .cmp_lt or !inside[branch.then_block.index()] or inside[branch.else_block.index()]) return null;
    const condition = f.binaryOf(branch.cond);
    if (f.tagOf(condition.lhs) != .load or f.typeOf(condition.lhs) != .f32 or
        std.mem.indexOfScalar(mir.InstId, f.instsOf(header), condition.lhs) == null) return null;
    const local = f.localOf(condition.lhs);
    if (local.index() < f.param_count or f.slotRoleOf(local) != .value or f.locals[local.index()] != .f32) return null;
    const limit = floating.exactCount(limitLiteral(module, f, condition.rhs) orelse return null) orelse return null;

    var initial_store: mir.InstId = .none;
    var initial: u32 = undefined;
    var update: mir.InstId = .none;
    var previous: mir.InstId = undefined;
    for (cfg.reversePostorder()) |block| for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
        .addr_of => if (f.localOf(id) == local) return null,
        .load => if (f.localOf(id) == local and block == f.entry and initial_store == .none) return null,
        .store => {
            const stored = f.storeOf(id);
            if (stored.local != local) continue;
            if (block == f.entry and !inside[block.index()]) {
                if (initial_store != .none) return null;
                const value = literal(f, stored.value) orelse return null;
                // Integral storage cannot preserve a negative zero before
                // the first increment, including at an early exit.
                if (@as(u64, @bitCast(value)) >> 63 != 0) return null;
                initial = floating.exactCount(value) orelse return null;
                initial_store = id;
            } else {
                if (update != .none or block == header or !inside[block.index()] or !cfg.dominates(branch.then_block, block)) return null;
                previous = previousValue(f, block, stored.value, local) orelse return null;
                update = stored.value;
            }
        },
        else => {},
    };
    if (initial_store == .none or update == .none) return null;
    return .{
        .local = local,
        .initial_store = initial_store,
        .initial = initial,
        .update = update,
        .previous = previous,
        .condition = branch.cond,
        .tested = condition.lhs,
        .limit = limit,
    };
}
