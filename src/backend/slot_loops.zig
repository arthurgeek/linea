//! Proof for a straight counted walk over checked parameter-backed slots.
//! Emission tests both ranges and verifies that the only write range cannot
//! change either descriptor. On failure it executes the original loop.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const flow = @import("../mir/control_flow.zig");
const places_mod = @import("dynamic.zig");

const BlockId = mir.BlockId;
const InstId = mir.InstId;
const LocalId = mir.LocalId;
const Mir = mir.Mir;
const Module = mir.Module;
const Places = places_mod.Places;

pub const Field = struct { value: InstId, offset: u32 };
pub const Access = struct {
    owner: LocalId,
    base: Field,
    extent: Field,
    live: Field,
    stride: u64,
    address: InstId,
    checks: [5]InstId,
};

pub const Plan = struct {
    entry: BlockId,
    header: BlockId,
    body: BlockId,
    step: BlockId,
    exit: BlockId,
    count: InstId,
    read: Access,
    write: Access,

    pub fn skips(self: Plan, id: InstId) bool {
        for ([_]Access{ self.read, self.write }) |access|
            for (access.checks) |check| if (check == id) return true;
        return false;
    }
};

fn constant(f: *const Mir, id: InstId, value: u64) bool {
    return f.tagOf(id) == .constant and f.typeOf(id) == .u64 and f.constantOf(id) == value;
}

fn loadOf(f: *const Mir, id: InstId, local: LocalId) bool {
    return f.tagOf(id) == .load and f.localOf(id) == local;
}

fn isJump(f: *const Mir, block: BlockId, target: BlockId) bool {
    const term = f.terminatorOf(block);
    return f.tagOf(term) == .jump and f.targetOf(term) == target;
}

fn onlyPredecessor(cfg: flow.Facts, block: BlockId, expected: BlockId) bool {
    var predecessors = cfg.predecessors(block);
    return predecessors.next() == expected and predecessors.next() == null;
}

fn projection(f: *const Mir, places: Places, value: InstId) ?struct { owner: LocalId, field: Field } {
    const known = places.read(value) orelse return null;
    if (known.ty != .u64 or known.root != .parameter) return null;
    const owner = known.root.parameter;
    if (f.slotRoleOf(owner) != .managed_address or f.tagOf(value) != .load_indirect) return null;
    return .{ .owner = owner, .field = .{ .value = value, .offset = known.byte_offset } };
}

fn checks(f: *const Mir, id: InstId, ty: mir.TrapKind, value: InstId) bool {
    return f.tagOf(id) == .check and f.checkOf(id).kind == ty and f.checkOf(id).value == value;
}

fn slot(module: *const Module, f: *const Mir, places: Places, body: []const InstId, rank: usize, position: InstId) ?Access {
    const address = body[rank];
    const raw = f.rawAccessOf(address);
    const address_args = f.rawAddressOf(raw) orelse return null;
    const layout = module.layoutOf(f.typeOf(address));
    if (layout.size == 0 or layout.size % layout.alignment != 0) return null;
    // The checked address verifier holds the end, byte limit and alignment
    // checks to this address. The adjacent live and scale checks must also
    // describe this exact index and stride before we can omit any of them.
    const extra: usize = if (raw.alignment_check == .none) 0 else if (layout.size == layout.alignment) 4 else 5;
    if (rank < 11 + extra) return null;
    const run = body[rank - 11 - extra ..][0..10];
    const live_test, const live_check, const stride, const scaled, const scale_check, _, _, const end_check, _, const extent_check = run.*;
    if (end_check != raw.overflow_check or extent_check != raw.bounds_check or
        f.tagOf(live_test) != .cmp_lt or !checks(f, live_check, .index_out_of_bounds, live_test) or
        scaled != address_args.byte_offset or f.tagOf(scaled) != .mul or !checks(f, scale_check, .overflow, scaled) or
        !constant(f, stride, layout.size)) return null;
    const index = f.binaryOf(live_test);
    const scale = f.binaryOf(scaled);
    if (f.typeOf(index.lhs) != .u64 or f.typeOf(scaled) != .u64 or places.source(index.lhs) != position or
        scale.lhs != index.lhs or scale.rhs != stride) return null;
    const live = projection(f, places, index.rhs) orelse return null;
    const extent = projection(f, places, address_args.byte_extent) orelse return null;
    const base = projection(f, places, address_args.base) orelse return null;
    if (base.owner != live.owner or extent.owner != live.owner) return null;
    return .{
        .owner = live.owner,
        .base = base.field,
        .extent = extent.field,
        .live = live.field,
        .stride = layout.size,
        .address = address,
        .checks = .{ live_check, scale_check, end_check, extent_check, raw.alignment_check },
    };
}

