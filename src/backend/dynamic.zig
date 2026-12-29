//! A bounded topology witness over ordinary verified MIR. This is NOT a
//! scheduling certificate: no emitter may consume it without cursor, append,
//! capacity, allocation/privacy and publication verification.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const TypeId = @import("../sema/types.zig").TypeId;
const DeclId = @TypeOf(@as(mir.Origin, undefined).decl);

pub const Walk = struct {
    function: mir.FunctionId,
    entry_predecessor: mir.BlockId,
    header: mir.BlockId,
    body: mir.BlockId,
    latch: mir.BlockId,
    normal_exit: mir.BlockId,
    made: mir.InstId,
    count: mir.InstId,
    reserve: mir.InstId,
    reserve_unwrap: mir.InstId,
    cursor_factory: mir.InstId,
    next: mir.InstId,
    callback: mir.InstId,
    callback_argument: mir.InstId,
    direct_target: mir.FunctionId,
    payload_offset: u32,
    append: mir.InstId,
    append_unwrap: mir.InstId,
    finish: mir.InstId,
    finish_unwrap: mir.InstId,
    result: mir.LocalId,
    cursor: mir.LocalId,
};

const Definition = struct { value: mir.InstId = .none, store: mir.InstId = .none, multiple: bool = false };
const Position = struct { block: mir.BlockId, rank: usize };
const View = struct {
    definitions: []Definition,
    roots: []mir.InstId,
    positions: []Position,

    fn init(gpa: std.mem.Allocator, f: *const mir.Mir) !View {
        const definitions = try gpa.alloc(Definition, f.locals.len);
        errdefer gpa.free(definitions);
        @memset(definitions, .{});
        const positions = try gpa.alloc(Position, f.insts.len);
        errdefer gpa.free(positions);
        @memset(positions, .{ .block = f.entry, .rank = std.math.maxInt(usize) });
        for (0..f.blockCount()) |ordinal| {
            const block = mir.BlockId.at(@intCast(ordinal));
            for (f.instsOf(block), 0..) |id, rank| {
                positions[id.index()] = .{ .block = block, .rank = rank };
                if (f.tagOf(id) != .store) continue;
                const store = f.storeOf(id);
                const definition = &definitions[store.local.index()];
                if (definition.value != .none) definition.multiple = true;
                definition.value = store.value;
                definition.store = id;
            }
            positions[f.terminatorOf(block).index()] = .{ .block = block, .rank = f.instsOf(block).len };
        }
        const roots = try gpa.alloc(mir.InstId, f.insts.len);
        errdefer gpa.free(roots);
        @memset(roots, .none);
        // One linear canonicalization, not a repeated ancestor walk. Only a
        // unique scalar assignment in the same preceding block or entry is
        // transported; memory joins and forward/cyclic local definitions are
        // deliberately unknown to this bounded structural proof.
        for (roots, 0..) |*root, ordinal| {
            const id = mir.InstId.at(@intCast(ordinal));
            root.* = id;
            switch (f.tagOf(id)) {
                .check => {
                    const value = f.checkOf(id).value;
                    root.* = if (value.index() < ordinal) roots[value.index()] else .none;
                },
                .load => {
                    const definition = definitions[f.localOf(id).index()];
                    if (definition.multiple or definition.value == .none) continue;
                    if (definition.value.index() >= ordinal) {
                        root.* = .none;
                        continue;
                    }
                    const at = positions[ordinal];
                    const assigned = positions[definition.store.index()];
                    if ((assigned.block == at.block and assigned.rank < at.rank) or
                        (assigned.block == f.entry and at.block != f.entry)) root.* = roots[definition.value.index()];
                },
                else => {},
            }
        }
        return .{ .definitions = definitions, .roots = roots, .positions = positions };
    }

    fn deinit(self: View, gpa: std.mem.Allocator) void {
        gpa.free(self.roots);
        gpa.free(self.positions);
        gpa.free(self.definitions);
    }

    fn scalar(self: View, id: mir.InstId) mir.InstId {
        return if (id == .none) .none else self.roots[id.index()];
    }
};

fn calls(f: *const mir.Mir, block: mir.BlockId, result: []mir.InstId) ?[]const mir.InstId {
    var count: usize = 0;
    for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
        .call, .call_indirect => {
            if (count == result.len) return null;
            result[count] = id;
            count += 1;
        },
        .call_noreturn, .call_indirect_noreturn => return null,
        else => {},
    };
    return result[0..count];
}

fn args(f: *const mir.Mir, call: mir.InstId) []const mir.InstId {
    return if (f.tagOf(call) == .call) f.callOf(call).args else f.indirectCallOf(call).args;
}

fn localAddress(f: *const mir.Mir, id: mir.InstId) ?mir.LocalId {
    return if (f.tagOf(id) == .addr_of) f.localOf(id) else null;
}

fn sameLocal(f: *const mir.Mir, id: mir.InstId, local: mir.LocalId) bool {
    return (localAddress(f, id) orelse return false) == local;
}

fn constant(f: *const mir.Mir, id: mir.InstId, ty: TypeId, value: u64) bool {
    return f.tagOf(id) == .constant and f.typeOf(id) == ty and f.constantOf(id) == value;
}

fn direct(f: *const mir.Mir, id: mir.InstId, arity: usize) bool {
    return f.tagOf(id) == .call and f.callOf(id).args.len == arity;
}

fn metadataStore(f: *const mir.Mir, id: mir.InstId, locations: []const mir.InstId) bool {
    const store = f.binaryOf(id);
    if (f.tagOf(store.rhs) != .source_site or f.tagOf(store.lhs) != .field_addr) return false;
    const field = f.binaryOf(store.lhs);
    if (f.tagOf(field.rhs) != .constant) return false;
    for (locations) |location| if (field.lhs == location) return true;
    return false;
}

/// Discover one exact source loop and retain real instruction identities.
/// Every answer still needs independent semantic helper verification. No
/// library/type/function spelling is consulted here.
/// A direct unary adapter can be removed only when the verified body does
/// not observe its receiver or unit worker and forwards the scalar unchanged.
/// Address formation and a dead unit borrow are harmless; all loads, stores,
/// calls and the return are independently constrained.
fn unaryAdapter(module: *const mir.Module, function: mir.FunctionId, element: TypeId) ?mir.FunctionId {
    if (module.isExternal(function)) return null;
    const f = module.functionOf(function);
    if (f.param_count != 3 or f.blockCount() != 1 or f.return_type != element or
        f.slotRoleOf(.at(0)) != .managed_address or f.slotRoleOf(.at(1)) != .managed_address or
        f.locals[1] != .unit or f.locals[2] != element or f.slotRoleOf(.at(2)) != .value) return null;
    const end = f.terminatorOf(f.entry);
    if (f.tagOf(end) != .ret) return null;
    const called = f.unaryOf(end);
    if (f.tagOf(called) != .call) return null;
    const call = f.callOf(called);
    if (call.args.len != 1 or module.isExternal(call.func)) return null;
    const target = module.functionOf(call.func);
    if (target.param_count != 1 or target.locals[0] != element or target.slotRoleOf(.at(0)) != .value or target.return_type != element) return null;
    const argument = call.args[0];
    if (f.tagOf(argument) != .load or f.localOf(argument) != mir.LocalId.at(2)) return null;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant => {},
        .load => {
            const local = f.localOf(id);
            if (local.index() >= f.param_count or (local == mir.LocalId.at(2) and id != argument)) return null;
        },
        .borrow => {
            const base = f.unaryOf(id);
            if (f.tagOf(base) != .load or f.localOf(base) != mir.LocalId.at(1)) return null;
        },
        .field_addr => {
            const field = f.binaryOf(id);
            if (f.tagOf(field.lhs) != .load or f.localOf(field.lhs) != mir.LocalId.at(0) or f.tagOf(field.rhs) != .constant) return null;
        },
        .store => {
            const stored = f.storeOf(id);
            if (stored.local.index() < f.param_count or f.tagOf(stored.value) != .borrow) return null;
        },
        .call => if (id != called) return null,
        else => return null,
    };
    return call.func;
}

pub fn discover(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId) !?Walk {
    const f = module.functionOf(function);
    if ((f.param_count != 2 and f.param_count != 3) or f.blockCount() != 5) return null;
    const row: mir.LoopCall = if (f.loop_calls.len == 1) f.loop_calls[0] else adapted: {
        // Retained numeric call memberships identify unary source calls.
        // A worker adapter has three source operands; recover only the
        // candidate's fixed five-block topology, then prove it below.
        if (f.param_count != 3 or f.loop_calls.len != 0) return null;
        const entry = f.terminatorOf(f.entry);
        if (f.tagOf(entry) != .jump) return null;
        const header = f.targetOf(entry);
        const term = f.terminatorOf(header);
        if (f.tagOf(term) != .branch) return null;
        const latch = f.branchOf(term).then_block;
        var buffer: [3]mir.InstId = undefined;
        const body_calls = calls(f, latch, &buffer) orelse return null;
        if (body_calls.len != 3) return null;
        break :adapted .{ .header = header, .latch = latch, .call = body_calls[0] };
    };
    const callback = row.call;
    if (!f.typeOf(callback).isFloat()) return null;
    const arguments = args(f, callback);
    const adapted = f.param_count == 3;
    var direct_target: mir.FunctionId = .none;
    if (adapted) {
        if (f.tagOf(callback) != .call or arguments.len != 3 or
            f.slotRoleOf(.at(1)) != .managed_address or f.slotRoleOf(.at(2)) != .managed_address or f.locals[2] != .unit) return null;
        for (arguments[0..2], 1..) |argument, ordinal| {
            if (f.tagOf(argument) != .load or f.localOf(argument).index() != ordinal) return null;
        }
        direct_target = unaryAdapter(module, f.callOf(callback).func, f.typeOf(callback)) orelse return null;
    } else {
        if (arguments.len != 1) return null;
        if (f.tagOf(callback) == .call) direct_target = f.callOf(callback).func;
    }
    const callback_argument = arguments[arguments.len - 1];
    if (f.typeOf(callback_argument) != f.typeOf(callback)) return null;
    const entry_jump = f.terminatorOf(f.entry);
    if (f.tagOf(entry_jump) != .jump or f.targetOf(entry_jump) != row.header) return null;
    const header_term = f.terminatorOf(row.header);
    if (f.tagOf(header_term) != .branch) return null;
    const branch = f.branchOf(header_term);
    const body = branch.then_block;
    const runout = branch.else_block;
    if (body != row.latch or f.tagOf(f.terminatorOf(body)) != .jump or f.targetOf(f.terminatorOf(body)) != row.header) return null;
    if (f.instsOf(runout).len != 0 or f.tagOf(f.terminatorOf(runout)) != .jump) return null;
    const exit = f.targetOf(f.terminatorOf(runout));
    const returned = f.terminatorOf(exit);
    if (f.tagOf(returned) != .ret) return null;
    const result = localAddress(f, f.unaryOf(returned)) orelse return null;
    if (result.index() < f.param_count or f.locals[result.index()] != f.return_type) return null;
    const blocks = [_]mir.BlockId{ f.entry, row.header, body, runout, exit };
    for (blocks, 0..) |block, i| for (blocks[0..i]) |prior| if (block == prior) return null;
    var entry_buffer: [5]mir.InstId = undefined;
    var header_buffer: [1]mir.InstId = undefined;
    var body_buffer: [3]mir.InstId = undefined;
    var exit_buffer: [2]mir.InstId = undefined;
    const entry_calls = calls(f, f.entry, &entry_buffer) orelse return null;
    const header_calls = calls(f, row.header, &header_buffer) orelse return null;
    const body_calls = calls(f, body, &body_buffer) orelse return null;
    const exit_calls = calls(f, exit, &exit_buffer) orelse return null;
    if (entry_calls.len != 5 or header_calls.len != 1 or body_calls.len != 3 or exit_calls.len != 2 or body_calls[0] != callback) return null;
    const made = entry_calls[0];
    const count = entry_calls[1];
    const reserve = entry_calls[2];
    const reserve_unwrap = entry_calls[3];
    const factory = entry_calls[4];
    const next = header_calls[0];
    const append = body_calls[1];
    const append_unwrap = body_calls[2];
    const finish = exit_calls[0];
    const finish_unwrap = exit_calls[1];
    if (!direct(f, made, 0) or f.typeOf(made) != f.return_type or !direct(f, count, 1) or f.typeOf(count) != .u64 or
        !direct(f, reserve, 2) or !direct(f, reserve_unwrap, 2) or !direct(f, factory, 1) or !direct(f, next, 1) or
        !direct(f, append, 2) or !direct(f, append_unwrap, 2) or !direct(f, finish, 1) or !direct(f, finish_unwrap, 2)) return null;
    if (!sameLocal(f, args(f, count)[0], .at(0)) or !sameLocal(f, args(f, factory)[0], .at(0)) or
        !sameLocal(f, args(f, reserve)[0], result) or args(f, reserve)[1] != count or args(f, reserve_unwrap)[0] != reserve or
        !sameLocal(f, args(f, append)[0], result) or args(f, append)[1] != callback or args(f, append_unwrap)[0] != append or
        args(f, finish_unwrap)[0] != finish) return null;
    const cursor = localAddress(f, args(f, next)[0]) orelse return null;
    if (cursor.index() < f.param_count or cursor == result or !sameLocal(f, args(f, finish)[0], cursor)) return null;
    const condition = branch.cond;
    if (f.tagOf(condition) != .cmp_eq) return null;
    const compared = f.binaryOf(condition);
    if (!constant(f, compared.rhs, .u64, 1) or f.tagOf(compared.lhs) != .load_indirect or f.unaryOf(compared.lhs) != next) return null;
    const view = try View.init(gpa, f);
    defer view.deinit(gpa);
    const input_value = view.scalar(callback_argument);
    if (input_value == .none or f.tagOf(input_value) != .load_indirect) return null;
    const input_at = f.unaryOf(input_value);
    if (f.tagOf(input_at) != .field_addr or f.binaryOf(input_at).lhs != next) return null;
    const payload_index = f.binaryOf(input_at).rhs;
    if (f.tagOf(payload_index) != .constant or f.typeOf(payload_index) != .u64 or f.constantOf(payload_index) > std.math.maxInt(u32)) return null;
    const payload_offset: u32 = @intCast(f.constantOf(payload_index));
    var output_initializer = mir.InstId.none;
    var cursor_initializer = mir.InstId.none;
    const locations = [_]mir.InstId{ args(f, reserve_unwrap)[1], args(f, append_unwrap)[1], args(f, finish_unwrap)[1] };
    for (blocks) |block| for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
        .constant, .addr_of, .field_addr, .source_site => {},
        .call, .call_indirect => {}, // Counts/order/arguments were checked above.
        .move_value => {
            const moved = f.binaryOf(id);
            const output = sameLocal(f, moved.lhs, result) and moved.rhs == made;
            const input_cursor = sameLocal(f, moved.lhs, cursor) and moved.rhs == factory;
            if (!output and !input_cursor) return null;
            // The new guard reads both slots at the end of entry. Counting
            // constructor moves elsewhere in the cycle proves too little.
            const initialized = view.positions[id.index()];
            const produced = view.positions[(if (output) made else factory).index()];
            if (initialized.block != f.entry or produced.block != f.entry or produced.rank >= initialized.rank) return null;
            if (output) {
                if (output_initializer != .none) return null;
                output_initializer = id;
            } else {
                if (cursor_initializer != .none) return null;
                cursor_initializer = id;
            }
        },
        .cmp_eq => if (id != condition) return null,
        .load_indirect => if (id != compared.lhs and id != input_value) return null,
        .load => {
            if (view.scalar(id) != input_value) {
                if (adapted and (id == arguments[0] or id == arguments[1])) continue;
                if (f.tagOf(callback) != .call_indirect or f.indirectCallOf(callback).callee != id or f.localOf(id) != mir.LocalId.at(1)) return null;
            }
        },
        .store => {
            const store = f.storeOf(id);
            if (store.value != input_value or f.typeOf(id) != f.typeOf(callback_argument) or view.definitions[store.local.index()].multiple) return null;
        },
        .store_indirect => if (!metadataStore(f, id, &locations)) return null,
        else => return null,
    };
    if (output_initializer == .none or cursor_initializer == .none or output_initializer == cursor_initializer) return null;
    return .{ .function = function, .entry_predecessor = f.entry, .header = row.header, .body = body, .latch = row.latch, .normal_exit = exit, .made = made, .count = count, .reserve = reserve, .reserve_unwrap = reserve_unwrap, .cursor_factory = factory, .next = next, .callback = callback, .callback_argument = callback_argument, .direct_target = direct_target, .payload_offset = payload_offset, .append = append, .append_unwrap = append_unwrap, .finish = finish, .finish_unwrap = finish_unwrap, .result = result, .cursor = cursor };
}

