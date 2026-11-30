//! Named-slot snapshots over verified scalar MIR.
//! These add reaching joins, not memory versions: an address-exposed slot's
//! load remains a memory question. A managed-address parameter snapshot names
//! only its incoming pointer identity, never the contents of the pointed place.
const std = @import("std");
const mir = @import("mir.zig");
const control_flow = @import("control_flow.zig");
const Allocator = std.mem.Allocator;

pub const JoinId = enum(u32) {
    _,
    pub fn at(i: usize) JoinId {
        return @enumFromInt(i);
    }
    pub fn index(self: JoinId) u32 {
        return @intFromEnum(self);
    }
};
pub const SourceValue = union(enum) { parameter: mir.LocalId, instruction: mir.InstId, join: JoinId };
pub const Incoming = struct { predecessor: mir.BlockId, value: SourceValue };
pub const Join = struct { block: mir.BlockId, local: mir.LocalId, start: u32, end: u32 };
pub const Load = union(enum) { not_load, known: SourceValue, memory };
pub const Stats = struct { reaching_queries: usize = 0, predecessor_visits: usize = 0 };
pub const Reason = enum { cyclic_control_flow, missing_definition };
pub const Refusal = struct { reason: Reason, instruction: mir.InstId };
pub const Snapshot = struct {
    /// The same immutable known-value view consumed by scalar lane recipes.
    /// Use loadOf when a consumer also handles address-exposed memory.
    loads: []const ?SourceValue = &.{},
    memory_loads: []const bool = &.{},
    joins: []const Join = &.{},
    incoming: []const Incoming = &.{},
    join_offsets: []const u32 = &.{},
    block_joins: []const JoinId = &.{},
    stats: Stats = .{},

    pub fn loadOf(self: *const Snapshot, instruction: mir.InstId) Load {
        if (self.loads[instruction.index()]) |value| return .{ .known = value };
        return if (self.memory_loads[instruction.index()]) .memory else .not_load;
    }

    pub fn deinit(self: *Snapshot, retained: Allocator) void {
        retained.free(self.loads);
        retained.free(self.memory_loads);
        retained.free(self.joins);
        retained.free(self.incoming);
        retained.free(self.join_offsets);
        retained.free(self.block_joins);
        self.* = undefined;
    }
};
pub const Outcome = union(enum) { accepted: Snapshot, refused: Refusal };
pub const Loop = struct {
    header: mir.BlockId,
    latch: mir.BlockId,
    // A stepped counted loop supplies its assignments in the latch. A
    // masked loop can carry definitions from branches earlier in the body.
    join_writes: bool = false,
};

/// Constant-time named definitions during a forward walk through a block.
/// This describes scalar slots only: callers must separately exclude exposed
/// storage. Crossing a block always requires a reaching-definition proof.
pub const BlockDefinitions = struct {
    const Entry = struct { block: ?mir.BlockId = null, value: mir.InstId = .none };
    entries: []Entry,

    pub fn init(gpa: Allocator, local_count: usize) Allocator.Error!BlockDefinitions {
        const entries = try gpa.alloc(Entry, local_count);
        @memset(entries, .{});
        return .{ .entries = entries };
    }
    pub fn deinit(self: *BlockDefinitions, gpa: Allocator) void {
        gpa.free(self.entries);
        self.* = undefined;
    }
    pub fn get(self: *const BlockDefinitions, block: mir.BlockId, local: mir.LocalId) ?mir.InstId {
        const entry = self.entries[local.index()];
        return if (entry.block == block) entry.value else null;
    }
    pub fn put(self: *BlockDefinitions, block: mir.BlockId, local: mir.LocalId, value: mir.InstId) void {
        self.entries[local.index()] = .{ .block = block, .value = value };
    }
};

/// The CFG is borrowed for this call. Accepted arrays belong only to retained;
/// no result borrows scratch or the CFG. Missing named definitions are a located
/// refusal, never a fabricated zero or an ordinary-value certificate.
pub fn analyze(retained: Allocator, scratch: Allocator, function: *const mir.Mir, flow: *const control_flow.Facts) Allocator.Error!Outcome {
    return analyzeWithLoop(retained, scratch, function, flow, null);
}

