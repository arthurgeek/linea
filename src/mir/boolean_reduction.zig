//! A counted, read-only scan through the full extent of a Boolean array.
const std = @import("std");
const mir = @import("mir.zig");
const types = @import("../sema/types.zig");

pub fn prove(pool: *const types.Typing, f: *const mir.Mir) ?mir.BooleanReduction {
    if (f.param_count != 1 or f.return_type != .bool_) return null;
    const parameter = mir.LocalId.at(0);
    const signature = switch (pool.get(f.signature)) {
        .callable => |signature| signature,
        else => return null,
    };
    const params = pool.callableParams(signature);
    if (params.len != 1 or params[0].convention != .read or params[0].stable_address) return null;
    const array = switch (pool.get(f.locals[0])) {
        .array => |array| array,
        else => return null,
    };
    if (array.element != .bool_ or f.slotRoleOf(parameter) != .managed_address) return null;
    const count = pool.arrayCount(array.length) orelse return null;

    // Enter the loop after exactly one zero initialization. Its header is
    // the first branch reached. Every other operation here is a pure value.
    const entry = Path.walk(f, f.entry, null) orelse return null;
    if (entry.terminal == .none or f.tagOf(entry.terminal) != .branch or entry.store == .none or entry.load != .none or entry.check != .none or entry.store_block == entry.block) return null;
    const initialize = f.storeOf(entry.store);
    if (!constant(f, initialize.value, .u64, 0)) return null;
    const counter = initialize.local;
    const header = f.branchOf(entry.terminal);
    const position = inRange(f, header.cond, counter, count) orelse return null;
    if (std.mem.indexOfScalar(mir.InstId, f.instsOf(entry.block), position) == null) return null;

    // The first value that can end the scan is the indexed Bool itself.
    // Neither the body nor its termination test has any other effects.
    const body = Path.walk(f, header.then_block, entry.block) orelse return null;
    if (body.terminal == .none or f.tagOf(body.terminal) != .branch or body.store != .none or body.load == .none) return null;
    if (body.check != .none) {
        const bounds = f.checkOf(body.check);
        if (bounds.kind != .index_out_of_bounds) return null;
        const index = inRange(f, bounds.value, counter, count) orelse return null;
        if (index != position and !body.contains(f, header.then_block, index)) return null;
    }
    const cell = f.unaryOf(body.load);
    if (f.typeOf(body.load) != .bool_ or f.tagOf(cell) != .field_addr) return null;
    const address = f.fieldAddrOf(cell);
    if (address.variant != .none or !localLoad(f, address.base, parameter)) return null;
    const index = if (localLoad(f, address.offset, counter)) address.offset else counterOperation(f, address.offset, .mul, counter) orelse return null;
    if (index != position and !body.contains(f, header.then_block, index)) return null;
    const branch = f.branchOf(body.terminal);
    const take_when = trueOn(f, branch.cond, body.load) orelse return null;

    // Exactly one arm returns the lane's truth. The other advances once and
    // goes straight back to the header. Exhaustion returns the identity.
    const exhausted = returned(f, header.else_block, entry.block) orelse return null;
    for ([2]bool{ take_when, !take_when }, [2]mir.BlockId{ branch.then_block, branch.else_block }, [2]mir.BlockId{ branch.else_block, branch.then_block }) |decides, stop, advance_from| {
        if (exhausted == decides or returned(f, stop, entry.block) != decides) continue;
        const step = Path.walk(f, advance_from, entry.block) orelse continue;
        if (step.block != entry.block or step.store == .none or step.load != .none) continue;
        const store = f.storeOf(step.store);
        if (store.local != counter) continue;
        var advance = store.value;
        if (step.check != .none) {
            const check = f.checkOf(step.check);
            if (step.check != advance or check.kind != .overflow) continue;
            advance = check.value;
        }
        const previous = counterOperation(f, advance, .add, counter) orelse continue;
        if (previous != position and !step.contains(f, advance_from, previous)) continue;
        return if (exhausted) .all else .any;
    }
    return null;
}

