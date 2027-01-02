//! Per-instance representation facts. A fact belongs to one definition or
//! projection, never to a logical TypeId. False is the ordinary lower bound;
//! only a completed solve publishes it as an answer.
const std = @import("std");
const testing = std.testing;
const ExprId = @import("../syntax/node.zig").ExprId;
pub const InstanceId = @import("ids.zig").InstanceId;

/// A demanded, per-input-position schema-summary port. Its descriptor is
/// owned by discovery and never identifies storage or a logical type mode.
pub const SchemaInputId = enum(u32) {
    _,
    pub fn index(self: @This()) usize {
        return @intFromEnum(self);
    }
};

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

    pub const Parts = union(enum) { empty, origin: OriginId, branch: struct { zero: SupportId, one: SupportId } };
    pub fn parts(self: *const Supports, root: SupportId) Parts {
        if (root == .empty) return .empty;
        return switch (self.node(root).key) {
            .input => |origin| .{ .origin = origin },
            .branch => |branch| .{ .branch = .{ .zero = branch.zero, .one = branch.one } },
        };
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

    /// One indexed leaf transformation shared by call substitution and
    /// request-profile annotation projection. A caller owns a memo for one
    /// immutable input mapping; no support leaves are flattened per output.
    /// Its allocations belong to memo_gpa, independently of this store.
    pub fn map(self: *Supports, root: SupportId, memo_gpa: std.mem.Allocator, memo: *std.AutoHashMapUnmanaged(SupportId, SupportId), context: anytype, visits: *usize) std.mem.Allocator.Error!SupportId {
        if (root == .empty) return .empty;
        if (memo.get(root)) |known| return known;
        visits.* += 1;
        const value = self.node(root);
        const result = switch (value.key) {
            .input => |origin| try context.resolve(origin),
            .branch => |branch| try self.join(try self.map(branch.zero, memo_gpa, memo, context, visits), try self.map(branch.one, memo_gpa, memo, context, visits)),
        };
        try memo.put(memo_gpa, root, result);
        return result;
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
            var self = try withCapacity(gpa, store, bindings.len);
            for (bindings) |binding| self.bind(binding.origin, binding.value);
            return self;
        }

        /// A caller with a known set of ports can write directly into the
        /// substitution, without a second binding array or hash table growth.
        pub fn withCapacity(gpa: std.mem.Allocator, store: *Supports, count: usize) !Substitution {
            var self: Substitution = .{ .gpa = gpa, .store = store };
            errdefer self.deinit();
            try self.inputs.ensureTotalCapacity(gpa, std.math.cast(u32, count) orelse return error.OutOfMemory);
            return self;
        }

        pub fn bind(self: *Substitution, origin: OriginId, value: SupportId) void {
            std.debug.assert(origin != .constant);
            const slot = self.inputs.getOrPutAssumeCapacity(origin);
            std.debug.assert(!slot.found_existing);
            slot.value_ptr.* = value;
        }

        pub fn deinit(self: *Substitution) void {
            self.inputs.deinit(self.gpa);
            self.memo.deinit(self.gpa);
        }

        pub fn resolve(self: *Substitution, origin: OriginId) std.mem.Allocator.Error!SupportId {
            return if (origin == .constant) self.store.input(.constant) else self.inputs.get(origin) orelse
                @panic("compiler defect: request summary input has no call substitution");
        }

        pub fn apply(self: *Substitution, root: SupportId) std.mem.Allocator.Error!SupportId {
            return self.store.map(root, self.gpa, &self.memo, self, &self.visits);
        }
    };
};

pub const ComponentId = enum(u32) { root = 0, _ };
pub const State = enum { building, sealed };
pub const ParameterComponent = struct { parameter: u32, component: ComponentId };
/// Compile-time source requests for a resolved generic parameter. These are
/// distinct from value/capture inputs and never become runtime ABI arguments.
pub const TypeParameterKey = struct {
    pub const Kind = enum { written, construction };
    owner: @import("../syntax/node.zig").DeclId,
    ordinal: u32,
    kind: @This().Kind = .written,
};

