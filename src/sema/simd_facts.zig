//! Per-instance representation facts. A fact belongs to one definition or
//! projection, never to a logical TypeId. False is the ordinary lower bound;
//! only a completed solve publishes it as an answer.
const std = @import("std");
const testing = std.testing;
const ExprId = @import("../syntax/node.zig").ExprId;
pub const InstanceId = @import("ids.zig").InstanceId;

pub const FactId = enum(u32) {
    _,
    pub fn index(self: FactId) u32 {
        return @intFromEnum(self);
    }
};

/// Sparse forward implications for one materialized instance. Each definition
/// component has one node and each dependency one edge. Every node promotes at
/// most once; every edge is followed once when its source has promoted. The
/// queue is reserved with the nodes, so propagation itself cannot allocate.
pub const Graph = struct {
    const no_edge = std.math.maxInt(u32);
    const Node = struct {
        mode: bool = false,
        processed: bool = false,
        first_edge: u32 = no_edge,
    };
    const Edge = struct { target: FactId, next: u32 };

    gpa: std.mem.Allocator,
    nodes: std.ArrayList(Node) = .empty,
    edges: std.ArrayList(Edge) = .empty,
    queue: std.ArrayList(FactId) = .empty,
    cursor: usize = 0,
    promotions: usize = 0,
    edge_visits: usize = 0,
    sealed: bool = false,

    pub fn init(gpa: std.mem.Allocator) Graph {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Graph) void {
        self.nodes.deinit(self.gpa);
        self.edges.deinit(self.gpa);
        self.queue.deinit(self.gpa);
    }

    pub fn add(self: *Graph, seed: bool) !FactId {
        std.debug.assert(!self.sealed);
        try self.queue.ensureTotalCapacity(self.gpa, self.nodes.items.len + 1);
        const id: FactId = @enumFromInt(@as(u32, @intCast(self.nodes.items.len)));
        try self.nodes.append(self.gpa, .{});
        if (seed) self.promote(id);
        return id;
    }

    pub fn connect(self: *Graph, source: FactId, target: FactId) !void {
        std.debug.assert(!self.sealed);
        // Read indices before append, which may move the edge buffer. Node
        // storage does not grow here, and ownership remains with this graph.
        const previous = self.nodes.items[source.index()].first_edge;
        const edge: u32 = @intCast(self.edges.items.len);
        try self.edges.append(self.gpa, .{ .target = target, .next = previous });
        self.nodes.items[source.index()].first_edge = edge;
        if (self.nodes.items[source.index()].processed) {
            self.edge_visits += 1;
            self.promote(target);
        }
    }

    fn promote(self: *Graph, id: FactId) void {
        const node = &self.nodes.items[id.index()];
        if (node.mode) return;
        node.mode = true;
        self.promotions += 1;
        self.queue.appendAssumeCapacity(id);
    }

    pub const Targets = struct {
        graph: *const Graph,
        edge: u32,
        pub fn next(self: *Targets) ?FactId {
            if (self.edge == no_edge) return null;
            const edge = self.graph.edges.items[self.edge];
            self.edge = edge.next;
            return edge.target;
        }
    };

    pub fn targets(self: *const Graph, source: FactId) Targets {
        return .{ .graph = self, .edge = self.nodes.items[source.index()].first_edge };
    }

    pub fn solve(self: *Graph) void {
        std.debug.assert(!self.sealed);
        while (self.cursor < self.queue.items.len) : (self.cursor += 1) {
            const id = self.queue.items[self.cursor];
            self.nodes.items[id.index()].processed = true;
            var edge = self.nodes.items[id.index()].first_edge;
            while (edge != no_edge) {
                const dependency = self.edges.items[edge];
                self.edge_visits += 1;
                self.promote(dependency.target);
                edge = dependency.next;
            }
        }
    }

    /// A producing pass may read a drained lower bound to update provisional
    /// call requests. It is not a published ordinary-mode result.
    pub fn lowerBound(self: *const Graph, id: FactId) bool {
        std.debug.assert(self.cursor == self.queue.items.len);
        return self.nodes.items[id.index()].mode;
    }

    pub fn seal(self: *Graph) void {
        std.debug.assert(!self.sealed and self.cursor == self.queue.items.len);
        self.sealed = true;
    }

    pub fn qualified(self: *const Graph, id: FactId) bool {
        std.debug.assert(self.sealed);
        return self.lowerBound(id);
    }
};

