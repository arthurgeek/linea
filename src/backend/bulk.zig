//! Backend proofs for lifting a pure scalar composition over logical arrays.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const TypeId = @import("../sema/types.zig").TypeId;
const Span = @import("../support/span.zig").Span;

pub const Chain = struct { leaf: mir.FunctionId, repetitions: u64, element: TypeId };

/// One module-owned memo and an explicit DFS stack. Each selected body is
/// inspected once for dependencies and once for its proof; no recursive source
/// expansion or function-sized table indexed by the whole program is retained.
pub fn chains(gpa: std.mem.Allocator, module: *const mir.Module) ![]?Chain {
    return analyze(gpa, module.functions, module.external, module);
}

fn analyze(gpa: std.mem.Allocator, functions: []const mir.Mir, external: []const bool, module: ?*const mir.Module) ![]?Chain {
    std.debug.assert(functions.len == external.len);
    const result = try gpa.alloc(?Chain, functions.len);
    errdefer gpa.free(result);
    @memset(result, null);
    const State = enum { fresh, active, done };
    const states = try gpa.alloc(State, functions.len);
    defer gpa.free(states);
    @memset(states, .fresh);
    const Frame = struct { function: mir.FunctionId, next: usize = 0 };
    var stack: std.ArrayList(Frame) = .empty;
    defer stack.deinit(gpa);
    for (functions, 0..) |_, ordinal| {
        if (states[ordinal] != .fresh) continue;
        states[ordinal] = .active;
        try stack.append(gpa, .{ .function = .at(@intCast(ordinal)) });
        while (stack.items.len != 0) {
            const top = &stack.items[stack.items.len - 1];
            const index = top.function.index();
            const f = &functions[index];
            if (external[index] or !candidate(f) or (if (module) |m| !canonicalAbi(m, f) else false)) {
                states[index] = .done;
                _ = stack.pop();
                continue;
            }
            const ids = f.instsOf(f.entry);
            var descend: ?mir.FunctionId = null;
            while (top.next < ids.len) {
                const id = ids[top.next];
                top.next += 1;
                if (f.tagOf(id) != .call) continue;
                const target = f.callOf(id).func;
                if (target == .none or target.index() >= functions.len) continue;
                if (states[target.index()] == .fresh) {
                    descend = target;
                    break;
                }
            }
            if (descend) |target| {
                states[target.index()] = .active;
                try stack.append(gpa, .{ .function = target });
                continue;
            }
            result[index] = try prove(gpa, f, .at(@intCast(index)), result);
            states[index] = .done;
            _ = stack.pop();
        }
    }
    return result;
}

/// MIR verification already ties this canonical callable row to all body
/// slots/physical results. Optimizer eligibility additionally requires the
/// exact unary numeric value ABI, independently of the callback's user.
fn canonicalAbi(module: *const mir.Module, f: *const mir.Mir) bool {
    const signature = switch (module.types.get(f.signature)) {
        .callable => |known| known,
        else => return false,
    };
    if (signature.invocation != .read or signature.param_count != 1 or module.types.erased(signature.result) != f.return_type or module.returnsByAddress(signature.result)) return false;
    const parameter = module.types.callableParams(signature)[0];
    return !parameter.stable_address and (parameter.convention == .read or parameter.convention == .sink) and
        module.types.erased(parameter.ty) == f.return_type and !module.parameterByAddress(parameter);
}

fn candidate(f: *const mir.Mir) bool {
    if (f.blockCount() != 1 or f.param_count != 1 or !f.return_type.isFloat() or
        f.locals.len == 0 or f.locals[0] != f.return_type or
        f.slotRoleOf(.at(0)) != .value or f.tagOf(f.terminatorOf(f.entry)) != .ret) return false;
    for (f.locals, 0..) |ty, i| if (ty != f.return_type or f.slotRoleOf(.at(@intCast(i))) != .value) return false;
    return true;
}