/// A place in its summary's FunctionId scope. A returned root identifies the
/// caller-owned result slot of one real MIR call; it implies no heap freshness.
pub const Root = union(enum) { parameter: mir.LocalId, local: mir.LocalId, returned: mir.InstId };
pub const Projection = struct { root: Root, byte_offset: u32, ty: TypeId };
pub const CursorShape = struct {
    function: mir.FunctionId,
    element: TypeId,
    base: Projection,
    byte_extent: Projection,
    current: Projection,
    end: Projection,
    checked_address: mir.InstId,
    loaded: mir.InstId,
    increment: mir.InstId,
    none_block: mir.BlockId,
    some_block: mir.BlockId,
    payload_offset: u32,
};

const Attributes = @import("../mir/verify.zig");
const Places = struct {
    gpa: std.mem.Allocator,
    f: *const mir.Mir,
    values: []Attributes.Address,
    scalar: View,

    fn init(gpa: std.mem.Allocator, module: *const mir.Module, f: *const mir.Mir) !Places {
        const values = try gpa.alloc(Attributes.Address, f.insts.len);
        errdefer gpa.free(values);
        Attributes.attribute(module, f, values);
        const scalar = try View.init(gpa, f);
        return .{ .gpa = gpa, .f = f, .values = values, .scalar = scalar };
    }

    fn deinit(self: Places) void {
        self.scalar.deinit(self.gpa);
        self.gpa.free(self.values);
    }

    fn at(self: Places, id: mir.InstId, ty: TypeId) ?Projection {
        const value = self.values[id.index()];
        if (value.malformed or value.computed()) return null;
        const root, const offset = switch (value.origin) {
            .slot, .lent => |known| .{ if (known.local.index() < self.f.param_count) Root{ .parameter = known.local } else Root{ .local = known.local }, known.off },
            .returned => |known| returned: {
                const call = switch (value.carrier) {
                    .inst => |id_of_call| id_of_call,
                    else => return null,
                };
                if (self.f.tagOf(call) != .call and self.f.tagOf(call) != .call_indirect) return null;
                break :returned .{ Root{ .returned = call }, known.off };
            },
            else => return null,
        };
        return .{ .root = root, .byte_offset = offset, .ty = ty };
    }

    fn read(self: Places, value: mir.InstId) ?Projection {
        const id = self.scalar.scalar(value);
        if (id == .none or self.f.tagOf(id) != .load_indirect) return null;
        return self.at(self.f.unaryOf(id), self.f.typeOf(id));
    }
};

fn parameter(projection: Projection, ordinal: u32) bool {
    return switch (projection.root) {
        .parameter => |id| id == mir.LocalId.at(ordinal),
        else => false,
    };
}

fn sameProjection(a: Projection, b: Projection) bool {
    return std.meta.eql(a, b);
}

fn jumpTo(f: *const mir.Mir, block: mir.BlockId, target: mir.BlockId) bool {
    const end = f.terminatorOf(block);
    if (f.tagOf(end) != .jump or f.targetOf(end) != target) return false;
    for (f.instsOf(block)) |id| if (!constant(f, id, .unit, 0)) return false;
    return true;
}

/// This proof checks the exact cursor semantics independently of caller names:
/// None at equality, otherwise one checked load and a +1 cursor update, with
/// that loaded scalar returned in the same payload position the caller reads.
/// Allocation/privacy/append remain separate obligations.
pub fn cursorShape(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, element: TypeId, payload_offset: u32) !?CursorShape {
    const f = module.functionOf(function);
    if (!element.isFloat() or f.param_count != 1 or f.slotRoleOf(.at(0)) != .managed_address or f.blockCount() != 5) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const header = f.terminatorOf(f.entry);
    if (f.tagOf(header) != .branch) return null;
    const branch = f.branchOf(header);
    if (f.tagOf(branch.cond) != .cmp_eq) return null;
    const compared = f.binaryOf(branch.cond);
    const current = places.read(compared.lhs) orelse return null;
    const end = places.read(compared.rhs) orelse return null;
    if (!parameter(current, 0) or !parameter(end, 0) or current.ty != .u64 or end.ty != .u64 or sameProjection(current, end)) return null;
    const none_block = branch.then_block;
    const corridor = branch.else_block;
    const corridor_end = f.terminatorOf(corridor);
    if (f.tagOf(corridor_end) != .jump or f.instsOf(corridor).len != 0) return null;
    const some_block = f.targetOf(corridor_end);
    if (!jumpTo(f, corridor, some_block)) return null;
    const none_return = f.terminatorOf(none_block);
    const some_return = f.terminatorOf(some_block);
    if (f.tagOf(none_return) != .ret or f.tagOf(some_return) != .ret) return null;
    const none_local = localAddress(f, f.unaryOf(none_return)) orelse return null;
    const some_local = localAddress(f, f.unaryOf(some_return)) orelse return null;
    if (none_local.index() < f.param_count or some_local.index() < f.param_count or none_local == some_local) return null;
    var address = mir.InstId.none;
    var loaded = mir.InstId.none;
    var increment = mir.InstId.none;
    var base: ?Projection = null;
    var extent: ?Projection = null;
    var none_tags: usize = 0;
    var some_tags: usize = 0;
    var payloads: usize = 0;
    for (0..f.blockCount()) |ordinal| {
        const block = mir.BlockId.at(@intCast(ordinal));
        if (block != f.entry and block != none_block and block != some_block and !jumpTo(f, block, some_block)) return null;
        for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
            .call,
            .call_noreturn,
            .call_indirect,
            .call_indirect_noreturn,
            .store_raw,
            .copy_value,
            .move_value,
            => return null,
            .storage_addr => {
                if (block != some_block or f.typeOf(id) != element or address != .none) return null;
                address = id;
                const storage = f.rawAddressOf(f.rawAccessOf(id)) orelse return null;
                base = places.read(storage.base) orelse return null;
                extent = places.read(storage.byte_extent) orelse return null;
                if (!parameter(base.?, 0) or !parameter(extent.?, 0) or base.?.ty != .u64 or extent.?.ty != .u64) return null;
                const scaled = places.scalar.scalar(storage.byte_offset);
                if (scaled == .none or f.tagOf(scaled) != .mul) return null;
                const multiply = f.binaryOf(scaled);
                const index = places.read(multiply.lhs) orelse return null;
                const stride = places.scalar.scalar(multiply.rhs);
                if (!sameProjection(index, current) or stride == .none or !constant(f, stride, .u64, element.floatBits().? / 8)) return null;
            },
            .load_indirect => if (address != .none and f.unaryOf(id) == address) {
                if (block != some_block or f.typeOf(id) != element or loaded != .none) return null;
                loaded = id;
            },
            .store_indirect => {
                const store = f.binaryOf(id);
                const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
                const value = places.scalar.scalar(store.rhs);
                if (sameProjection(destination, current)) {
                    if (block != some_block or increment != .none or value == .none or f.tagOf(value) != .add) return null;
                    const add = f.binaryOf(value);
                    const before = places.read(add.lhs) orelse return null;
                    const one = places.scalar.scalar(add.rhs);
                    if (!sameProjection(before, current) or one == .none or !constant(f, one, .u64, 1)) return null;
                    increment = id;
                } else switch (destination.root) {
                    .local => |local| {
                        if (local == none_local and block == none_block and destination.byte_offset == 0 and value != .none and constant(f, value, .u64, 0)) {
                            none_tags += 1;
                        } else if (local == some_local and block == some_block and destination.byte_offset == 0 and value != .none and constant(f, value, .u64, 1)) {
                            some_tags += 1;
                        } else if (local == some_local and block == some_block and destination.byte_offset == payload_offset and destination.ty == element and value == loaded and loaded != .none) {
                            payloads += 1;
                        } else return null;
                    },
                    else => return null,
                }
            },
            .constant, .addr_of, .field_addr, .load, .mul, .add, .rem, .cmp_eq, .cmp_le, .check => {},
            .store => if (f.storeOf(id).local.index() < f.param_count) return null,
            else => return null,
        };
    }
    if (address == .none or loaded == .none or increment == .none or none_tags != 1 or some_tags != 1 or payloads != 1) return null;
    // Every other load is one of the proved scalar cursor/storage fields.
    // Unrelated pointer reads cannot hide behind a valid primary RawAccess.
    for (0..f.insts.len) |ordinal| {
        const id = mir.InstId.at(@intCast(ordinal));
        if (f.tagOf(id) != .load_indirect or id == loaded) continue;
        const from = places.read(id) orelse return null;
        if (!sameProjection(from, base.?) and !sameProjection(from, extent.?) and !sameProjection(from, current) and !sameProjection(from, end)) return null;
    }
    const distinct = [_]Projection{ base.?, extent.?, current, end };
    for (distinct, 0..) |field, ordinal| for (distinct[0..ordinal]) |earlier| if (field.byte_offset == earlier.byte_offset) return null;
    return .{ .function = function, .element = element, .base = base.?, .byte_extent = extent.?, .current = current, .end = end, .checked_address = address, .loaded = loaded, .increment = increment, .none_block = none_block, .some_block = some_block, .payload_offset = payload_offset };
}

pub const FactoryShape = struct {
    function: mir.FunctionId,
    input_base: Projection,
    input_extent: Projection,
    input_count: Projection,
    first_move: mir.InstId,
    second_move: mir.InstId,
    zero_store: mir.InstId,
    count_store: mir.InstId,
};

/// A scalar field getter has no hidden effect or computation. The returned
/// projection is scoped by this function's canonical parameter zero.
pub fn getter(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId) !?Projection {
    const f = module.functionOf(function);
    if (f.param_count != 1 or f.blockCount() != 1 or f.slotRoleOf(.at(0)) != .managed_address) return null;
    switch (module.representationOf(f.return_type).computation) {
        .integer, .enum_tag, .boolean => {},
        else => return null,
    }
    const end = f.terminatorOf(f.entry);
    if (f.tagOf(end) != .ret) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const answer = places.scalar.scalar(f.unaryOf(end));
    const field = places.read(answer) orelse return null;
    if (!parameter(field, 0) or field.ty != f.return_type) return null;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .field_addr => {},
        .load => if (f.localOf(id) != mir.LocalId.at(0)) return null,
        .load_indirect => if (id != answer) return null,
        else => return null,
    };
    return field;
}

fn localRoot(projection: Projection, local: mir.LocalId) bool {
    return switch (projection.root) {
        .local => |id| id == local,
        else => false,
    };
}

fn throughStorage(source: Projection, destination: Projection, size: u32, field: Projection) ?Projection {
    if (field.byte_offset < destination.byte_offset or field.byte_offset - destination.byte_offset > size or size - (field.byte_offset - destination.byte_offset) < 8) return null;
    const sum = @addWithOverflow(source.byte_offset, field.byte_offset - destination.byte_offset);
    if (sum[1] != 0) return null;
    const offset = sum[0];
    return .{ .root = source.root, .byte_offset = offset, .ty = field.ty };
}

