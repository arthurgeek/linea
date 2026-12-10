//! Target-independent certificates for a guarded, stateful scalar iterator.
//! The certificate adds a proved recurrence and accounts for actual control;
//! it does not establish the independence or legality of the loop's data work.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const flow = @import("../mir/control_flow.zig");
const locals = @import("../mir/local_values.zig");
const transfer = @import("state_transfer.zig");
const intervals = @import("state_intervals.zig");
const types = @import("../sema/types.zig");
const Allocator = std.mem.Allocator;

pub const Reason = enum { unsupported_control, unsupported_state, unknown_initial, unknown_transition, unproved_check };
pub const Refusal = struct { reason: Reason, site: transfer.Site, call_chain: []const transfer.Site = &.{} };
pub const State = struct { local: mir.LocalId, root_type: types.TypeId, offset: u32, ty: types.TypeId, path: []const transfer.Projection };
pub const RuntimeBound = union(enum) { parameter: mir.LocalId, preheader_value: mir.InstId };
pub const Limit = union(enum) { known: u64, runtime: RuntimeBound };
pub const Certificate = struct {
    preheader: mir.BlockId,
    header: mir.BlockId,
    latch: mir.BlockId,
    exit: mir.BlockId,
    first: u64,
    limit: Limit,
    runtime_max: ?u64 = null,
    next: mir.InstId,
    payload: mir.InstId,
    payloads: []const mir.InstId,
    state: State,
    /// Exact caller instructions accounted for by this certificate.
    control: []const mir.InstId,
    /// Every possibly reached check, with its original function identity.
    checked: []const transfer.Site,
};
pub const Stats = struct { candidates: usize = 0, relation_queries: usize = 0, call_contexts: usize = 0, checks: usize = 0 };
pub const Report = struct {
    function: mir.FunctionId,
    outcome: union(enum) { accepted: Certificate, refused: Refusal },
    stats: Stats = .{},
    arena: std.heap.ArenaAllocator,
    pub fn deinit(self: *Report) void {
        self.arena.deinit();
        self.* = undefined;
    }
};
const Error = Allocator.Error || error{Refused};
const Address = struct { root: mir.InstId, offset: u32 = 0, variant: mir.Inst.Variant = .none };
const Form = struct { coefficient: i128, offset: i128 };
const Initial = struct {
    location: transfer.LocationId,
    projection: transfer.ResultProjection,
    value: union(enum) { constant: i128, runtime: RuntimeBound },
};

