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

pub const ComponentId = enum(u32) { root = 0, _ };
pub const State = enum { building, sealed };
pub const ParameterComponent = struct { parameter: u32, component: ComponentId };

/// Sparse retained facts for one demanded instance. The owning compilation's
/// graph owns nodes; these maps contain typed references and are sized by the
/// instance's evaluated expressions, projections and calls. Building/pending
/// is distinct from a proven ordinary result.
pub const Facts = struct {
    state: State = .building,
    expressions: std.AutoHashMapUnmanaged(ExprId, FactId) = .empty,
    calls: std.AutoHashMapUnmanaged(ExprId, InstanceId) = .empty,
    parameters: std.ArrayList(FactId) = .empty,
    results: std.ArrayList(FactId) = .empty,
    /// Includes the joined exit definition of known inout/captured places.
    /// A Unit result therefore does not discard the callee's write-back mode.
    writebacks: std.AutoHashMapUnmanaged(ParameterComponent, FactId) = .empty,

    pub fn deinit(self: *Facts, gpa: std.mem.Allocator) void {
        self.expressions.deinit(gpa);
        self.calls.deinit(gpa);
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