/// Verify the concrete factory's field transport: move the same storage,
/// initialize cursor zero, and copy its exact source count. No allocation or
/// call contract is inferred here; the original factory still executes.
pub fn factoryShape(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, cursor: CursorShape) !?FactoryShape {
    const f = module.functionOf(function);
    const next = module.functionOf(cursor.function);
    if (f.param_count != 1 or f.blockCount() != 1 or f.return_type != next.locals[0]) return null;
    const returned = f.terminatorOf(f.entry);
    if (f.tagOf(returned) != .ret) return null;
    const answer = localAddress(f, f.unaryOf(returned)) orelse return null;
    if (answer.index() < f.param_count) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    var first = mir.InstId.none;
    var second = mir.InstId.none;
    var intermediate: ?mir.LocalId = null;
    var input_storage: ?Projection = null;
    var output_storage: ?Projection = null;
    var storage_type: TypeId = .poison;
    var storage_size: u32 = 0;
    var zero_store = mir.InstId.none;
    var count_store = mir.InstId.none;
    var input_count: ?Projection = null;
    var scalar_store = mir.InstId.none;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .addr_of, .field_addr => {},
        .move_value => {
            const moved = f.binaryOf(id);
            const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
            const source = places.at(moved.rhs, f.typeOf(id)) orelse return null;
            if (first == .none) {
                if (!parameter(source, 0) or destination.byte_offset != 0) return null;
                intermediate = switch (destination.root) {
                    .local => |local| local,
                    else => return null,
                };
                if (intermediate.? == answer) return null;
                first = id;
                input_storage = source;
                storage_type = f.typeOf(id);
                storage_size = module.layoutOf(storage_type).size;
            } else if (second == .none) {
                if (f.typeOf(id) != storage_type or !localRoot(source, intermediate.?) or source.byte_offset != 0 or !localRoot(destination, answer)) return null;
                second = id;
                output_storage = destination;
            } else return null;
        },
        .load => {}, // Scalar transport is checked through the unique assignment index.
        .load_indirect => {
            const field = places.read(id) orelse return null;
            if (!parameter(field, 0) or field.ty != .u64) return null;
        },
        .store => {
            const store = f.storeOf(id);
            if (scalar_store != .none or store.local.index() < f.param_count or f.typeOf(id) != .u64) return null;
            const field = places.read(store.value) orelse return null;
            if (!parameter(field, 0) or field.ty != .u64) return null;
            scalar_store = id;
        },
        .store_indirect => {
            const store = f.binaryOf(id);
            const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
            if (!localRoot(destination, answer) or destination.ty != .u64) return null;
            const value = places.scalar.scalar(store.rhs);
            if (destination.byte_offset == cursor.current.byte_offset) {
                if (zero_store != .none or value == .none or !constant(f, value, .u64, 0)) return null;
                zero_store = id;
            } else if (destination.byte_offset == cursor.end.byte_offset) {
                if (count_store != .none) return null;
                input_count = places.read(value) orelse return null;
                if (!parameter(input_count.?, 0) or input_count.?.ty != .u64) return null;
                count_store = id;
            } else return null;
        },
        else => return null,
    };
    if (first == .none or second == .none or zero_store == .none or count_store == .none or scalar_store == .none) return null;
    const base = throughStorage(input_storage.?, output_storage.?, storage_size, cursor.base) orelse return null;
    const extent = throughStorage(input_storage.?, output_storage.?, storage_size, cursor.byte_extent) orelse return null;
    // Cursor/count fields must not overwrite the storage transport itself.
    const sum = @addWithOverflow(output_storage.?.byte_offset, storage_size);
    if (sum[1] != 0) return null;
    const storage_end = sum[0];
    if ((cursor.current.byte_offset >= output_storage.?.byte_offset and cursor.current.byte_offset < storage_end) or
        (cursor.end.byte_offset >= output_storage.?.byte_offset and cursor.end.byte_offset < storage_end)) return null;
    return .{ .function = function, .input_base = base, .input_extent = extent, .input_count = input_count.?, .first_move = first, .second_move = second, .zero_store = zero_store, .count_store = count_store };
}

pub const AppendShape = struct {
    function: mir.FunctionId,
    element: TypeId,
    base: Projection,
    byte_extent: Projection,
    prefix: Projection,
    growth_condition: mir.InstId,
    fast_block: mir.BlockId,
    checked_address: mir.InstId,
    stored: mir.InstId,
    increment: mir.InstId,
};

/// Read the actual helper's capacity/stride computation. Its child getter and
/// argument projection are verified, never recognized by a container name.
fn capacityProjection(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId) !?Projection {
    return capacityProjectionUsing(gpa, module, function, null);
}

fn capacityProjectionUsing(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, cache: ?*ProofCache) std.mem.Allocator.Error!?Projection {
    const f = module.functionOf(function);
    if (f.param_count != 2 or f.blockCount() != 1 or f.return_type != .u64 or f.locals[1] != .u64 or f.slotRoleOf(.at(0)) != .managed_address or f.slotRoleOf(.at(1)) != .value) return null;
    const end = f.terminatorOf(f.entry);
    if (f.tagOf(end) != .ret) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const answer = places.scalar.scalar(f.unaryOf(end));
    if (answer == .none or f.tagOf(answer) != .div) return null;
    const division = f.binaryOf(answer);
    const denominator = places.scalar.scalar(division.rhs);
    if (denominator == .none or f.tagOf(denominator) != .load or f.localOf(denominator) != mir.LocalId.at(1)) return null;
    const numerator = places.scalar.scalar(division.lhs);
    if (numerator == .none or !direct(f, numerator, 1)) return null;
    const child = (if (cache) |memo| try memo.getGetter(f.callOf(numerator).func) else try getter(gpa, module, f.callOf(numerator).func)) orelse return null;
    const owner = places.at(args(f, numerator)[0], f.typeOf(args(f, numerator)[0])) orelse return null;
    if (!parameter(owner, 0) or !parameter(child, 0)) return null;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .field_addr, .check => {},
        .load => if (f.localOf(id).index() > 1) return null,
        .call => if (id != numerator) return null,
        .div => if (id != answer) return null,
        else => return null,
    };
    const sum = @addWithOverflow(owner.byte_offset, child.byte_offset);
    if (sum[1] != 0) return null;
    const offset = sum[0];
    return .{ .root = owner.root, .byte_offset = offset, .ty = .u64 };
}

/// Prove the append's no-growth path and exact prefix update. The growth path
/// remains ordinary source code; a dynamic plan must separately establish the
/// runtime capacity guard that keeps it unreachable on its identity-copy path.
pub fn appendShape(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, element: TypeId) !?AppendShape {
    return appendShapeUsing(gpa, module, function, element, null);
}

fn appendShapeUsing(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, element: TypeId, cache: ?*ProofCache) std.mem.Allocator.Error!?AppendShape {
    const f = module.functionOf(function);
    if (!element.isFloat() or f.param_count != 2 or f.locals[1] != element or f.slotRoleOf(.at(0)) != .managed_address or f.slotRoleOf(.at(1)) != .value) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const header = f.terminatorOf(f.entry);
    if (f.tagOf(header) != .branch) return null;
    const branch = f.branchOf(header);
    if (f.tagOf(branch.cond) != .cmp_ge) return null;
    const compared = f.binaryOf(branch.cond);
    const prefix = places.read(compared.lhs) orelse return null;
    if (!parameter(prefix, 0) or prefix.ty != .u64 or !direct(f, compared.rhs, 2)) return null;
    const capacity = compared.rhs;
    const capacity_field = (if (cache) |memo| try memo.capacity(f.callOf(capacity).func) else try capacityProjection(gpa, module, f.callOf(capacity).func)) orelse return null;
    const owner = places.at(args(f, capacity)[0], f.typeOf(args(f, capacity)[0])) orelse return null;
    const stride = places.scalar.scalar(args(f, capacity)[1]);
    if (!parameter(owner, 0) or stride == .none or !constant(f, stride, .u64, element.floatBits().? / 8)) return null;
    const sum = @addWithOverflow(owner.byte_offset, capacity_field.byte_offset);
    if (sum[1] != 0) return null;
    const capacity_offset = sum[0];
    const corridor = branch.else_block;
    const corridor_end = f.terminatorOf(corridor);
    if (f.tagOf(corridor_end) != .jump or f.instsOf(corridor).len != 0) return null;
    const fast = f.targetOf(corridor_end);
    if (fast == f.entry or fast == corridor or branch.then_block == fast or !jumpTo(f, corridor, fast)) return null;
    const returned = f.terminatorOf(fast);
    if (f.tagOf(returned) != .ret) return null;
    const answer = localAddress(f, f.unaryOf(returned)) orelse return null;
    if (answer.index() < f.param_count) return null;
    var address = mir.InstId.none;
    var stored = mir.InstId.none;
    var increment = mir.InstId.none;
    var base: ?Projection = null;
    var extent: ?Projection = null;
    var success_tags: usize = 0;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .field_addr, .load, .load_indirect => {},
        .store => if (f.storeOf(id).local.index() < f.param_count) return null,
        .call => if (id != capacity) return null,
        .cmp_ge => if (id != branch.cond) return null,
        else => return null,
    };
    for (f.instsOf(fast)) |id| switch (f.tagOf(id)) {
        .constant, .field_addr, .load, .load_indirect, .addr_of, .mul, .add, .rem, .cmp_le, .cmp_eq, .check => {},
        .storage_addr => {
            if (address != .none or f.typeOf(id) != element) return null;
            address = id;
            const storage = f.rawAddressOf(f.rawAccessOf(id)) orelse return null;
            base = places.read(storage.base) orelse return null;
            extent = places.read(storage.byte_extent) orelse return null;
            if (!parameter(base.?, 0) or !parameter(extent.?, 0) or extent.?.ty != .u64 or base.?.ty != .u64 or extent.?.byte_offset != capacity_offset) return null;
            const offset = places.scalar.scalar(storage.byte_offset);
            if (offset == .none or f.tagOf(offset) != .mul) return null;
            const multiplication = f.binaryOf(offset);
            const position = places.read(multiplication.lhs) orelse return null;
            if (!sameProjection(position, prefix) or places.scalar.scalar(multiplication.rhs) != stride) return null;
        },
        .store_indirect => {
            const store = f.binaryOf(id);
            const value = places.scalar.scalar(store.rhs);
            if (store.lhs == address and address != .none) {
                if (stored != .none or value == .none or f.tagOf(value) != .load or f.localOf(value) != mir.LocalId.at(1) or f.typeOf(id) != element) return null;
                stored = id;
            } else {
                const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
                if (sameProjection(destination, prefix)) {
                    // The dense stages read the prefix the scalar walk filled.
                    // Prove that the current element is written before the
                    // prefix advances, so its address uses the old prefix.
                    if (stored == .none or increment != .none or value == .none or f.tagOf(value) != .add) return null;
                    const add = f.binaryOf(value);
                    const previous = places.read(add.lhs) orelse return null;
                    const one = places.scalar.scalar(add.rhs);
                    if (!sameProjection(previous, prefix) or one == .none or !constant(f, one, .u64, 1)) return null;
                    increment = id;
                } else if (localRoot(destination, answer) and destination.byte_offset == 0 and value != .none and constant(f, value, .u64, 0)) {
                    success_tags += 1;
                } else return null;
            }
        },
        else => return null,
    };
    if (address == .none or stored == .none or increment == .none or success_tags != 1 or base.?.byte_offset == extent.?.byte_offset or prefix.byte_offset == base.?.byte_offset or prefix.byte_offset == extent.?.byte_offset) return null;
    // Identity copying may substitute only the value stored, never the
    // value tested by an additional source check. The complete supported
    // check set is one canonical RawAccess chain, its checked scaled offset,
    // and the checked +1 prefix. MIR verification validates the RawAccess
    // guard operands/order; the field relationships above tie them to this
    // destination, count and byte extent. No element value enters these checks.
    const raw = f.rawAccessOf(address);
    const storage = f.rawAddressOf(raw) orelse return null;
    const scaled_check = storage.byte_offset;
    const prefix_check = f.binaryOf(increment).rhs;
    if (f.tagOf(scaled_check) != .check or f.checkOf(scaled_check).kind != .overflow or
        f.checkOf(scaled_check).value != places.scalar.scalar(scaled_check) or
        f.tagOf(prefix_check) != .check or f.checkOf(prefix_check).kind != .overflow or
        f.checkOf(prefix_check).value != places.scalar.scalar(prefix_check)) return null;
    const permitted = [_]mir.InstId{ scaled_check, raw.overflow_check, raw.bounds_check, raw.alignment_check, prefix_check };
    for (f.instsOf(fast)) |id| {
        if (f.tagOf(id) != .check) continue;
        var allowed = false;
        for (permitted) |known| allowed = allowed or id == known;
        if (!allowed) return null;
    }
    return .{ .function = function, .element = element, .base = base.?, .byte_extent = extent.?, .prefix = prefix, .growth_condition = branch.cond, .fast_block = fast, .checked_address = address, .stored = stored, .increment = increment };
}

/// Freshness at the canonical allocation boundary is a separate obligation
/// from cursor/count/capacity. A null answer leaves the ordinary mapper intact.
pub const AllocationShape = struct {
    function: mir.FunctionId,
    allocation: mir.InstId,
    result: mir.LocalId,
    base: Projection,
    byte_extent: Projection,
};

fn parameterValue(places: Places, value: mir.InstId, ordinal: u32) bool {
    const root = places.scalar.scalar(value);
    return root != .none and places.f.tagOf(root) == .load and places.f.localOf(root) == mir.LocalId.at(ordinal);
}