const Path = struct {
    block: mir.BlockId,
    terminal: mir.InstId = .none,
    store: mir.InstId = .none,
    store_block: ?mir.BlockId = null,
    load: mir.InstId = .none,
    check: mir.InstId = .none,

    fn walk(f: *const mir.Mir, start: mir.BlockId, stop: ?mir.BlockId) ?Path {
        var path: Path = .{ .block = start };
        // An unconditional cycle cannot yield a proof. The limit depends
        // only on this function's block extent, and each phase walks once.
        for (0..f.blockCount() + 1) |_| {
            if (path.block == stop) return path;
            for (f.instsOf(path.block)) |id| switch (f.tagOf(id)) {
                .constant, .load, .cmp_eq, .cmp_ne, .cmp_lt, .add, .mul, .field_addr => {},
                .store => {
                    if (!record(&path.store, id)) return null;
                    path.store_block = path.block;
                },
                .load_indirect => if (!record(&path.load, id)) return null,
                .check => if (!record(&path.check, id)) return null,
                else => return null,
            };
            const term = f.terminatorOf(path.block);
            if (f.tagOf(term) != .jump) {
                path.terminal = term;
                return path;
            }
            path.block = f.targetOf(term);
        }
        return null;
    }

    fn contains(path: Path, f: *const mir.Mir, start: mir.BlockId, instruction: mir.InstId) bool {
        var block = start;
        while (block != path.block) : (block = f.targetOf(f.terminatorOf(block))) {
            if (std.mem.indexOfScalar(mir.InstId, f.instsOf(block), instruction) != null) return true;
        }
        return path.terminal != .none and std.mem.indexOfScalar(mir.InstId, f.instsOf(block), instruction) != null;
    }

    fn record(slot: *mir.InstId, id: mir.InstId) bool {
        if (slot.* != .none) return false;
        slot.* = id;
        return true;
    }
};

fn constant(f: *const mir.Mir, id: mir.InstId, ty: types.TypeId, value: i128) bool {
    return f.tagOf(id) == .constant and f.typeOf(id) == ty and f.constantOf(id) == value;
}

fn localLoad(f: *const mir.Mir, id: mir.InstId, slot: mir.LocalId) bool {
    return f.tagOf(id) == .load and f.localOf(id) == slot;
}

fn inRange(f: *const mir.Mir, id: mir.InstId, counter: mir.LocalId, count: u32) ?mir.InstId {
    if (f.tagOf(id) != .cmp_lt) return null;
    const operands = f.binaryOf(id);
    if (f.typeOf(operands.lhs) != .u64 or !localLoad(f, operands.lhs, counter) or !constant(f, operands.rhs, .u64, count)) return null;
    return operands.lhs;
}

fn counterOperation(f: *const mir.Mir, id: mir.InstId, op: mir.Inst.Tag, counter: mir.LocalId) ?mir.InstId {
    if (f.tagOf(id) != op or f.typeOf(id) != .u64) return null;
    const operands = f.binaryOf(id);
    if (localLoad(f, operands.lhs, counter) and constant(f, operands.rhs, .u64, 1)) return operands.lhs;
    if (localLoad(f, operands.rhs, counter) and constant(f, operands.lhs, .u64, 1)) return operands.rhs;
    return null;
}

fn trueOn(f: *const mir.Mir, cond: mir.InstId, lane: mir.InstId) ?bool {
    if (cond == lane) return true;
    const tag = f.tagOf(cond);
    if (tag != .cmp_eq and tag != .cmp_ne) return null;
    const pair = f.binaryOf(cond);
    const other = if (pair.lhs == lane) pair.rhs else if (pair.rhs == lane) pair.lhs else return null;
    if (f.tagOf(other) != .constant or f.typeOf(other) != .bool_) return null;
    return (f.constantOf(other) != 0) == (tag == .cmp_eq);
}

fn returned(f: *const mir.Mir, start: mir.BlockId, header: mir.BlockId) ?bool {
    const path = Path.walk(f, start, header) orelse return null;
    if (path.terminal == .none or f.tagOf(path.terminal) != .ret or path.store != .none or path.load != .none or path.check != .none) return null;
    const result = f.unaryOf(path.terminal);
    if (f.tagOf(result) != .constant or f.typeOf(result) != .bool_) return null;
    return f.constantOf(result) != 0;
}