/// Symbolic inputs belong to logical bodies; zero names a written request.
pub const OriginId = enum(u32) { constant = 0, _ };
pub const SupportId = enum(u32) { empty = 0, _ };

/// Canonical persistent sets of request origins. Patricia branches share their
/// unchanged subtrees, so a common join feeding many outputs is one root, not
/// an output × input relation. Union and substitution caches live for this pass.
/// Trie recursion is bounded by the 32 bits of OriginId, never source depth.
pub const Supports = struct {
    const Branch = struct { bit: u5, zero: SupportId, one: SupportId };
    const Key = union(enum) { input: OriginId, branch: Branch };
    const Node = struct { key: Key, sample: u32 };
    const Pair = struct { first: SupportId, second: SupportId };
    pub const Binding = struct { origin: OriginId, value: SupportId };

    gpa: std.mem.Allocator,
    nodes: std.ArrayList(Node) = .empty,
    known: std.AutoHashMapUnmanaged(Key, SupportId) = .empty,
    unions: std.AutoHashMapUnmanaged(Pair, SupportId) = .empty,
    union_visits: usize = 0,

    pub fn init(gpa: std.mem.Allocator) Supports {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Supports) void {
        self.nodes.deinit(self.gpa);
        self.known.deinit(self.gpa);
        self.unions.deinit(self.gpa);
    }

    fn node(self: *const Supports, id: SupportId) Node {
        std.debug.assert(id != .empty);
        return self.nodes.items[@intFromEnum(id) - 1];
    }

    fn intern(self: *Supports, key: Key) !SupportId {
        const slot = try self.known.getOrPut(self.gpa, key);
        if (slot.found_existing) return slot.value_ptr.*;
        errdefer _ = self.known.remove(key);
        const ordinal = std.math.cast(u32, self.nodes.items.len + 1) orelse return error.OutOfMemory;
        const sample = switch (key) {
            .input => |origin| @intFromEnum(origin),
            .branch => |branch| self.node(branch.zero).sample,
        };
        try self.nodes.append(self.gpa, .{ .key = key, .sample = sample });
        const id: SupportId = @enumFromInt(ordinal);
        slot.value_ptr.* = id;
        return id;
    }

    pub fn input(self: *Supports, origin: OriginId) !SupportId {
        return self.intern(.{ .input = origin });
    }

    fn rank(node_value: Node) i8 {
        return switch (node_value.key) {
            .input => -1,
            .branch => |branch| branch.bit,
        };
    }

    pub fn join(self: *Supports, first: SupportId, second: SupportId) std.mem.Allocator.Error!SupportId {
        if (first == .empty) return second;
        if (second == .empty or first == second) return first;
        const pair: Pair = if (@intFromEnum(first) < @intFromEnum(second))
            .{ .first = first, .second = second }
        else
            .{ .first = second, .second = first };
        if (self.unions.get(pair)) |known| return known;
        self.union_visits += 1;
        const a = self.node(first);
        const b = self.node(second);
        const ar = rank(a);
        const br = rank(b);
        const differing = a.sample ^ b.sample;
        const split: i8 = if (differing == 0) -1 else @intCast(31 - @clz(differing));
        const result = if (split > @max(ar, br)) separated: {
            const bit: u5 = @intCast(split);
            const first_zero = a.sample & (@as(u32, 1) << bit) == 0;
            break :separated try self.intern(.{ .branch = .{ .bit = bit, .zero = if (first_zero) first else second, .one = if (first_zero) second else first } });
        } else if (ar == br) matching: {
            std.debug.assert(ar >= 0);
            break :matching try self.intern(.{ .branch = .{
                .bit = a.key.branch.bit,
                .zero = try self.join(a.key.branch.zero, b.key.branch.zero),
                .one = try self.join(a.key.branch.one, b.key.branch.one),
            } });
        } else if (ar > br) contained: {
            var branch = a.key.branch;
            if (b.sample & (@as(u32, 1) << branch.bit) == 0)
                branch.zero = try self.join(branch.zero, second)
            else
                branch.one = try self.join(branch.one, second);
            break :contained try self.intern(.{ .branch = branch });
        } else contained: {
            var branch = b.key.branch;
            if (a.sample & (@as(u32, 1) << branch.bit) == 0)
                branch.zero = try self.join(first, branch.zero)
            else
                branch.one = try self.join(first, branch.one);
            break :contained try self.intern(.{ .branch = branch });
        };
        try self.unions.put(self.gpa, pair, result);
        return result;
    }

    pub fn contains(self: *const Supports, root: SupportId, origin: OriginId) bool {
        var at = root;
        while (at != .empty) {
            const value = self.node(at);
            switch (value.key) {
                .input => |held| return held == origin,
                .branch => |branch| at = if (@intFromEnum(origin) & (@as(u32, 1) << branch.bit) == 0) branch.zero else branch.one,
            }
        }
        return false;
    }

    /// One immutable call substitution. Its index is sized by the callee's
    /// actual input ports; all outputs share one memo of visited support nodes.
    /// A changed input mapping owns a fresh substitution, never stale results.
    pub const Substitution = struct {
        gpa: std.mem.Allocator,
        store: *Supports,
        inputs: std.AutoHashMapUnmanaged(OriginId, SupportId) = .empty,
        memo: std.AutoHashMapUnmanaged(SupportId, SupportId) = .empty,
        visits: usize = 0,

        pub fn init(gpa: std.mem.Allocator, store: *Supports, bindings: []const Binding) !Substitution {
            var self: Substitution = .{ .gpa = gpa, .store = store };
            errdefer self.deinit();
            for (bindings) |binding| {
                std.debug.assert(binding.origin != .constant);
                const slot = try self.inputs.getOrPut(gpa, binding.origin);
                std.debug.assert(!slot.found_existing);
                slot.value_ptr.* = binding.value;
            }
            return self;
        }

        pub fn deinit(self: *Substitution) void {
            self.inputs.deinit(self.gpa);
            self.memo.deinit(self.gpa);
        }

        pub fn apply(self: *Substitution, root: SupportId) std.mem.Allocator.Error!SupportId {
            if (root == .empty) return .empty;
            if (self.memo.get(root)) |known| return known;
            self.visits += 1;
            const value = self.store.node(root);
            const result = switch (value.key) {
                .input => |origin| if (origin == .constant) root else self.inputs.get(origin) orelse
                    @panic("compiler defect: request summary input has no call substitution"),
                .branch => |branch| try self.store.join(try self.apply(branch.zero), try self.apply(branch.one)),
            };
            try self.memo.put(self.gpa, root, result);
            return result;
        }
    };
};