/// A small leaf may trap, and the guarded walk runs it in the original
/// order. It can write its own stack slots and return into caller-owned
/// result storage. No address of either loop descriptor can be written.
fn localWritesOnly(gpa: std.mem.Allocator, module: *const Module, target: mir.FunctionId) !bool {
    if (module.isExternal(target)) return false;
    const f = module.functionOf(target);
    if (f.blockCount() != 1 or f.insts.len > 64 or f.tagOf(f.terminatorOf(f.entry)) != .ret) return false;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .load,
        .load_indirect,
        .constant,
        .addr_of,
        .field_addr,
        .check,
        .bit_cast,
        .add,
        .sub,
        .mul,
        .div,
        .rem,
        .neg,
        .cmp_lt,
        .cmp_le,
        .cmp_gt,
        .cmp_ge,
        .cmp_eq,
        .cmp_ne,
        .float_math,
        .int_to_float,
        .float_to_int,
        .float_extend,
        .float_truncate,
        => {},
        .store => if (f.slotRoleOf(f.storeOf(id).local) == .managed_address) return false,
        .store_indirect, .copy_value, .move_value => {
            const destination = places.at(f.binaryOf(id).lhs, f.typeOf(id)) orelse return false;
            if (destination.root != .local) return false;
        },
        else => return false,
    };
    return true;
}

fn stepping(f: *const Mir, step: BlockId, counter: LocalId) bool {
    const run = f.instsOf(step);
    if (run.len != 4) return false;
    const position, const one, const next, const save = run[0..4].*;
    return loadOf(f, position, counter) and constant(f, one, 1) and f.tagOf(next) == .add and
        f.binaryOf(next).lhs == position and f.binaryOf(next).rhs == one and f.tagOf(save) == .store and
        f.storeOf(save).local == counter and f.storeOf(save).value == next;
}