fn prove(gpa: std.mem.Allocator, f: *const mir.Mir, function: mir.FunctionId, known: []const ?Chain) !?Chain {
    var has_call = false;
    for (f.instsOf(f.entry)) |id| {
        if (f.typeOf(id) != f.return_type) return null;
        if (f.resultRoleOf(id) != (if (f.tagOf(id) == .store) @as(mir.ResultRole, .none) else .value)) return null;
        switch (f.tagOf(id)) {
            .load, .store, .constant, .add, .sub, .mul, .div, .neg => {},
            .call => has_call = true,
            else => return null,
        }
    }
    if (!has_call) return .{ .leaf = function, .repetitions = 1, .element = f.return_type };

    // Track the exact scalar value flowing through transparent local snapshots.
    // Calls must consume the preceding call result; a pure DAG is insufficient.
    const values = try gpa.alloc(mir.InstId, f.insts.len);
    defer gpa.free(values);
    @memset(values, .none);
    const locals = try gpa.alloc(mir.InstId, f.locals.len);
    defer gpa.free(locals);
    @memset(locals, .none);
    var current: mir.InstId = .none;
    var root: mir.InstId = .none;
    var leaf: mir.FunctionId = .none;
    var repetitions: u64 = 0;
    for (f.instsOf(f.entry)) |id| switch (f.tagOf(id)) {
        .load => {
            const local = f.localOf(id);
            if (local.index() == 0 and locals[0] == .none) {
                if (root == .none) {
                    root = id;
                    current = id;
                }
                values[id.index()] = root;
            } else {
                values[id.index()] = locals[local.index()];
            }
        },
        .store => {
            const store = f.storeOf(id);
            locals[store.local.index()] = values[store.value.index()];
        },
        .call => {
            const call = f.callOf(id);
            if (call.args.len != 1 or values[call.args[0].index()] == .none or
                values[call.args[0].index()] != current or call.func == .none or call.func.index() >= known.len) return null;
            const child = known[call.func.index()] orelse return null;
            if (child.element != f.return_type or (leaf != .none and leaf != child.leaf)) return null;
            leaf = child.leaf;
            const combined = @addWithOverflow(repetitions, child.repetitions);
            if (combined[1] != 0) return null;
            repetitions = combined[0];
            values[id.index()] = id;
            current = id;
        },
        else => return null,
    };
    const returned = f.unaryOf(f.terminatorOf(f.entry));
    if (leaf == .none or returned == .none or values[returned.index()] != current) return null;
    return .{ .leaf = leaf, .repetitions = repetitions, .element = f.return_type };
}

fn fixture(gpa: std.mem.Allocator, callee: ?mir.FunctionId, divergent: bool) !mir.Mir {
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    b.param_count = 1;
    b.return_type = .f32;
    const input = try b.addLocal(.f32, .value);
    const block = try b.addBlock();
    const value = try b.addInst(block, .{ .tag = .load, .ty = .f32, .span = Span.empty, .data = .{ .local = input } });
    var result = value;
    if (callee) |target| {
        result = try b.addCall(block, .value, .f32, Span.empty, target, &.{result});
        result = try b.addCall(block, .value, .f32, Span.empty, target, &.{if (divergent) value else result});
    } else {
        result = try b.addInst(block, .{ .tag = .mul, .ty = .f32, .span = Span.empty, .data = .{ .binary = .{ .lhs = value, .rhs = value } } });
    }
    _ = try b.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return b.finish(block, @enumFromInt(0));
}

test "bulk scalar summaries prove linear composition and reject divergent inputs and cycles" {
    const gpa = std.testing.allocator;
    var functions = [_]mir.Mir{
        try fixture(gpa, null, false),
        try fixture(gpa, .at(0), false),
        try fixture(gpa, .at(1), false),
        try fixture(gpa, .at(0), true),
        try fixture(gpa, .at(4), false),
    };
    defer for (&functions) |*f| f.deinit(gpa);
    const result = try analyze(gpa, &functions, &.{ false, false, false, false, false }, null);
    defer gpa.free(result);
    try std.testing.expect(result[2] != null);
    try std.testing.expectEqual(mir.FunctionId.at(0), result[2].?.leaf);
    try std.testing.expectEqual(@as(u64, 4), result[2].?.repetitions);
    try std.testing.expect(result[3] == null);
    try std.testing.expect(result[4] == null);
}