pub const ComponentId = enum(u32) { root = 0, _ };
pub const State = enum { building, sealed };
pub const ParameterComponent = struct { parameter: u32, component: ComponentId };

/// Sparse retained facts for one demanded instance. The owning compilation's
/// graph owns nodes; these maps contain typed references and are sized by the
/// instance's evaluated expressions, projections and calls. Building/pending
/// is distinct from a proven ordinary result.
pub const Site = struct {
    expression: ExprId,
    placement: @import("../ownership/cfg.zig").Placement,
};

pub const Facts = struct {
    state: State = .building,
    expressions: std.AutoHashMapUnmanaged(ExprId, FactId) = .empty,
    calls: std.AutoHashMapUnmanaged(ExprId, InstanceId) = .empty,
    placed_expressions: std.AutoHashMapUnmanaged(Site, FactId) = .empty,
    placed_calls: std.AutoHashMapUnmanaged(Site, InstanceId) = .empty,
    parameters: std.ArrayList(FactId) = .empty,
    results: std.ArrayList(FactId) = .empty,
    /// Includes the joined exit definition of known inout/captured places.
    /// A Unit result therefore does not discard the callee's write-back mode.
    writebacks: std.AutoHashMapUnmanaged(ParameterComponent, FactId) = .empty,

    pub fn deinit(self: *Facts, gpa: std.mem.Allocator) void {
        self.expressions.deinit(gpa);
        self.calls.deinit(gpa);
        self.placed_expressions.deinit(gpa);
        self.placed_calls.deinit(gpa);
        self.parameters.deinit(gpa);
        self.results.deinit(gpa);
        self.writebacks.deinit(gpa);
    }

    pub fn seal(self: *Facts, graph: *const Graph) void {
        std.debug.assert(graph.sealed and self.state == .building);
        self.state = .sealed;
    }

    pub fn expressionMode(self: *const Facts, graph: *const Graph, id: ExprId) bool {
        std.debug.assert(self.state == .sealed);
        const fact = self.expressions.get(id) orelse
            @panic("compiler defect: SIMD expression fact was not discovered");
        return graph.qualified(fact);
    }
};

