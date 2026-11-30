//! Integer and Boolean facts over guarded scalar transfer relations. Bindings
//! are proof inputs from a caller or induction invariant, never assumptions
//! invented by this evaluator. Unknown operations retain unknown answers.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const transfer = @import("state_transfer.zig");

pub const Interval = struct { min: i128, max: i128 };
pub const Binding = struct { location: transfer.LocationId, value: Interval };
pub const InitialOrder = struct { left: transfer.LocationId, right: transfer.LocationId, order: std.math.Order };
const GuardKey = struct { id: transfer.GuardId, context: transfer.ContextId };

pub const Evaluation = struct {
    allocator: std.mem.Allocator,
    module: *const mir.Module,
    report: *const transfer.Report,
    query: transfer.Query,
    bindings: std.AutoHashMapUnmanaged(transfer.LocationId, Interval) = .empty,
    values: std.AutoHashMapUnmanaged(transfer.View, ?Interval) = .empty,
    guards: std.AutoHashMapUnmanaged(GuardKey, transfer.Truth) = .empty,
    /// A caller-proved relation between initial fields, set before queries.
    initial_order: ?InitialOrder = null,

    pub fn init(allocator: std.mem.Allocator, module: *const mir.Module, report: *const transfer.Report, bindings: []const Binding) !Evaluation {
        var self: Evaluation = .{ .allocator = allocator, .module = module, .report = report, .query = try transfer.Query.init(allocator, report, &.{}) };
        errdefer self.deinit();
        for (bindings) |binding| {
            if (@intFromEnum(binding.location) >= report.locations.len) return error.InvalidBindings;
            const location = report.locations[@intFromEnum(binding.location)];
            if (location.root != .parameter) return error.InvalidBindings;
            if (location.ty == .bool_) {
                if (binding.value.min < 0 or binding.value.max > 1) return error.InvalidBindings;
            } else if (location.ty.bounds()) |bounds| {
                if (binding.value.min < bounds.min or binding.value.max > bounds.max) return error.InvalidBindings;
            } else return error.InvalidBindings;
            const entry = try self.bindings.getOrPut(allocator, binding.location);
            if (entry.found_existing or binding.value.min > binding.value.max) return error.InvalidBindings;
            entry.value_ptr.* = binding.value;
        }
        return self;
    }
    pub fn deinit(self: *Evaluation) void {
        self.query.deinit();
        self.bindings.deinit(self.allocator);
        self.values.deinit(self.allocator);
        self.guards.deinit(self.allocator);
        self.* = undefined;
    }
    pub fn value(self: *Evaluation, incoming: transfer.View) std.mem.Allocator.Error!?Interval {
        const view = try self.query.resolveView(incoming);
        if (self.values.get(view)) |known| return known;
        // A reentrant query is unknown. The accepted transfer producer normally
        // supplies a DAG, but uncertainty must never become a fabricated fact.
        try self.values.put(self.allocator, view, null);
        const node = self.report.nodes[@intFromEnum(view.node)];
        const result: ?Interval = switch (node.value) {
            .initial => |location| if (view.context == .root) self.bindings.get(location) else null,
            .scalar => |scalar| scalar: {
                const body = self.module.functionOf(scalar.site.function);
                if (node.ty != .bool_ and node.ty.integerInfo() == null) break :scalar null;
                const instruction = scalar.site.instruction;
                switch (body.tagOf(instruction)) {
                    .constant => break :scalar .{ .min = body.constantOf(instruction), .max = body.constantOf(instruction) },
                    .check => {
                        const operand = try self.operandValue(view, 0) orelse break :scalar null;
                        break :scalar if (safeCheck(body, instruction, operand)) operand else null;
                    },
                    .neg => {
                        const operand = try self.operandValue(view, 0) orelse break :scalar null;
                        const low = @subWithOverflow(@as(i128, 0), operand.max);
                        const high = @subWithOverflow(@as(i128, 0), operand.min);
                        break :scalar if (low[1] == 0 and high[1] == 0) .{ .min = low[0], .max = high[0] } else null;
                    },
                    .add, .sub, .mul => break :scalar operation(body.tagOf(instruction), try self.operandValue(view, 0) orelse break :scalar null, try self.operandValue(view, 1) orelse break :scalar null),
                    .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                        const tag = body.tagOf(instruction);
                        if (try self.relatedComparison(view, tag)) |comparison| break :scalar comparison;
                        break :scalar operation(tag, try self.operandValue(view, 0) orelse break :scalar null, try self.operandValue(view, 1) orelse break :scalar null);
                    },
                    else => break :scalar null,
                }
            },
            .alternatives => |alternatives| merged: {
                var result: ?Interval = null;
                for (alternatives) |alternative| {
                    if (try self.guard(alternative.guard, view.context) == .no) continue;
                    const candidate = try self.value(.{ .node = alternative.value, .context = view.context }) orelse break :merged null;
                    result = merge(result, candidate);
                }
                break :merged result;
            },
            .join => |joined| merged: {
                var result: ?Interval = null;
                for (joined.incoming) |incoming_value| {
                    if (try self.guard(incoming_value.guard, view.context) == .no) continue;
                    const candidate = try self.value(.{ .node = incoming_value.value, .context = view.context }) orelse break :merged null;
                    result = merge(result, candidate);
                }
                break :merged result;
            },
            else => null,
        };
        try self.values.put(self.allocator, view, result);
        return result;
    }
    fn operandValue(self: *Evaluation, view: transfer.View, index: usize) std.mem.Allocator.Error!?Interval {
        const child = try self.query.operand(view, index) orelse return null;
        return self.value(child);
    }
    fn relatedComparison(self: *Evaluation, view: transfer.View, tag: mir.Inst.Tag) std.mem.Allocator.Error!?Interval {
        const relation = self.initial_order orelse return null;
        const left = try self.query.operand(view, 0) orelse return null;
        const right = try self.query.operand(view, 1) orelse return null;
        if (left.context != .root or right.context != .root) return null;
        const a = self.report.nodes[@intFromEnum(left.node)].value;
        const b = self.report.nodes[@intFromEnum(right.node)].value;
        if (a != .initial or b != .initial) return null;
        const order = if (transfer.sameLocation(self.module, self.report, a.initial, relation.left) and transfer.sameLocation(self.module, self.report, b.initial, relation.right))
            relation.order
        else if (transfer.sameLocation(self.module, self.report, a.initial, relation.right) and transfer.sameLocation(self.module, self.report, b.initial, relation.left))
            switch (relation.order) {
                .lt => std.math.Order.gt,
                .gt => std.math.Order.lt,
                .eq => std.math.Order.eq,
            }
        else
            return null;
        const word: i128 = @intFromBool(switch (tag) {
            .cmp_eq => order == .eq,
            .cmp_ne => order != .eq,
            .cmp_lt => order == .lt,
            .cmp_le => order != .gt,
            .cmp_gt => order == .gt,
            .cmp_ge => order != .lt,
            else => unreachable,
        });
        return .{ .min = word, .max = word };
    }
    pub fn guard(self: *Evaluation, id: transfer.GuardId, context: transfer.ContextId) std.mem.Allocator.Error!transfer.Truth {
        const key: GuardKey = .{ .id = id, .context = context };
        if (self.guards.get(key)) |known| return known;
        try self.guards.put(self.allocator, key, .unknown);
        const result: transfer.Truth = switch (self.report.guards[@intFromEnum(id)]) {
            .always => .yes,
            .never => .no,
            .branch => |branch| branch: {
                const condition = try self.value(.{ .node = branch.condition, .context = context }) orelse break :branch .unknown;
                if (condition.min != condition.max or (condition.min != 0 and condition.min != 1)) break :branch .unknown;
                break :branch if ((condition.min == 1) == branch.taking_true) .yes else .no;
            },
            .all => |parts| all: {
                var answer: transfer.Truth = .yes;
                for (parts) |part| switch (try self.guard(part, context)) {
                    .no => break :all .no,
                    .unknown => answer = .unknown,
                    .yes => {},
                };
                break :all answer;
            },
            .any => |parts| any: {
                var answer: transfer.Truth = .no;
                for (parts) |part| switch (try self.guard(part, context)) {
                    .yes => break :any .yes,
                    .unknown => answer = .unknown,
                    .no => {},
                };
                break :any answer;
            },
            .call => |called| try self.guard(called.guard, try self.query.callContext(context, called.call)),
        };
        try self.guards.put(self.allocator, key, result);
        return result;
    }
};

