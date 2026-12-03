//! Exact nonnegative Float32 counts that are independent of arithmetic profiles.
const std = @import("std");
const mir = @import("../../mir/mir.zig");
const cfg = @import("../../mir/control_flow.zig");
const floating = @import("../floating.zig");
const induction = @import("replay_induction.zig");

pub const Range = struct {
    min: u32,
    max: u32,

    fn join(left: Range, right: Range) Range {
        return .{ .min = @min(left.min, right.min), .max = @max(left.max, right.max) };
    }
};

const Frame = struct {
    function: mir.FunctionId,
    returns: []const mir.InstId,
    next: usize = 0,
    result: ?Range = null,
};

pub const Counts = struct {
    gpa: std.mem.Allocator,
    module: *const mir.Module,
    returns: std.AutoHashMapUnmanaged(mir.FunctionId, ?Range) = .empty,
    counters: std.AutoHashMapUnmanaged(mir.FunctionId, ?induction.Count) = .empty,

    pub fn deinit(self: *Counts) void {
        self.returns.deinit(self.gpa);
        self.counters.deinit(self.gpa);
    }

    pub fn operand(self: *Counts, function: mir.FunctionId, value: mir.InstId) !?Range {
        const f = self.module.functionOf(function);
        if (f.typeOf(value) != .f32 or f.resultRoleOf(value) != .value) return null;
        if (f.tagOf(value) == .call) return self.returnRange(f.callOf(value).func);
        return self.localValue(function, value);
    }

    fn localValue(self: *Counts, function: mir.FunctionId, value: mir.InstId) !?Range {
        const f = self.module.functionOf(function);
        if (f.typeOf(value) != .f32 or f.resultRoleOf(value) != .value) return null;
        switch (f.tagOf(value)) {
            .constant => {
                const rounded: f32 = @floatCast(f.floatConstantOf(value));
                const exact = floating.exactCount(rounded) orelse return null;
                return .{ .min = exact, .max = exact };
            },
            .load => {
                const count = (try self.counter(function)) orelse return null;
                if (f.localOf(value) != count.local) return null;
                return .{ .min = count.initial, .max = @max(count.initial, count.limit) };
            },
            else => return null,
        }
    }

    fn counter(self: *Counts, function: mir.FunctionId) !?induction.Count {
        if (self.counters.get(function)) |known| return known;
        const f = self.module.functionOf(function);
        var flow = try cfg.analyze(self.gpa, f);
        defer flow.deinit(self.gpa);
        const proven = blk: {
            const header = induction.guardedHeader(f, flow) orelse break :blk null;
            const inside = try self.gpa.alloc(bool, f.blocks.len);
            defer self.gpa.free(inside);
            if (try flow.markNaturalLoop(self.gpa, header, inside) != null) break :blk null;
            break :blk induction.prove(self.module, f, flow, header, inside);
        };
        try self.counters.put(self.gpa, function, proven);
        return proven;
    }

    fn start(self: *Counts, arena: std.mem.Allocator, stack: *std.ArrayList(Frame), function: mir.FunctionId) !void {
        try self.returns.put(self.gpa, function, null);
        if (self.module.isExternal(function)) return;
        const f = self.module.functionOf(function);
        if (f.return_type != .f32) return;
        var flow = try cfg.analyze(self.gpa, f);
        defer flow.deinit(self.gpa);
        var values: std.ArrayList(mir.InstId) = .empty;
        for (flow.reversePostorder()) |block| {
            const term = f.terminatorOf(block);
            if (f.tagOf(term) == .ret) try values.append(arena, f.unaryOf(term));
        }
        if (values.items.len != 0) try stack.append(arena, .{ .function = function, .returns = values.items });
    }

    /// Observe every reachable return. Unproved values and recursive return
    /// dependencies are unknown. Each visited function has one cached answer.
    fn returnRange(self: *Counts, function: mir.FunctionId) !?Range {
        if (self.returns.get(function)) |known| return known;
        var scratch = std.heap.ArenaAllocator.init(self.gpa);
        defer scratch.deinit();
        const arena = scratch.allocator();
        var stack: std.ArrayList(Frame) = .empty;
        try self.start(arena, &stack, function);
        while (stack.items.len != 0) {
            const frame = &stack.items[stack.items.len - 1];
            if (frame.next == frame.returns.len) {
                self.returns.getPtr(frame.function).?.* = frame.result;
                _ = stack.pop();
                continue;
            }
            const value = frame.returns[frame.next];
            const f = self.module.functionOf(frame.function);
            const range = if (f.tagOf(value) == .call) blk: {
                const callee = f.callOf(value).func;
                if (self.returns.get(callee)) |known| break :blk known;
                try self.start(arena, &stack, callee);
                continue;
            } else try self.localValue(frame.function, value);
            if (range) |known| {
                frame.result = if (frame.result) |prior| prior.join(known) else known;
                frame.next += 1;
            } else {
                _ = stack.pop();
            }
        }
        return self.returns.get(function).?;
    }
};
