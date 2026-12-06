//! Reachable CFG and dominance facts shared by consumers of checked scalar MIR.
//! Arrays belong to one function. Construction preserves successor, RPO and
//! dominator-child ordering, and never retains slot/entity state or module data.
const std = @import("std");
const mir_mod = @import("mir.zig");
const Mir = mir_mod.Mir;
const BlockId = mir_mod.BlockId;
const none = std.math.maxInt(u32);

pub const CycleEdge = struct { from: BlockId, to: BlockId };
pub const Facts = struct {
    entry: BlockId,
    order: []BlockId = &.{},
    rpo_index: []u32 = &.{},
    idom: []u32 = &.{},
    child_first: []u32 = &.{},
    child_next: []u32 = &.{},
    pred_first: []u32 = &.{},
    pred_next: []u32 = &.{},
    pred_block: []u32 = &.{},
    tree_enter: []u32 = &.{},
    tree_exit: []u32 = &.{},
    irreducible: bool = false,
    /// One real reachable edge that points backwards in reverse postorder.
    /// The source terminator supplies a location for a consumer's refusal.
    cycle_edge: ?CycleEdge = null,

    pub fn deinit(self: *Facts, gpa: std.mem.Allocator) void {
        inline for (.{ "order", "rpo_index", "idom", "child_first", "child_next", "pred_first", "pred_next", "pred_block", "tree_enter", "tree_exit" }) |name| gpa.free(@field(self, name));
        self.* = undefined;
    }
    pub fn reversePostorder(self: *const Facts) []const BlockId {
        return self.order;
    }
    pub fn reachable(self: *const Facts, block: BlockId) bool {
        return block.index() < self.rpo_index.len and self.rpo_index[block.index()] != none;
    }
    /// Reports whether a CFG edge points backward or to itself in the
    /// reachable reverse postorder. Callers pass blocks belonging to this CFG.
    pub fn isBackwardEdge(self: *const Facts, from: BlockId, to: BlockId) bool {
        const source = self.rpo_index[from.index()];
        return source != none and self.rpo_index[to.index()] <= source;
    }
    pub fn immediateDominator(self: *const Facts, block: BlockId) ?BlockId {
        return if (self.reachable(block)) BlockId.at(self.idom[block.index()]) else null;
    }
    /// Unreachable blocks neither dominate nor are dominated, even themselves.
    pub fn dominates(self: *const Facts, a: BlockId, b: BlockId) bool {
        return self.reachable(a) and self.reachable(b) and self.tree_enter[a.index()] <= self.tree_enter[b.index()] and self.tree_exit[b.index()] <= self.tree_exit[a.index()];
    }
    /// For an acyclic reachable CFG, reversePostorder is a topological order.
    pub fn acyclic(self: *const Facts) bool {
        return self.cycle_edge == null;
    }
    pub const Predecessors = struct {
        next_edge: u32,
        links: []const u32,
        blocks: []const u32,
        pub fn next(self: *Predecessors) ?BlockId {
            if (self.next_edge == none) return null;
            const edge = self.next_edge;
            self.next_edge = self.links[edge];
            return BlockId.at(self.blocks[edge]);
        }
    };
    /// Parallel edges are separate entries, in the original intrusive order.
    pub fn predecessors(self: *const Facts, block: BlockId) Predecessors {
        return .{ .next_edge = if (self.reachable(block)) self.pred_first[block.index()] else none, .links = self.pred_next, .blocks = self.pred_block };
    }

    /// Topological ranks of reachable strongly connected components, indexed
    /// by block. A strictly earlier rank cannot be revisited from a later one.
    /// Reverse postorder supplies the starting order for the transpose walk.
    pub fn componentRanks(self: *const Facts, gpa: std.mem.Allocator) ![]u32 {
        const ranks = try gpa.alloc(u32, self.rpo_index.len);
        errdefer gpa.free(ranks);
        @memset(ranks, none);
        var pending: std.ArrayList(BlockId) = .empty;
        defer pending.deinit(gpa);
        for (self.order, 0..) |root, index| {
            if (ranks[root.index()] != none) continue;
            const rank: u32 = @intCast(index);
            ranks[root.index()] = rank;
            try pending.append(gpa, root);
            while (pending.pop()) |block| {
                var incoming = self.predecessors(block);
                while (incoming.next()) |previous| {
                    if (ranks[previous.index()] != none) continue;
                    ranks[previous.index()] = rank;
                    try pending.append(gpa, previous);
                }
            }
        }
        return ranks;
    }

    /// Marks the union of natural loops for all reachable backedges to the
    /// header. Returns an incoming block that bypasses header dominance.
    pub fn markNaturalLoop(self: *const Facts, gpa: std.mem.Allocator, header: BlockId, inside: []bool) !?BlockId {
        @memset(inside, false);
        inside[header.index()] = true;
        var pending: std.ArrayList(BlockId) = .empty;
        defer pending.deinit(gpa);
        var incoming = self.predecessors(header);
        while (incoming.next()) |previous| {
            if (!inside[previous.index()] and self.dominates(header, previous)) {
                inside[previous.index()] = true;
                try pending.append(gpa, previous);
            }
        }
        while (pending.pop()) |block| {
            var predecessors_of_block = self.predecessors(block);
            while (predecessors_of_block.next()) |previous| {
                if (!self.dominates(header, previous)) return previous;
                if (!inside[previous.index()]) {
                    inside[previous.index()] = true;
                    try pending.append(gpa, previous);
                }
            }
        }
        return null;
    }

    pub const Children = struct {
        next_block: u32,
        links: []const u32,
        pub fn next(self: *Children) ?BlockId {
            if (self.next_block == none) return null;
            const block = self.next_block;
            self.next_block = self.links[block];
            return BlockId.at(block);
        }
    };
    pub fn children(self: *const Facts, block: BlockId) Children {
        return .{ .next_block = if (self.reachable(block)) self.child_first[block.index()] else none, .links = self.child_next };
    }

    // -- Control flow: reachable blocks, reverse postorder, dominators. --

    fn build(self: *Facts, gpa: std.mem.Allocator, mir: *const Mir) !void {
        const count = mir.blocks.len;

        // Postorder over reachable blocks, iteratively.
        var post: std.ArrayList(BlockId) = .empty;
        defer post.deinit(gpa);
        const seen = try gpa.alloc(bool, count);
        defer gpa.free(seen);
        @memset(seen, false);
        const Frame = struct { block: BlockId, next: u8 };
        var stack: std.ArrayList(Frame) = .empty;
        defer stack.deinit(gpa);
        seen[mir.entry.index()] = true;
        try stack.append(gpa, .{ .block = mir.entry, .next = 0 });
        while (stack.items.len > 0) {
            const top = &stack.items[stack.items.len - 1];
            const successors = mir.successorsOf(mir.terminatorOf(top.block));
            if (top.next < 2) {
                const which = top.next;
                top.next += 1;
                if (successors[which]) |s| {
                    if (!seen[s.index()]) {
                        seen[s.index()] = true;
                        try stack.append(gpa, .{ .block = s, .next = 0 });
                    }
                }
                continue;
            }
            try post.append(gpa, top.block);
            _ = stack.pop();
        }

        const order = try gpa.alloc(BlockId, post.items.len);
        for (order, 0..) |*o, i| o.* = post.items[post.items.len - 1 - i];
        self.order = order;
        for (order, 0..) |b, i| self.rpo_index[b.index()] = @intCast(i);

        // Predecessors of reachable blocks, as intrusive lists.
        var edges: u32 = 0;
        for (order) |b| for (mir.successorsOf(mir.terminatorOf(b))) |s| {
            if (s != null) edges += 1;
        };
        // Each table belongs to the result as soon as it exists, so `deinit`
        // frees the first when allocating the second fails.
        const pred_next = try gpa.alloc(u32, edges);
        self.pred_next = pred_next;
        const pred_block = try gpa.alloc(u32, edges);
        self.pred_block = pred_block;
        var at: u32 = 0;
        for (order) |b| for (mir.successorsOf(mir.terminatorOf(b))) |successor| {
            const s = successor orelse continue;
            pred_block[at] = b.index();
            pred_next[at] = self.pred_first[s.index()];
            self.pred_first[s.index()] = at;
            at += 1;
        };

        // Immediate dominators by semidominators: a depth-first numbering,
        // each vertex's semidominator from its predecessors -- an earlier
        // vertex directly, a later one through the least semidominator on
        // the path down to it, found with path compression -- and then one
        // walk up the tree per vertex to where the semidominator is reached.
        // A block entered from many deeper blocks, which a loop of many
        // conditional exits has, costs that block one walk and not one per
        // predecessor.
        try self.dominators(gpa, mir);

        // An edge back to a block that does not dominate its source is a
        // loop no walk of the dominator tree joins at a header, which
        // structured lowering never emits; it is reported, not analysed.
        for (order) |b| {
            var p = self.pred_first[b.index()];
            while (p != none) : (p = pred_next[p]) {
                const pb = BlockId.at(pred_block[p]);
                if (self.isBackwardEdge(pb, b)) {
                    if (self.cycle_edge == null) self.cycle_edge = .{ .from = pb, .to = b };
                    if (!self.dominatesByChain(b.index(), pb.index())) self.irreducible = true;
                }
            }
        }

        // Children in reverse postorder, so a forward predecessor's subtree
        // is walked before the block it reaches.
        var i = order.len;
        while (i > 1) {
            i -= 1;
            const b = order[i].index();
            const d = self.idom[b];
            self.child_next[b] = self.child_first[d];
            self.child_first[d] = b;
        }

        // Entry and exit numbers of one walk of the dominator tree, so that
        // one block dominating another is a comparison of intervals.
        var visit: std.ArrayList(u32) = .empty;
        defer visit.deinit(gpa);
        var cursor: std.ArrayList(u32) = .empty;
        defer cursor.deinit(gpa);
        var clock: u32 = 0;
        try visit.append(gpa, mir.entry.index());
        try cursor.append(gpa, self.child_first[mir.entry.index()]);
        self.tree_enter[mir.entry.index()] = clock;
        clock += 1;
        while (visit.items.len > 0) {
            const top = visit.items[visit.items.len - 1];
            const next = cursor.items[cursor.items.len - 1];
            if (next != none) {
                cursor.items[cursor.items.len - 1] = self.child_next[next];
                self.tree_enter[next] = clock;
                clock += 1;
                try visit.append(gpa, next);
                try cursor.append(gpa, self.child_first[next]);
                continue;
            }
            self.tree_exit[top] = clock;
            clock += 1;
            _ = visit.pop();
            _ = cursor.pop();
        }
    }

    fn dominators(self: *Facts, gpa: std.mem.Allocator, mir: *const Mir) !void {
        const count = mir.blocks.len;
        const entry = mir.entry.index();
        const pre = try gpa.alloc(u32, count);
        defer gpa.free(pre);
        @memset(pre, none);
        const parent = try gpa.alloc(u32, count);
        defer gpa.free(parent);
        const vertex = try gpa.alloc(u32, self.order.len);
        defer gpa.free(vertex);
        const sdom = try gpa.alloc(u32, count);
        defer gpa.free(sdom);
        const label = try gpa.alloc(u32, count);
        defer gpa.free(label);
        const ancestor = try gpa.alloc(u32, count);
        defer gpa.free(ancestor);
        @memset(ancestor, none);

        // Preorder of the depth-first tree over successors, iteratively.
        var numbered: u32 = 0;
        const Frame = struct { block: u32, next: u8 };
        var stack: std.ArrayList(Frame) = .empty;
        defer stack.deinit(gpa);
        pre[entry] = 0;
        vertex[0] = entry;
        parent[entry] = none;
        numbered = 1;
        try stack.append(gpa, .{ .block = entry, .next = 0 });
        while (stack.items.len > 0) {
            const top = &stack.items[stack.items.len - 1];
            if (top.next >= 2) {
                _ = stack.pop();
                continue;
            }
            const successors = mir.successorsOf(mir.terminatorOf(BlockId.at(top.block)));
            const which = top.next;
            top.next += 1;
            const s = (successors[which] orelse continue).index();
            if (pre[s] != none) continue;
            pre[s] = numbered;
            vertex[numbered] = s;
            parent[s] = top.block;
            numbered += 1;
            try stack.append(gpa, .{ .block = s, .next = 0 });
        }
        std.debug.assert(numbered == self.order.len);
        for (0..count) |b| {
            sdom[b] = pre[b];
            label[b] = @intCast(b);
        }

        var path: std.ArrayList(u32) = .empty;
        defer path.deinit(gpa);
        var i = numbered;
        while (i > 1) {
            i -= 1;
            const v = vertex[i];
            var p = self.pred_first[v];
            while (p != none) : (p = self.pred_next[p]) {
                const u = self.pred_block[p];
                const candidate = if (pre[u] < pre[v]) pre[u] else sdom[try evalCompressed(u, ancestor, label, sdom, &path, gpa)];
                if (candidate < sdom[v]) sdom[v] = candidate;
            }
            ancestor[v] = parent[v];
        }

        self.idom[entry] = entry;
        for (vertex[1..]) |v| {
            var d = parent[v];
            while (pre[d] > sdom[v]) d = self.idom[d];
            self.idom[v] = d;
        }
    }

    /// The vertex with the least semidominator on the path from `v` up to
    /// the root of its tree in the forest, compressing the path so that the
    /// next question about any vertex on it is one step.
    fn evalCompressed(v: u32, ancestor: []u32, label: []u32, sdom: []const u32, path: *std.ArrayList(u32), gpa: std.mem.Allocator) !u32 {
        if (ancestor[v] == none) return v;
        path.clearRetainingCapacity();
        var at = v;
        while (ancestor[ancestor[at]] != none) : (at = ancestor[at]) try path.append(gpa, at);
        // `at` hangs directly off the root; everything on the path is
        // relinked to the root with the least label found above it.
        var j = path.items.len;
        while (j > 0) {
            j -= 1;
            const x = path.items[j];
            const above = ancestor[x];
            if (sdom[label[above]] < sdom[label[x]]) label[x] = label[above];
            ancestor[x] = ancestor[above];
        }
        return label[v];
    }

    /// Dominance up the immediate-dominator chain, for before the tree is
    /// numbered.
    fn dominatesByChain(self: *const Facts, a: u32, b: u32) bool {
        var at = b;
        while (true) {
            if (at == a) return true;
            if (at == self.entry.index()) return false;
            at = self.idom[at];
        }
    }
};