fn allocationProbe(gpa: std.mem.Allocator, functions: []const mir.Mir) !void {
    const result = try analyze(gpa, functions, &.{ false, false }, null);
    defer gpa.free(result);
    try std.testing.expectEqual(@as(u64, 2), result[1].?.repetitions);
}

test "bulk scalar summaries clean up every real heap failure and reject external leaves" {
    const gpa = std.testing.allocator;
    var functions = [_]mir.Mir{ try fixture(gpa, null, false), try fixture(gpa, .at(0), false) };
    defer for (&functions) |*f| f.deinit(gpa);
    try std.testing.checkAllAllocationFailures(gpa, allocationProbe, .{&functions});
    const result = try analyze(gpa, &functions, &.{ true, false }, null);
    defer gpa.free(result);
    try std.testing.expect(result[0] == null);
    try std.testing.expect(result[1] == null);
}

pub const ArrayMap = struct {
    lanes: u32,
    element: TypeId,
    input: mir.LocalId,
    callback: mir.LocalId,
    result: mir.LocalId,
    invocation: mir.InstId,
};

/// Recognize a closed private array walk from verified MIR, never from a
/// library/name/type spelling. All blocks and instructions are accounted for.
/// The scalar callback remains unproved here; its identity and pure summary
/// are separate obligations before any reordering or call replacement.
pub fn arrayMap(module: *const mir.Module, f: *const mir.Mir) ?ArrayMap {
    if (f.param_count != 2 or f.locals.len != 5 or f.blockCount() != 6) return null;
    const shape = module.types.numericArrayInfo(f.return_type) orelse return null;
    if (!shape.element.isFloat() or shape.lanes > std.math.maxInt(i32)) return null;
    if (f.locals[0] != f.return_type or f.slotRoleOf(.at(0)) != .managed_address or f.slotRoleOf(.at(1)) != .value) return null;
    const signature = switch (module.types.get(f.locals[1])) {
        .callable => |sig| sig,
        else => return null,
    };
    if (signature.invocation != .read or signature.param_count != 1 or signature.result != shape.element) return null;
    const parameter = module.types.callableParams(signature)[0];
    if (parameter.stable_address or parameter.ty != shape.element or (parameter.convention != .read and parameter.convention != .sink)) return null;
    var scratch: [6][16]mir.InstId = undefined;
    const entry = instructions(f, f.entry, &scratch[0]) orelse return null;
    if (!tags(f, entry, &.{ .addr_of, .load, .addr_of, .copy_value, .addr_of, .move_value, .addr_of, .constant, .store })) return null;
    const result = f.localOf(entry[0]);
    const temporary = f.localOf(entry[2]);
    const counter = f.storeOf(entry[8]).local;
    if (result.index() < 2 or temporary.index() < 2 or counter.index() < 2 or result == temporary or result == counter or temporary == counter) return null;
    for ([_]mir.LocalId{ result, temporary }) |local| if (f.locals[local.index()] != f.return_type or f.slotRoleOf(local) != .value) return null;
    if (f.locals[counter.index()] != .u64 or f.slotRoleOf(counter) != .value or f.localOf(entry[1]) != mir.LocalId.at(0) or
        !binary(f, entry[3], entry[2], entry[1]) or f.localOf(entry[4]) != temporary or
        !binary(f, entry[5], entry[0], entry[4]) or f.localOf(entry[6]) != result or
        !constant(f, entry[7], .u64, 0) or f.storeOf(entry[8]).value != entry[7]) return null;
    const enter = f.terminatorOf(f.entry);
    if (f.tagOf(enter) != .jump) return null;
    const header_id = f.targetOf(enter);
    const header = instructions(f, header_id, &scratch[1]) orelse return null;
    if (!tags(f, header, &.{ .load, .constant, .cmp_lt }) or f.localOf(header[0]) != counter or
        !constant(f, header[1], .u64, shape.lanes) or !binary(f, header[2], header[0], header[1])) return null;
    const condition = f.terminatorOf(header_id);
    if (f.tagOf(condition) != .branch) return null;
    const branch = f.branchOf(condition);
    if (branch.cond != header[2]) return null;
    const body_id = branch.then_block;
    const body = instructions(f, body_id, &scratch[2]) orelse return null;
    if (!tags(f, body, &.{ .constant, .mul, .field_addr, .load, .load_indirect, .call_indirect, .store_indirect }) or
        !constant(f, body[0], .u64, shape.element.floatBits().? / 8) or !binary(f, body[1], header[0], body[0]) or
        !binary(f, body[2], entry[6], body[1]) or f.typeOf(body[2]) != shape.element or f.localOf(body[3]) != mir.LocalId.at(1) or
        f.unaryOf(body[4]) != body[2] or f.typeOf(body[4]) != shape.element or
        !binary(f, body[6], body[2], body[5])) return null;
    const call = f.indirectCallOf(body[5]);
    if (call.callee != body[3] or call.args.len != 1 or call.args[0] != body[4] or f.typeOf(body[5]) != shape.element) return null;
    const body_exit = f.terminatorOf(body_id);
    if (f.tagOf(body_exit) != .jump) return null;
    const step_id = f.targetOf(body_exit);
    const step = instructions(f, step_id, &scratch[3]) orelse return null;
    if (!tags(f, step, &.{ .load, .constant, .add, .store }) or f.localOf(step[0]) != counter or
        !constant(f, step[1], .u64, 1) or !binary(f, step[2], step[0], step[1]) or
        f.storeOf(step[3]).local != counter or f.storeOf(step[3]).value != step[2]) return null;
    const back = f.terminatorOf(step_id);
    if (f.tagOf(back) != .jump or f.targetOf(back) != header_id) return null;
    const runout_id = branch.else_block;
    const runout = instructions(f, runout_id, &scratch[4]) orelse return null;
    const runout_exit = f.terminatorOf(runout_id);
    if (runout.len != 0 or f.tagOf(runout_exit) != .jump) return null;
    const exit_id = f.targetOf(runout_exit);
    const exit = instructions(f, exit_id, &scratch[5]) orelse return null;
    const returned = f.terminatorOf(exit_id);
    if (!tags(f, exit, &.{.addr_of}) or f.localOf(exit[0]) != result or f.tagOf(returned) != .ret or f.unaryOf(returned) != exit[0]) return null;
    const blocks = [_]mir.BlockId{ f.entry, header_id, body_id, step_id, runout_id, exit_id };
    for (blocks, 0..) |block, i| for (blocks[0..i]) |prior| if (block == prior) return null;
    return .{ .lanes = shape.lanes, .element = shape.element, .input = .at(0), .callback = .at(1), .result = result, .invocation = body[5] };
}

