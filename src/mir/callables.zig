//! Conservative callable value flow over verified MIR. Every incoming direct
//! call contributes to parameter ports; an escaped entry has unknown incoming
//! values. Conflicting targets stay unknown. No library identities participate.
const std = @import("std");
const mir = @import("mir.zig");
const Allocator = std.mem.Allocator;
const NodeId = enum(u32) {
    _,
    fn index(self: NodeId) usize {
        return @intFromEnum(self);
    }
};
const Fact = union(enum) { empty, target: mir.FunctionId, unknown };
const Node = struct { fact: Fact = .empty, edge: ?usize = null };
const Edge = struct { to: NodeId, next: ?usize };
const Function = struct { locals: []?NodeId, values: []?NodeId, result: ?NodeId, literal: NodeId };

pub const Facts = struct {
    arena: std.heap.ArenaAllocator,
    functions: []Function,
    nodes: std.ArrayList(Node) = .empty,
    edges: std.ArrayList(Edge) = .empty,
    work: std.ArrayList(NodeId) = .empty,

    pub fn deinit(self: *Facts) void {
        self.arena.deinit();
        self.* = undefined;
    }

    fn node(self: *Facts, fact: Fact) !NodeId {
        const id: NodeId = @enumFromInt(self.nodes.items.len);
        try self.nodes.append(self.arena.allocator(), .{ .fact = fact });
        if (fact != .empty) try self.work.append(self.arena.allocator(), id);
        return id;
    }

    fn edge(self: *Facts, from: NodeId, to: NodeId) !void {
        const next = self.nodes.items[from.index()].edge;
        self.nodes.items[from.index()].edge = self.edges.items.len;
        try self.edges.append(self.arena.allocator(), .{ .to = to, .next = next });
    }

    fn join(self: *Facts, id: NodeId, incoming: Fact) !void {
        const before = self.nodes.items[id.index()].fact;
        const after: Fact = switch (before) {
            .unknown => return,
            .empty => if (incoming == .empty) return else incoming,
            .target => |old| switch (incoming) {
                .empty => return,
                .target => |new| if (old == new) return else .unknown,
                .unknown => .unknown,
            },
        };
        self.nodes.items[id.index()].fact = after;
        try self.work.append(self.arena.allocator(), id);
    }

    fn solve(self: *Facts) !void {
        var next: usize = 0;
        while (next < self.work.items.len) : (next += 1) {
            const id = self.work.items[next];
            const fact = self.nodes.items[id.index()].fact;
            var at = self.nodes.items[id.index()].edge;
            while (at) |i| {
                const link = self.edges.items[i];
                try self.join(link.to, fact);
                at = link.next;
            }
        }
    }

    /// A query on the exact callee value of an indirect instruction. Bottom is
    /// not proof: an unseeded recursive component cannot invent a target.
    pub fn target(self: *const Facts, module: *const mir.Module, owner: mir.FunctionId, instruction: mir.InstId) ?mir.FunctionId {
        const f = module.functionOf(owner);
        if (f.tagOf(instruction) != .call_indirect and f.tagOf(instruction) != .call_indirect_noreturn) return null;
        const value = f.indirectCallOf(instruction).callee;
        const id = self.functions[owner.index()].values[value.index()] orelse return null;
        return switch (self.nodes.items[id.index()].fact) {
            .target => |function| function,
            else => null,
        };
    }
};