/// Sparse retained facts for one demanded instance. The owning compilation's
/// graph owns nodes; these maps contain typed references and are sized by the
/// instance's evaluated expressions, projections and calls. Building/pending
/// is distinct from a proven ordinary result.
pub const Site = struct {
    expression: ExprId,
    placement: @import("../ownership/cfg.zig").Placement,
};

pub const ProtocolRole = enum {
    iterate,
    next,
    equals,
    less,

    pub fn comparisonArguments(self: ProtocolRole, tag: @import("../syntax/node.zig").Expr.Tag, left: anytype, right: @TypeOf(left)) [2]@TypeOf(left) {
        return if (self == .less and (tag == .gt or tag == .ge)) .{ right, left } else .{ left, right };
    }
};
pub const ProtocolSite = struct {
    expression: ExprId,
    role: ProtocolRole,
    placement: ?@import("../ownership/cfg.zig").Placement = null,
};
pub const ProtocolTarget = struct {
    callee: InstanceId,
    trait: @import("../syntax/node.zig").DeclId,
    receiver: @import("types.zig").TypeId,
    answers: @import("types.zig").TypeId,
};

/// A compile-time port for a certified kept-body byte role. Exact incoming
/// value bindings may remain unknown. Its ordinal is analysis-only, never ABI.
pub const KeptBodyInput = struct {
    fact: FactId,
    parameter: u32,
    logical_type: @import("types.zig").TypeId,
};