fn equalZero(places: Places, condition: mir.InstId, value: mir.InstId) bool {
    const f = places.f;
    if (f.tagOf(condition) != .cmp_eq) return false;
    const comparison = f.binaryOf(condition);
    const zero = places.scalar.scalar(comparison.rhs);
    return places.scalar.scalar(comparison.lhs) == value and zero != .none and constant(f, zero, f.typeOf(value), 0);
}

/// A deliberately narrow allocation-boundary witness, not a container proof.
/// The nullable canonical call remains ordinary. A successful positive extent
/// is fresh; zero extents are reserved for a separate no-access case. No LLVM
/// allocation-kind, nonnull, noalias or elision attribute is introduced.
pub fn allocationShape(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId) !?AllocationShape {
    const f = module.functionOf(function);
    if (module.zeroed_allocator == .none or module.isExternal(function) or f.param_count != 2 or
        f.blockCount() != 10 or f.locals[1] != .u64 or f.slotRoleOf(.at(0)) != .value or
        f.slotRoleOf(.at(1)) != .value or !module.returnsByAddress(f.return_type)) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    var allocation = mir.InstId.none;
    var allocation_at: ?mir.BlockId = null;
    var return_at: ?mir.BlockId = null;
    var result_at: ?mir.LocalId = null;
    for (0..f.blockCount()) |number| {
        const block = mir.BlockId.at(@intCast(number));
        const end = f.terminatorOf(block);
        if (f.tagOf(end) == .ret) {
            if (return_at != null) return null;
            const result = localAddress(f, f.unaryOf(end)) orelse return null;
            if (result.index() < f.param_count or f.locals[result.index()] != f.return_type) return null;
            return_at = block;
            result_at = result;
        }
        for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
            .constant, .addr_of, .field_addr, .load, .cmp_eq => {},
            .store => if (f.storeOf(id).local.index() < f.param_count or f.typeOf(id) != .u64) return null,
            .store_indirect => {
                const destination = places.at(f.binaryOf(id).lhs, f.typeOf(id)) orelse return null;
                switch (destination.root) {
                    .local => {},
                    else => return null,
                }
            },
            .move_value => {
                const moved = f.binaryOf(id);
                switch ((places.at(moved.lhs, f.typeOf(id)) orelse return null).root) {
                    .local => {},
                    else => return null,
                }
                switch ((places.at(moved.rhs, f.typeOf(id)) orelse return null).root) {
                    .local => {},
                    else => return null,
                }
            },
            .call => {
                if (allocation != .none or f.callOf(id).func != module.zeroed_allocator or args(f, id).len != 2) return null;
                allocation = id;
                allocation_at = block;
            },
            else => return null,
        };
    }
    const allocation_block = allocation_at orelse return null;
    const returned = return_at orelse return null;
    const result = result_at orelse return null;
    if (allocation == .none or !parameterValue(places, args(f, allocation)[0], 1)) return null;
    // The allocated word has exactly one private scalar carrier. All other
    // scalar assignments are nonpointer bookkeeping, so an ambiguous local
    // cannot hide a second copy of the address in another returned field.
    var pointer_local: ?mir.LocalId = null;
    for (0..f.insts.len) |number| {
        const id = mir.InstId.at(@intCast(number));
        if (f.tagOf(id) != .store) continue;
        const store = f.storeOf(id);
        if (places.scalar.scalar(store.value) != allocation) continue;
        if (pointer_local != null or places.scalar.definitions[store.local.index()].multiple) return null;
        pointer_local = store.local;
    }
    if (pointer_local == null) return null;
    const pointer_slot = pointer_local.?;
    const pointer_definition = places.scalar.definitions[pointer_slot.index()].store;
    var allocation_seen = false;
    var pointer_assigned_in_allocation = false;
    for (f.instsOf(allocation_block)) |id| {
        if (id == allocation) allocation_seen = true;
        if (id == pointer_definition) {
            if (!allocation_seen) return null;
            pointer_assigned_in_allocation = true;
        }
    }
    if (!pointer_assigned_in_allocation or f.slotRoleOf(pointer_slot) != .value) return null;
    const alignment = places.scalar.scalar(args(f, allocation)[1]);
    if (alignment == .none or !constant(f, alignment, .u64, 8)) return null;
    const entry_end = f.terminatorOf(f.entry);
    const allocated_end = f.terminatorOf(allocation_block);
    if (f.tagOf(entry_end) != .branch or f.tagOf(allocated_end) != .branch) return null;
    const entry = f.branchOf(entry_end);
    if (entry.then_block != allocation_block) return null;
    const invalid = entry.else_block;
    if (f.instsOf(invalid).len != 0 or f.tagOf(f.terminatorOf(invalid)) != .trap) return null;
    const nullable = f.branchOf(allocated_end);
    if (!equalZero(places, nullable.cond, allocation)) return null;
    const failure = nullable.then_block;
    const success = nullable.else_block;
    const success_end = f.terminatorOf(success);
    if (f.tagOf(success_end) != .branch) return null;
    const sized = f.branchOf(success_end);
    if (f.tagOf(sized.cond) != .cmp_eq) return null;
    const size_comparison = f.binaryOf(sized.cond);
    if (!parameterValue(places, size_comparison.lhs, 1)) return null;
    const zero = places.scalar.scalar(size_comparison.rhs);
    if (zero == .none or !constant(f, zero, .u64, 0)) return null;
    const empty_size = sized.then_block;
    const nonempty_size = sized.else_block;
    const empty_end = f.terminatorOf(empty_size);
    const nonempty_end = f.terminatorOf(nonempty_size);
    if (f.tagOf(empty_end) != .jump or f.tagOf(nonempty_end) != .jump or f.targetOf(empty_end) != f.targetOf(nonempty_end)) return null;
    const filled = f.targetOf(empty_end);
    const filled_end = f.terminatorOf(filled);
    const failed_end = f.terminatorOf(failure);
    if (f.tagOf(filled_end) != .jump or f.tagOf(failed_end) != .jump or f.targetOf(filled_end) != f.targetOf(failed_end)) return null;
    const join = f.targetOf(filled_end);
    const join_end = f.terminatorOf(join);
    if (f.tagOf(join_end) != .jump or f.targetOf(join_end) != returned) return null;
    const blocks = [_]mir.BlockId{ f.entry, invalid, allocation_block, returned, failure, success, empty_size, nonempty_size, filled, join };
    for (blocks, 0..) |block, ordinal| for (blocks[0..ordinal]) |prior| if (block == prior) return null;
    // The two size arms and the filled block may use only their exact
    // private scalar bookkeeping. This also prevents an ambiguous local from
    // disguising another copy of the allocation word in the returned record.
    var merge_local: ?mir.LocalId = null;
    var empty_store = mir.InstId.none;
    var nonempty_store = mir.InstId.none;
    for ([_]mir.BlockId{ empty_size, nonempty_size }, 0..) |block, arm| {
        var stores: usize = 0;
        for (f.instsOf(block)) |id| {
            if (f.tagOf(id) != .store) continue;
            const store = f.storeOf(id);
            const value = places.scalar.scalar(store.value);
            if (store.local == pointer_slot or f.slotRoleOf(store.local) != .value or value == .none) return null;
            if (merge_local) |known| {
                if (store.local != known) return null;
            } else merge_local = store.local;
            if (arm == 0) {
                if (!constant(f, value, .u64, 1)) return null;
                empty_store = id;
            } else {
                if (!parameterValue(places, value, 1)) return null;
                nonempty_store = id;
            }
            stores += 1;
        }
        if (stores != 1) return null;
    }
    const merge_slot = merge_local orelse return null;
    var size_store = mir.InstId.none;
    for (f.instsOf(filled)) |id| {
        if (f.tagOf(id) != .store) continue;
        const store = f.storeOf(id);
        const value = places.scalar.scalar(store.value);
        if (size_store != .none or store.local == merge_slot or store.local == pointer_slot or
            value == .none or f.tagOf(value) != .load or f.localOf(value) != merge_slot) return null;
        size_store = id;
    }
    if (size_store == .none) return null;
    for (0..f.insts.len) |number| {
        const id = mir.InstId.at(@intCast(number));
        if (f.tagOf(id) == .store and id != pointer_definition and id != empty_store and id != nonempty_store and id != size_store) return null;
    }
    var payload_at: ?mir.LocalId = null;
    var moves: usize = 0;
    for (blocks) |block| for (f.instsOf(block)) |id| {
        if (f.tagOf(id) != .move_value) continue;
        if (block != join or !sameLocal(f, f.binaryOf(id).lhs, result)) return null;
        const source = localAddress(f, f.binaryOf(id).rhs) orelse return null;
        if (source.index() < f.param_count or f.locals[source.index()] != f.return_type or source == result) return null;
        payload_at = source;
        moves += 1;
    };
    if (moves != 1) return null;
    const payload = payload_at orelse return null;
    var pointer_store = mir.InstId.none;
    var extent_store = mir.InstId.none;
    var base_offset: u32 = 0;
    var extent_offset: u32 = 0;
    var success_tags: usize = 0;
    var failure_tags: usize = 0;
    var failure_payloads: usize = 0;
    for (blocks) |block| for (f.instsOf(block)) |id| {
        if (f.tagOf(id) != .store_indirect) continue;
        const store = f.binaryOf(id);
        const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
        if (!localRoot(destination, payload)) return null;
        const value = places.scalar.scalar(store.rhs);
        if (value == .none) return null;
        if (block == failure) {
            if (destination.byte_offset == 0 and constant(f, value, .u64, 1)) failure_tags += 1 else if (destination.byte_offset == 8 and constant(f, value, f.typeOf(id), 0)) failure_payloads += 1 else return null;
        } else if (block == filled) {
            if (destination.byte_offset == 0 and constant(f, value, .u64, 0)) {
                success_tags += 1;
            } else if (f.typeOf(id) == .u64 and (value == allocation or (f.tagOf(value) == .load and f.localOf(value) == pointer_slot))) {
                if (pointer_store != .none) return null;
                pointer_store = id;
                base_offset = destination.byte_offset;
            } else if (parameterValue(places, value, 1) and f.typeOf(id) == .u64) {
                if (extent_store != .none) return null;
                extent_store = id;
                extent_offset = destination.byte_offset;
            } else {
                // Bookkeeping may carry only the allocator value or the
                // scalar size chosen in the two proved private size arms.
                if (!parameterValue(places, value, 0) and (f.tagOf(value) != .load or f.localOf(value) != merge_slot)) return null;
            }
        } else return null;
    };
    if (pointer_store == .none or extent_store == .none or base_offset == 0 or extent_offset == 0 or base_offset == extent_offset or
        success_tags != 1 or failure_tags != 1 or failure_payloads != 1) return null;
    return .{ .function = function, .allocation = allocation, .result = result, .base = .{ .root = .{ .local = result }, .byte_offset = base_offset, .ty = .u64 }, .byte_extent = .{ .root = .{ .local = result }, .byte_offset = extent_offset, .ty = .u64 } };
}

pub const EmptyShape = struct {
    /// Store/local IDs below belong to this initializer, not its wrapper.
    function: mir.FunctionId,
    wrapper: mir.FunctionId,
    result: mir.LocalId,
    extent_store: mir.InstId,
    prefix_store: mir.InstId,
};

fn constantScalarReturn(module: *const mir.Module, function: mir.FunctionId) bool {
    if (module.isExternal(function)) return false;
    const f = module.functionOf(function);
    if (f.param_count != 0 or f.blockCount() != 1 or module.returnsByAddress(f.return_type)) return false;
    const instructions = f.instsOf(f.entry);
    if (instructions.len != 1 or f.tagOf(instructions[0]) != .constant or f.typeOf(instructions[0]) != f.return_type) return false;
    const end = f.terminatorOf(f.entry);
    return f.tagOf(end) == .ret and f.unaryOf(end) == instructions[0];
}

/// Establish only empty capacity and initialized prefix, never uniqueness of
/// the dangling pointer used by an empty typed owner. Constructor calls remain
/// in their original order; no allocation or effect is elided.
pub fn emptyConstruction(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, append: AppendShape) !?EmptyShape {
    const wrapper = module.functionOf(function);
    const append_function = module.functionOf(append.function);
    if (module.isExternal(function) or wrapper.param_count != 0 or wrapper.blockCount() != 1 or
        wrapper.return_type != append_function.locals[0] or !module.returnsByAddress(wrapper.return_type)) return null;
    const ending = wrapper.terminatorOf(wrapper.entry);
    if (wrapper.tagOf(ending) != .ret) return null;
    const returned = wrapper.unaryOf(ending);
    if (!direct(wrapper, returned, 1)) return null;
    const instructions = wrapper.instsOf(wrapper.entry);
    if (instructions.len != 2 or instructions[1] != returned or !direct(wrapper, instructions[0], 0) or args(wrapper, returned)[0] != instructions[0] or wrapper.resultRoleOf(instructions[0]) != .value or !constantScalarReturn(module, wrapper.callOf(instructions[0]).func)) return null;
    const initializer_id = wrapper.callOf(returned).func;
    if (module.isExternal(initializer_id)) return null;
    const f = module.functionOf(initializer_id);
    if (f.param_count != 1 or f.blockCount() != 1 or f.return_type != wrapper.return_type or f.slotRoleOf(.at(0)) != .value) return null;
    const end = f.terminatorOf(f.entry);
    if (f.tagOf(end) != .ret) return null;
    const result = localAddress(f, f.unaryOf(end)) orelse return null;
    if (result.index() < f.param_count or f.locals[result.index()] != f.return_type) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    var extent_store = mir.InstId.none;
    var prefix_store = mir.InstId.none;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .addr_of, .field_addr => {},
        .load => if (f.localOf(id) != mir.LocalId.at(0)) return null,
        // The empty base may be a shared sentinel. Nothing from this
        // private result is an argument to a constructor/sentinel call.
        .call => if (!direct(f, id, 0) or f.resultRoleOf(id) != .value or !constantScalarReturn(module, f.callOf(id).func)) return null,
        .store_indirect => {
            const store = f.binaryOf(id);
            const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
            if (!localRoot(destination, result)) return null;
            const value = places.scalar.scalar(store.rhs);
            if (value == .none) return null;
            if (destination.byte_offset == append.byte_extent.byte_offset) {
                if (extent_store != .none or !constant(f, value, .u64, 0)) return null;
                extent_store = id;
            } else if (destination.byte_offset == append.prefix.byte_offset) {
                if (prefix_store != .none or !constant(f, value, .u64, 0)) return null;
                prefix_store = id;
            } else if (f.tagOf(value) != .constant and !parameterValue(places, value, 0) and !direct(f, value, 0)) return null;
        },
        else => return null,
    };
    if (extent_store == .none or prefix_store == .none) return null;
    return .{ .function = initializer_id, .wrapper = function, .result = result, .extent_store = extent_store, .prefix_store = prefix_store };
}