fn instructions(f: *const mir.Mir, block: mir.BlockId, storage: *[16]mir.InstId) ?[]const mir.InstId {
    var n: usize = 0;
    for (f.instsOf(block)) |id| {
        if (f.tagOf(id) == .constant and f.typeOf(id) == .unit) continue;
        if (n == storage.len) return null;
        storage[n] = id;
        n += 1;
    }
    return storage[0..n];
}

fn tags(f: *const mir.Mir, ids: []const mir.InstId, expected: []const mir.Inst.Tag) bool {
    if (ids.len != expected.len) return false;
    for (ids, expected) |id, tag| if (f.tagOf(id) != tag) return false;
    return true;
}

fn binary(f: *const mir.Mir, id: mir.InstId, left: mir.InstId, right: mir.InstId) bool {
    const pair = f.binaryOf(id);
    return pair.lhs == left and pair.rhs == right;
}

fn constant(f: *const mir.Mir, id: mir.InstId, ty: TypeId, value: u64) bool {
    return f.typeOf(id) == ty and f.constantOf(id) == value;
}

const dynamic = @import("dynamic.zig");

pub const DynamicCandidate = struct {
    walk: dynamic.Walk,
    cursor: dynamic.CursorShape,
    append: dynamic.AppendShape,
    target: mir.FunctionId = .none,
    ambiguous: bool = false,
};