/// Two promotions per node, and one visit per outgoing edge per promotion.
/// Tables total the module's own locals/instructions; each function's row is
/// sized by that function, never by the number of functions in the program.
pub fn analyze(gpa: Allocator, module: *const mir.Module) !Facts {
    var result: Facts = .{ .arena = std.heap.ArenaAllocator.init(gpa), .functions = undefined };
    errdefer result.deinit();
    const a = result.arena.allocator();
    const unknown = try result.node(.unknown);
    result.functions = try a.alloc(Function, module.functions.len);
    for (module.functions, result.functions, 0..) |*f, *row, ordinal| {
        const owner: mir.FunctionId = .at(@intCast(ordinal));
        row.* = .{ .locals = try a.alloc(?NodeId, f.locals.len), .values = try a.alloc(?NodeId, f.insts.len), .result = null, .literal = try result.node(.{ .target = owner }) };
        @memset(row.locals, null);
        @memset(row.values, null);
        for (f.locals, row.locals, 0..) |ty, *slot, i| if (module.types.get(ty) == .callable) {
            slot.* = try result.node(if (f.slot_roles[i] == .managed_address or (i < f.param_count and (module.isExternal(owner) or module.exportedNameOf(owner) != null))) .unknown else .empty);
        };
        for (row.values, 0..) |*value, i| if (module.types.get(f.typeOf(.at(@intCast(i)))) == .callable) {
            value.* = try result.node(.empty);
        };
        if (module.types.get(f.return_type) == .callable) row.result = try result.node(if (module.isExternal(owner)) .unknown else .empty);
    }
    for (module.functions, result.functions) |*f, row| {
        for (0..f.insts.len) |ordinal| {
            const id: mir.InstId = .at(@intCast(ordinal));
            const tag = f.tagOf(id);
            if (row.values[id.index()]) |value| switch (tag) {
                .function_addr, .foreign_function_addr => {
                    const target = f.functionOf(id);
                    try result.edge(result.functions[target.index()].literal, value);
                    // A body whose address escapes may have callers outside
                    // the direct-call edges collected below.
                    const callee = module.functionOf(target);
                    for (result.functions[target.index()].locals[0..callee.param_count]) |parameter| if (parameter) |port| try result.edge(unknown, port);
                },
                .load => try result.edge(row.locals[f.localOf(id).index()] orelse unknown, value),
                .call => try result.edge(result.functions[f.callOf(id).func.index()].result orelse unknown, value),
                else => try result.edge(unknown, value),
            };
            switch (tag) {
                .store => {
                    const store = f.storeOf(id);
                    if (row.locals[store.local.index()]) |port| try result.edge(row.values[store.value.index()] orelse unknown, port);
                },
                .addr_of => if (row.locals[f.localOf(id).index()]) |port| try result.edge(unknown, port),
                .call, .call_noreturn => {
                    const call = f.callOf(id);
                    const callee = result.functions[call.func.index()];
                    for (call.args, callee.locals[0..call.args.len]) |argument, parameter| if (parameter) |port| try result.edge(row.values[argument.index()] orelse unknown, port);
                },
                .ret => if (row.result) |port| try result.edge(row.values[f.unaryOf(id).index()] orelse unknown, port),
                else => {},
            }
        }
    }
    try result.solve();
    return result;
}

fn checkFlow(gpa: Allocator) !void {
    var facts: Facts = .{ .arena = std.heap.ArenaAllocator.init(gpa), .functions = &.{} };
    defer facts.deinit();
    const target = try facts.node(.{ .target = .at(7) });
    const other = try facts.node(.{ .target = .at(8) });
    const unknown = try facts.node(.unknown);
    const first = try facts.node(.empty);
    const second = try facts.node(.empty);
    const conflicted = try facts.node(.empty);
    const escaped = try facts.node(.empty);
    const unseeded = try facts.node(.empty);
    try facts.edge(target, first);
    try facts.edge(first, second);
    try facts.edge(second, first);
    try facts.edge(first, conflicted);
    try facts.edge(other, conflicted);
    try facts.edge(target, escaped);
    try facts.edge(unknown, escaped);
    try facts.edge(unseeded, unseeded);
    try facts.solve();
    try std.testing.expectEqual(mir.FunctionId.at(7), facts.nodes.items[second.index()].fact.target);
    try std.testing.expect(facts.nodes.items[conflicted.index()].fact == .unknown);
    try std.testing.expect(facts.nodes.items[escaped.index()].fact == .unknown);
    try std.testing.expect(facts.nodes.items[unseeded.index()].fact == .empty);
}

test "callable flow preserves unique targets through cycles and refuses conflicts or escapes" {
    try checkFlow(std.testing.allocator);
}

test "callable flow releases partial graph publication on allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, checkFlow, .{});
}