pub const TransferShape = struct {
    function: mir.FunctionId,
    result: mir.LocalId,
    input_base: Projection,
    input_extent: Projection,
    output_base: Projection,
    output_extent: Projection,
    backing_move: mir.InstId,
    offset_add: mir.InstId,
    base_load: mir.InstId,
    extent_load: mir.InstId,
    extent_store: mir.InstId,
    pointer_store: mir.InstId,
};

const DirectTransportFields = struct {
    input_base: u32,
    input_extent: u32,
    output_base: u32,
    output_extent: u32,
};

/// The checked zero displacement can lower directly to the Buffer's scalar
/// address. Without an addition to distinguish that read, require the exact
/// canonical Buffer and Storage fields and their settled element identity.
fn directTransportFields(module: *const mir.Module, f: *const mir.Mir) ?DirectTransportFields {
    const types = &module.types;
    const raw = types.raw_accesses;
    const fields = @import("../sema/intrinsics.zig").RawAccesses.StorageField;
    const buffer = f.locals[0];
    const storage = f.return_type;
    if (raw.buffer == .none or raw.storage == .none or types.declOfType(buffer) != raw.buffer or
        types.declOfType(storage) != raw.storage or types.fieldCount(buffer) < 2 or types.fieldCount(storage) != 4) return null;
    if (!std.mem.eql(u8, types.fieldName(buffer, 0), "at") or !std.mem.eql(u8, types.fieldName(buffer, 1), "len") or
        types.fieldType(buffer, 0) != .u64 or types.fieldType(buffer, 1) != .u64) return null;
    const address = types.fieldType(storage, fields.at.index());
    const arguments = types.appliedTo(storage);
    const allocator = types.appliedTo(buffer);
    if (arguments.len != 2 or allocator.len != 1 or allocator[0] != arguments[1] or
        raw.addressElement(types, address) != arguments[0] or types.erased(address) != .u64 or
        types.fieldType(storage, fields.len.index()) != .u64) return null;
    return .{
        .input_base = types.fieldOffset(buffer, 0),
        .input_extent = types.fieldOffset(buffer, 1),
        .output_base = types.fieldOffset(storage, fields.at.index()),
        .output_extent = types.fieldOffset(storage, fields.len.index()),
    };
}

/// A call-free field transport, not an allocator or a container-name rule.
/// Retain both aliases of the input allocation: its owned backing value and
/// the exact unshifted scalar base used by checked typed accesses.
pub fn storageTransfer(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId) !?TransferShape {
    if (module.isExternal(function)) return null;
    const f = module.functionOf(function);
    if (f.param_count != 1 or f.blockCount() != 1 or f.slotRoleOf(.at(0)) != .value or
        !module.returnsByAddress(f.locals[0]) or !module.returnsByAddress(f.return_type)) return null;
    const end = f.terminatorOf(f.entry);
    if (f.tagOf(end) != .ret) return null;
    const result = localAddress(f, f.unaryOf(end)) orelse return null;
    if (result.index() < f.param_count or f.locals[result.index()] != f.return_type) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    var backing_move = mir.InstId.none;
    var output_backing: ?Projection = null;
    var pointer_store = mir.InstId.none;
    var offset_add = mir.InstId.none;
    var base_load = mir.InstId.none;
    const direct_fields = directTransportFields(module, f);
    var extent_store = mir.InstId.none;
    var extent_load = mir.InstId.none;
    var input_base: ?Projection = null;
    var input_extent: ?Projection = null;
    var output_base: ?Projection = null;
    var output_extent: ?Projection = null;
    var some_tags: usize = 0;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .addr_of, .field_addr, .check, .cmp_le, .add => {},
        .load => if (f.resultRoleOf(id) != .value) return null,
        .store => if (f.storeOf(id).local.index() < f.param_count or f.resultRoleOf(f.storeOf(id).value) != .value) return null,
        .load_indirect => {
            const field = places.read(id) orelse return null;
            if (!parameter(field, 0) or f.resultRoleOf(id) != .value) return null;
        },
        .move_value => {
            if (backing_move != .none or f.typeOf(id) != f.locals[0]) return null;
            const moved = f.binaryOf(id);
            const source = places.at(moved.rhs, f.typeOf(id)) orelse return null;
            const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
            if (!parameter(source, 0) or source.byte_offset != 0 or !localRoot(destination, result)) return null;
            backing_move = id;
            output_backing = destination;
        },
        .store_indirect => {
            const store = f.binaryOf(id);
            const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
            if (!localRoot(destination, result)) return null;
            const value = places.scalar.scalar(store.rhs);
            if (value == .none) return null;
            if (f.tagOf(value) == .add) {
                if (pointer_store != .none or f.typeOf(id) != .u64) return null;
                const added = f.binaryOf(value);
                const base = places.read(added.lhs) orelse return null;
                const zero = places.scalar.scalar(added.rhs);
                if (!parameter(base, 0) or base.ty != .u64 or zero == .none or !constant(f, zero, .u64, 0)) return null;
                pointer_store = id;
                offset_add = value;
                base_load = places.scalar.scalar(added.lhs);
                input_base = base;
                output_base = destination;
            } else if (f.typeOf(id) == .u64 and f.tagOf(value) == .load_indirect) {
                const input = places.read(value) orelse return null;
                if (!parameter(input, 0) or input.ty != .u64) return null;
                const identity_base = if (direct_fields) |fields|
                    destination.byte_offset == fields.output_base and input.byte_offset == fields.input_base
                else
                    false;
                if (identity_base) {
                    if (pointer_store != .none) return null;
                    pointer_store = id;
                    base_load = value;
                    input_base = input;
                    output_base = destination;
                } else {
                    if (direct_fields) |fields| {
                        if (destination.byte_offset != fields.output_extent or input.byte_offset != fields.input_extent) return null;
                    }
                    if (extent_store != .none) return null;
                    extent_store = id;
                    extent_load = value;
                    input_extent = input;
                    output_extent = destination;
                }
            } else if (destination.byte_offset == 0 and constant(f, value, .u64, 1)) {
                some_tags += 1;
            } else {
                const field = places.read(value) orelse return null;
                if (!parameter(field, 0) or field.ty == .u64) return null;
            }
        },
        else => return null,
    };
    if (backing_move == .none or pointer_store == .none or extent_store == .none or some_tags != 1 or
        input_base.?.byte_offset == input_extent.?.byte_offset or output_base.?.byte_offset == output_extent.?.byte_offset) return null;
    // The backing bytes and the separate access metadata cannot overwrite
    // one another. Exact typed move size is already checked by MIR verification.
    const end_backing = @addWithOverflow(output_backing.?.byte_offset, module.layoutOf(f.locals[0]).size);
    if (end_backing[1] != 0 or output_backing.?.byte_offset == 0 or
        (output_base.?.byte_offset >= output_backing.?.byte_offset and output_base.?.byte_offset < end_backing[0]) or
        (output_extent.?.byte_offset >= output_backing.?.byte_offset and output_extent.?.byte_offset < end_backing[0])) return null;
    return .{ .function = function, .result = result, .input_base = input_base.?, .input_extent = input_extent.?, .output_base = output_base.?, .output_extent = output_extent.?, .backing_move = backing_move, .offset_add = offset_add, .base_load = base_load, .extent_load = extent_load, .extent_store = extent_store, .pointer_store = pointer_store };
}

// This finds supporting IDs. It is NOT a privacy certificate and must never
// be used by emission without the complete use/noescape audit.
pub const ReserveCandidate = struct {
    function: mir.FunctionId,
    append_function: mir.FunctionId,
    allocation: AllocationShape,
    acquire: mir.InstId,
    acquired: mir.InstId,
    success: mir.BlockId,
    failure: mir.BlockId,
    condition: mir.InstId,
    buffer: mir.LocalId,
    transfer: TransferShape,
    transfer_call: mir.InstId,
    storage_move: mir.InstId,
    storage: mir.LocalId,
    embedding: mir.InstId,
    owner: mir.LocalId,
    prefix_store: mir.InstId,
    prefix_definition: mir.InstId,
    publication: mir.InstId,
    publication_block: mir.BlockId,
};

fn returnedRoot(p: Projection, call: mir.InstId) bool {
    return switch (p.root) {
        .returned => |id| id == call,
        else => false,
    };
}

fn instructionBlock(f: *const mir.Mir, wanted: mir.InstId) ?mir.BlockId {
    for (0..f.blockCount()) |number| {
        const block = mir.BlockId.at(@intCast(number));
        for (f.instsOf(block)) |id| if (id == wanted) return block;
        if (f.terminatorOf(block) == wanted) return block;
    }
    return null;
}

/// A fresh mapper destination has the zero prefix established by
/// emptyConstruction. A reserve wrapper may take a metadata-only early
/// return or delegate to the implementation which owns its allocation.
fn freshMetadata(
    gpa: std.mem.Allocator,
    module: *const mir.Module,
    target: mir.FunctionId,
    place: Projection,
    append: AppendShape,
) !bool {
    const field = (try getter(gpa, module, target)) orelse return false;
    const offset = @addWithOverflow(place.byte_offset, field.byte_offset);
    return parameter(field, 0) and offset[1] == 0 and field.ty == .u64 and
        (offset[0] == append.prefix.byte_offset or offset[0] == append.byte_extent.byte_offset);
}

fn freshSpareCapacity(gpa: std.mem.Allocator, module: *const mir.Module, target: mir.FunctionId, append: AppendShape) !bool {
    const f = module.functionOf(target);
    if (module.isExternal(target) or f.param_count != 1 or f.blockCount() != 1 or f.return_type != .u64 or
        f.slotRoleOf(.at(0)) != .managed_address or f.locals[0] != module.functionOf(append.function).locals[0]) return false;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .constant, .load, .field_addr, .sub, .check => {},
        .store => {
            const stored = f.storeOf(id);
            if (stored.local.index() < f.param_count or f.resultRoleOf(stored.value) != .value or receiverAt(places, stored.value)) return false;
        },
        .load_indirect => {
            const projection = places.read(id) orelse return false;
            if (!sameProjection(projection, append.prefix)) return false;
        },
        .call => {
            if (!direct(f, id, 2)) return false;
            const call = f.callOf(id);
            const receiver = places.at(call.args[0], f.typeOf(call.args[0])) orelse return false;
            if (!parameter(receiver, 0) or receiver.byte_offset != 0) return false;
            const capacity = (try capacityProjection(gpa, module, call.func)) orelse return false;
            if (!sameProjection(capacity, append.byte_extent)) return false;
            const stride = places.scalar.scalar(call.args[1]);
            if (stride == .none or !constant(f, stride, .u64, append.element.floatBits().? / 8)) return false;
        },
        else => return false,
    };
    const end = f.terminatorOf(f.entry);
    return f.tagOf(end) == .ret and !receiverAt(places, f.unaryOf(end));
}

fn declaredTarget(module: *const mir.Module, function: mir.FunctionId, declaration: DeclId) bool {
    if (declaration == .none or function.index() >= module.origins.len) return false;
    const origin = module.originOf(function).body;
    return origin == .declaration and origin.declaration == declaration;
}

fn freshCondition(places: Places, append: AppendShape, condition: mir.InstId) ?bool {
    const f = places.f;
    const id = places.scalar.scalar(condition);
    if (id == .none) return null;
    const kind = f.tagOf(id);
    if (kind != .cmp_eq and kind != .cmp_ne) return null;
    const operands = f.binaryOf(id);
    for ([_]mir.InstId{ operands.lhs, operands.rhs }, [_]mir.InstId{ operands.rhs, operands.lhs }) |read, zero| {
        const projection = places.read(read) orelse continue;
        const scalar = places.scalar.scalar(zero);
        if (sameProjection(projection, append.prefix) and scalar != .none and constant(f, scalar, .u64, 0)) return kind == .cmp_eq;
    }
    return null;
}