pub const DynamicPlan = struct { candidate: DynamicCandidate, chain: Chain };

pub const Candidate = struct {
    shape: ArrayMap,
    target: mir.FunctionId = .none,
    ambiguous: bool = false,
};

/// Scalar schedules apply to ordinary functions. Explicit requests use the
/// verified lane planner, which can reuse the composition proof.
/// One module callgraph scan records only actual function-address operands.
/// Unknown runtime callers retain the guarded ordinary path. Competing known
/// targets deterministically disable the optimization rather than choosing by
/// discovery order. No call graph or program-sized index is kept per body.
pub const Index = struct {
    maps: std.AutoHashMapUnmanaged(mir.FunctionId, Candidate) = .empty,
    dynamic_maps: std.AutoHashMapUnmanaged(mir.FunctionId, DynamicCandidate) = .empty,

    pub fn init(gpa: std.mem.Allocator, module: *const mir.Module) !Index {
        var result: Index = .{};
        errdefer result.deinit(gpa);
        for (module.functions, 0..) |*f, i| {
            const id = mir.FunctionId.at(@intCast(i));
            if (module.isExternal(id) or f.loop_requests.len != 0) continue;
            if (arrayMap(module, f)) |shape| try result.maps.put(gpa, id, .{ .shape = shape });
        }
        try result.collectDynamic(gpa, module);
        if (result.maps.count() == 0 and result.dynamic_maps.count() == 0) return result;
        for (module.functions, 0..) |*f, i| {
            if (module.isExternal(.at(@intCast(i)))) continue;
            for (f.insts.items(.tag), 0..) |tag, at| {
                if (tag != .call) continue;
                const call = f.callOf(.at(@intCast(at)));
                if (result.dynamic_maps.getPtr(call.func)) |dynamic_entry| {
                    const body = module.functionOf(call.func);
                    if (body.tagOf(dynamic_entry.walk.callback) == .call_indirect and call.args.len == 2) {
                        const supplied = call.args[1];
                        if (f.tagOf(supplied) == .function_addr) {
                            const target = f.functionOf(supplied);
                            if (dynamic_entry.target == .none) dynamic_entry.target = target else if (dynamic_entry.target != target) dynamic_entry.ambiguous = true;
                        }
                    }
                }
                const entry = result.maps.getPtr(call.func) orelse continue;
                const ordinal = entry.shape.callback.index();
                if (call.args.len <= ordinal) continue;
                const value = call.args[ordinal];
                if (f.tagOf(value) != .function_addr) continue;
                const target = f.functionOf(value);
                if (entry.target == .none) entry.target = target else if (entry.target != target) entry.ambiguous = true;
            }
        }
        return result;
    }

    fn collectDynamic(self: *Index, gpa: std.mem.Allocator, module: *const mir.Module) !void {
        var walks: std.ArrayList(dynamic.Walk) = .empty;
        defer walks.deinit(gpa);
        var proofs = dynamic.ProofCache.init(gpa, module);
        defer proofs.deinit();
        for (module.functions, 0..) |*f, ordinal| {
            const function = mir.FunctionId.at(@intCast(ordinal));
            if (module.isExternal(function) or f.loop_requests.len != 0) continue;
            const walk = (try dynamic.discover(gpa, module, function)) orelse continue;
            try walks.append(gpa, walk);
            try proofs.collectCursor(f.callOf(walk.next).func, f.typeOf(walk.callback), walk.payload_offset);
            try proofs.collectAppend(f.callOf(walk.append).func, f.typeOf(walk.callback));
        }
        proofs.close(.cursor);
        proofs.close(.append);
        for (walks.items) |walk| {
            const f = module.functionOf(walk.function);
            const cursor = (try proofs.cursor(f.callOf(walk.next).func)) orelse continue;
            const append = (try proofs.append(f.callOf(walk.append).func)) orelse continue;
            try proofs.collectFactory(f.callOf(walk.cursor_factory).func, cursor);
            try proofs.collectEmpty(f.callOf(walk.made).func, append);
            try proofs.collectReserve(f.callOf(walk.reserve).func, append);
        }
        proofs.close(.factory);
        proofs.close(.empty);
        proofs.close(.reserve);
        for (walks.items) |walk| {
            const f = module.functionOf(walk.function);
            const cursor = (try proofs.cursor(f.callOf(walk.next).func)) orelse continue;
            const append = (try proofs.append(f.callOf(walk.append).func)) orelse continue;
            const factory = (try proofs.factory(f.callOf(walk.cursor_factory).func)) orelse continue;
            const count = (try proofs.getGetter(f.callOf(walk.count).func)) orelse continue;
            if (!std.meta.eql(count, factory.input_count)) continue;
            if ((try proofs.empty(f.callOf(walk.made).func)) == null or (try proofs.reserve(f.callOf(walk.reserve).func)) == null) continue;
            // The emitted guard projects only the receiver of these exact
            // helpers. Foreign locals/returned slots never become offsets in
            // the mapper's owner scope.
            const projections = [_]dynamic.Projection{ cursor.base, cursor.byte_extent, cursor.current, cursor.end, append.base, append.byte_extent, append.prefix };
            var owned = true;
            for (projections) |projection| switch (projection.root) {
                .parameter => |local| owned = owned and local == mir.LocalId.at(0),
                else => owned = false,
            };
            if (!owned) continue;
            if (f.tagOf(walk.callback) == .call_indirect) {
                const signature = module.indirectSignatureOf(f, walk.callback);
                const parameters = module.types.callableParams(signature);
                if (parameters.len != 1 or signature.invocation != .read or module.types.erased(signature.result) != append.element) continue;
                const parameter = parameters[0];
                if (parameter.stable_address or (parameter.convention != .read and parameter.convention != .sink) or module.parameterByAddress(parameter) or module.types.erased(parameter.ty) != append.element) continue;
            }
            try self.dynamic_maps.put(gpa, walk.function, .{ .walk = walk, .cursor = cursor, .append = append, .target = if (f.tagOf(walk.callback) == .call) f.callOf(walk.callback).func else .none });
        }
    }

    pub fn deinit(self: *Index, gpa: std.mem.Allocator) void {
        self.dynamic_maps.deinit(gpa);
        self.maps.deinit(gpa);
        self.* = undefined;
    }
};

