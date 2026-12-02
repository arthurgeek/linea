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
const TypeId = @import("../sema/types.zig").TypeId;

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

pub const Lookup = struct {
    table: LocalId,
    limit: u32,
    counter: LocalId,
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
    lookup: ?Lookup = null,

    pub fn skips(self: Plan, id: InstId) bool {
        for ([_]Access{ self.read, self.write }) |access|
            for (access.checks) |check| if (check == id) return true;
        return false;
    }
};

/// Verify a leaf that returns exactly one fixed-array element. All effects
/// besides the original index trap are the load or copy of those bytes.
fn lookupLimit(module: *const Module, target: mir.FunctionId, word: TypeId, stride: u64) ?u32 {
    if (module.isExternal(target)) return null;
    const f = module.functionOf(target);
    if (f.param_count != 2 or f.blockCount() != 1 or f.insts.len > 32 or f.return_type != word or
        f.locals[1] != .u64 or f.slotRoleOf(.at(0)) != .managed_address) return null;
    const table = switch (module.types.get(f.locals[0])) {
        .array => |array| array,
        else => return null,
    };
    const limit = module.types.arrayCount(table.length) orelse return null;
    // Both interval endpoints and every accepted index must be exact in f32.
    if (limit == 0 or limit > 1 << 24 or table.element != word or
        @as(u64, limit) * stride != module.layoutOf(f.locals[0]).size) return null;
    const terminal = f.terminatorOf(f.entry);
    if (f.tagOf(terminal) != .ret) return null;
    const returned = f.unaryOf(terminal);
    if (returned == .none) return null;
    var address: InstId = .none;
    var checked: InstId = .none;
    var copied = false;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .load, .addr_of, .cmp_lt, .mul => {},
        .field_addr => {
            if (address != .none) return null;
            address = id;
        },
        .check => {
            if (checked != .none or f.checkOf(id).kind != .index_out_of_bounds) return null;
            checked = f.checkOf(id).value;
        },
        .load_indirect => if (id != returned or f.unaryOf(id) != address) return null,
        .copy_value => {
            const copy = f.binaryOf(id);
            if (copied or f.typeOf(id) != word or copy.rhs != address or f.tagOf(copy.lhs) != .addr_of or
                f.tagOf(returned) != .addr_of or f.localOf(copy.lhs) != f.localOf(returned) or
                f.localOf(returned).index() < f.param_count) return null;
            copied = true;
        },
        else => return null,
    };
    if (address == .none or checked == .none or f.tagOf(checked) != .cmp_lt) return null;
    if (copied) {
        // Allow packed arrays of integer elements as well as scalar words.
        // This avoids reading padding or changing an aggregate's ownership.
        const array = switch (module.types.get(word)) {
            .array => |value| value,
            else => return null,
        };
        const element = array.element.integerInfo() orelse return null;
        const length = module.types.arrayCount(array.length) orelse return null;
        if (@as(u64, element.bits) * length != stride * 8) return null;
    } else {
        const integer = word.integerInfo() orelse return null;
        if (integer.bits != stride * 8 or f.tagOf(returned) != .load_indirect) return null;
    }
    const inspected = f.binaryOf(checked);
    const element = f.fieldAddrOf(address);
    if (!loadOf(f, inspected.lhs, .at(1)) or !constant(f, inspected.rhs, limit) or
        !loadOf(f, element.base, .at(0)) or f.tagOf(element.offset) != .mul) return null;
    const scale = f.binaryOf(element.offset);
    if (scale.lhs != inspected.lhs or !constant(f, scale.rhs, stride)) return null;
    return limit;
}

/// Account for every potentially observable operation before replacing the
/// scalar prefix. The retained scalar region handles a failed packet or tail.
fn packetLookup(module: *const Module, f: *const Mir, plan: Plan, unstable: []const bool) ?Lookup {
    if (f.typeOf(plan.read.address) != .f32 or plan.read.stride != 4) return null;
    const stride = plan.write.stride;
    if (stride > 8 or !std.math.isPowerOfTwo(stride)) return null;
    const word = f.typeOf(plan.write.address);
    const position = f.instsOf(plan.header)[0];
    var binder: ?LocalId = null;
    var sample: InstId = .none;
    var converted: InstId = .none;
    var lookup: InstId = .none;
    var table_arg: LocalId = undefined;
    var limit: u32 = 0;
    var written = false;
    for (f.instsOf(plan.body)) |id| switch (f.tagOf(id)) {
        .load, .constant, .addr_of, .field_addr, .cmp_lt, .cmp_le, .cmp_eq, .storage_addr => {},
        .add, .mul => if (f.typeOf(id) != .u64) return null,
        .rem => {
            const divisor = f.binaryOf(id).rhs;
            if (f.typeOf(id) != .u64 or f.tagOf(divisor) != .constant or f.constantOf(divisor) <= 0) return null;
        },
        .check => if (!plan.skips(id)) return null,
        .store => {
            const store = f.storeOf(id);
            if (binder != null or store.value != position) return null;
            binder = store.local;
        },
        .load_indirect => {
            if (id == plan.read.base.value or id == plan.read.extent.value or id == plan.read.live.value or
                id == plan.write.base.value or id == plan.write.extent.value or id == plan.write.live.value) continue;
            if (sample != .none or f.unaryOf(id) != plan.read.address or f.typeOf(id) != .f32) return null;
            sample = id;
        },
        .float_to_int => {
            if (converted != .none or f.unaryOf(id) != sample or f.typeOf(id) != .u64) return null;
            converted = id;
        },
        .call => {
            const call = f.callOf(id);
            if (lookup != .none or call.args.len != 2 or converted == .none or call.args[1] != converted or f.tagOf(call.args[0]) != .load) return null;
            table_arg = f.localOf(call.args[0]);
            if (table_arg.index() >= f.param_count or unstable[table_arg.index()] or f.slotRoleOf(table_arg) != .managed_address) return null;
            limit = lookupLimit(module, call.func, word, stride) orelse return null;
            lookup = id;
        },
        .store_indirect, .copy_value, .move_value => {
            const store = f.binaryOf(id);
            if (written or lookup == .none or store.lhs != plan.write.address or store.rhs != lookup or f.typeOf(id) != word) return null;
            written = true;
        },
        else => return null,
    };
    if (!written) return null;
    const bound = binder orelse return null;
    for (0..f.blockCount()) |ordinal| {
        const block = BlockId.at(@intCast(ordinal));
        if (block == plan.body) continue;
        for (f.instsOf(block)) |id| if (loadOf(f, id, bound)) return null;
    }
    return .{ .table = table_arg, .limit = limit, .counter = f.localOf(position) };
}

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
        if (try candidate(gpa, module, f, cfg, places, unstable, header)) |plan| {
            if (!try closed(gpa, f, plan)) return null;
            var selected = plan;
            selected.lookup = packetLookup(module, f, plan, unstable);
            return selected;
        }
    }
    return null;
}