const Builder = struct {
    allocator: Allocator,
    retained: Allocator,
    module: *const mir.Module,
    owner: mir.FunctionId,
    f: *const mir.Mir,
    cfg: *const flow.Facts,
    request: mir.LoopRequest,
    report: *Report,
    inside: []bool,
    block_of: []mir.BlockId,
    aliases: []?mir.InstId,
    control: []bool,
    bounds: std.AutoHashMapUnmanaged(mir.LocalId, RuntimeBounds) = .empty,

    fn fail(self: *Builder, reason: Reason, instruction: mir.InstId) error{Refused} {
        self.report.outcome = .{ .refused = .{ .reason = reason, .site = .{ .function = self.owner, .instruction = instruction } } };
        return error.Refused;
    }
    fn peel(self: *const Builder, incoming: mir.InstId) mir.InstId {
        var id = incoming;
        while (self.aliases[id.index()]) |alias| id = alias;
        return id;
    }
    fn address(self: *Builder, incoming: mir.InstId) ?Address {
        const id = self.peel(incoming);
        if (self.f.tagOf(id) != .field_addr) return .{ .root = id };
        const field = self.f.fieldAddrOf(id);
        var base = self.address(field.base) orelse return null;
        const offset = self.peel(field.offset);
        if (self.f.tagOf(offset) != .constant) return null;
        const amount = std.math.cast(u32, self.f.constantOf(offset)) orelse return null;
        const sum = @addWithOverflow(base.offset, amount);
        if (sum[1] != 0) return null;
        base.offset = sum[0];
        if (field.variant != .none) {
            if (base.variant != .none) return null;
            base.variant = field.variant;
        }
        return base;
    }
    fn localRoot(self: *Builder, incoming: mir.InstId) ?mir.LocalId {
        const id = self.peel(incoming);
        return switch (self.f.tagOf(id)) {
            .addr_of => self.f.localOf(id),
            .field_addr => self.localRoot(self.f.fieldAddrOf(id).base),
            .storage_addr => self.localRoot((self.f.rawAddressOf(self.f.rawAccessOf(id)) orelse return null).base),
            .address_bits => self.localRoot(self.f.unaryOf(id)),
            else => null,
        };
    }
    fn mark(self: *Builder, incoming: mir.InstId) Error!void {
        if (self.control[incoming.index()]) return;
        if (!self.inside[self.block_of[incoming.index()].index()]) return;
        self.control[incoming.index()] = true;
        if (self.aliases[incoming.index()]) |alias| return self.mark(alias);
        switch (self.f.tagOf(incoming)) {
            .constant, .addr_of => {},
            .field_addr => {
                const field = self.f.fieldAddrOf(incoming);
                try self.mark(field.base);
                try self.mark(field.offset);
            },
            .load_indirect => try self.mark(self.f.unaryOf(incoming)),
            .cmp_eq, .cmp_ne => {
                const pair = self.f.binaryOf(incoming);
                try self.mark(pair.lhs);
                try self.mark(pair.rhs);
            },
            .call => for (self.f.callOf(incoming).args) |argument| try self.mark(argument),
            else => return self.fail(.unsupported_control, incoming),
        }
    }
    fn structure(self: *Builder) Error!struct { entry: mir.BlockId, exit: mir.BlockId, call: mir.InstId, tag: i128, body_on_equal: bool, payload: mir.InstId, payloads: []const mir.InstId, variant: mir.Inst.Variant } {
        const header = self.request.header;
        const latch = self.request.latch;
        if (!self.cfg.dominates(header, latch)) return self.fail(.unsupported_control, self.f.terminatorOf(header));
        const back = self.f.terminatorOf(latch);
        if (self.f.tagOf(back) != .jump or self.f.targetOf(back) != header) return self.fail(.unsupported_control, back);
        if (try self.cfg.markNaturalLoop(self.allocator, header, self.inside)) |previous|
            return self.fail(.unsupported_control, self.f.terminatorOf(previous));
        const terminal = self.f.terminatorOf(header);
        if (self.f.tagOf(terminal) != .branch) return self.fail(.unsupported_control, terminal);
        const branch = self.f.branchOf(terminal);
        const then_inside = self.inside[branch.then_block.index()];
        if (then_inside == self.inside[branch.else_block.index()]) return self.fail(.unsupported_control, terminal);
        const exit = if (then_inside) branch.else_block else branch.then_block;
        var entry: ?mir.BlockId = null;
        var predecessors = self.cfg.predecessors(header);
        while (predecessors.next()) |previous| if (!self.inside[previous.index()]) {
            if (entry != null) return self.fail(.unsupported_control, self.f.terminatorOf(previous));
            entry = previous;
        };
        const preheader = entry orelse return self.fail(.unsupported_control, terminal);
        const jump = self.f.terminatorOf(preheader);
        if (self.f.tagOf(jump) != .jump or self.f.targetOf(jump) != header) return self.fail(.unsupported_control, jump);
        const condition = self.peel(branch.cond);
        const condition_tag = self.f.tagOf(condition);
        if (condition_tag != .cmp_eq and condition_tag != .cmp_ne) return self.fail(.unsupported_control, condition);
        const pair = self.f.binaryOf(condition);
        var tag_load = self.peel(pair.lhs);
        var constant = self.peel(pair.rhs);
        if (self.f.tagOf(tag_load) == .constant) {
            const swap = tag_load;
            tag_load = constant;
            constant = swap;
        }
        if (self.f.tagOf(constant) != .constant or self.f.tagOf(tag_load) != .load_indirect or self.f.typeOf(tag_load) != types.Layout.tag_type) return self.fail(.unsupported_control, condition);
        const tag_address = self.address(self.f.unaryOf(tag_load)) orelse return self.fail(.unsupported_control, tag_load);
        const call = tag_address.root;
        if (tag_address.offset != 0 or tag_address.variant != .none or self.f.tagOf(call) != .call or self.block_of[call.index()] != header) return self.fail(.unsupported_control, tag_load);
        const result_ty = self.module.functionOf(self.f.callOf(call).func).return_type;
        var payloads: std.ArrayList(mir.InstId) = .empty;
        var variant: mir.Inst.Variant = .none;
        var payload_offset: ?u32 = null;
        for (0..self.f.insts.len) |ordinal| {
            const id: mir.InstId = .at(@intCast(ordinal));
            if (!self.inside[self.block_of[ordinal].index()] or self.f.tagOf(id) != .load_indirect or self.f.typeOf(id) != .u64) continue;
            const address_value = self.address(self.f.unaryOf(id)) orelse continue;
            if (address_value.root != call or address_value.variant == .none) continue;
            if (variant != .none and (variant != address_value.variant or payload_offset.? != address_value.offset)) return self.fail(.unsupported_control, id);
            if (address_value.variant.index() >= self.module.types.variantCount(result_ty) or self.module.types.variantFieldCount(result_ty, address_value.variant.index()) != 1 or
                self.module.types.variantFieldType(result_ty, address_value.variant.index(), 0) != .u64 or self.module.types.variantFieldOffset(result_ty, address_value.variant.index(), 0) != address_value.offset) return self.fail(.unsupported_control, id);
            variant = address_value.variant;
            payload_offset = address_value.offset;
            try payloads.append(self.allocator, id);
            try self.mark(self.f.unaryOf(id));
        }
        if (payloads.items.len == 0) return self.fail(.unsupported_control, call);
        try self.mark(branch.cond);
        self.control[terminal.index()] = true;
        return .{ .entry = preheader, .exit = exit, .call = call, .tag = self.f.constantOf(constant), .body_on_equal = then_inside == (condition_tag == .cmp_eq), .payload = payloads.items[0], .payloads = try self.retained.dupe(mir.InstId, payloads.items), .variant = variant };
    }
};