pub const Plan = struct { shape: ArrayMap, target: mir.FunctionId, chain: Chain };

/// Count only source-derived work that the emitter can copy into a call site:
/// instructions, scalar locals and blocks. Counts are an optimizer growth
/// proof, never a language/test budget or a hardware scheduling parameter.
pub const CodeWork = struct {
    source: u64 = 0,
    copied: u64 = 0,
    overflowed: bool = false,

    fn add(self: *CodeWork, kind: enum { source, copied }, f: *const mir.Mir) void {
        const field = switch (kind) {
            .source => &self.source,
            .copied => &self.copied,
        };
        for ([_]usize{ f.insts.len, f.locals.len, f.blocks.len }) |amount| {
            const sum = @addWithOverflow(field.*, @as(u64, @intCast(amount)));
            field.* = sum[0];
            self.overflowed = self.overflowed or sum[1] != 0;
        }
    }

    /// Every newly emitted guard, block, loop and scalar temporary is charged
    /// in addition to copied source bodies. The emitter must supply its actual
    /// structural counts, never a width, empirical multiplier or extra budget.
    pub const Scaffold = struct { instructions: u64 = 0, locals: u64 = 0, blocks: u64 = 0 };

    pub fn addScaffold(self: *CodeWork, scaffold: Scaffold) void {
        for ([_]u64{ scaffold.instructions, scaffold.locals, scaffold.blocks }) |amount| {
            const sum = @addWithOverflow(self.copied, amount);
            self.copied = sum[0];
            self.overflowed = self.overflowed or sum[1] != 0;
        }
    }

    pub fn allows(self: CodeWork) bool {
        return !self.overflowed and self.copied <= self.source;
    }
};