/// Prove each possible path for an initially empty receiver. No path may
/// expose or alter its address before the one certified delegate. A branch
/// proven to test the same zero prefix can omit its nonempty sibling;
/// unknown conditions are walked in both directions. The original reserve
/// call still executes, so scalar computations and failure behavior remain.
fn freshDelegate(
    gpa: std.mem.Allocator,
    module: *const mir.Module,
    function: mir.FunctionId,
    append: AppendShape,
    target_decl: DeclId,
) !?mir.FunctionId {
    if (module.isExternal(function)) return null;
    const f = module.functionOf(function);
    if (f.param_count != 2 or f.slotRoleOf(.at(0)) != .managed_address or f.slotRoleOf(.at(1)) != .value or
        f.locals[1] != .u64 or f.locals[0] != module.functionOf(append.function).locals[0]) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const visited = try gpa.alloc(bool, f.blockCount());
    defer gpa.free(visited);
    @memset(visited, false);
    var pending: std.ArrayList(mir.BlockId) = .empty;
    defer pending.deinit(gpa);
    try pending.append(gpa, f.entry);
    var delegate: ?mir.FunctionId = null;
    while (pending.pop()) |block| {
        if (visited[block.index()]) continue;
        visited[block.index()] = true;
        for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
            .constant, .load, .addr_of, .field_addr, .cmp_eq, .cmp_ne, .cmp_le, .cmp_ge, .cmp_lt, .cmp_gt, .add, .sub, .mul, .div, .rem, .check => {},
            .store => {
                const stored = f.storeOf(id);
                if (stored.local.index() < f.param_count or f.resultRoleOf(stored.value) != .value or receiverAt(places, stored.value)) return null;
            },
            .load_indirect => {
                const read = places.at(f.unaryOf(id), f.typeOf(id)) orelse return null;
                if (read.root == .parameter and !sameProjection(read, append.prefix) and !sameProjection(read, append.byte_extent)) return null;
            },
            .store_indirect => {
                const store = f.binaryOf(id);
                const destination = places.at(store.lhs, f.typeOf(id)) orelse return null;
                if (destination.root != .local or f.resultRoleOf(store.rhs) != .value or receiverAt(places, store.rhs)) return null;
            },
            .copy_value, .move_value => {
                const moved = f.binaryOf(id);
                const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
                const source = places.at(moved.rhs, f.typeOf(id)) orelse return null;
                if (destination.root != .local or source.root == .parameter) return null;
            },
            .call => {
                const call = f.callOf(id);
                if (declaredTarget(module, call.func, target_decl)) {
                    if (delegate != null or call.args.len != 2 or f.typeOf(call.args[1]) != .u64 or receiverAt(places, call.args[1])) return null;
                    const receiver = places.at(call.args[0], f.typeOf(call.args[0])) orelse return null;
                    if (!parameter(receiver, 0) or receiver.byte_offset != 0 or receiver.ty != f.locals[0]) return null;
                    delegate = call.func;
                } else {
                    var receiver: ?Projection = null;
                    for (call.args) |argument| {
                        if (receiverAt(places, argument)) {
                            if (receiver != null) return null;
                            receiver = places.at(argument, f.typeOf(argument)) orelse return null;
                        } else if (f.resultRoleOf(argument) != .value or f.typeOf(argument) != .u64) return null;
                    }
                    if (receiver) |held| {
                        if (call.args.len != 1) return null;
                        if (!try freshMetadata(gpa, module, call.func, held, append) and
                            !(held.byte_offset == 0 and held.ty == f.locals[0] and try freshSpareCapacity(gpa, module, call.func, append))) return null;
                    }
                }
            },
            else => return null,
        };
        const end = f.terminatorOf(block);
        switch (f.tagOf(end)) {
            .ret => {
                const returned = places.at(f.unaryOf(end), f.return_type) orelse return null;
                if (returned.root == .parameter) return null;
            },
            .jump => {
                const next = f.targetOf(end);
                if (next.index() <= block.index()) return null;
                try pending.append(gpa, next);
            },
            .branch => {
                const branch = f.branchOf(end);
                const known = freshCondition(places, append, branch.cond);
                if (known == null or known.?) {
                    if (branch.then_block.index() <= block.index()) return null;
                    try pending.append(gpa, branch.then_block);
                }
                if (known == null or !known.?) {
                    if (branch.else_block.index() <= block.index()) return null;
                    try pending.append(gpa, branch.else_block);
                }
            },
            else => return null,
        }
    }
    return delegate;
}

/// Identify the acquired private storage body behind the two ordinary
/// reserve entry points. Source identity selects the contracts to inspect;
/// the actual receiver, metadata, and reachable MIR establish the proof.
pub fn freshReserveTarget(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, append: AppendShape) !?mir.FunctionId {
    const raw = module.types.raw_accesses;
    if (!append.element.isFloat() or append.function.index() >= module.functions.len or
        !declaredTarget(module, function, raw.vec_reserve)) return null;
    const growing = (try freshDelegate(gpa, module, function, append, raw.vec_reserve_growing)) orelse return null;
    return freshDelegate(gpa, module, growing, append, raw.vec_reserve_empty);
}

pub fn reserveCandidate(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, append: AppendShape) !?ReserveCandidate {
    return reserveCandidateUsing(gpa, module, function, append, null);
}

fn reserveCandidateUsing(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, append: AppendShape, cache: ?*ProofCache) std.mem.Allocator.Error!?ReserveCandidate {
    if (module.isExternal(function)) return null;
    const f = module.functionOf(function);
    if (f.param_count != 2 or f.slotRoleOf(.at(0)) != .managed_address or f.slotRoleOf(.at(1)) != .value or
        f.locals[1] != .u64 or f.locals[0] != module.functionOf(append.function).locals[0]) return null;
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    var allocation: ?AllocationShape = null;
    var acquire = mir.InstId.none;
    var transfer: ?TransferShape = null;
    var transfer_call = mir.InstId.none;
    // A module-owned memo routes these same canonical computations for all
    // callers. Direct proof tests use the null-memo wrapper above.
    for (f.insts.items(.tag), 0..) |tag, number| {
        if (tag != .call) continue;
        const id = mir.InstId.at(@intCast(number));
        const target = f.callOf(id).func;
        if (if (cache) |memo| try memo.allocation(target) else try allocationShape(gpa, module, target)) |known| {
            if (allocation != null) return null;
            allocation = known;
            acquire = id;
        }
        if (if (cache) |memo| try memo.transfer(target) else try storageTransfer(gpa, module, target)) |known| {
            if (transfer != null) return null;
            transfer = known;
            transfer_call = id;
        }
    }
    const allocated = allocation orelse return null;
    const transported = transfer orelse return null;
    if (args(f, transfer_call).len != 1) return null;
    const argument = places.at(args(f, transfer_call)[0], module.functionOf(transported.function).locals[0]) orelse return null;
    const buffer = switch (argument.root) {
        .local => |id| id,
        else => return null,
    };
    if (argument.byte_offset != 0 or buffer.index() < f.param_count) return null;
    var acquired = mir.InstId.none;
    for (f.insts.items(.tag), 0..) |tag, number| {
        if (tag != .move_value) continue;
        const id = mir.InstId.at(@intCast(number));
        const moved = f.binaryOf(id);
        const source = places.at(moved.rhs, f.typeOf(id)) orelse continue;
        const destination = places.at(moved.lhs, f.typeOf(id)) orelse continue;
        if (!returnedRoot(source, acquire) or !localRoot(destination, buffer)) continue;
        if (acquired != .none or destination.byte_offset != 0 or f.typeOf(id) != f.locals[buffer.index()] or
            allocated.base.byte_offset < source.byte_offset or allocated.byte_extent.byte_offset < source.byte_offset or
            allocated.base.byte_offset - source.byte_offset != transported.input_base.byte_offset or
            allocated.byte_extent.byte_offset - source.byte_offset != transported.input_extent.byte_offset) return null;
        acquired = id;
    }
    if (acquired == .none) return null;
    const acquisition_block = instructionBlock(f, acquire) orelse return null;
    const success = instructionBlock(f, acquired) orelse return null;
    if (instructionBlock(f, transfer_call) != success) return null;
    const end = f.terminatorOf(acquisition_block);
    if (f.tagOf(end) != .branch) return null;
    const edge = f.branchOf(end);
    if (edge.then_block != success or f.tagOf(edge.cond) != .cmp_eq) return null;
    const compare = f.binaryOf(edge.cond);
    const returned_tag = places.read(compare.lhs) orelse return null;
    const zero = places.scalar.scalar(compare.rhs);
    if (!returnedRoot(returned_tag, acquire) or returned_tag.byte_offset != 0 or returned_tag.ty != .u64 or zero == .none or !constant(f, zero, .u64, 0)) return null;
    // Failure is a direct return with no selected fresh owner. All writes and
    // calls, including on that edge, still need the later complete audit.
    if (f.tagOf(f.terminatorOf(edge.else_block)) != .ret) return null;
    var storage_move = mir.InstId.none;
    var storage: ?mir.LocalId = null;
    for (f.insts.items(.tag), 0..) |kind, number| {
        if (kind != .move_value) continue;
        const id = mir.InstId.at(@intCast(number));
        const moved = f.binaryOf(id);
        const source = places.at(moved.rhs, f.typeOf(id)) orelse continue;
        if (!returnedRoot(source, transfer_call)) continue;
        const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
        if (storage_move != .none or source.byte_offset != 0 or destination.byte_offset != 0 or
            f.typeOf(id) != module.functionOf(transported.function).return_type) return null;
        storage = switch (destination.root) {
            .local => |local| local,
            else => return null,
        };
        storage_move = id;
    }
    const storage_local = storage orelse return null;
    var embedding = mir.InstId.none;
    var owner: ?mir.LocalId = null;
    for (f.insts.items(.tag), 0..) |kind, number| {
        if (kind != .move_value) continue;
        const id = mir.InstId.at(@intCast(number));
        const moved = f.binaryOf(id);
        const source = places.at(moved.rhs, f.typeOf(id)) orelse continue;
        if (!localRoot(source, storage_local)) continue;
        const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
        if (embedding != .none or source.byte_offset != 0) return null;
        const candidate = switch (destination.root) {
            .local => |local| local,
            else => return null,
        };
        const base = @addWithOverflow(destination.byte_offset, transported.output_base.byte_offset);
        const extent = @addWithOverflow(destination.byte_offset, transported.output_extent.byte_offset);
        if (f.locals[candidate.index()] != f.locals[0] or base[1] != 0 or extent[1] != 0 or
            base[0] != append.base.byte_offset or extent[0] != append.byte_extent.byte_offset) return null;
        embedding = id;
        owner = candidate;
    }
    const owner_local = owner orelse return null;
    var publication = mir.InstId.none;
    for (f.insts.items(.tag), 0..) |kind, number| {
        if (kind != .move_value) continue;
        const id = mir.InstId.at(@intCast(number));
        const moved = f.binaryOf(id);
        const source = places.at(moved.rhs, f.typeOf(id)) orelse continue;
        if (!localRoot(source, owner_local)) continue;
        const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
        if (publication != .none or source.byte_offset != 0 or !parameter(destination, 0) or destination.byte_offset != 0 or f.typeOf(id) != f.locals[0]) return null;
        publication = id;
    }
    var prefix_store = mir.InstId.none;
    var prefix_definition = mir.InstId.none;
    for (f.insts.items(.tag), 0..) |kind, number| {
        if (kind != .store_indirect) continue;
        const id = mir.InstId.at(@intCast(number));
        const stored = f.binaryOf(id);
        const destination = places.at(stored.lhs, .u64) orelse continue;
        if (!localRoot(destination, owner_local)) continue;
        var source = places.read(stored.rhs);
        if (source == null or f.tagOf(stored.rhs) == .load) {
            // A saved scalar is not a general cross-block alias answer. Its
            // only definition must be this success arm's exact field read,
            // and its address may never be formed. Full MIR initialization
            // establishes that this sole store executes before the load.
            if (f.tagOf(stored.rhs) != .load or f.typeOf(stored.rhs) != .u64) return null;
            const saved = f.localOf(stored.rhs);
            if (saved.index() < f.param_count or f.slotRoleOf(saved) != .value or
                instructionBlock(f, stored.rhs) != instructionBlock(f, id)) return null;
            const definition = places.scalar.definitions[saved.index()];
            if (definition.multiple or definition.value == .none or definition.store == .none or
                instructionBlock(f, definition.store) != success or instructionBlock(f, definition.value) != success) return null;
            for (f.insts.items(.tag), 0..) |other, at| {
                const instruction = mir.InstId.at(@intCast(at));
                if (other == .addr_of and f.localOf(instruction) == saved) return null;
            }
            source = places.read(definition.value) orelse return null;
            prefix_definition = definition.store;
        }
        const prefix_source = source orelse return null;
        if (prefix_store != .none or destination.byte_offset != append.prefix.byte_offset or
            destination.ty != .u64 or !parameter(prefix_source, 0) or prefix_source.ty != .u64 or
            prefix_source.byte_offset != append.prefix.byte_offset) return null;
        prefix_store = id;
    }
    if (prefix_store == .none) return null;
    if (publication == .none) return null;
    const publication_block = instructionBlock(f, publication) orelse return null;
    if (f.tagOf(f.terminatorOf(publication_block)) != .ret) return null;
    return .{ .function = function, .append_function = append.function, .allocation = allocated, .acquire = acquire, .acquired = acquired, .success = success, .failure = edge.else_block, .condition = edge.cond, .buffer = buffer, .transfer = transported, .transfer_call = transfer_call, .storage_move = storage_move, .storage = storage_local, .embedding = embedding, .owner = owner_local, .prefix_store = prefix_store, .prefix_definition = prefix_definition, .publication = publication, .publication_block = publication_block };
}

fn orderedIn(f: *const mir.Mir, block: mir.BlockId, wanted: []const mir.InstId) bool {
    var next: usize = 0;
    for (f.instsOf(block)) |id| {
        if (next < wanted.len and id == wanted[next]) {
            next += 1;
        } else for (wanted) |required| if (id == required) return false;
    }
    return next == wanted.len;
}

/// This is an exact region witness, not a general dominator solver. The
/// initial supported reserve has one closed copy loop after allocation.
const ReserveRegion = struct { acquisition: mir.BlockId, header: ?mir.BlockId, body: ?mir.BlockId, runout: ?mir.BlockId };