/// Cut one verified backedge. The caller supplies either a straight-line
/// counted body or a masked loop whose header has one outside predecessor.
pub fn analyzeWithLoop(retained: Allocator, scratch: Allocator, function: *const mir.Mir, flow: *const control_flow.Facts, loop: ?Loop) Allocator.Error!Outcome {
    if (!flow.acyclic()) for (flow.reversePostorder()) |block| {
        const terminal = function.terminatorOf(block);
        for (function.successorsOf(terminal)) |successor| if (successor) |next| {
            if (loop) |carried| if (block == carried.latch and next == carried.header) continue;
            if (flow.rpo_index[next.index()] <= flow.rpo_index[block.index()])
                return .{ .refused = .{ .reason = .cyclic_control_flow, .instruction = terminal } };
        };
    };
    var result: Snapshot = .{};
    var published = false;
    defer if (!published) result.deinit(retained);
    var stats: Stats = .{};
    var builder: Builder = .{ .gpa = scratch, .f = function, .flow = flow, .stats = &stats, .loop = loop };
    defer builder.deinit();
    const order = flow.reversePostorder();
    const exposed = try scratch.alloc(bool, function.locals.len);
    defer scratch.free(exposed);
    @memset(exposed, false);
    const writes = try scratch.alloc(bool, if (loop != null and loop.?.join_writes) function.locals.len else 0);
    defer scratch.free(writes);
    @memset(writes, false);
    builder.loop_writes = writes;
    for (order) |block| for (function.instsOf(block)) |id| if (function.tagOf(id) == .addr_of) {
        exposed[function.localOf(id).index()] = true;
    };
    // A named store does not describe mutations through a separately exposed
    // address. Those slots belong to the memory-version consumer throughout.
    for (order) |block| for (function.instsOf(block)) |id| if (function.tagOf(id) == .store) {
        const store = function.storeOf(id);
        if (!exposed[store.local.index()]) {
            try builder.stores.put(scratch, .{ .block = block, .local = store.local }, store.value);
            if (writes.len != 0 and flow.dominates(loop.?.header, block))
                writes[store.local.index()] = true;
        }
    };
    const loads = try retained.alloc(?SourceValue, function.insts.len);
    result.loads = loads;
    @memset(loads, null);
    const memory_loads = try retained.alloc(bool, function.insts.len);
    result.memory_loads = memory_loads;
    @memset(memory_loads, false);
    var last = try BlockDefinitions.init(scratch, function.locals.len);
    defer last.deinit(scratch);
    for (order) |block| for (function.instsOf(block)) |id| switch (function.tagOf(id)) {
        .load => {
            const local = function.localOf(id);
            if (exposed[local.index()]) {
                memory_loads[id.index()] = true;
                continue;
            }
            loads[id.index()] = if (last.get(block, local)) |value|
                .{ .instruction = value }
            else
                (try builder.entry(block, local)) orelse return .{ .refused = .{ .reason = .missing_definition, .instruction = id } };
        },
        .store => {
            const store = function.storeOf(id);
            if (!exposed[store.local.index()]) last.put(block, store.local, store.value);
        },
        else => {},
    };
    if (loop) |cut| if (cut.join_writes) {
        // All header joins already have their initial definitions. Resolve
        // the backedge now that queries through the body can refer to them.
        var ordinal: usize = 0;
        while (ordinal < builder.joins.items.len) : (ordinal += 1) {
            const join = builder.joins.items[ordinal];
            if (join.block != cut.header) continue;
            const prior: SourceValue = if (builder.stores.get(.{ .block = cut.latch, .local = join.local })) |value|
                .{ .instruction = value }
            else
                (try builder.entry(cut.latch, join.local)) orelse return .{ .refused = .{
                    .reason = .missing_definition,
                    .instruction = function.terminatorOf(cut.latch),
                } };
            builder.incoming.items[join.end - 1].value = prior;
        }
    };
    result.joins = try retained.dupe(Join, builder.joins.items);
    result.incoming = try retained.dupe(Incoming, builder.incoming.items);
    const offsets = try retained.alloc(u32, function.blockCount() + 1);
    result.join_offsets = offsets;
    @memset(offsets, 0);
    for (result.joins) |join| offsets[join.block.index() + 1] += 1;
    for (1..offsets.len) |i| offsets[i] += offsets[i - 1];
    const block_joins = try retained.alloc(JoinId, result.joins.len);
    result.block_joins = block_joins;
    const insertion = try scratch.dupe(u32, offsets);
    defer scratch.free(insertion);
    for (result.joins, 0..) |join, ordinal| {
        block_joins[insertion[join.block.index()]] = .at(ordinal);
        insertion[join.block.index()] += 1;
    }
    result.stats = stats;
    published = true;
    return .{ .accepted = result };
}