/// Collect all materialized map bodies before deciding any leaf family.
/// Duplicate caller queries do not count another copy; incompatible claims
/// refuse together. Scaffold is charged under the same source-derived bound.
pub const Growth = struct {
    const Claim = struct { leaf: mir.FunctionId, scaffold: CodeWork.Scaffold, ambiguous: bool = false };
    claims: std.AutoHashMapUnmanaged(mir.FunctionId, Claim) = .empty,
    groups: std.AutoHashMapUnmanaged(mir.FunctionId, CodeWork) = .empty,
    sealed: bool = false,

    pub fn deinit(self: *Growth, gpa: std.mem.Allocator) void {
        self.claims.deinit(gpa);
        self.groups.deinit(gpa);
        self.* = undefined;
    }

    pub fn claim(self: *Growth, gpa: std.mem.Allocator, mapper: mir.FunctionId, leaf: mir.FunctionId, scaffold: CodeWork.Scaffold) !void {
        std.debug.assert(!self.sealed);
        if (self.claims.getPtr(mapper)) |existing| {
            if (existing.leaf != leaf or !std.meta.eql(existing.scaffold, scaffold)) existing.ambiguous = true;
            return;
        }
        try self.claims.put(gpa, mapper, .{ .leaf = leaf, .scaffold = scaffold });
    }

    pub fn seal(self: *Growth, gpa: std.mem.Allocator, module: *const mir.Module, summaries: []const ?Chain) !void {
        std.debug.assert(!self.sealed);
        // Build separately: an allocation failure cannot leave a half-sealed
        // set that later callers accidentally reuse as a complete budget.
        var groups: std.AutoHashMapUnmanaged(mir.FunctionId, CodeWork) = .empty;
        errdefer groups.deinit(gpa);
        var entries = self.claims.iterator();
        while (entries.next()) |entry| {
            const requested = entry.value_ptr.*;
            if (requested.ambiguous) continue;
            if (requested.leaf == .none or entry.key_ptr.* == .none or
                requested.leaf.index() >= module.functions.len or entry.key_ptr.index() >= module.functions.len)
            {
                entry.value_ptr.ambiguous = true;
                continue;
            }
            const group = try groups.getOrPut(gpa, requested.leaf);
            if (!group.found_existing) group.value_ptr.* = .{};
            group.value_ptr.add(.source, module.functionOf(entry.key_ptr.*));
            group.value_ptr.add(.copied, module.functionOf(requested.leaf));
            group.value_ptr.addScaffold(requested.scaffold);
        }
        if (summaries.len != 0) {
            std.debug.assert(summaries.len == module.functions.len);
            for (summaries, module.functions) |summary, *f| {
                const chain = summary orelse continue;
                if (groups.getPtr(chain.leaf)) |group| group.add(.source, f);
            }
        }
        self.groups = groups;
        self.sealed = true;
    }

    pub fn allows(self: *const Growth, mapper: mir.FunctionId) bool {
        std.debug.assert(self.sealed);
        const requested = self.claims.get(mapper) orelse return false;
        if (requested.ambiguous) return false;
        const group = self.groups.get(requested.leaf) orelse return false;
        return group.allows();
    }
};