const Relations = struct {
    allocator: Allocator,
    evaluation: *intervals.Evaluation,
    cursor: transfer.LocationId,
    cache: std.AutoHashMapUnmanaged(transfer.View, ?Form) = .empty,
    stats: *Stats,
    fn form(self: *Relations, incoming: transfer.View) Allocator.Error!?Form {
        const view = try self.evaluation.query.resolveView(incoming);
        if (self.cache.get(view)) |known| return known;
        self.stats.relation_queries += 1;
        try self.cache.put(self.allocator, view, null);
        const report = self.evaluation.report;
        const node = report.nodes[@intFromEnum(view.node)];
        const result: ?Form = switch (node.value) {
            .initial => |location| if (view.context == .root and transfer.sameLocation(self.evaluation.module, report, location, self.cursor)) .{ .coefficient = 1, .offset = 0 } else if (try self.evaluation.value(view)) |value| if (value.min == value.max) .{ .coefficient = 0, .offset = value.min } else null else null,
            .scalar => |scalar| scalar: {
                const body = self.evaluation.module.functionOf(scalar.site.function);
                const tag = body.tagOf(scalar.site.instruction);
                if (tag == .constant and (node.ty == .bool_ or node.ty.integerInfo() != null)) break :scalar .{ .coefficient = 0, .offset = body.constantOf(scalar.site.instruction) };
                if (tag == .check) {
                    if (try self.evaluation.value(view) == null) break :scalar null;
                    const operand = try self.evaluation.query.operand(view, 0) orelse break :scalar null;
                    break :scalar try self.form(operand);
                }
                if (node.ty.integerInfo() == null or (tag != .add and tag != .sub and tag != .mul)) break :scalar null;
                const a_view = try self.evaluation.query.operand(view, 0) orelse break :scalar null;
                const b_view = try self.evaluation.query.operand(view, 1) orelse break :scalar null;
                const a = try self.form(a_view) orelse break :scalar null;
                const b = try self.form(b_view) orelse break :scalar null;
                if (tag == .mul and a.coefficient != 0 and b.coefficient != 0) break :scalar null;
                const coefficient = if (tag == .add) @addWithOverflow(a.coefficient, b.coefficient) else if (tag == .sub) @subWithOverflow(a.coefficient, b.coefficient) else @mulWithOverflow(if (a.coefficient != 0) a.coefficient else b.coefficient, if (a.coefficient != 0) b.offset else a.offset);
                const offset = if (tag == .add) @addWithOverflow(a.offset, b.offset) else if (tag == .sub) @subWithOverflow(a.offset, b.offset) else @mulWithOverflow(a.offset, b.offset);
                break :scalar if (coefficient[1] == 0 and offset[1] == 0) .{ .coefficient = coefficient[0], .offset = offset[0] } else null;
            },
            .alternatives => |alternatives| alternatives: {
                var common: ?Form = null;
                for (alternatives) |alternative| {
                    if (try self.evaluation.guard(alternative.guard, view.context) == .no) continue;
                    const candidate = try self.form(.{ .node = alternative.value, .context = view.context }) orelse break :alternatives null;
                    if (common) |prior| {
                        if (!std.meta.eql(prior, candidate)) break :alternatives null;
                    } else common = candidate;
                }
                break :alternatives common;
            },
            .join => |joined| joined: {
                var common: ?Form = null;
                for (joined.incoming) |incoming_value| {
                    if (try self.evaluation.guard(incoming_value.guard, view.context) == .no) continue;
                    const candidate = try self.form(.{ .node = incoming_value.value, .context = view.context }) orelse break :joined null;
                    if (common) |prior| {
                        if (!std.meta.eql(prior, candidate)) break :joined null;
                    } else common = candidate;
                }
                break :joined common;
            },
            else => null,
        };
        try self.cache.put(self.allocator, view, result);
        return result;
    }
};