const Key = struct { block: mir.BlockId, local: mir.LocalId };
const QueryFrame = struct {
    key: Key,
    predecessors: control_flow.Facts.Predecessors,
    waiting: ?mir.BlockId = null,
    seen: bool = false,
};
const Builder = struct {
    gpa: Allocator,
    f: *const mir.Mir,
    flow: *const control_flow.Facts,
    stores: std.AutoHashMapUnmanaged(Key, mir.InstId) = .empty,
    answers: std.AutoHashMapUnmanaged(Key, SourceValue) = .empty,
    queries: std.ArrayList(QueryFrame) = .empty,
    joins: std.ArrayList(Join) = .empty,
    incoming: std.ArrayList(Incoming) = .empty,
    stats: *Stats,
    loop: ?Loop,
    loop_writes: []const bool = &.{},

    fn deinit(self: *Builder) void {
        self.stores.deinit(self.gpa);
        self.answers.deinit(self.gpa);
        self.queries.deinit(self.gpa);
        self.joins.deinit(self.gpa);
        self.incoming.deinit(self.gpa);
    }

    fn frame(self: *const Builder, key: Key) QueryFrame {
        return .{ .key = key, .predecessors = self.flow.predecessors(key.block) };
    }
    fn nextPredecessor(self: *const Builder, block: mir.BlockId, predecessors: *control_flow.Facts.Predecessors) ?mir.BlockId {
        while (predecessors.next()) |predecessor| {
            if (self.loop) |loop| if (block == loop.header and predecessor == loop.latch) continue;
            return predecessor;
        }
        return null;
    }
    fn entry(self: *Builder, block: mir.BlockId, local: mir.LocalId) !?SourceValue {
        const key: Key = .{ .block = block, .local = local };
        if (self.answers.get(key)) |value| return value;
        try self.queries.append(self.gpa, self.frame(key));
        while (self.queries.items.len != 0) {
            const at = self.queries.items.len - 1;
            const current = self.queries.items[at].key;
            if (self.queries.items[at].waiting == null)
                self.queries.items[at].waiting = self.nextPredecessor(current.block, &self.queries.items[at].predecessors);
            if (self.queries.items[at].waiting) |predecessor| {
                self.queries.items[at].seen = true;
                self.stats.predecessor_visits += 1;
                const dependency: Key = .{ .block = predecessor, .local = current.local };
                if (!self.stores.contains(dependency) and !self.answers.contains(dependency)) {
                    try self.queries.append(self.gpa, self.frame(dependency));
                    continue;
                }
                self.queries.items[at].waiting = null;
                continue;
            }
            if (!self.queries.items[at].seen) {
                if (current.block != self.f.entry or current.local.index() >= self.f.param_count) return null;
                try self.answers.put(self.gpa, current, .{ .parameter = current.local });
                self.stats.reaching_queries += 1;
                _ = self.queries.pop();
                continue;
            }
            var first: ?SourceValue = null;
            var same = true;
            var predecessors = self.flow.predecessors(current.block);
            while (self.nextPredecessor(current.block, &predecessors)) |predecessor| {
                self.stats.predecessor_visits += 1;
                const value = self.exit(predecessor, current.local);
                if (first) |prior| {
                    if (!std.meta.eql(prior, value)) same = false;
                } else first = value;
            }
            const header = self.loop != null and current.block == self.loop.?.header;
            const carried: ?SourceValue = if (!header)
                null
            else if (self.loop.?.join_writes)
                if (self.loop_writes[current.local.index()]) .{ .join = .at(self.joins.items.len) } else null
            else if (self.stores.get(.{ .block = self.loop.?.latch, .local = current.local })) |step|
                .{ .instruction = step }
            else
                null;
            const value: SourceValue = if (same and carried == null) first.? else make: {
                const start: u32 = @intCast(self.incoming.items.len);
                predecessors = self.flow.predecessors(current.block);
                while (self.nextPredecessor(current.block, &predecessors)) |predecessor| {
                    self.stats.predecessor_visits += 1;
                    try self.incoming.append(self.gpa, .{ .predecessor = predecessor, .value = self.exit(predecessor, current.local) });
                }
                if (carried) |step| try self.incoming.append(self.gpa, .{ .predecessor = self.loop.?.latch, .value = step });
                const id: JoinId = .at(self.joins.items.len);
                try self.joins.append(self.gpa, .{ .block = current.block, .local = current.local, .start = start, .end = @intCast(self.incoming.items.len) });
                break :make .{ .join = id };
            };
            try self.answers.put(self.gpa, current, value);
            self.stats.reaching_queries += 1;
            _ = self.queries.pop();
        }
        return self.answers.get(key).?;
    }
    fn exit(self: *const Builder, block: mir.BlockId, local: mir.LocalId) SourceValue {
        const key: Key = .{ .block = block, .local = local };
        return if (self.stores.get(key)) |value| .{ .instruction = value } else self.answers.get(key).?;
    }
};