/// Requires valid entry, block references and terminators, as established by
/// MIR structural verification. Results own their arrays; temporary numbering
/// and compression buffers are released before returning, including on error.
/// Space is O(blocks + reachable edges); the semidominator algorithm and its
/// correction/irreducibility chain walks are preserved, not a new time bound.
pub fn analyze(gpa: std.mem.Allocator, mir: *const Mir) std.mem.Allocator.Error!Facts {
    var result: Facts = .{ .entry = mir.entry };
    errdefer result.deinit(gpa);
    inline for (.{ "rpo_index", "idom", "child_first", "child_next", "pred_first", "tree_enter", "tree_exit" }) |name| {
        @field(result, name) = try gpa.alloc(u32, mir.blocks.len);
        @memset(@field(result, name), if (std.mem.startsWith(u8, name, "tree_")) 0 else none);
    }
    try result.build(gpa, mir);
    return result;
}

const Shape = enum { diamond, parallel, dead_cycle, self_loop, nested_loop, irreducible };
fn fixture(gpa: std.mem.Allocator, shape: Shape) !Mir {
    var b = Mir.Builder.init(gpa);
    defer b.deinit();
    const entry = try b.addBlock();
    const left = try b.addBlock();
    const right = try b.addBlock();
    const exit = try b.addBlock();
    const cond = try b.addInst(entry, .{ .tag = .constant, .ty = .bool_, .span = .empty, .data = .{ .constant = 1 } });
    const first = switch (shape) {
        .parallel, .self_loop, .nested_loop => left,
        .dead_cycle => exit,
        else => right,
    };
    _ = try b.setTerminator(entry, .{ .tag = .branch, .ty = .unit, .span = .empty, .data = .{ .branch = .{ .cond = cond, .then_block = if (shape == .dead_cycle) exit else left, .else_block = first } } });
    _ = try b.setTerminator(left, .{ .tag = .jump, .ty = .unit, .span = .empty, .data = .{ .target = switch (shape) {
        .self_loop => left,
        .dead_cycle, .nested_loop, .irreducible => right,
        else => exit,
    } } });
    _ = try b.setTerminator(right, .{ .tag = .branch, .ty = .unit, .span = .empty, .data = .{ .branch = .{ .cond = cond, .then_block = switch (shape) {
        .dead_cycle, .irreducible => left,
        .nested_loop => right,
        else => exit,
    }, .else_block = if (shape == .nested_loop) left else exit } } });
    _ = try b.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = .none } });
    return b.finish(entry, .from(0));
}