/// Ownership transfers at successful insertion, before any later body work
/// can fail. Repeated requests reuse the same instance-owned facts.
pub fn insert(gpa: std.mem.Allocator, index: *std.AutoHashMapUnmanaged(InstanceId, *Facts), id: InstanceId) !*Facts {
    if (index.get(id)) |known| return known;
    const facts = try gpa.create(Facts);
    errdefer gpa.destroy(facts);
    facts.* = .{};
    try index.put(gpa, id, facts);
    return facts;
}

test "simd facts cycles converge independent of edge insertion order" {
    for ([_]bool{ false, true }) |reverse| {
        var graph = Graph.init(testing.allocator);
        defer graph.deinit();
        const seed = try graph.add(true);
        const ordinary = try graph.add(false);
        const first = try graph.add(false);
        const second = try graph.add(false);
        const edges = [_][2]FactId{ .{ seed, first }, .{ first, second }, .{ second, first } };
        for (0..edges.len) |i| {
            const edge = edges[if (reverse) edges.len - i - 1 else i];
            try graph.connect(edge[0], edge[1]);
        }
        graph.solve();
        try testing.expect(graph.lowerBound(seed));
        try testing.expect(!graph.lowerBound(ordinary));
        try testing.expect(graph.lowerBound(first));
        try testing.expect(graph.lowerBound(second));
        try testing.expectEqual(@as(usize, 3), graph.promotions);
        try testing.expectEqual(@as(usize, 3), graph.edge_visits);
    }
}

test "simd facts whole overwrite uses distinct definitions" {
    var graph = Graph.init(testing.allocator);
    defer graph.deinit();
    const qualified = try graph.add(true);
    const ordinary = try graph.add(false);
    const before = try graph.add(false);
    const after = try graph.add(false);
    try graph.connect(qualified, before);
    try graph.connect(ordinary, after);
    graph.solve();
    try testing.expect(graph.lowerBound(before));
    try testing.expect(!graph.lowerBound(after));
    const loop_join = try graph.add(false);
    try graph.connect(after, loop_join);
    try graph.connect(before, loop_join);
    graph.solve();
    try testing.expect(graph.lowerBound(loop_join));
    try testing.expect(!graph.lowerBound(after));
}

fn exerciseGraphAllocationFailure(gpa: std.mem.Allocator) !void {
    var graph = Graph.init(gpa);
    defer graph.deinit();
    const source = try graph.add(true);
    const destination = try graph.add(false);
    try graph.connect(source, destination);
    graph.solve();
    // Exercise graph growth and an implication added after its source drained.
    const late = try graph.add(false);
    try graph.connect(destination, late);
    graph.solve();
    try testing.expect(graph.lowerBound(late));
    try testing.expectEqual(@as(usize, 2), graph.edge_visits);
}