const Fixture = struct {
    body: mir.Mir,
    parameter_load: mir.InstId,
    carrier_load: mir.InstId,
    exposed_load: mir.InstId,
    joined_load: mir.InstId,
    first: mir.InstId,
    second: mir.InstId,
};
const Shape = enum { diamond, missing, cyclic };
fn fixture(gpa: Allocator, shape: Shape) !Fixture {
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    _ = try b.addLocal(.f32, .value);
    _ = try b.addLocal(.f32, .managed_address);
    const exposed = try b.addLocal(.f32, .value);
    const changed = try b.addLocal(.f32, .value);
    b.param_count = 2;
    b.return_type = .f32;
    const entry = try b.addBlock();
    const left = try b.addBlock();
    const right = try b.addBlock();
    const exit = try b.addBlock();
    const parameter_load = try b.addInst(entry, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = .at(0) } });
    const carrier_load = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = .f32, .span = .empty, .data = .{ .local = .at(1) } });
    _ = try b.addInst(entry, .{ .tag = .store, .ty = .unit, .span = .empty, .data = .{ .store = .{ .local = exposed, .value = parameter_load } } });
    const address = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .f32, .span = .empty, .data = .{ .local = exposed } });
    const first = try b.addInst(entry, .{ .tag = .constant, .ty = .f32, .span = .empty, .data = .{ .constant = 0x3f800000 } });
    const second = try b.addInst(entry, .{ .tag = .constant, .ty = .f32, .span = .empty, .data = .{ .constant = 0x40000000 } });
    _ = try b.addInst(entry, .{ .tag = .store_indirect, .ty = .unit, .span = .empty, .data = .{ .binary = .{ .lhs = address, .rhs = first } } });
    const exposed_load = try b.addInst(entry, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = exposed } });
    const condition = try b.addInst(entry, .{ .tag = .constant, .ty = .bool_, .span = .empty, .data = .{ .constant = 1 } });
    _ = try b.setTerminator(entry, .{ .tag = .branch, .ty = .unit, .span = .empty, .data = .{ .branch = .{ .cond = condition, .then_block = left, .else_block = right } } });
    _ = try b.addInst(left, .{ .tag = .store, .ty = .unit, .span = .empty, .data = .{ .store = .{ .local = changed, .value = first } } });
    _ = try b.setTerminator(left, .{ .tag = .jump, .ty = .unit, .span = .empty, .data = .{ .target = exit } });
    if (shape != .missing) _ = try b.addInst(right, .{ .tag = .store, .ty = .unit, .span = .empty, .data = .{ .store = .{ .local = changed, .value = second } } });
    _ = try b.setTerminator(right, .{ .tag = .jump, .ty = .unit, .span = .empty, .data = .{ .target = if (shape == .cyclic) entry else exit } });
    const joined_load = try b.addInst(exit, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = changed } });
    _ = try b.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = joined_load } });
    return .{ .body = try b.finish(entry, .from(0)), .parameter_load = parameter_load, .carrier_load = carrier_load, .exposed_load = exposed_load, .joined_load = joined_load, .first = first, .second = second };
}