fn merge(before: ?Interval, next: Interval) Interval {
    return if (before) |prior| .{ .min = @min(prior.min, next.min), .max = @max(prior.max, next.max) } else next;
}
pub fn safeCheck(body: *const mir.Mir, instruction: mir.InstId, operand: Interval) bool {
    return switch (body.checkOf(instruction).kind) {
        .overflow, .conversion_out_of_range => if (body.typeOf(instruction).bounds()) |bounds| operand.min >= bounds.min and operand.max <= bounds.max else false,
        .division_by_zero => operand.min > 0 or operand.max < 0,
        .index_out_of_bounds, .misaligned_access, .precondition_failed => operand.min == 1 and operand.max == 1,
        else => false,
    };
}
fn operation(tag: mir.Inst.Tag, a: Interval, b: Interval) ?Interval {
    switch (tag) {
        .add, .sub => {
            const low = if (tag == .add) @addWithOverflow(a.min, b.min) else @subWithOverflow(a.min, b.max);
            const high = if (tag == .add) @addWithOverflow(a.max, b.max) else @subWithOverflow(a.max, b.min);
            return if (low[1] == 0 and high[1] == 0) .{ .min = low[0], .max = high[0] } else null;
        },
        .mul => {
            const products = .{ @mulWithOverflow(a.min, b.min), @mulWithOverflow(a.min, b.max), @mulWithOverflow(a.max, b.min), @mulWithOverflow(a.max, b.max) };
            var low: i128 = std.math.maxInt(i128);
            var high: i128 = std.math.minInt(i128);
            inline for (products) |product| {
                if (product[1] != 0) return null;
                low = @min(low, product[0]);
                high = @max(high, product[0]);
            }
            return .{ .min = low, .max = high };
        },
        else => {
            const yes = switch (tag) {
                .cmp_eq => a.min == a.max and b.min == b.max and a.min == b.min,
                .cmp_ne => a.max < b.min or b.max < a.min,
                .cmp_lt => a.max < b.min,
                .cmp_le => a.max <= b.min,
                .cmp_gt => a.min > b.max,
                .cmp_ge => a.min >= b.max,
                else => return null,
            };
            const no = switch (tag) {
                .cmp_eq => a.max < b.min or b.max < a.min,
                .cmp_ne => a.min == a.max and b.min == b.max and a.min == b.min,
                .cmp_lt => a.min >= b.max,
                .cmp_le => a.min > b.max,
                .cmp_gt => a.max <= b.min,
                .cmp_ge => a.max < b.min,
                else => return null,
            };
            return if (yes) .{ .min = 1, .max = 1 } else if (no) .{ .min = 0, .max = 0 } else .{ .min = 0, .max = 1 };
        },
    }
}