test "shared control flow diamond owns reachable order and dominance" {
    const gpa = std.testing.allocator;
    var mir = try fixture(gpa, .diamond);
    defer mir.deinit(gpa);
    var flow = try analyze(gpa, &mir);
    defer flow.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 4), flow.reversePostorder().len);
    try std.testing.expectEqualSlices(BlockId, &.{ .at(0), .at(2), .at(1), .at(3) }, flow.reversePostorder());
    try std.testing.expect(flow.acyclic());
    try std.testing.expect(!flow.irreducible);
    try std.testing.expect(flow.cycle_edge == null);
    try std.testing.expectEqual(BlockId.at(0), flow.immediateDominator(.at(0)).?);
    try std.testing.expectEqual(BlockId.at(0), flow.immediateDominator(.at(3)).?);
    try std.testing.expect(flow.dominates(.at(0), .at(3)));
    try std.testing.expect(!flow.dominates(.at(1), .at(3)));
    var preds = flow.predecessors(.at(3));
    var seen: u8 = 0;
    while (preds.next()) |block| seen |= @as(u8, 1) << @as(u3, @intCast(block.index()));
    try std.testing.expectEqual(@as(u8, 6), seen);
    var children = flow.children(.at(0));
    var child_count: usize = 0;
    while (children.next()) |_| child_count += 1;
    try std.testing.expectEqual(@as(usize, 3), child_count);
}