test "simd facts allocation failure retains one graph owner" {
    try testing.checkAllAllocationFailures(testing.allocator, exerciseGraphAllocationFailure, .{});
}

test "simd facts retain per-expression modes and Unit writeback independently" {
    var graph = Graph.init(testing.allocator);
    defer graph.deinit();
    var facts: Facts = .{};
    defer facts.deinit(testing.allocator);
    const plain = try graph.add(false);
    const qualified = try graph.add(true);
    try facts.expressions.put(testing.allocator, .at(1), qualified);
    try facts.expressions.put(testing.allocator, .at(2), plain);
    try facts.writebacks.put(testing.allocator, .{ .parameter = 0, .component = .root }, qualified);
    try testing.expectEqual(State.building, facts.state);
    graph.solve();
    graph.seal();
    facts.seal(&graph);
    try testing.expect(facts.expressionMode(&graph, .at(1)));
    try testing.expect(!facts.expressionMode(&graph, .at(2)));
    try testing.expectEqual(@as(usize, 0), facts.results.items.len);
    try testing.expect(graph.qualified(facts.writebacks.get(.{ .parameter = 0, .component = .root }).?));
}

test "simd facts owned insertion survives a post-insert allocation failure" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn run(gpa: std.mem.Allocator) !void {
            var index: std.AutoHashMapUnmanaged(InstanceId, *Facts) = .empty;
            defer {
                var rows = index.valueIterator();
                while (rows.next()) |row| {
                    row.*.deinit(gpa);
                    gpa.destroy(row.*);
                }
                index.deinit(gpa);
            }
            const facts = try insert(gpa, &index, .at(0));
            try facts.expressions.put(gpa, .at(1), @enumFromInt(0));
        }
    }.run, .{});
}

test "simd shared support DAG keeps dense fanout and substitutions compact" {
    const width = 256;
    var store = Supports.init(testing.allocator);
    defer store.deinit();
    var common: SupportId = .empty;
    var mapping: [width]Supports.Binding = undefined;
    for (0..width) |i| {
        const origin: OriginId = @enumFromInt(@as(u32, @intCast(i + 1)));
        common = try store.join(common, try store.input(origin));
        mapping[i] = .{ .origin = origin, .value = try store.input(@enumFromInt(@as(u32, @intCast(i + width + 1)))) };
    }
    // All output ports name this shared formula; substitution must traverse it
    // once for the call, rather than expanding every output × input pair.
    var substitution = try Supports.Substitution.init(testing.allocator, &store, &mapping);
    defer substitution.deinit();
    var selected: SupportId = .empty;
    for (0..width) |_| {
        const result = try substitution.apply(common);
        if (selected == .empty) selected = result else try testing.expectEqual(selected, result);
    }
    try testing.expectEqual(@as(usize, 2 * width - 1), substitution.visits);
    try testing.expect(store.nodes.items.len < 16 * width);
    try testing.expect(store.union_visits < 16 * width);
    // A literal request is independent of the function's formal inputs.
    const forced = try store.join(common, try store.input(.constant));
    const mapped = try substitution.apply(forced);
    try testing.expect(store.contains(mapped, .constant));
    try testing.expect(!store.contains(selected, .constant));
    var no_inputs = try Supports.Substitution.init(testing.allocator, &store, &.{});
    defer no_inputs.deinit();
    try testing.expectEqual(try store.input(.constant), try no_inputs.apply(try store.input(.constant)));
}

test "simd shared support DAG is canonical under union and source order" {
    var store = Supports.init(testing.allocator);
    defer store.deinit();
    const first = try store.input(@enumFromInt(1));
    const second = try store.input(@enumFromInt(17));
    const third = try store.input(@enumFromInt(256));
    const forward = try store.join(try store.join(first, second), third);
    const reverse = try store.join(third, try store.join(second, first));
    try testing.expectEqual(forward, reverse);
    try testing.expectEqual(forward, try store.join(forward, first));
    try testing.expectEqual(forward, try store.join(.empty, forward));
}