fn reserveOrder(places: Places, candidate: ReserveCandidate) ?ReserveRegion {
    const f = places.f;
    const support = [_]mir.InstId{ candidate.acquire, candidate.acquired, candidate.transfer_call, candidate.storage_move, candidate.embedding, candidate.prefix_store, candidate.prefix_definition, candidate.publication, candidate.condition };
    for (support) |id| if (id == .none or id.index() >= f.insts.len) return null;
    for ([_]mir.BlockId{ candidate.success, candidate.failure, candidate.publication_block }) |block| if (block.index() >= f.blockCount()) return null;
    const acquisition = places.scalar.positions[candidate.acquire.index()].block;
    if (!orderedIn(f, acquisition, &.{ candidate.acquire, candidate.condition }) or
        !orderedIn(f, candidate.success, &.{ candidate.acquired, candidate.prefix_definition, candidate.transfer_call, candidate.storage_move }) or
        !orderedIn(f, candidate.publication_block, &.{ candidate.embedding, candidate.prefix_store, candidate.publication })) return null;
    // An empty reservation transfers no old slots. All acquired storage is
    // published within the success arm, which has exactly one entry edge.
    if (candidate.success == candidate.publication_block) {
        if (!orderedIn(f, candidate.success, &.{ candidate.storage_move, candidate.embedding, candidate.prefix_store, candidate.publication }) or
            f.tagOf(f.terminatorOf(candidate.success)) != .ret or f.tagOf(f.terminatorOf(candidate.failure)) != .ret) return null;
        for (0..f.blockCount()) |ordinal| {
            const from = mir.BlockId.at(@intCast(ordinal));
            for (f.successorsOf(f.terminatorOf(from))) |successor| {
                if (successor == candidate.success and from != acquisition) return null;
            }
        }
        return .{ .acquisition = acquisition, .header = null, .body = null, .runout = null };
    }
    const success_end = f.terminatorOf(candidate.success);
    if (f.tagOf(success_end) != .jump) return null;
    const header = f.targetOf(success_end);
    const header_end = f.terminatorOf(header);
    if (f.tagOf(header_end) != .branch) return null;
    const branch = f.branchOf(header_end);
    const body = branch.then_block;
    const runout = branch.else_block;
    const body_end = f.terminatorOf(body);
    const runout_end = f.terminatorOf(runout);
    if (f.tagOf(body_end) != .jump or f.targetOf(body_end) != header or
        f.tagOf(runout_end) != .jump or f.targetOf(runout_end) != candidate.publication_block or
        f.tagOf(f.terminatorOf(candidate.publication_block)) != .ret or
        f.tagOf(f.terminatorOf(candidate.failure)) != .ret) return null;
    const region = [_]mir.BlockId{ candidate.success, header, body, runout, candidate.publication_block };
    for (region, 0..) |block, index| {
        if (block == f.entry or block == acquisition) return null;
        for (region[0..index]) |prior| if (block == prior) return null;
    }
    // Unexpected incoming edges, even from unreachable compiler blocks, refuse.
    // In particular, publication cannot bypass allocation or initialization.
    for (0..f.blockCount()) |ordinal| {
        const from = mir.BlockId.at(@intCast(ordinal));
        for (f.successorsOf(f.terminatorOf(from))) |successor| {
            const to = successor orelse continue;
            if (to == candidate.success and from != acquisition) return null;
            if (to == header and from != candidate.success and from != body) return null;
            if (to == body and from != header) return null;
            if (to == runout and from != header) return null;
            if (to == candidate.publication_block and from != runout) return null;
        }
    }
    return .{ .acquisition = acquisition, .header = header, .body = body, .runout = runout };
}

const ReserveOpaqueCalls = struct { factory: mir.InstId, next: mir.InstId, cleanup: mir.InstId };

/// Retain the original old-copy/cleanup operations, without inferring purity
/// from their names or bodies. They cannot receive any new allocation carrier.
fn reserveOpaqueCalls(places: Places, candidate: ReserveCandidate, region: ReserveRegion) ?ReserveOpaqueCalls {
    const f = places.f;
    if (region.header == null) {
        var storage: [2]mir.InstId = undefined;
        const only = calls(f, candidate.success, &storage) orelse return null;
        if (only.len != 2 or only[0] != candidate.transfer_call) return null;
        const cleanup = only[1];
        if (!direct(f, cleanup, 1) or f.typeOf(cleanup) != .unit or
            !orderedIn(f, candidate.success, &.{ candidate.storage_move, cleanup, candidate.embedding, candidate.prefix_store, candidate.publication })) return null;
        const previous = places.at(args(f, cleanup)[0], f.typeOf(args(f, cleanup)[0])) orelse return null;
        if (previous.root != .local or previous.byte_offset != 0 or privateCarrier(candidate, previous) or
            previous.ty != f.locals[candidate.storage.index()]) return null;
        return .{ .factory = .none, .next = .none, .cleanup = cleanup };
    }
    var success_storage: [2]mir.InstId = undefined;
    var header_storage: [1]mir.InstId = undefined;
    var cleanup_storage: [1]mir.InstId = undefined;
    var no_storage: [0]mir.InstId = .{};
    const success_calls = calls(f, candidate.success, &success_storage) orelse return null;
    const header_calls = calls(f, region.header.?, &header_storage) orelse return null;
    const cleanup_calls = calls(f, candidate.publication_block, &cleanup_storage) orelse return null;
    const body_calls = calls(f, region.body.?, &no_storage) orelse return null;
    const runout_calls = calls(f, region.runout.?, &no_storage) orelse return null;
    if (success_calls.len != 2 or success_calls[0] != candidate.transfer_call or header_calls.len != 1 or
        cleanup_calls.len != 1 or body_calls.len != 0 or runout_calls.len != 0) return null;
    const factory = success_calls[1];
    const next = header_calls[0];
    const cleanup = cleanup_calls[0];
    if (!direct(f, factory, 1) or !direct(f, next, 1) or !direct(f, cleanup, 1) or f.typeOf(cleanup) != .unit or
        !orderedIn(f, candidate.publication_block, &.{ cleanup, candidate.embedding, candidate.prefix_store, candidate.publication })) return null;
    const factory_input = places.at(args(f, factory)[0], f.typeOf(args(f, factory)[0])) orelse return null;
    const cursor = places.at(args(f, next)[0], f.typeOf(args(f, next)[0])) orelse return null;
    const old_storage = places.at(args(f, cleanup)[0], f.typeOf(args(f, cleanup)[0])) orelse return null;
    if (factory_input.root != .local or cursor.root != .local or old_storage.root != .local or
        factory_input.byte_offset != 0 or cursor.byte_offset != 0 or old_storage.byte_offset != 0 or
        privateCarrier(candidate, factory_input) or privateCarrier(candidate, cursor) or privateCarrier(candidate, old_storage) or
        f.typeOf(factory) != cursor.ty or old_storage.ty != f.locals[candidate.storage.index()]) return null;
    var transported = mir.InstId.none;
    for (f.instsOf(candidate.success)) |id| {
        if (f.tagOf(id) != .move_value) continue;
        const moved = f.binaryOf(id);
        const source = places.at(moved.rhs, f.typeOf(id)) orelse continue;
        if (!returnedRoot(source, factory)) continue;
        const destination = places.at(moved.lhs, f.typeOf(id)) orelse return null;
        if (transported != .none or source.byte_offset != 0 or !std.meta.eql(destination, cursor)) return null;
        transported = id;
    }
    if (transported == .none or !orderedIn(f, candidate.success, &.{ factory, transported })) return null;
    return .{ .factory = factory, .next = next, .cleanup = cleanup };
}

fn privateCarrier(candidate: ReserveCandidate, projection: Projection) bool {
    return switch (projection.root) {
        .returned => |id| id == candidate.acquire or id == candidate.transfer_call,
        .local => |id| id == candidate.buffer or id == candidate.storage or id == candidate.owner,
        .parameter => false,
    };
}

fn privateAt(places: Places, candidate: ReserveCandidate, id: mir.InstId) bool {
    const projection = places.at(id, places.f.typeOf(id)) orelse return false;
    return privateCarrier(candidate, projection);
}

fn receiverAt(places: Places, id: mir.InstId) bool {
    const projection = places.at(id, places.f.typeOf(id)) orelse return false;
    return parameter(projection, 0);
}

fn newStorageField(projection: Projection, candidate: ReserveCandidate, field: Projection) bool {
    return localRoot(projection, candidate.storage) and projection.ty == field.ty and
        projection.byte_offset == field.byte_offset;
}

/// This audit deliberately refuses scalar pointer spills and unfamiliar
/// aggregate transports instead of solving a second alias/dataflow problem.
/// The caller must have verified the complete MIR before requesting this.
pub fn reservePrivacy(gpa: std.mem.Allocator, module: *const mir.Module, candidate: ReserveCandidate) !bool {
    return reservePrivacyUsing(gpa, module, candidate, null);
}

fn reservePrivacyUsing(gpa: std.mem.Allocator, module: *const mir.Module, candidate: ReserveCandidate, cache: ?*ProofCache) std.mem.Allocator.Error!bool {
    if (candidate.function == .none or candidate.function.index() >= module.functions.len or module.isExternal(candidate.function) or
        candidate.append_function == .none or candidate.append_function.index() >= module.functions.len or module.isExternal(candidate.append_function)) return false;
    const append_function = module.functionOf(candidate.append_function);
    if (append_function.param_count != 2) return false;
    const append = (if (cache) |memo| try memo.append(candidate.append_function) else try appendShape(gpa, module, candidate.append_function, append_function.locals[1])) orelse return false;
    // Reuse the canonical support computation to reject forged scope/field
    // IDs before indexing proof storage. This is not another semantic matcher.
    const actual = (try reserveCandidateUsing(gpa, module, candidate.function, append, cache)) orelse return false;
    if (!std.meta.eql(actual, candidate)) return false;
    const f = module.functionOf(candidate.function);
    const places = try Places.init(gpa, module, f);
    defer places.deinit();
    const region = reserveOrder(places, candidate) orelse return false;
    const retained_calls = reserveOpaqueCalls(places, candidate, region) orelse return false;
    const tainted = try gpa.alloc(bool, f.insts.len);
    defer gpa.free(tainted);
    @memset(tainted, false);
    for (f.insts.items(.tag), 0..) |kind, ordinal| {
        const id = mir.InstId.at(@intCast(ordinal));
        const position = places.scalar.positions[ordinal];
        const published = places.scalar.positions[candidate.publication.index()];
        if (position.block == candidate.publication_block and position.rank > published.rank) switch (kind) {
            // Construct only the pointer-free unit/error result after the
            // container move. A call or observation here would cross the
            // intended private-to-published phase boundary.
            .constant, .addr_of, .field_addr, .store_indirect, .ret => {},
            else => return false,
        };
        switch (kind) {
            .constant,
            .source_site,
            .bytes_addr,
            .static_addr,
            .function_addr,
            .foreign_function_addr,
            .load,
            .addr_of,
            .jump,
            => {},
            .field_addr => {
                const field = f.fieldAddrOf(id);
                if (field.base.index() >= ordinal or field.offset.index() >= ordinal or tainted[field.offset.index()]) return false;
                tainted[ordinal] = tainted[field.base.index()];
            },
            .store => {
                const stored = f.storeOf(id);
                if (stored.value.index() >= ordinal or stored.local.index() < f.param_count or
                    stored.local == candidate.buffer or stored.local == candidate.storage or stored.local == candidate.owner or
                    tainted[stored.value.index()] or privateAt(places, candidate, stored.value) or receiverAt(places, stored.value)) return false;
            },
            .load_indirect => {
                const pointer = f.unaryOf(id);
                if (pointer.index() >= ordinal or tainted[pointer.index()]) return false;
                const projection = places.at(pointer, f.typeOf(id)) orelse continue;
                // Failure of the canonical allocation has no fresh extent.
                // Keep the direct failure corridor's original result handling.
                if (returnedRoot(projection, candidate.acquire) and places.scalar.positions[ordinal].block == candidate.failure) continue;
                // The allocation tag controls success, never encodes a pointer.
                if (returnedRoot(projection, candidate.acquire) and projection.byte_offset == 0 and projection.ty == .u64) continue;
                tainted[ordinal] = privateCarrier(candidate, projection);
            },
            .copy_value, .move_value => {
                const moved = f.binaryOf(id);
                if (moved.lhs.index() >= ordinal or moved.rhs.index() >= ordinal or tainted[moved.lhs.index()] or tainted[moved.rhs.index()]) return false;
                const sensitive = privateAt(places, candidate, moved.lhs) or privateAt(places, candidate, moved.rhs);
                if (receiverAt(places, moved.lhs) and id != candidate.publication) return false;
                if (sensitive and id != candidate.acquired and id != candidate.storage_move and
                    id != candidate.embedding and id != candidate.publication) return false;
                // Do not transport the receiver's address in aggregate bits.
                // An ordinary whole-value move out of it remains unchanged.
            },
            .store_indirect => {
                const stored = f.binaryOf(id);
                if (stored.lhs.index() >= ordinal or stored.rhs.index() >= ordinal or tainted[stored.rhs.index()] or
                    privateAt(places, candidate, stored.rhs) or receiverAt(places, stored.rhs) or receiverAt(places, stored.lhs)) return false;
                if (f.tagOf(stored.lhs) == .storage_addr) {
                    const address = f.rawAddressOf(f.rawAccessOf(stored.lhs)) orelse return false;
                    const base = places.read(address.base) orelse return false;
                    const extent = places.read(address.byte_extent) orelse return false;
                    if (!newStorageField(base, candidate, candidate.transfer.output_base) or
                        !newStorageField(extent, candidate, candidate.transfer.output_extent)) return false;
                } else {
                    if (tainted[stored.lhs.index()]) return false;
                    const destination = places.at(stored.lhs, f.typeOf(id)) orelse return false;
                    if (privateCarrier(candidate, destination) and id != candidate.prefix_store) return false;
                    // Every other ordinary metadata store must be local.
                    if (destination.root != .local) return false;
                }
            },
            .call, .call_noreturn, .call_indirect, .call_indirect_noreturn => {
                if (kind == .call_indirect or kind == .call_indirect_noreturn) {
                    const callee = f.indirectCallOf(id).callee;
                    if (callee.index() >= ordinal or tainted[callee.index()] or privateAt(places, candidate, callee) or receiverAt(places, callee)) return false;
                }
                const retained = id == candidate.acquire or id == candidate.transfer_call or id == retained_calls.factory or id == retained_calls.next or id == retained_calls.cleanup;
                var metadata = false;
                for (args(f, id)) |argument| {
                    if (argument.index() >= ordinal or tainted[argument.index()]) return false;
                    if (privateAt(places, candidate, argument) and id != candidate.transfer_call) return false;
                    if (receiverAt(places, argument)) {
                        if (kind != .call) return false;
                        // These canonical summaries prove no address escape or
                        // write. They are cached by selected callee in production.
                        const target = f.callOf(id).func;
                        const pure_field = if (cache) |memo| try memo.getGetter(target) else try getter(gpa, module, target);
                        const pure_capacity = if (pure_field == null) (if (cache) |memo| try memo.capacity(target) else try capacityProjection(gpa, module, target)) else null;
                        if (pure_field == null and pure_capacity == null) return false;
                        metadata = true;
                    }
                }
                if (!retained and !metadata) return false;
            },
            .check => {
                const value = f.checkOf(id).value;
                if (value.index() >= ordinal) return false;
                tainted[ordinal] = tainted[value.index()] or privateAt(places, candidate, value) or receiverAt(places, value);
            },
            .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                const pair = f.binaryOf(id);
                if (pair.lhs.index() >= ordinal or pair.rhs.index() >= ordinal) return false;
                tainted[ordinal] = tainted[pair.lhs.index()] or tainted[pair.rhs.index()] or
                    privateAt(places, candidate, pair.lhs) or privateAt(places, candidate, pair.rhs) or
                    receiverAt(places, pair.lhs) or receiverAt(places, pair.rhs);
            },
            .neg,
            .int_to_float,
            .float_to_int,
            .float_extend,
            .float_truncate,
            .bit_cast,
            .borrow,
            .observe,
            .address_bits,
            => {
                const value = f.unaryOf(id);
                if (value.index() >= ordinal) return false;
                tainted[ordinal] = tainted[value.index()] or privateAt(places, candidate, value) or receiverAt(places, value);
            },
            .storage_addr => {
                const raw = f.rawAccessOf(id);
                // Full MIR already validates the RawAccess relation. Check
                // every dependency before indexing this proof's own tables.
                // F32/F64 accesses require all three ordinary witnesses.
                for ([_]mir.InstId{ raw.address, raw.length, raw.overflow_check, raw.bounds_check, raw.alignment_check }) |dependency| {
                    if (dependency == .none or dependency.index() >= ordinal) return false;
                }
                if (raw.value != .none) return false;
                tainted[ordinal] = tainted[raw.address.index()];
            },
            .branch => {
                const condition = f.branchOf(id).cond;
                if (condition == .none or condition.index() >= ordinal) return false;
            },
            .ret => {
                const value = f.unaryOf(id);
                if (value == .none or value.index() >= ordinal or tainted[value.index()] or privateAt(places, candidate, value) or receiverAt(places, value)) return false;
            },
            // A novel effect or memory operation needs an explicit proof.
            else => return false,
        }
    }
    return true;
}