test "shared local snapshots retain branch definitions and expose memory instead of stale named stores" {
    const gpa = std.testing.allocator;
    var source = try fixture(gpa, .diamond);
    defer source.body.deinit(gpa);
    var flow = try control_flow.analyze(gpa, &source.body);
    defer flow.deinit(gpa);
    var result = try analyze(gpa, gpa, &source.body, &flow);
    try std.testing.expect(result == .accepted);
    defer result.accepted.deinit(gpa);
    const snapshot = &result.accepted;
    try std.testing.expectEqualDeep(Load{ .known = .{ .parameter = .at(0) } }, snapshot.loadOf(source.parameter_load));
    // This is the parameter's pointer identity, not a pointee load snapshot.
    try std.testing.expectEqualDeep(Load{ .known = .{ .parameter = .at(1) } }, snapshot.loadOf(source.carrier_load));
    try std.testing.expect(snapshot.loadOf(source.exposed_load) == .memory);
    const joined = snapshot.loadOf(source.joined_load).known.join;
    const row = snapshot.joins[joined.index()];
    try std.testing.expectEqual(@as(u32, 2), row.end - row.start);
    var seen: u8 = 0;
    for (snapshot.incoming[row.start..row.end]) |incoming| {
        const value = incoming.value.instruction;
        if (value == source.first and incoming.predecessor == mir.BlockId.at(1)) seen |= 1;
        if (value == source.second and incoming.predecessor == mir.BlockId.at(2)) seen |= 2;
    }
    try std.testing.expectEqual(@as(u8, 3), seen);
}

test "shared local snapshots refuse actual cycles and missing named definitions at their source" {
    const gpa = std.testing.allocator;
    for ([_]Shape{ .cyclic, .missing }) |shape| {
        var source = try fixture(gpa, shape);
        defer source.body.deinit(gpa);
        var flow = try control_flow.analyze(gpa, &source.body);
        defer flow.deinit(gpa);
        var result = try analyze(gpa, gpa, &source.body, &flow);
        defer if (result == .accepted) result.accepted.deinit(gpa);
        try std.testing.expect(result == .refused);
        if (shape == .cyclic) {
            try std.testing.expectEqual(Reason.cyclic_control_flow, result.refused.reason);
            try std.testing.expectEqual(source.body.terminatorOf(flow.cycle_edge.?.from), result.refused.instruction);
        } else {
            try std.testing.expectEqual(Reason.missing_definition, result.refused.reason);
            try std.testing.expectEqual(source.joined_load, result.refused.instruction);
        }
    }
}

test "shared local snapshots retain no scratch or borrowed control flow arrays" {
    const gpa = std.testing.allocator;
    var source = try fixture(gpa, .diamond);
    defer source.body.deinit(gpa);
    var retained = std.testing.FailingAllocator.init(gpa, .{});
    var scratch = std.testing.FailingAllocator.init(gpa, .{});
    var result = block: {
        var flow = try control_flow.analyze(gpa, &source.body);
        defer flow.deinit(gpa);
        break :block try analyze(retained.allocator(), scratch.allocator(), &source.body, &flow);
    };
    try std.testing.expect(result == .accepted);
    defer result.accepted.deinit(retained.allocator());
    try std.testing.expectEqual(scratch.allocated_bytes, scratch.freed_bytes);
    try std.testing.expect(retained.allocated_bytes > retained.freed_bytes);
    // Join inputs and load identities remain available after both the scratch
    // allocations and borrowed CFG have been released.
    const snapshot = &result.accepted;
    const join = snapshot.loadOf(source.joined_load).known.join;
    try std.testing.expectEqual(@as(u32, 2), snapshot.joins[join.index()].end - snapshot.joins[join.index()].start);
    try std.testing.expect(snapshot.loadOf(source.exposed_load) == .memory);
}