const CheckFrame = struct { summary: transfer.SummaryId, context: transfer.ContextId, parent: ?usize, site: transfer.Site };
const CheckKey = struct { summary: transfer.SummaryId, context: transfer.ContextId };
fn checks(b: *Builder, evaluation: *intervals.Evaluation, summary: transfer.SummaryId, checked: *std.ArrayList(transfer.Site), sites: *std.AutoHashMapUnmanaged(transfer.Site, void)) Error!void {
    var pending: std.ArrayList(CheckFrame) = .empty;
    var seen: std.AutoHashMapUnmanaged(CheckKey, void) = .empty;
    try pending.append(b.allocator, .{ .summary = summary, .context = .root, .parent = null, .site = evaluation.report.root_call.?.site });
    var at: usize = 0;
    while (at < pending.items.len) : (at += 1) {
        const frame = pending.items[at];
        const key: CheckKey = .{ .summary = frame.summary, .context = frame.context };
        const visited = try seen.getOrPut(b.allocator, key);
        if (visited.found_existing) continue;
        b.report.stats.call_contexts += 1;
        const body = evaluation.report.summaries[@intFromEnum(frame.summary)];
        for (body.obligations) |obligation| {
            if (try evaluation.guard(obligation.guard, frame.context) == .no) continue;
            b.report.stats.checks += 1;
            if (try evaluation.value(.{ .node = obligation.value, .context = frame.context }) == null) {
                var chain: std.ArrayList(transfer.Site) = .empty;
                var ancestor: ?usize = at;
                while (ancestor) |index| {
                    try chain.append(b.allocator, pending.items[index].site);
                    ancestor = pending.items[index].parent;
                }
                std.mem.reverse(transfer.Site, chain.items);
                b.report.outcome = .{ .refused = .{ .reason = .unproved_check, .site = obligation.site, .call_chain = try chain.toOwnedSlice(b.allocator) } };
                return error.Refused;
            }
            const entry = try sites.getOrPut(b.allocator, obligation.site);
            if (!entry.found_existing) try checked.append(b.allocator, obligation.site);
        }
        for (body.calls) |id| {
            const called = evaluation.report.calls[@intFromEnum(id)];
            if (try evaluation.guard(called.guard, frame.context) == .no) continue;
            try pending.append(b.allocator, .{ .summary = called.summary, .context = try evaluation.query.callContext(frame.context, id), .parent = at, .site = called.provenance.site });
        }
    }
}

fn evaluate(b: *Builder, report: *const transfer.Report, bindings: []const intervals.Binding, instruction: mir.InstId) Error!intervals.Evaluation {
    return intervals.Evaluation.init(b.allocator, b.module, report, bindings) catch |err| switch (err) {
        error.InvalidBindings => return b.fail(.unknown_initial, instruction),
        error.OutOfMemory => return error.OutOfMemory,
    };
}
fn scalarSingleton(evaluation: *intervals.Evaluation, value: transfer.NodeId, expected: i128) Allocator.Error!bool {
    const interval = try evaluation.value(.{ .node = value }) orelse return false;
    return interval.min == expected and interval.max == expected;
}
fn retainsInitial(evaluation: *intervals.Evaluation, value: transfer.NodeId, location: transfer.LocationId) Allocator.Error!bool {
    const view = try evaluation.query.resolveView(.{ .node = value });
    const resolved = evaluation.report.nodes[@intFromEnum(view.node)].value;
    return view.context == .root and resolved == .initial and
        transfer.sameLocation(evaluation.module, evaluation.report, resolved.initial, location);
}
fn returnedTag(report: *const transfer.Report, returned: transfer.Returned) ?transfer.NodeId {
    var result: ?transfer.NodeId = null;
    for (returned.result_fields) |field| {
        const location = report.locations[@intFromEnum(field.location)];
        if (location.byte_offset != 0 or location.ty != types.Layout.tag_type) continue;
        var unconditional = true;
        for (location.projections) |projection| if (projection.variant != .none) {
            unconditional = false;
            break;
        };
        if (!unconditional) continue;
        if (result != null and result.? != field.value) return null;
        result = field.value;
    }
    return result;
}
const RuntimeBounds = struct {
    minimum: u64 = 0,
    maximum: ?u64 = null,

    fn add(self: *RuntimeBounds, f: *const mir.Mir, condition: mir.InstId, parameter: mir.LocalId, holds: bool) void {
        switch (comparisonBound(f, condition, parameter, holds) orelse return) {
            .lower => |minimum| self.minimum = @max(self.minimum, minimum),
            .upper => |maximum| self.maximum = @min(self.maximum orelse maximum, maximum),
        }
    }
};

fn comparisonBound(f: *const mir.Mir, condition: mir.InstId, parameter: mir.LocalId, holds: bool) ?union(enum) { lower: u64, upper: u64 } {
    const tag = f.tagOf(condition);
    switch (tag) {
        .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {},
        else => return null,
    }
    const operands = f.binaryOf(condition);
    if (f.typeOf(operands.lhs) != .u64 or f.typeOf(operands.rhs) != .u64) return null;
    const reversed = f.tagOf(operands.lhs) == .constant;
    const load = if (reversed) operands.rhs else operands.lhs;
    const constant = if (reversed) operands.lhs else operands.rhs;
    if (f.tagOf(load) != .load or f.localOf(load) != parameter or f.tagOf(constant) != .constant) return null;

    // Swapping operands flips the comparison direction. Taking the false
    // edge also changes whether equality is included.
    const less = tag == .cmp_lt or tag == .cmp_le;
    const inclusive = (tag == .cmp_le or tag == .cmp_ge) == holds;
    const bound = std.math.cast(u64, f.constantOf(constant)) orelse return null;
    if ((less != reversed) == holds) {
        if (!inclusive and bound == 0) return null;
        return .{ .upper = if (inclusive) bound else bound - 1 };
    }
    if (!inclusive and bound == std.math.maxInt(u64)) return null;
    return .{ .lower = if (inclusive) bound else bound + 1 };
}