test "shared control flow preserves duplicate predecessor edges and excludes dead cycles" {
    const gpa = std.testing.allocator;
    for ([_]Shape{ .parallel, .dead_cycle }) |shape| {
        var mir = try fixture(gpa, shape);
        defer mir.deinit(gpa);
        var flow = try analyze(gpa, &mir);
        defer flow.deinit(gpa);
        try std.testing.expect(flow.acyclic());
        try std.testing.expect(!flow.irreducible);
        try std.testing.expect(!flow.reachable(.at(2)));
        try std.testing.expect(!flow.isBackwardEdge(.at(2), .at(2)));
        try std.testing.expect(flow.immediateDominator(.at(2)) == null);
        // Dominance is defined only between reachable blocks, including self.
        try std.testing.expect(!flow.dominates(.at(2), .at(2)));
        try std.testing.expect(!flow.dominates(.at(2), .at(0)));
        try std.testing.expect(!flow.dominates(.at(0), .at(2)));
        var preds = flow.predecessors(if (shape == .parallel) .at(1) else .at(3));
        try std.testing.expectEqual(@as(?BlockId, .at(0)), preds.next());
        try std.testing.expectEqual(@as(?BlockId, .at(0)), preds.next());
        try std.testing.expect(preds.next() == null);
    }
}