fn exerciseSupportAllocationFailure(gpa: std.mem.Allocator) !void {
    var store = Supports.init(gpa);
    defer store.deinit();
    const first = try store.input(@enumFromInt(1));
    const second = try store.input(@enumFromInt(2));
    const third = try store.input(@enumFromInt(17));
    const common = try store.join(first, second);
    const forced = try store.join(common, try store.input(.constant));
    var substitution = try Supports.Substitution.init(gpa, &store, &.{
        .{ .origin = @enumFromInt(1), .value = .empty },
        .{ .origin = @enumFromInt(2), .value = third },
    });
    defer substitution.deinit();
    const mapped = try substitution.apply(forced);
    try testing.expect(store.contains(mapped, .constant));
    try testing.expect(store.contains(mapped, @enumFromInt(17)));
    try testing.expect(!store.contains(mapped, @enumFromInt(1)));
    try testing.expect(!store.contains(mapped, @enumFromInt(2)));
    try testing.expectEqual(mapped, try substitution.apply(forced));
}

test "simd shared support DAG allocation failures preserve one owner" {
    try testing.checkAllAllocationFailures(testing.allocator, exerciseSupportAllocationFailure, .{});
}
/// Persistent local binding definitions for a single-predecessor region.
/// Writes path-copy at most32 Patricia key branches; unchanged block states
/// share their root. No block clones all function bindings or follows a source
/// CFG chain once per name. Roots are producer-only and never cross passes.
pub const Definitions = struct {
    pub const Root = enum(u32) { empty = 0, _ };
    const BindingId = @import("resolve.zig").BindingId;
    const Fork = struct { bit: u5, zero: Root, one: Root };
    const Node = union(enum) {
        leaf: struct { binding: BindingId, definition: FactId },
        fork: Fork,
    };
    const Stored = struct { value: Node, sample: BindingId };
    gpa: std.mem.Allocator,
    nodes: std.ArrayList(Stored) = .empty,
    visits: usize = 0,

    pub fn init(gpa: std.mem.Allocator) Definitions {
        return .{ .gpa = gpa };
    }
    pub fn deinit(self: *Definitions) void {
        self.nodes.deinit(self.gpa);
    }
    fn node(self: *const Definitions, root: Root) Node {
        std.debug.assert(root != .empty);
        return self.nodes.items[@intFromEnum(root) - 1].value;
    }
    fn add(self: *Definitions, value: Node) !Root {
        const ordinal = std.math.cast(u32, self.nodes.items.len + 1) orelse return error.OutOfMemory;
        const representative = switch (value) {
            .leaf => |leaf| leaf.binding,
            .fork => |fork| self.nodes.items[@intFromEnum(fork.zero) - 1].sample,
        };
        try self.nodes.append(self.gpa, .{ .value = value, .sample = representative });
        return @enumFromInt(ordinal);
    }
    pub fn get(self: *Definitions, root: Root, binding: BindingId) ?FactId {
        var at = root;
        while (at != .empty) {
            self.visits += 1;
            switch (self.node(at)) {
                .leaf => |leaf| return if (leaf.binding == binding) leaf.definition else null,
                .fork => |fork| at = if (@intFromEnum(binding) & (@as(u32, 1) << fork.bit) == 0) fork.zero else fork.one,
            }
        }
        return null;
    }
    pub fn put(self: *Definitions, root: Root, binding: BindingId, definition: FactId) std.mem.Allocator.Error!Root {
        if (root == .empty) return self.add(.{ .leaf = .{ .binding = binding, .definition = definition } });
        self.visits += 1;
        const original = self.node(root);
        if (original == .leaf and original.leaf.binding == binding) {
            if (original.leaf.definition == definition) return root;
            return self.add(.{ .leaf = .{ .binding = binding, .definition = definition } });
        }
        const differing = @intFromEnum(self.nodes.items[@intFromEnum(root) - 1].sample) ^ @intFromEnum(binding);
        const split: i8 = if (differing == 0) -1 else @intCast(31 - @clz(differing));
        if (original == .leaf or split > original.fork.bit) {
            const bit: u5 = @intCast(split);
            const added = try self.add(.{ .leaf = .{ .binding = binding, .definition = definition } });
            const zero = @intFromEnum(binding) & (@as(u32, 1) << bit) == 0;
            return self.add(.{ .fork = .{ .bit = bit, .zero = if (zero) added else root, .one = if (zero) root else added } });
        }
        var fork = original.fork;
        if (@intFromEnum(binding) & (@as(u32, 1) << fork.bit) == 0)
            fork.zero = try self.put(fork.zero, binding, definition)
        else
            fork.one = try self.put(fork.one, binding, definition);
        if (std.meta.eql(fork, original.fork)) return root;
        return self.add(.{ .fork = fork });
    }
};