pub const Plans = struct {
    index: Index,
    summaries: []?Chain = &.{},
    work: Growth = .{},
    dynamic_enabled: bool = false,

    /// The renderer measures the exact fragments it will materialize. No
    /// guessed multiplier or separate instruction-count model crosses here.
    pub fn enableDynamic(self: *Plans, gpa: std.mem.Allocator, module: *const mir.Module, measure: *const fn (*const mir.Module, DynamicPlan) std.Io.Writer.Error!CodeWork.Scaffold) !void {
        var replacement: Growth = .{};
        errdefer replacement.deinit(gpa);
        var original = self.work.claims.iterator();
        while (original.next()) |entry| {
            try replacement.claim(gpa, entry.key_ptr.*, entry.value_ptr.leaf, entry.value_ptr.scaffold);
            if (entry.value_ptr.ambiguous) replacement.claims.getPtr(entry.key_ptr.*).?.ambiguous = true;
        }
        var entries = self.index.dynamic_maps.iterator();
        while (entries.next()) |entry| {
            const chain = self.dynamicChain(entry.value_ptr.*) orelse continue;
            const plan: DynamicPlan = .{ .candidate = entry.value_ptr.*, .chain = chain };
            try replacement.claim(gpa, entry.key_ptr.*, chain.leaf, try measure(module, plan));
        }
        try replacement.seal(gpa, module, self.summaries);
        self.work.deinit(gpa);
        self.work = replacement;
        self.dynamic_enabled = true;
    }

    pub fn getDynamic(self: *const Plans, id: mir.FunctionId) ?DynamicPlan {
        if (!self.dynamic_enabled or !self.work.allows(id)) return null;
        const entry = self.index.dynamic_maps.get(id) orelse return null;
        return .{ .candidate = entry, .chain = self.dynamicChain(entry) orelse return null };
    }

    pub fn init(gpa: std.mem.Allocator, module: *const mir.Module) !Plans {
        var result: Plans = .{ .index = try Index.init(gpa, module) };
        errdefer result.deinit(gpa);
        var wanted = false;
        var entries = result.index.maps.valueIterator();
        while (entries.next()) |entry| wanted = wanted or (entry.target != .none and !entry.ambiguous);
        var dynamic_entries = result.index.dynamic_maps.valueIterator();
        while (dynamic_entries.next()) |entry| wanted = wanted or (entry.target != .none and !entry.ambiguous);
        if (wanted) result.summaries = try chains(gpa, module);
        // A leaf family qualifies together: no first-discovered winner and no
        // ordinary/requested asymmetry. The families partition scalar bodies.
        var maps = result.index.maps.iterator();
        while (maps.next()) |entry| {
            const chain = result.chainOf(entry.value_ptr.*) orelse continue;
            try result.work.claim(gpa, entry.key_ptr.*, chain.leaf, .{});
        }
        try result.work.seal(gpa, module, result.summaries);

        return result;
    }

    pub fn deinit(self: *Plans, gpa: std.mem.Allocator) void {
        self.index.deinit(gpa);
        self.work.deinit(gpa);
        gpa.free(self.summaries);
        self.* = undefined;
    }

    fn chainOf(self: *const Plans, entry: Candidate) ?Chain {
        if (entry.ambiguous or entry.target == .none or self.summaries.len == 0) return null;
        const chain = self.summaries[entry.target.index()] orelse return null;
        if (chain.element != entry.shape.element or chain.repetitions < 2 or chain.repetitions > std.math.maxInt(i32)) return null;
        return chain;
    }

    pub fn dynamicChain(self: *const Plans, entry: DynamicCandidate) ?Chain {
        if (entry.ambiguous or entry.target == .none or self.summaries.len == 0) return null;
        const chain = self.summaries[entry.target.index()] orelse return null;
        if (chain.element != entry.append.element or chain.repetitions < 2 or chain.repetitions > std.math.maxInt(i32)) return null;
        return chain;
    }

    pub fn get(self: *const Plans, id: mir.FunctionId) ?Plan {
        const entry = self.index.maps.get(id) orelse return null;
        const chain = self.chainOf(entry) orelse return null;
        if (!self.work.allows(id)) return null;
        return .{ .shape = entry.shape, .target = entry.target, .chain = chain };
    }
};