test "shared control flow distinguishes reducible cycles from multiple entry cycles" {
    const gpa = std.testing.allocator;
    for ([_]Shape{ .self_loop, .nested_loop, .irreducible }) |shape| {
        var mir = try fixture(gpa, shape);
        defer mir.deinit(gpa);
        var flow = try analyze(gpa, &mir);
        defer flow.deinit(gpa);
        try std.testing.expect(!flow.acyclic());
        try std.testing.expectEqual(shape == .irreducible, flow.irreducible);
        const edge = flow.cycle_edge.?;
        var found = false;
        for (mir.successorsOf(mir.terminatorOf(edge.from))) |target| if (target != null and target.? == edge.to) {
            found = true;
        };
        try std.testing.expect(found);
        try std.testing.expect(flow.isBackwardEdge(edge.from, edge.to));
        if (edge.from != edge.to) try std.testing.expect(!flow.isBackwardEdge(edge.to, edge.from));
    }
}

fn allocationFailure(gpa: std.mem.Allocator, mir: *const Mir) !void {
    var flow = try analyze(gpa, mir);
    defer flow.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 4), flow.reversePostorder().len);
}
test "shared control flow owns every allocation through completed dominator numbering" {
    var mir = try fixture(std.testing.allocator, .diamond);
    defer mir.deinit(std.testing.allocator);
    var traced = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    try allocationFailure(traced.allocator(), &mir);
    try std.testing.expectEqual(traced.allocated_bytes, traced.freed_bytes);
    std.debug.print("shared control flow successful allocation positions={d}\n", .{traced.alloc_index});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationFailure, .{&mir});
}