test "simd reaching definitions share unchanged roots and bound chain work" {
    var definitions = Definitions.init(testing.allocator);
    defer definitions.deinit();
    var root: Definitions.Root = .empty;
    var earlier: Definitions.Root = .empty;
    const count = 512;
    for (0..count) |ordinal| {
        const binding: Definitions.BindingId = @enumFromInt(@as(u32, @intCast(ordinal * 7919)));
        root = try definitions.put(root, binding, @enumFromInt(@as(u32, @intCast(ordinal))));
        if (ordinal == count / 2 - 1) earlier = root;
    }
    for (0..count) |ordinal| {
        const binding: Definitions.BindingId = @enumFromInt(@as(u32, @intCast(ordinal * 7919)));
        try testing.expectEqual(@as(?FactId, @enumFromInt(@as(u32, @intCast(ordinal)))), definitions.get(root, binding));
        if (ordinal < count / 2)
            try testing.expectEqual(definitions.get(root, binding), definitions.get(earlier, binding))
        else
            try testing.expectEqual(@as(?FactId, null), definitions.get(earlier, binding));
    }
    const target: Definitions.BindingId = @enumFromInt(7919);
    const changed = try definitions.put(root, target, @enumFromInt(9999));
    try testing.expectEqual(@as(?FactId, @enumFromInt(1)), definitions.get(root, target));
    try testing.expectEqual(@as(?FactId, @enumFromInt(9999)), definitions.get(changed, target));
    try testing.expectEqual(root, try definitions.put(root, target, @enumFromInt(1)));
    // Snapshots for unmodified blocks are one root, with no per-binding work.
    const before = definitions.visits;
    for (0..count) |_| {
        const inherited = changed;
        try testing.expectEqual(@as(?FactId, @enumFromInt(9999)), definitions.get(inherited, target));
    }
    try testing.expect(definitions.visits - before <= count * 33);
    try testing.expect(definitions.nodes.items.len <= (count + 1) * 33);
}

fn definitionAllocationFailure(gpa: std.mem.Allocator) !void {
    var definitions = Definitions.init(gpa);
    defer definitions.deinit();
    const first = try definitions.put(.empty, @enumFromInt(1), @enumFromInt(10));
    const second = try definitions.put(first, @enumFromInt(0x80000001), @enumFromInt(11));
    const replaced = try definitions.put(second, @enumFromInt(1), @enumFromInt(12));
    try testing.expectEqual(@as(?FactId, @enumFromInt(10)), definitions.get(first, @enumFromInt(1)));
    try testing.expectEqual(@as(?FactId, @enumFromInt(12)), definitions.get(replaced, @enumFromInt(1)));
}

test "simd reaching definition allocation failures preserve prior snapshots" {
    try testing.checkAllAllocationFailures(testing.allocator, definitionAllocationFailure, .{});
}