/// A dominating check or control edge bounds the input captured by the
/// iterator. A mutable or exposed parameter slot cannot witness that bound.
fn runtimeBounds(f: *const mir.Mir, cfg: *const flow.Facts, preheader: mir.BlockId, parameter: mir.LocalId) RuntimeBounds {
    if (parameter.index() >= f.param_count or f.locals[parameter.index()] != .u64 or f.slotRoleOf(parameter) != .value) return .{};
    for (f.insts.items(.tag), 0..) |tag, ordinal| {
        const id: mir.InstId = .at(@intCast(ordinal));
        if ((tag == .store and f.storeOf(id).local == parameter) or
            (tag == .addr_of and f.localOf(id) == parameter)) return .{};
    }
    var bounds: RuntimeBounds = .{};
    var current = preheader;
    var child: ?mir.BlockId = null;
    while (true) {
        for (f.instsOf(current)) |id| {
            if (f.tagOf(id) != .check) continue;
            const check = f.checkOf(id);
            if (check.kind != .precondition_failed) continue;
            bounds.add(f, check.value, parameter, true);
        }
        if (child) |successor| {
            const terminator = f.terminatorOf(current);
            if (f.tagOf(terminator) == .branch) {
                const branch = f.branchOf(terminator);
                var incoming = cfg.predecessors(successor);
                // A dominating block alone does not prove which edge was taken.
                if (branch.then_block != branch.else_block and incoming.next() == current and incoming.next() == null) {
                    bounds.add(f, branch.cond, parameter, branch.then_block == successor);
                }
            }
        }
        if (current == f.entry) break;
        child = current;
        current = cfg.immediateDominator(current).?;
    }
    return bounds;
}