fn allocationFailure(gpa: Allocator, body: *const mir.Mir, flow: *const control_flow.Facts, fail_scratch: bool) !void {
    var stable = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    const retained = if (fail_scratch) stable.allocator() else gpa;
    const scratch = if (fail_scratch) gpa else stable.allocator();
    var result = analyze(retained, scratch, body, flow) catch |err| {
        try std.testing.expectEqual(stable.allocated_bytes, stable.freed_bytes);
        return err;
    };
    try std.testing.expect(result == .accepted);
    result.accepted.deinit(retained);
    try std.testing.expectEqual(stable.allocated_bytes, stable.freed_bytes);
}

test "shared local snapshots clean every retained and scratch allocation failure" {
    const gpa = std.testing.allocator;
    var source = try fixture(gpa, .diamond);
    defer source.body.deinit(gpa);
    var flow = try control_flow.analyze(gpa, &source.body);
    defer flow.deinit(gpa);
    for ([_]bool{ false, true }) |fail_scratch| {
        var traced = std.testing.FailingAllocator.init(gpa, .{});
        try allocationFailure(traced.allocator(), &source.body, &flow, fail_scratch);
        try std.testing.expectEqual(traced.allocated_bytes, traced.freed_bytes);
        std.debug.print("local snapshot {s} allocation positions={d}\n", .{ if (fail_scratch) "scratch" else "retained", traced.alloc_index });
        try std.testing.checkAllAllocationFailures(gpa, allocationFailure, .{ &source.body, &flow, fail_scratch });
    }
}

fn chainFixture(gpa: Allocator, count: usize) !mir.Mir {
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    _ = try b.addLocal(.f32, .value);
    b.param_count = 1;
    b.return_type = .f32;
    var current = try b.addBlock();
    const entry = current;
    for (0..count) |_| {
        // Multiple reads in one block ask the same named-state question.
        _ = try b.addInst(current, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = .at(0) } });
        _ = try b.addInst(current, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = .at(0) } });
        const next = try b.addBlock();
        _ = try b.setTerminator(current, .{ .tag = .jump, .ty = .unit, .span = .empty, .data = .{ .target = next } });
        current = next;
    }
    const final = try b.addInst(current, .{ .tag = .load, .ty = .f32, .span = .empty, .data = .{ .local = .at(0) } });
    _ = try b.setTerminator(current, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = final } });
    return b.finish(entry, .from(0));
}

test "shared local snapshots query repeated parameter reads once per reached block" {
    const gpa = std.testing.allocator;
    for ([_]usize{ 32, 64, 128 }) |count| {
        var body = try chainFixture(gpa, count);
        defer body.deinit(gpa);
        var flow = try control_flow.analyze(gpa, &body);
        defer flow.deinit(gpa);
        var result = try analyze(gpa, gpa, &body, &flow);
        try std.testing.expect(result == .accepted);
        defer result.accepted.deinit(gpa);
        const snapshot = &result.accepted;
        try std.testing.expectEqual(count + 1, snapshot.stats.reaching_queries);
        try std.testing.expectEqual(2 * count, snapshot.stats.predecessor_visits);
        try std.testing.expectEqual(@as(usize, 0), snapshot.joins.len);
        for (flow.reversePostorder()) |block| for (body.instsOf(block)) |id| {
            try std.testing.expectEqualDeep(Load{ .known = .{ .parameter = .at(0) } }, snapshot.loadOf(id));
        };
        std.debug.print("local snapshots blocks={d} queries={d} predecessor_visits={d}\n", .{ count + 1, snapshot.stats.reaching_queries, snapshot.stats.predecessor_visits });
    }
}