// Append inside dynamic.zig so the test exercises the private View directly.
// The separate loader mutation establishes whether complete MIR permits this
// instruction-number permutation; this unit establishes initialized proof data.
test "dynamic proof safety treats forward physical check roots as unknown" {
    const gpa = std.testing.allocator;
    var builder = mir.Mir.Builder.init(gpa);
    defer builder.deinit();
    builder.return_type = .u64;
    const block = try builder.addBlock();
    const value = try builder.addInst(block, .{ .tag = .constant, .ty = .u64, .span = .empty, .data = .{ .constant = 1 } });
    const checked = try builder.addInst(block, .{ .tag = .check, .ty = .u64, .span = .empty, .data = .{ .check = .{ .value = value, .kind = .overflow } } });
    const returned = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = checked } });
    var function = try builder.finish(block, @enumFromInt(0));
    defer function.deinit(gpa);
    const old_value = function.insts.get(value.index());
    const old_checked = function.insts.get(checked.index());
    function.insts.set(value.index(), old_checked);
    function.insts.set(checked.index(), old_value);
    function.insts.items(.data)[value.index()].check.value = checked;
    function.insts.items(.data)[returned.index()].unary = value;
    for (@constCast(function.block_insts)) |*instruction| {
        if (instruction.* == value) instruction.* = checked else if (instruction.* == checked) instruction.* = value;
    }
    // Deterministic poison: the first-time fixed-buffer allocation cannot hide
    // an uninitialized forward read behind zero-filled or reused heap memory.
    var storage: [4096]u8 = @splat(0xa5);
    var fixed = std.heap.FixedBufferAllocator.init(&storage);
    const view = try View.init(fixed.allocator(), &function);
    defer view.deinit(fixed.allocator());
    try std.testing.expectEqual(mir.InstId.none, view.scalar(value));
}

/// Module-lifetime memo for actual queried helpers. Layout-sensitive roles
/// collect all queries before closing; conflicting queries refuse together.
/// Values contain typed IDs and scalars only, never a borrowed proof buffer.
pub const ProofCache = struct {
    pub const Role = enum { cursor, append, factory, empty, reserve, allocation, transfer, getter, capacity };
    const Key = struct { function: mir.FunctionId, role: Role };
    const Query = union(enum) {
        independent,
        cursor: struct { element: TypeId, payload_offset: u32 },
        append: TypeId,
        factory: CursorShape,
        empty: AppendShape,
        reserve: AppendShape,
    };
    pub const ReserveProof = struct { entry: mir.FunctionId, shape: ReserveCandidate };
    const Answer = union(enum) {
        fresh,
        busy,
        missing,
        cursor: CursorShape,
        append: AppendShape,
        factory: FactoryShape,
        empty: EmptyShape,
        reserve: ReserveProof,
        allocation: AllocationShape,
        transfer: TransferShape,
        getter: Projection,
        capacity: Projection,
    };
    const Row = struct { query: Query, ambiguous: bool = false, answer: Answer = .fresh };
    const TestWork = struct { evaluations: usize = 0 };

    gpa: std.mem.Allocator,
    module: *const mir.Module,
    rows: std.AutoHashMapUnmanaged(Key, Row) = .empty,
    closed: std.enums.EnumSet(Role) = .initEmpty(),
    work: if (@import("builtin").is_test) TestWork else void = if (@import("builtin").is_test) .{} else {},

    pub fn init(gpa: std.mem.Allocator, module: *const mir.Module) ProofCache {
        return .{ .gpa = gpa, .module = module };
    }

    pub fn deinit(self: *ProofCache) void {
        self.rows.deinit(self.gpa);
        self.* = undefined;
    }

    pub fn close(self: *ProofCache, role: Role) void {
        self.closed.insert(role);
    }

    fn collect(self: *ProofCache, key: Key, query: Query) std.mem.Allocator.Error!void {
        std.debug.assert(!self.closed.contains(key.role));
        if (self.rows.getPtr(key)) |row| {
            if (!std.meta.eql(row.query, query)) row.ambiguous = true;
            return;
        }
        const row = try self.rows.getOrPut(self.gpa, key);
        std.debug.assert(!row.found_existing);
        row.value_ptr.* = .{ .query = query };
    }

    pub fn collectCursor(self: *ProofCache, function: mir.FunctionId, element: TypeId, payload_offset: u32) std.mem.Allocator.Error!void {
        try self.collect(.{ .function = function, .role = .cursor }, .{ .cursor = .{ .element = element, .payload_offset = payload_offset } });
    }

    pub fn collectAppend(self: *ProofCache, function: mir.FunctionId, element: TypeId) std.mem.Allocator.Error!void {
        try self.collect(.{ .function = function, .role = .append }, .{ .append = element });
    }

    pub fn collectFactory(self: *ProofCache, function: mir.FunctionId, expected_cursor: CursorShape) std.mem.Allocator.Error!void {
        try self.collect(.{ .function = function, .role = .factory }, .{ .factory = expected_cursor });
    }

    pub fn collectEmpty(self: *ProofCache, function: mir.FunctionId, expected_append: AppendShape) std.mem.Allocator.Error!void {
        try self.collect(.{ .function = function, .role = .empty }, .{ .empty = expected_append });
    }

    pub fn collectReserve(self: *ProofCache, function: mir.FunctionId, expected_append: AppendShape) std.mem.Allocator.Error!void {
        try self.collect(.{ .function = function, .role = .reserve }, .{ .reserve = expected_append });
    }

    fn independent(self: *ProofCache, function: mir.FunctionId, role: Role) std.mem.Allocator.Error!Answer {
        std.debug.assert(role == .allocation or role == .transfer or role == .getter or role == .capacity);
        const key: Key = .{ .function = function, .role = role };
        if (!self.rows.contains(key)) {
            const row = try self.rows.getOrPut(self.gpa, key);
            std.debug.assert(!row.found_existing);
            row.value_ptr.* = .{ .query = .independent };
        }
        self.close(role);
        return self.answer(key);
    }

    fn answer(self: *ProofCache, key: Key) std.mem.Allocator.Error!Answer {
        std.debug.assert(self.closed.contains(key.role));
        const row = self.rows.get(key) orelse return .missing;
        if (row.ambiguous) return .missing;
        switch (row.answer) {
            .fresh => {},
            .busy => return .missing,
            else => return row.answer,
        }
        self.rows.getPtr(key).?.answer = .busy;
        errdefer self.rows.getPtr(key).?.answer = .fresh;
        // Child queries may grow the hash table. No entry pointer survives
        // their evaluation; reacquire this row after all child mutations.
        const computed = try self.evaluate(key, row.query);
        self.rows.getPtr(key).?.answer = computed;
        return computed;
    }

    fn evaluate(self: *ProofCache, key: Key, query: Query) std.mem.Allocator.Error!Answer {
        if (key.function == .none or key.function.index() >= self.module.functions.len) return .missing;
        if (@import("builtin").is_test) self.work.evaluations += 1;
        const gpa = self.gpa;
        const module = self.module;
        return switch (key.role) {
            .cursor => if (try cursorShape(gpa, module, key.function, query.cursor.element, query.cursor.payload_offset)) |value| .{ .cursor = value } else .missing,
            .append => if (try appendShapeUsing(gpa, module, key.function, query.append, self)) |value| .{ .append = value } else .missing,
            .factory => factory_shape: {
                const expected = (try self.cursor(query.factory.function)) orelse break :factory_shape .missing;
                if (!std.meta.eql(expected, query.factory)) break :factory_shape .missing;
                break :factory_shape if (try factoryShape(gpa, module, key.function, expected)) |value| .{ .factory = value } else .missing;
            },
            .empty => empty_shape: {
                const expected = (try self.append(query.empty.function)) orelse break :empty_shape .missing;
                if (!std.meta.eql(expected, query.empty)) break :empty_shape .missing;
                break :empty_shape if (try emptyConstruction(gpa, module, key.function, expected)) |value| .{ .empty = value } else .missing;
            },
            .reserve => reserve: {
                const expected = (try self.append(query.reserve.function)) orelse break :reserve .missing;
                if (!std.meta.eql(expected, query.reserve)) break :reserve .missing;
                const body = (try freshReserveTarget(gpa, module, key.function, expected)) orelse key.function;
                const shape = (try reserveCandidateUsing(gpa, module, body, expected, self)) orelse break :reserve .missing;
                if (!try reservePrivacyUsing(gpa, module, shape, self)) break :reserve .missing;
                break :reserve .{ .reserve = .{ .entry = key.function, .shape = shape } };
            },
            .allocation => if (try allocationShape(gpa, module, key.function)) |value| .{ .allocation = value } else .missing,
            .transfer => if (try storageTransfer(gpa, module, key.function)) |value| .{ .transfer = value } else .missing,
            .getter => if (try getter(gpa, module, key.function)) |value| .{ .getter = value } else .missing,
            .capacity => if (try capacityProjectionUsing(gpa, module, key.function, self)) |value| .{ .capacity = value } else .missing,
        };
    }

    pub fn cursor(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?CursorShape {
        return switch (try self.answer(.{ .function = function, .role = .cursor })) {
            .cursor => |value| value,
            else => null,
        };
    }
    pub fn append(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?AppendShape {
        return switch (try self.answer(.{ .function = function, .role = .append })) {
            .append => |value| value,
            else => null,
        };
    }
    pub fn factory(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?FactoryShape {
        return switch (try self.answer(.{ .function = function, .role = .factory })) {
            .factory => |value| value,
            else => null,
        };
    }
    pub fn empty(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?EmptyShape {
        return switch (try self.answer(.{ .function = function, .role = .empty })) {
            .empty => |value| value,
            else => null,
        };
    }
    pub fn reserve(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?ReserveProof {
        return switch (try self.answer(.{ .function = function, .role = .reserve })) {
            .reserve => |value| value,
            else => null,
        };
    }
    fn allocation(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?AllocationShape {
        return switch (try self.independent(function, .allocation)) {
            .allocation => |value| value,
            else => null,
        };
    }
    fn transfer(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?TransferShape {
        return switch (try self.independent(function, .transfer)) {
            .transfer => |value| value,
            else => null,
        };
    }
    pub fn getGetter(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?Projection {
        return switch (try self.independent(function, .getter)) {
            .getter => |value| value,
            else => null,
        };
    }
    fn capacity(self: *ProofCache, function: mir.FunctionId) std.mem.Allocator.Error!?Projection {
        return switch (try self.independent(function, .capacity)) {
            .capacity => |value| value,
            else => null,
        };
    }
};