fn proveCandidate(b: *Builder, schema: *const transfer.Report, initials: []const Initial, cursor: usize, bound: usize, header: anytype) Error!struct { first: u64, limit: Limit, runtime_max: ?u64, checked: []const transfer.Site } {
    if (initials[cursor].value != .constant) return b.fail(.unknown_initial, header.call);
    const first = std.math.cast(u64, initials[cursor].value.constant) orelse return b.fail(.unknown_initial, header.call);
    const limit: Limit = switch (initials[bound].value) {
        .constant => |constant| .{ .known = std.math.cast(u64, constant) orelse return b.fail(.unknown_initial, header.call) },
        .runtime => |runtime| .{ .runtime = runtime },
    };
    const bounds: RuntimeBounds = switch (limit) {
        .known => |end| .{ .minimum = end, .maximum = end },
        .runtime => |runtime| switch (runtime) {
            .parameter => |parameter| bounds: {
                const entry = try b.bounds.getOrPut(b.allocator, parameter);
                if (!entry.found_existing) entry.value_ptr.* = runtimeBounds(b.f, b.cfg, header.entry, parameter);
                break :bounds entry.value_ptr.*;
            },
            .preheader_value => .{},
        },
    };
    const maximum = bounds.maximum orelse std.math.maxInt(u64);
    // Linea ranges can descend. Prove that every entry is ascending or empty.
    if (first > bounds.minimum or bounds.minimum > maximum) return b.fail(.unknown_transition, header.call);
    const summary = schema.summaries[@intFromEnum(schema.outcome.accepted)];
    var checked: std.ArrayList(transfer.Site) = .empty;
    var sites: std.AutoHashMapUnmanaged(transfer.Site, void) = .empty;
    const payload_address = b.address(b.f.unaryOf(header.payload)).?;
    for ([_]bool{ true, false }) |active| {
        if (active and first == maximum) continue;
        const bindings = try b.allocator.alloc(intervals.Binding, initials.len);
        for (initials, bindings, 0..) |initial, *binding, index| {
            const interval: intervals.Interval = if (index == cursor) interval: {
                if (active) break :interval .{ .min = first, .max = maximum - 1 };
                break :interval .{ .min = bounds.minimum, .max = maximum };
            } else switch (initial.value) {
                .constant => |value| .{ .min = value, .max = value },
                .runtime => if (index == bound) .{ .min = if (active) @max(bounds.minimum, first + 1) else bounds.minimum, .max = maximum } else return b.fail(.unknown_initial, header.call),
            };
            binding.* = .{ .location = initial.location, .value = interval };
        }
        var evaluation = try evaluate(b, schema, bindings, header.call);
        defer evaluation.deinit();
        if (limit == .runtime) evaluation.initial_order = .{ .left = initials[cursor].location, .right = initials[bound].location, .order = if (active) .lt else .eq };
        var relations: Relations = .{ .allocator = b.allocator, .evaluation = &evaluation, .cursor = initials[cursor].location, .stats = &b.report.stats };
        var returns: usize = 0;
        for (summary.returns) |returned| {
            if (try evaluation.guard(returned.guard, .root) == .no) continue;
            returns += 1;
            const tag = returnedTag(schema, returned) orelse return b.fail(.unknown_transition, header.call);
            const tag_value = try evaluation.value(.{ .node = tag }) orelse return b.fail(.unknown_transition, header.call);
            if (tag_value.min != tag_value.max) return b.fail(.unknown_transition, header.call);
            const to_body = (tag_value.min == header.tag) == header.body_on_equal;
            if (to_body != active or (active and tag_value.min != header.variant.index())) return b.fail(.unknown_transition, header.call);
            if (active) {
                var payload = false;
                for (returned.result_fields) |field| {
                    const location = schema.locations[@intFromEnum(field.location)];
                    if (location.ty != .u64 or location.byte_offset != payload_address.offset) continue;
                    var selected = false;
                    for (location.projections) |projection| if (projection.variant == header.variant) {
                        selected = true;
                        break;
                    };
                    if (!selected) continue;
                    const form = try relations.form(.{ .node = field.value }) orelse return b.fail(.unknown_transition, header.payload);
                    if (form.coefficient != 1 or form.offset != 0) return b.fail(.unknown_transition, header.payload);
                    payload = true;
                }
                if (!payload) return b.fail(.unknown_transition, header.payload);
            }
            for (initials, 0..) |initial, index| {
                var found = false;
                for (returned.state_fields) |field| {
                    if (!transfer.sameLocation(b.module, schema, initial.location, field.location)) continue;
                    found = true;
                    if (index == cursor and active) {
                        const form = try relations.form(.{ .node = field.value }) orelse return b.fail(.unknown_transition, header.call);
                        if (form.coefficient != 1 or form.offset != 1) return b.fail(.unknown_transition, header.call);
                    } else if (limit == .runtime and (index == cursor or index == bound)) {
                        if (!try retainsInitial(&evaluation, field.value, initial.location)) return b.fail(.unknown_transition, header.call);
                    } else if (!try scalarSingleton(&evaluation, field.value, if (index == cursor) limit.known else initial.value.constant)) return b.fail(.unknown_transition, header.call);
                }
                if (!found) return b.fail(.unknown_transition, header.call);
            }
        }
        if (returns == 0) return b.fail(.unknown_transition, header.call);
        try checks(b, &evaluation, schema.outcome.accepted, &checked, &sites);
    }
    // The transition above was proved over the full UInt64 domain when no
    // narrower upper bound was supplied. Retain that bound so a borrowed
    // range can rely on the packet-entry extent guard.
    return .{ .first = first, .limit = limit, .runtime_max = if (limit == .runtime) maximum else null, .checked = try b.retained.dupe(transfer.Site, checked.items) };
}

/// Work is bounded by the queried function's instruction/block/local domain,
/// retained state projections and the demand-reached transfer graph. Candidate
/// trials are O(P²) for P observed UInt64 fields. Memory/history and contextual
/// transfer work retain the producer's separately measured bounds; this is not
/// a claim of whole-program linear cost.
pub fn analyze(gpa: Allocator, module: *const mir.Module, owner: mir.FunctionId, cfg: *const flow.Facts, request: mir.LoopRequest) Allocator.Error!Report {
    var report: Report = .{ .function = owner, .arena = std.heap.ArenaAllocator.init(gpa), .outcome = .{ .refused = .{ .reason = .unsupported_control, .site = .{ .function = owner, .instruction = .none } } } };
    errdefer report.deinit();
    if (owner == .none or owner.index() >= module.functions.len or module.external[owner.index()]) return report;
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const temporary = scratch.allocator();
    const retained = report.arena.allocator();
    const f = module.functionOf(owner);
    if (request.header.index() >= f.blocks.len or request.latch.index() >= f.blocks.len) return report;
    const inside = try temporary.alloc(bool, f.blocks.len);
    const block_of = try temporary.alloc(mir.BlockId, f.insts.len);
    const aliases = try temporary.alloc(?mir.InstId, f.insts.len);
    const control = try temporary.alloc(bool, f.insts.len);
    const exposed = try temporary.alloc(bool, f.locals.len);
    @memset(inside, false);
    @memset(block_of, f.entry);
    @memset(aliases, null);
    @memset(control, false);
    @memset(exposed, false);
    for (0..f.insts.len) |ordinal| {
        const id: mir.InstId = .at(@intCast(ordinal));
        if (f.tagOf(id) == .addr_of) exposed[f.localOf(id).index()] = true;
    }
    var definitions = try locals.BlockDefinitions.init(temporary, f.locals.len);
    for (cfg.reversePostorder()) |block| {
        for (f.instsOf(block)) |id| {
            block_of[id.index()] = block;
            if (f.tagOf(id) == .store) {
                const stored = f.storeOf(id);
                if (!exposed[stored.local.index()]) definitions.put(block, stored.local, stored.value);
            }
            if (f.tagOf(id) == .load and !exposed[f.localOf(id).index()]) aliases[id.index()] = definitions.get(block, f.localOf(id));
        }
        block_of[f.terminatorOf(block).index()] = block;
    }
    var b: Builder = .{ .allocator = temporary, .retained = retained, .module = module, .owner = owner, .f = f, .cfg = cfg, .request = request, .report = &report, .inside = inside, .block_of = block_of, .aliases = aliases, .control = control };
    produce(&b) catch |err| switch (err) {
        error.Refused => {},
        error.OutOfMemory => return error.OutOfMemory,
    };
    if (report.outcome == .refused and report.outcome.refused.call_chain.len != 0)
        report.outcome.refused.call_chain = try retained.dupe(transfer.Site, report.outcome.refused.call_chain);
    return report;
}