pub const Facts = struct {
    state: State = .building,
    expressions: std.AutoHashMapUnmanaged(ExprId, FactId) = .empty,
    calls: std.AutoHashMapUnmanaged(ExprId, InstanceId) = .empty,
    placed_expressions: std.AutoHashMapUnmanaged(Site, FactId) = .empty,
    placed_calls: std.AutoHashMapUnmanaged(Site, InstanceId) = .empty,
    /// Exact sealed call target of a compiler-generated erased entry.
    erased_callable: ?InstanceId = null,
    protocol_calls: std.AutoHashMapUnmanaged(ProtocolSite, ProtocolTarget) = .empty,
    /// Source inputs/captures followed, when present, by the explicitly
    /// tagged kept-body analysis port. This list does not define an ABI.
    parameters: std.ArrayList(FactId) = .empty,
    type_parameters: std.AutoHashMapUnmanaged(TypeParameterKey, FactId) = .empty,
    creator_result: ?FactId = null,
    /// Published only by the closed kept-body protocol witness. The store is
    /// the actual slot_put value, and the load the actual slot_take result.
    /// Neither is inferred from the symbolic F parameter or address bits.
    kept_body_store: ?FactId = null,
    kept_body_load: ?FactId = null,
    kept_body_input: ?KeptBodyInput = null,
    schema_inputs: std.AutoHashMapUnmanaged(SchemaInputId, FactId) = .empty,
    results: std.ArrayList(FactId) = .empty,
    /// Includes the joined exit definition of known inout/captured places.
    /// A Unit result therefore does not discard the callee's write-back mode.
    writebacks: std.AutoHashMapUnmanaged(ParameterComponent, FactId) = .empty,

    pub fn deinit(self: *Facts, gpa: std.mem.Allocator) void {
        self.expressions.deinit(gpa);
        self.calls.deinit(gpa);
        self.placed_expressions.deinit(gpa);
        self.placed_calls.deinit(gpa);
        self.protocol_calls.deinit(gpa);
        self.parameters.deinit(gpa);
        self.type_parameters.deinit(gpa);
        self.schema_inputs.deinit(gpa);
        self.results.deinit(gpa);
        self.writebacks.deinit(gpa);
    }

    /// Whether this row contains call identities without graph-owned facts.
    /// Local IDs in call tables remain meaningful without a request graph.
    pub fn canSealWithoutGraph(self: *const Facts) bool {
        return self.expressions.count() == 0 and self.placed_expressions.count() == 0 and
            self.parameters.items.len == 0 and self.type_parameters.count() == 0 and
            self.results.items.len == 0 and self.writebacks.count() == 0 and
            self.creator_result == null and self.kept_body_store == null and self.kept_body_load == null and
            self.kept_body_input == null and self.schema_inputs.count() == 0;
    }

    pub fn seal(self: *Facts, graph: ?*const Graph) void {
        std.debug.assert(self.state == .building);
        if (graph) |present| {
            std.debug.assert(present.sealed);
        } else {
            // Checked ordinary publication retains call identities only.
            std.debug.assert(self.canSealWithoutGraph());
        }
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

/// Persistent local binding definitions for a single-predecessor region.
/// Writes path-copy at most32 Patricia key branches; unchanged block states
/// share their root. No block clones all function bindings or follows a source
/// CFG chain once per name. Roots are producer-only and never cross passes.
pub const Definitions = VersionMap(@import("resolve.zig").BindingId, FactId);

/// Persistent indexed values over typed 32-bit keys. A Patricia branch
/// consumes one discriminating bit, so lookups and immutable updates visit
/// at most 32 branches irrespective of source/ancestry depth.
pub fn VersionMap(comptime Key: type, comptime Value: type) type {
    comptime std.debug.assert(@typeInfo(Key).@"enum".tag_type == u32);
    return struct {
        const Self = @This();
        pub const Root = enum(u32) { empty = 0, _ };
        const Fork = struct { bit: u5, zero: Root, one: Root };
        const Node = union(enum) {
            leaf: struct { binding: Key, definition: Value },
            fork: Fork,
        };
        const Stored = struct { value: Node, sample: Key };
        gpa: std.mem.Allocator,
        nodes: std.ArrayList(Stored) = .empty,
        visits: usize = 0,

        pub fn init(gpa: std.mem.Allocator) Self {
            return .{ .gpa = gpa };
        }
        pub fn deinit(self: *Self) void {
            self.nodes.deinit(self.gpa);
        }
        fn node(self: *const Self, root: Root) Node {
            std.debug.assert(root != .empty);
            return self.nodes.items[@intFromEnum(root) - 1].value;
        }
        fn add(self: *Self, value: Node) !Root {
            const ordinal = std.math.cast(u32, self.nodes.items.len + 1) orelse return error.OutOfMemory;
            const representative = switch (value) {
                .leaf => |leaf| leaf.binding,
                .fork => |fork| self.nodes.items[@intFromEnum(fork.zero) - 1].sample,
            };
            try self.nodes.append(self.gpa, .{ .value = value, .sample = representative });
            return @enumFromInt(ordinal);
        }
        pub fn get(self: *Self, root: Root, binding: Key) ?Value {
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
        pub fn put(self: *Self, root: Root, binding: Key, definition: Value) std.mem.Allocator.Error!Root {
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

/// Quotients closed codegen behaviors, never runtime storage origins. Initial
/// labels already contain the complete local body/ABI/mode/effect identity.
/// Deterministic source-call slots distinguish successors. Reverse-edge and
/// smaller-half refinement visits O((states + edges) log states) items; tables
/// belong to this compilation-wide quotient, not to each source function.
/// Retained member-buffer capacities use O(states log states + edges) space.
pub const BehaviorPartition = struct {
    pub const ClassId = enum(u32) { _ };
    pub const SlotId = enum(u32) { _ };
    pub const Edge = struct { source: InstanceId, target: InstanceId, slot: SlotId };
    const Range = struct { start: usize = 0, end: usize = 0 };
    const Group = struct { members: std.ArrayList(InstanceId) = .empty, queued: bool = false };
    const Work = if (@import("builtin").is_test) struct { incoming: usize = 0, members: usize = 0, moved: usize = 0 } else void;

    /// Labels are dense, source edges are deterministic by (source, slot), and
    /// all referenced states belong to labels. The caller owns the result.
    pub fn solve(gpa: std.mem.Allocator, labels: []const ClassId, edges: []const Edge) ![]InstanceId {
        return execute(gpa, labels, edges, null);
    }

    fn execute(gpa: std.mem.Allocator, labels: []const ClassId, edges: []const Edge, work: ?*Work) ![]InstanceId {
        const count = labels.len;
        const classes = try gpa.dupe(ClassId, labels);
        defer gpa.free(classes);
        const positions = try gpa.alloc(usize, count);
        defer gpa.free(positions);
        const marked = try gpa.alloc(bool, count);
        defer gpa.free(marked);
        @memset(marked, false);
        const incoming = try gpa.alloc(Range, count);
        defer gpa.free(incoming);
        @memset(incoming, .{});
        for (edges) |edge| {
            std.debug.assert(edge.source.index() < count and edge.target.index() < count);
            incoming[edge.target.index()].end += 1;
        }
        const reverse = try gpa.alloc(usize, edges.len);
        defer gpa.free(reverse);
        var offset: usize = 0;
        for (incoming) |*range| {
            const size = range.end;
            range.* = .{ .start = offset, .end = offset };
            offset += size;
        }
        for (edges, 0..) |edge, index| {
            const range = &incoming[edge.target.index()];
            reverse[range.end] = index;
            range.end += 1;
        }
        var groups: std.ArrayList(Group) = .empty;
        defer {
            for (groups.items) |*group| group.members.deinit(gpa);
            groups.deinit(gpa);
        }
        try groups.ensureTotalCapacity(gpa, count);
        var group_count: usize = 0;
        for (labels) |label| {
            std.debug.assert(@intFromEnum(label) < count);
            group_count = @max(group_count, @as(usize, @intFromEnum(label)) + 1);
        }
        for (0..group_count) |_| groups.appendAssumeCapacity(.{});
        for (labels, 0..) |label, index| {
            const group = &groups.items[@intFromEnum(label)];
            positions[index] = group.members.items.len;
            try group.members.append(gpa, InstanceId.at(std.math.cast(u32, index) orelse return error.OutOfMemory));
        }
        var pending: std.ArrayList(ClassId) = .empty;
        defer pending.deinit(gpa);
        try pending.ensureTotalCapacity(gpa, count);
        for (groups.items, 0..) |*group, index| {
            std.debug.assert(group.members.items.len != 0);
            group.queued = true;
            pending.appendAssumeCapacity(@enumFromInt(std.math.cast(u32, index) orelse return error.OutOfMemory));
        }
        var moving: std.ArrayList(InstanceId) = .empty;
        defer moving.deinit(gpa);
        try moving.ensureTotalCapacity(gpa, count);
        while (pending.pop()) |splitter| {
            groups.items[@intFromEnum(splitter)].queued = false;
            var actions: std.AutoHashMapUnmanaged(SlotId, std.ArrayList(InstanceId)) = .empty;
            defer {
                var lists = actions.valueIterator();
                while (lists.next()) |list| list.deinit(gpa);
                actions.deinit(gpa);
            }
            // Finish the reverse query before mutating any group: the splitter
            // itself may be split by one of its predecessor actions below.
            for (groups.items[@intFromEnum(splitter)].members.items) |target| {
                const range = incoming[target.index()];
                for (reverse[range.start..range.end]) |index| {
                    const edge = edges[index];
                    if (@import("builtin").is_test) {
                        if (work) |probe| probe.incoming += 1;
                    }
                    const slot = try actions.getOrPut(gpa, edge.slot);
                    if (!slot.found_existing) slot.value_ptr.* = .empty;
                    try slot.value_ptr.append(gpa, edge.source);
                }
            }
            var action = actions.valueIterator();
            while (action.next()) |sources| {
                var affected: std.AutoHashMapUnmanaged(ClassId, std.ArrayList(InstanceId)) = .empty;
                defer {
                    var lists = affected.valueIterator();
                    while (lists.next()) |list| list.deinit(gpa);
                    affected.deinit(gpa);
                }
                for (sources.items) |source| {
                    const slot = try affected.getOrPut(gpa, classes[source.index()]);
                    if (!slot.found_existing) slot.value_ptr.* = .empty;
                    try slot.value_ptr.append(gpa, source);
                }
                var blocks = affected.iterator();
                while (blocks.next()) |block| {
                    const old = @intFromEnum(block.key_ptr.*);
                    const selected = block.value_ptr.items;
                    const size = groups.items[old].members.items.len;
                    if (selected.len == size) continue;
                    std.debug.assert(selected.len < size);
                    moving.clearRetainingCapacity();
                    if (selected.len <= size - selected.len) {
                        moving.appendSliceAssumeCapacity(selected);
                    } else {
                        for (selected) |source| marked[source.index()] = true;
                        for (groups.items[old].members.items) |source| {
                            if (@import("builtin").is_test) {
                                if (work) |probe| probe.members += 1;
                            }
                            if (!marked[source.index()]) moving.appendAssumeCapacity(source);
                        }
                        for (selected) |source| marked[source.index()] = false;
                    }
                    const made: ClassId = @enumFromInt(std.math.cast(u32, groups.items.len) orelse return error.OutOfMemory);
                    {
                        var group: Group = .{};
                        errdefer group.members.deinit(gpa);
                        try group.members.ensureTotalCapacity(gpa, moving.items.len);
                        groups.appendAssumeCapacity(group);
                    }
                    // All allocation for this ownership transfer is complete.
                    for (moving.items) |source| {
                        if (@import("builtin").is_test) {
                            if (work) |probe| probe.moved += 1;
                        }
                        const at = positions[source.index()];
                        const last = groups.items[old].members.pop().?;
                        if (at < groups.items[old].members.items.len) {
                            groups.items[old].members.items[at] = last;
                            positions[last.index()] = at;
                        }
                        positions[source.index()] = groups.items[@intFromEnum(made)].members.items.len;
                        groups.items[@intFromEnum(made)].members.appendAssumeCapacity(source);
                        classes[source.index()] = made;
                    }
                    // The old queued half keeps its pending entry. The newly
                    // allocated half is always the smaller one, so an edge is
                    // charged at most log(states) times after the initial pass.
                    groups.items[@intFromEnum(made)].queued = true;
                    pending.appendAssumeCapacity(made);
                }
            }
        }
        const result = try gpa.alloc(InstanceId, count);
        errdefer gpa.free(result);
        for (groups.items) |group| {
            var representative = group.members.items[0];
            for (group.members.items[1..]) |member| if (member.index() < representative.index()) {
                representative = member;
            };
            for (group.members.items) |member| result[member.index()] = representative;
        }
        return result;
    }
};

fn behaviorPartitionAllocationFailure(gpa: std.mem.Allocator) !void {
    const labels = [_]BehaviorPartition.ClassId{ @enumFromInt(0), @enumFromInt(0), @enumFromInt(1) };
    const edges = [_]BehaviorPartition.Edge{
        .{ .source = .at(0), .target = .at(1), .slot = @enumFromInt(0) },
        .{ .source = .at(1), .target = .at(2), .slot = @enumFromInt(0) },
        .{ .source = .at(2), .target = .at(2), .slot = @enumFromInt(0) },
    };
    const result = try BehaviorPartition.solve(gpa, &labels, &edges);
    defer gpa.free(result);
    try testing.expectEqual(InstanceId.at(0), result[0]);
    try testing.expectEqual(InstanceId.at(1), result[1]);
    try testing.expectEqual(InstanceId.at(2), result[2]);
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

test "simd shared support DAG allocation failures preserve one owner" {
    try testing.checkAllAllocationFailures(testing.allocator, exerciseSupportAllocationFailure, .{});
}

test "simd reaching definitions share unchanged roots and bound chain work" {
    var definitions = Definitions.init(testing.allocator);
    defer definitions.deinit();
    var root: Definitions.Root = .empty;
    var earlier: Definitions.Root = .empty;
    const count = 512;
    for (0..count) |ordinal| {
        const binding: @import("resolve.zig").BindingId = @enumFromInt(@as(u32, @intCast(ordinal * 7919)));
        root = try definitions.put(root, binding, @enumFromInt(@as(u32, @intCast(ordinal))));
        if (ordinal == count / 2 - 1) earlier = root;
    }
    for (0..count) |ordinal| {
        const binding: @import("resolve.zig").BindingId = @enumFromInt(@as(u32, @intCast(ordinal * 7919)));
        try testing.expectEqual(@as(?FactId, @enumFromInt(@as(u32, @intCast(ordinal)))), definitions.get(root, binding));
        if (ordinal < count / 2)
            try testing.expectEqual(definitions.get(root, binding), definitions.get(earlier, binding))
        else
            try testing.expectEqual(@as(?FactId, null), definitions.get(earlier, binding));
    }
    const target: @import("resolve.zig").BindingId = @enumFromInt(7919);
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

test "simd reaching definition allocation failures preserve prior snapshots" {
    try testing.checkAllAllocationFailures(testing.allocator, definitionAllocationFailure, .{});
}

test "type request ports remain separate from value and other lexical parameter positions" {
    const gpa = testing.allocator;
    var graph = Graph.init(gpa);
    defer graph.deinit();
    var facts: Facts = .{};
    defer facts.deinit(gpa);
    const ordinary = try graph.add(false);
    const requested = try graph.add(true);
    try facts.parameters.append(gpa, ordinary);
    try facts.type_parameters.put(gpa, .{ .owner = .at(2), .ordinal = 0 }, requested);
    try facts.type_parameters.put(gpa, .{ .owner = .at(2), .ordinal = 1 }, ordinary);
    try facts.type_parameters.put(gpa, .{ .owner = .at(3), .ordinal = 0 }, ordinary);
    graph.solve();
    graph.seal();
    facts.seal(&graph);
    try testing.expect(!graph.qualified(facts.parameters.items[0]));
    try testing.expect(graph.qualified(facts.type_parameters.get(.{ .owner = .at(2), .ordinal = 0 }).?));
    try testing.expect(!graph.qualified(facts.type_parameters.get(.{ .owner = .at(2), .ordinal = 1 }).?));
    try testing.expect(!graph.qualified(facts.type_parameters.get(.{ .owner = .at(3), .ordinal = 0 }).?));
}

test "simd closed behaviors distinguish successor requests and merge irrelevant suffixes" {
    const labels = [_]BehaviorPartition.ClassId{ @enumFromInt(0), @enumFromInt(0), @enumFromInt(1), @enumFromInt(0), @enumFromInt(0), @enumFromInt(1) };
    const targets = [_]u32{ 0, 1, 1, 2, 0, 0 };
    var edges: [targets.len]BehaviorPartition.Edge = undefined;
    for (targets, &edges, 0..) |target, *edge, index| edge.* = .{ .source = .at(@intCast(index)), .target = .at(target), .slot = @enumFromInt(0) };
    const result = try BehaviorPartition.solve(testing.allocator, &labels, &edges);
    defer testing.allocator.free(result);
    try testing.expectEqual(result[0], result[1]);
    try testing.expectEqual(result[0], result[4]);
    try testing.expectEqual(result[2], result[5]);
    try testing.expect(result[3] != result[0]);
    try testing.expect(result[3] != result[2]);
}

test "simd closed behavior refinement indexes long chains and dense shared targets" {
    const count = 4096;
    const labels = try testing.allocator.alloc(BehaviorPartition.ClassId, count);
    defer testing.allocator.free(labels);
    @memset(labels, @enumFromInt(0));
    labels[count - 1] = @enumFromInt(1);
    const edges = try testing.allocator.alloc(BehaviorPartition.Edge, count);
    defer testing.allocator.free(edges);
    for (edges, 0..) |*edge, index| edge.* = .{ .source = .at(@intCast(index)), .target = .at(@intCast(@min(index + 1, count - 1))), .slot = @enumFromInt(0) };
    var work: BehaviorPartition.Work = .{};
    const chain = try BehaviorPartition.execute(testing.allocator, labels, edges, &work);
    defer testing.allocator.free(chain);
    for (chain, 0..) |representative, index| try testing.expectEqual(InstanceId.at(@intCast(index)), representative);
    try testing.expect(work.incoming + work.members + work.moved < 64 * count);
    @memset(labels, @enumFromInt(0));
    for (edges) |*edge| edge.target = .at(0);
    work = .{};
    const dense = try BehaviorPartition.execute(testing.allocator, labels, edges, &work);
    defer testing.allocator.free(dense);
    for (dense) |representative| try testing.expectEqual(InstanceId.at(0), representative);
    try testing.expect(work.incoming + work.members + work.moved <= count);
}

test "simd closed behavior allocation failures retain input ownership" {
    try testing.checkAllAllocationFailures(testing.allocator, behaviorPartitionAllocationFailure, .{});
}

/// Two allocator owners share a safe backing allocator, but own separate
/// pointer ledgers. A foreign free is recorded and intercepted; teardown
/// releases every outstanding allocation through its actual owner.
const SupportMemoOwner = struct {
    backing: std.mem.Allocator,
    // This tiny fixed test DAG needs fewer than sixteen concurrent backing
    // allocations. Inline bookkeeping cannot itself fail or alter ownership.
    live: [32]?Allocation = @splat(null),
    foreign_frees: usize = 0,
    const Allocation = struct { pointer: [*]u8, length: usize, alignment: std.mem.Alignment };

    fn allocator(self: *SupportMemoOwner) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }
    fn count(self: *const SupportMemoOwner) usize {
        var result: usize = 0;
        for (self.live) |entry| result += @intFromBool(entry != null);
        return result;
    }
    fn deinit(self: *SupportMemoOwner) void {
        for (&self.live) |*entry| if (entry.*) |held| {
            self.backing.rawFree(held.pointer[0..held.length], held.alignment, @returnAddress());
            entry.* = null;
        };
    }
    fn alloc(context: *anyopaque, length: usize, alignment: std.mem.Alignment, address: usize) ?[*]u8 {
        const self: *SupportMemoOwner = @ptrCast(@alignCast(context));
        for (&self.live) |*entry| if (entry.* == null) {
            const pointer = self.backing.rawAlloc(length, alignment, address) orelse return null;
            entry.* = .{ .pointer = pointer, .length = length, .alignment = alignment };
            return pointer;
        };
        @panic("test support DAG exceeded its inline allocation ledger");
    }
    fn resize(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) bool {
        return false;
    }
    fn remap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
        return null;
    }
    fn free(context: *anyopaque, memory: []u8, alignment: std.mem.Alignment, address: usize) void {
        const self: *SupportMemoOwner = @ptrCast(@alignCast(context));
        for (&self.live) |*entry| if (entry.*) |held| {
            if (held.pointer != memory.ptr) continue;
            std.debug.assert(held.length == memory.len and held.alignment == alignment);
            entry.* = null;
            self.backing.rawFree(memory, alignment, address);
            return;
        };
        self.foreign_frees += 1;
    }
};

fn applySupportMemoOwners(store_owner: *SupportMemoOwner, memo_owner: *SupportMemoOwner) !void {
    var store = Supports.init(store_owner.allocator());
    defer store.deinit();
    const first: OriginId = @enumFromInt(1);
    const second: OriginId = @enumFromInt(2);
    const written = try store.join(try store.input(first), try store.input(.constant));
    const replacement = try store.input(second);
    var substitution = try Supports.Substitution.init(memo_owner.allocator(), &store, &.{.{ .origin = first, .value = replacement }});
    defer substitution.deinit();
    const selected = try substitution.apply(written);
    try testing.expect(store.contains(selected, second));
    try testing.expect(store.contains(selected, .constant));
    try testing.expect(!store.contains(selected, first));
    const visits = substitution.visits;
    try testing.expectEqual(selected, try substitution.apply(written));
    try testing.expectEqual(visits, substitution.visits);
}

fn exerciseSupportMemoOwners(gpa: std.mem.Allocator) !void {
    var store_owner: SupportMemoOwner = .{ .backing = gpa };
    defer store_owner.deinit();
    var memo_owner: SupportMemoOwner = .{ .backing = gpa };
    defer memo_owner.deinit();
    const outcome = applySupportMemoOwners(&store_owner, &memo_owner);
    try testing.expectEqual(@as(usize, 0), store_owner.foreign_frees);
    try testing.expectEqual(@as(usize, 0), memo_owner.foreign_frees);
    try testing.expectEqual(@as(usize, 0), store_owner.count());
    try testing.expectEqual(@as(usize, 0), memo_owner.count());
    try outcome;
}

test "simd support substitutions keep memo allocations with their separate owner" {
    try exerciseSupportMemoOwners(testing.allocator);
}

test "simd support substitutions preserve separate owners through every allocation failure" {
    var measured = testing.FailingAllocator.init(testing.allocator, .{});
    try exerciseSupportMemoOwners(measured.allocator());
    try testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    try testing.expect(measured.allocations != 0);
    try testing.checkAllAllocationFailures(testing.allocator, exerciseSupportMemoOwners, .{});
    std.debug.print("support memo separate-owner allocation positions: {d}\n", .{measured.allocations});
}

test "simd facts graphless publication refuses every new graph owned request channel" {
    const Channel = enum { creator_result, kept_body_store, kept_body_load, kept_body_input, schema_inputs };
    const fact: FactId = @enumFromInt(0);
    for (std.enums.values(Channel)) |channel| {
        var row: Facts = .{};
        defer row.deinit(testing.allocator);
        switch (channel) {
            .creator_result => row.creator_result = fact,
            .kept_body_store => row.kept_body_store = fact,
            .kept_body_load => row.kept_body_load = fact,
            .kept_body_input => row.kept_body_input = .{ .fact = fact, .parameter = 0, .logical_type = .u64 },
            .schema_inputs => try row.schema_inputs.put(testing.allocator, @enumFromInt(0), fact),
        }
        errdefer std.debug.print("graphless request channel: {s}\n", .{@tagName(channel)});
        try testing.expect(!row.canSealWithoutGraph());
    }
}

test "simd facts graphless publication retains ordinary call identities" {
    var row: Facts = .{};
    defer row.deinit(testing.allocator);
    try testing.expect(row.canSealWithoutGraph());
    try row.calls.put(testing.allocator, .at(1), .at(2));
    row.erased_callable = .at(2);
    try row.protocol_calls.put(testing.allocator, .{ .expression = .at(3), .role = .iterate }, .{ .callee = .at(2), .trait = .at(4), .receiver = .u64, .answers = .u64 });
    try testing.expect(row.canSealWithoutGraph());
    row.seal(null);
    try testing.expectEqual(State.sealed, row.state);
    try testing.expectEqual(InstanceId.at(2), row.calls.get(.at(1)).?);
    try testing.expectEqual(InstanceId.at(2), row.erased_callable.?);
    try testing.expectEqual(@as(usize, 1), row.protocol_calls.count());
}