fn candidate(gpa: std.mem.Allocator, module: *const Module, f: *const Mir, cfg: flow.Facts, places: Places, unstable: []const bool, header: BlockId) !?Plan {
    const term = f.terminatorOf(header);
    if (f.tagOf(term) != .branch) return null;
    const branch = f.branchOf(term);
    const header_run = f.instsOf(header);
    if (header_run.len != 2 or header_run[1] != branch.cond or f.tagOf(branch.cond) != .cmp_lt) return null;
    const condition = f.binaryOf(branch.cond);
    const position = condition.lhs;
    if (header_run[0] != position or f.tagOf(position) != .load or f.typeOf(position) != .u64 or f.typeOf(condition.rhs) != .u64) return null;
    const counter = f.localOf(position);
    if (unstable[counter.index()] or counter.index() < f.param_count) return null;
    const body = branch.then_block;
    const body_end = f.terminatorOf(body);
    if (f.tagOf(body_end) != .jump or !onlyPredecessor(cfg, body, header)) return null;
    const step = f.targetOf(body_end);
    if (step == header or !onlyPredecessor(cfg, step, body) or !isJump(f, step, header) or !stepping(f, step, counter)) return null;
    if (branch.else_block == step or branch.else_block == header) return null;
    var incoming = cfg.predecessors(header);
    const first = incoming.next() orelse return null;
    const second = incoming.next() orelse return null;
    const entry = if (first == step) second else if (second == step) first else return null;
    if (incoming.next() != null or !isJump(f, entry, header)) return null;
    const entry_run = f.instsOf(entry);
    if (entry_run.len == 0) return null;
    const initialization = entry_run[entry_run.len - 1];
    if (f.tagOf(initialization) != .store or f.storeOf(initialization).local != counter or !constant(f, f.storeOf(initialization).value, 0)) return null;

    var accesses: [2]Access = undefined;
    var size: usize = 0;
    const run = f.instsOf(body);
    for (run, 0..) |id, rank| {
        if (f.tagOf(id) != .storage_addr) continue;
        if (size == accesses.len) return null;
        const access = slot(module, f, places, run, rank, position) orelse return null;
        if (unstable[access.owner.index()]) return null;
        accesses[size] = access;
        size += 1;
    }
    if (size != accesses.len) return null;

    var destination: InstId = .none;
    var called = false;
    for (run) |id| switch (f.tagOf(id)) {
        .store => {
            const local = f.storeOf(id).local;
            if (local == counter or local.index() < f.param_count or unstable[local.index()]) return null;
        },
        .store_indirect, .copy_value, .move_value => {
            if (destination != .none) return null;
            destination = f.binaryOf(id).lhs;
            if (destination != accesses[0].address and destination != accesses[1].address) return null;
        },
        .call => {
            if (called or !try localWritesOnly(gpa, module, f.callOf(id).func)) return null;
            called = true;
        },
        .load,
        .load_indirect,
        .constant,
        .addr_of,
        .field_addr,
        .storage_addr,
        .check,
        .bit_cast,
        .add,
        .sub,
        .mul,
        .div,
        .rem,
        .neg,
        .cmp_lt,
        .cmp_le,
        .cmp_gt,
        .cmp_ge,
        .cmp_eq,
        .cmp_ne,
        .float_math,
        .int_to_float,
        .float_to_int,
        .float_extend,
        .float_truncate,
        => {},
        else => return null,
    };
    if (destination == .none) return null;
    const write, const read = if (destination == accesses[0].address) .{ accesses[0], accesses[1] } else .{ accesses[1], accesses[0] };
    return .{ .entry = entry, .header = header, .body = body, .step = step, .exit = branch.else_block, .count = condition.rhs, .read = read, .write = write };
}

fn closed(gpa: std.mem.Allocator, f: *const Mir, plan: Plan) !bool {
    const inside = try gpa.alloc(bool, f.insts.len);
    defer gpa.free(inside);
    @memset(inside, false);
    for ([_]BlockId{ plan.header, plan.body, plan.step }) |block| {
        for (f.instsOf(block)) |id| inside[id.index()] = true;
        inside[f.terminatorOf(block).index()] = true;
    }
    for (inside, 0..) |inner, ordinal| {
        if (inner) continue;
        var scratch: [6]InstId = undefined;
        const operands = f.operandRefs(InstId.at(@intCast(ordinal)), &scratch);
        for ([_][]const InstId{ operands.fixed, operands.args }) |run|
            for (run) |operand| if (operand != .none and inside[operand.index()]) return false;
    }
    return true;
}

/// Retains at most one plan per function. Indexes and the CFG are sized by the
/// function and queried once. The disjoint straight bodies and bounded leaf
/// inspection keep the scan linear even when no loop qualifies.
pub fn discover(gpa: std.mem.Allocator, module: *const Module, f: *const Mir) !?Plan {
    if (f.param_count == 0 or f.blockCount() < 5 or f.loop_requests.len != 0) return null;
    var storage = false;
    for (f.insts.items(.tag)) |tag| if (tag == .storage_addr) {
        storage = true;
        break;
    };
    if (!storage) return null;
    var cfg = try flow.analyze(gpa, f);
    defer cfg.deinit(gpa);
    if (cfg.acyclic()) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const unstable = try gpa.alloc(bool, f.locals.len);
    defer gpa.free(unstable);
    @memset(unstable, false);
    for (0..f.insts.len) |ordinal| {
        const id = InstId.at(@intCast(ordinal));
        switch (f.tagOf(id)) {
            .addr_of => unstable[f.localOf(id).index()] = true,
            .store => if (f.storeOf(id).local.index() < f.param_count) {
                unstable[f.storeOf(id).local.index()] = true;
            },
            else => {},
        }
    }
    for (cfg.reversePostorder()) |header| {
        if (try candidate(gpa, module, f, cfg, places, unstable, header)) |plan|
            return if (try closed(gpa, f, plan)) plan else null;
    }
    return null;
}