fn produce(b: *Builder) Error!void {
    const header = try b.structure();
    var schema = try transfer.analyze(b.allocator, b.module, .{ .caller = b.owner, .call = header.call });
    defer schema.deinit();
    if (schema.outcome != .accepted) {
        b.report.outcome = .{ .refused = .{ .reason = .unsupported_state, .site = schema.outcome.refused.site } };
        return error.Refused;
    }
    const summary = schema.summaries[@intFromEnum(schema.outcome.accepted)];
    const Key = struct { local: mir.LocalId, ty: types.TypeId, offset: u32 };
    var fields: std.ArrayList(transfer.LocationId) = .empty;
    var seen: std.AutoHashMapUnmanaged(Key, void) = .empty;
    var domain: std.ArrayList(transfer.LocationId) = .empty;
    for (summary.inputs) |input| {
        const node = schema.nodes[@intFromEnum(input)];
        if (node.value != .initial) return b.fail(.unsupported_state, header.call);
        try domain.append(b.allocator, node.value.initial);
    }
    for (summary.returns) |returned| for (returned.state_fields) |field| try domain.append(b.allocator, field.location);
    // A write is an obligation even when no scalar result reads its bytes.
    // Aggregate replacement requires a field-complete transition proof; it
    // cannot disappear merely because the observed scalar projections match.
    for (summary.writes) |written| try domain.append(b.allocator, written);
    var parameter: ?mir.LocalId = null;
    for (domain.items) |id| {
        const location = schema.locations[@intFromEnum(id)];
        if (location.root != .parameter or (location.ty != .bool_ and location.ty.integerInfo() == null)) return b.fail(.unsupported_state, header.call);
        for (location.projections) |projection| if (projection.variant != .none) return b.fail(.unsupported_state, header.call);
        if (parameter != null and parameter.? != location.root.parameter) return b.fail(.unsupported_state, header.call);
        parameter = location.root.parameter;
        const entry = try seen.getOrPut(b.allocator, .{ .local = location.root.parameter, .ty = location.ty, .offset = location.byte_offset });
        if (!entry.found_existing) try fields.append(b.allocator, id);
    }
    if (parameter == null or parameter.?.index() >= b.f.callOf(header.call).args.len) return b.fail(.unsupported_state, header.call);
    const state_address = b.f.callOf(header.call).args[parameter.?.index()];
    const state = b.localRoot(state_address) orelse return b.fail(.unsupported_state, state_address);
    if (b.f.slotRoleOf(state) != .value) return b.fail(.unsupported_state, state_address);
    // No body operation may secretly replace or mutate the state certified
    // solely from next's transfer. Read-only unrelated data is a region proof.
    for (0..b.f.insts.len) |ordinal| {
        if (!b.inside[b.block_of[ordinal].index()]) continue;
        const id: mir.InstId = .at(@intCast(ordinal));
        switch (b.f.tagOf(id)) {
            .store => if (b.f.storeOf(id).local == state or b.localRoot(b.f.storeOf(id).value) == state) return b.fail(.unsupported_state, id),
            .store_indirect, .copy_value, .move_value => if (b.localRoot(b.f.binaryOf(id).lhs) == state) return b.fail(.unsupported_state, id),
            .call => if (id != header.call) {
                for (b.f.callOf(id).args) |argument| if (b.localRoot(argument) == state) return b.fail(.unsupported_state, id);
            },
            .storage_addr => if (b.localRoot(id) == state) return b.fail(.unsupported_state, id),
            .address_bits, .borrow, .observe => if (b.localRoot(b.f.unaryOf(id)) == state) return b.fail(.unsupported_state, id),
            .call_indirect => {
                // Numerical legality proves the callee separately. Iterator
                // independence asks whether this call can reach its state,
                // exactly as for a direct call above.
                for (b.f.indirectCallOf(id).args) |argument| if (b.localRoot(argument) == state) return b.fail(.unsupported_state, id);
            },
            .call_noreturn, .call_indirect_noreturn, .store_raw => return b.fail(.unsupported_state, id),
            else => {},
        }
    }
    const projections = try b.allocator.alloc(transfer.ResultProjection, fields.items.len);
    for (fields.items, projections) |id, *projection| projection.* = transfer.parameterProjection(b.module, &schema, id) orelse return b.fail(.unsupported_state, header.call);
    var prefix = try transfer.analyzePrefixes(b.allocator, b.module, b.owner, &.{.{ .block = header.entry, .before = b.f.terminatorOf(header.entry), .address = state_address, .projections = projections }});
    defer prefix.deinit();
    if (prefix.outcome != .points) return b.fail(.unknown_initial, state_address);
    var initial_evaluation = try evaluate(b, &prefix, &.{}, state_address);
    defer initial_evaluation.deinit();
    var origins: transfer.Query = .{ .gpa = b.allocator, .report = &prefix, .preserve_prefix_scalar_calls = true };
    defer origins.deinit();
    const initials = try b.allocator.alloc(Initial, fields.items.len);
    for (fields.items, prefix.points[0].fields, projections, initials) |id, field, projection, *initial| {
        const input: transfer.View = .{ .node = field.value };
        const value = try initial_evaluation.value(input);
        initial.* = .{
            .location = id,
            .projection = projection,
            .value = if (value) |interval| constant: {
                if (interval.min != interval.max) return b.fail(.unknown_initial, state_address);
                break :constant .{ .constant = interval.min };
            } else runtime: {
                const view = try initial_evaluation.query.resolveView(input);
                const node = prefix.nodes[@intFromEnum(view.node)];
                if (view.context == .root and node.ty == .u64 and node.value == .parameter and node.value.parameter.function == b.owner)
                    break :runtime .{ .runtime = .{ .parameter = node.value.parameter.local } };

                // Use the original scalar result, not a new evaluation of the
                // expression or the contents of a slot it may have read.
                const origin = try origins.resolveView(input);
                if (origin.context != .root) return b.fail(.unknown_initial, state_address);
                const original = prefix.nodes[@intFromEnum(origin.node)];
                const site = prefix.prefix_scalar_calls.get(origin.node) orelse
                    (if (original.value == .scalar) original.value.scalar.site else return b.fail(.unknown_initial, state_address));
                const instruction = site.instruction;
                if (site.function != b.owner or b.block_of[instruction.index()] != header.entry or
                    b.f.typeOf(instruction) != .u64 or b.f.resultRoleOf(instruction) != .value)
                    return b.fail(.unknown_initial, state_address);
                break :runtime .{ .runtime = .{ .preheader_value = instruction } };
            },
        };
    }
    var numerical_refusal: ?Refusal = null;
    for (initials, 0..) |cursor, cursor_index| {
        if (schema.locations[@intFromEnum(cursor.location)].ty != .u64) continue;
        for (initials, 0..) |bound, bound_index| {
            if (cursor_index == bound_index or schema.locations[@intFromEnum(bound.location)].ty != .u64) continue;
            b.report.stats.candidates += 1;
            const proved = proveCandidate(b, &schema, initials, cursor_index, bound_index, header) catch |err| switch (err) {
                error.Refused => {
                    if (b.report.outcome.refused.reason == .unproved_check and numerical_refusal == null) numerical_refusal = b.report.outcome.refused;
                    continue;
                },
                error.OutOfMemory => return error.OutOfMemory,
            };
            var control_ids: std.ArrayList(mir.InstId) = .empty;
            for (b.control, 0..) |accounted, ordinal| if (accounted) try control_ids.append(b.retained, .at(@intCast(ordinal)));
            const path = try b.retained.dupe(transfer.Projection, cursor.projection.path);
            b.report.outcome = .{ .accepted = .{ .preheader = header.entry, .header = b.request.header, .latch = b.request.latch, .exit = header.exit, .first = proved.first, .limit = proved.limit, .runtime_max = proved.runtime_max, .next = header.call, .payload = header.payload, .payloads = header.payloads, .state = .{ .local = state, .root_type = cursor.projection.root_type, .offset = schema.locations[@intFromEnum(cursor.location)].byte_offset, .ty = .u64, .path = path }, .control = try control_ids.toOwnedSlice(b.retained), .checked = proved.checked } };
            return;
        }
    }
    if (numerical_refusal) |refusal| b.report.outcome = .{ .refused = refusal };
    if (b.report.stats.candidates == 0) return b.fail(.unknown_transition, header.call);
    return error.Refused;
}
