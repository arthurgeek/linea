//! Structural checks contributed by an expanded member. A library chooses
//! the names, namespaces, order and inclusion points. A handwritten member
//! contributes no static facts and remains subject to its ordinary checks.
const std = @import("std");
const Ast = @import("../syntax/ast.zig").Ast;
const node = @import("../syntax/node.zig");
const TokenId = @import("../lexer/token.zig").TokenId;
const Sink = @import("../diagnostics/sink.zig").Sink;
const Label = @import("../diagnostics/diagnostic.zig").Label;

/// Reverse adjacency of structural names selected by a template. Edges are
/// local to one product. Both searches include their starting field, so
/// direct edges, cycles and longer paths have the same meaning.
pub const FieldGraph = struct {
    parents: std.AutoHashMapUnmanaged(TokenId, std.ArrayList(TokenId)) = .empty,

    pub fn deinit(self: *FieldGraph, gpa: std.mem.Allocator) void {
        var lists = self.parents.valueIterator();
        while (lists.next()) |list| list.deinit(gpa);
        self.parents.deinit(gpa);
    }

    pub fn add(self: *FieldGraph, gpa: std.mem.Allocator, source: TokenId, target: TokenId) !void {
        const entry = try self.parents.getOrPut(gpa, target);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(gpa, source);
    }

    pub fn commonSource(self: *const FieldGraph, gpa: std.mem.Allocator, first: TokenId, second: TokenId) !bool {
        if (first == second) return true;
        if (!self.parents.contains(first) and !self.parents.contains(second)) return false;
        var seen: std.AutoHashMapUnmanaged(TokenId, TokenId) = .empty;
        defer seen.deinit(gpa);
        var pending: std.ArrayList(TokenId) = .empty;
        defer pending.deinit(gpa);
        for ([_]TokenId{ first, second }) |start| {
            try pending.append(gpa, start);
            while (pending.pop()) |vertex| {
                const visited = try seen.getOrPut(gpa, vertex);
                if (visited.found_existing) {
                    if (visited.value_ptr.* != start) return true;
                    continue;
                }
                visited.value_ptr.* = start;
                if (self.parents.get(vertex)) |parents| try pending.appendSlice(gpa, parents.items);
            }
        }
        return false;
    }
};

pub const Key = struct {
    target: node.DeclId,
    trait: node.DeclId,
};

pub const Fact = struct {
    source: TokenId,
    name: []const u8,
    message: node.ExprId,
    nested: node.ExprId = .none,
    rank: ?u32 = null,
};

const Entry = union(enum) {
    fact: Fact,
    include: struct { field: TokenId, target: node.DeclId },
};

const Group = struct {
    entries: std.ArrayList(Entry) = .empty,
    includes: bool = false,
};

pub const Index = struct {
    arena: std.mem.Allocator,
    groups: std.AutoHashMapUnmanaged(Key, Group) = .empty,

    pub fn add(self: *Index, key: Key, fact: Fact) !void {
        const group = try self.groups.getOrPut(self.arena, key);
        if (!group.found_existing) group.value_ptr.* = .{};
        var owned = fact;
        owned.name = try self.arena.dupe(u8, fact.name);
        try group.value_ptr.entries.append(self.arena, .{ .fact = owned });
    }

    pub fn include(self: *Index, key: Key, source: TokenId, target: node.DeclId) !void {
        if (target == .none) return;
        const group = try self.groups.getOrPut(self.arena, key);
        if (!group.found_existing) group.value_ptr.* = .{};
        group.value_ptr.includes = true;
        try group.value_ptr.entries.append(self.arena, .{ .include = .{ .field = source, .target = target } });
    }

    pub fn validate(self: *const Index, ast: *const Ast, sink: *Sink, gpa: std.mem.Allocator) !void {
        var groups = self.groups.iterator();
        while (groups.next()) |group| {
            if (!group.value_ptr.includes) continue;
            var check: Check = .{ .ast = ast, .sink = sink, .gpa = gpa };
            defer check.deinit();
            _ = try check.walk(self, group.key_ptr.*, .none);
        }
    }
};

const Origin = struct {
    fact: Fact,
    group: TokenId,
};

const Summary = struct {
    first: ?Fact = null,
    nested: ?Fact = null,
};

const Check = struct {
    ast: *const Ast,
    sink: *Sink,
    gpa: std.mem.Allocator,
    active: std.AutoHashMapUnmanaged(node.DeclId, void) = .empty,
    visited: std.AutoHashMapUnmanaged(node.DeclId, Summary) = .empty,
    names: std.StringHashMapUnmanaged(Origin) = .empty,
    orders: std.StringHashMapUnmanaged(Origin) = .empty,

    fn deinit(self: *Check) void {
        self.active.deinit(self.gpa);
        self.visited.deinit(self.gpa);
        self.names.deinit(self.gpa);
        self.orders.deinit(self.gpa);
    }

    fn walk(self: *Check, index: *const Index, key: Key, group: TokenId) std.mem.Allocator.Error!?Fact {
        const entries = index.groups.get(key) orelse return null;
        const active = try self.active.getOrPut(self.gpa, key.target);
        if (active.found_existing) return null;
        defer _ = self.active.remove(key.target);

        // A shared product can contain only includes. Keep a witness for its
        // descendants so another path cannot hide a duplicate leaf. Each
        // include follows its child at most once within this enclosing schema.
        const previous = self.visited.get(key.target);
        var summary: Summary = previous orelse .{};
        for (entries.entries.items) |entry| switch (entry) {
            .include => |child| {
                if (previous != null) continue;
                const leaf = try self.walk(index, .{ .target = child.target, .trait = key.trait }, if (group == .none) child.field else group);
                if (summary.nested == null) summary.nested = leaf;
            },
            .fact => |fact| {
                if (summary.first == null and fact.rank == null) summary.first = fact;
                try self.record(fact, group);
            },
        };
        if (previous == null) {
            try self.visited.put(self.gpa, key.target, summary);
        } else if (summary.nested) |leaf| {
            try self.record(leaf, group);
        }
        return summary.first orelse summary.nested;
    }

    fn record(self: *Check, fact: Fact, group: TokenId) !void {
        const current: Origin = .{ .fact = fact, .group = group };
        const table = if (fact.rank == null) &self.names else &self.orders;
        const slot = try table.getOrPut(self.gpa, fact.name);
        if (slot.found_existing) {
            const previous = slot.value_ptr.*;
            if (fact.rank == null or fact.rank.? < previous.fact.rank.?) {
                if (previous.group != group) try self.report(previous, current);
                return;
            }
        }
        slot.value_ptr.* = current;
    }

    fn report(self: *Check, first: Origin, second: Origin) !void {
        const repeated = first.fact.source == second.fact.source;
        const earlier = if (repeated) first.group else first.fact.source;
        const later = if (repeated) second.group else second.fact.source;
        const fact = second.fact;
        var text: std.ArrayList(u8) = .empty;
        _ = try self.ast.literalText(self.sink.arena, &text, if (fact.nested == .none) fact.message else fact.nested);
        const name = if (std.mem.indexOfScalar(u8, fact.name, 0)) |at| fact.name[at + 1 ..] else fact.name;
        const message = try std.mem.replaceOwned(u8, self.sink.arena, text.items, "{name}", name);
        const labels = try self.sink.arena.alloc(Label, 2);
        labels[0] = .{ .file = self.ast.fileOf(earlier), .span = self.ast.tokenSpan(earlier), .message = "the enclosing schema already declares this argument here", .style = .secondary };
        labels[1] = .{ .file = self.ast.fileOf(later), .span = self.ast.tokenSpan(later), .message = "this flattened schema conflicts with the earlier declaration", .style = .primary };
        try self.sink.add(.{ .severity = .err, .code = .t_derive, .message = message, .labels = labels });
    }
};
