//! Guarded relations between a checked scalar body's incoming storage, final
//! storage and returned value. Scalar operations continue to name actual MIR
//! instructions; these tables add memory versions and call/branch relations.
//! They do not prove a loop recurrence, independence, or vector legality.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const TypeId = @import("../sema/types.zig").TypeId;
const control_flow = @import("../mir/control_flow.zig");
const local_values = @import("../mir/local_values.zig");

pub const NodeId = enum(u32) { _ };
pub const GuardId = enum(u32) { _ };
pub const LocationId = enum(u32) { _ };
pub const SummaryId = enum(u32) { _ };
pub const CallId = enum(u32) { _ };
pub const ContextId = enum(u32) { root = 0, _ };
pub const View = struct { node: NodeId, context: ContextId = .root };
pub const Assumption = struct { site: Site, context: ContextId = .root, taking_true: bool };
pub const Truth = enum { yes, no, unknown };

pub const Site = struct { function: mir.FunctionId, instruction: mir.InstId };
pub const CallSite = struct { site: Site, target: mir.FunctionId };
/// The referenced body is resolved from this actual call, never from a name.
pub const Request = struct {
    caller: mir.FunctionId,
    call: mir.InstId,
    /// Additional finite result paths needed by the caller's actual state
    /// schema. Input views are borrowed only for analyze's duration.
    result_projections: []const ResultProjection = &.{},
};

/// A constant, typed projection. Dynamic addresses require a separate proof.
/// Part/Variant identities preserve distinctions that byte offsets erase.
pub const Projection = struct {
    part: mir.Inst.Part,
    variant: mir.Inst.Variant,
    offset: u32,
    ty: TypeId,
};
pub const ResultProjection = struct { root_type: TypeId, path: []const Projection };
pub const PrefixRequest = struct {
    block: mir.BlockId,
    before: mir.InstId,
    address: mir.InstId,
    projections: []const ResultProjection,
};
pub const Point = struct {
    before: Site,
    root: LocationId,
    /// Same order as this point's requested projection domain. Locations
    /// describe actual caller storage; values use the shared relation graph.
    fields: []const FieldValue,
};
pub const Location = struct {
    function: mir.FunctionId,
    root: union(enum) { parameter: mir.LocalId, local: mir.LocalId, result, call_result: mir.InstId },
    projections: []const Projection,
    ty: TypeId,
    byte_offset: u32 = 0,
};
pub const Incoming = struct { predecessor: mir.BlockId, guard: GuardId, value: NodeId };
pub const Node = struct {
    ty: TypeId,
    value: union(enum) {
        parameter: struct { function: mir.FunctionId, local: mir.LocalId },
        initial: LocationId,
        boundary: struct { site: Site, location: LocationId },
        /// Not a scalar value: an inactive payload or uninitialised local has
        /// no value to substitute. Consumers must establish its active guard.
        uninitialized: LocationId,
        /// The operation/type/check semantics belong to the referenced MIR.
        scalar: struct { site: Site, operands: []const NodeId },
        /// Shared predecessor relations, rather than enumerated path words.
        join: struct { function: mir.FunctionId, block: mir.BlockId, incoming: []const Incoming },
        call_output: struct { call: CallId, value: NodeId },
        alternatives: []const GuardedValue,
    },
};
pub const Guard = union(enum) {
    always,
    never,
    branch: struct { site: Site, condition: NodeId, taking_true: bool },
    all: []const GuardId,
    any: []const GuardId,
    call: struct { call: CallId, guard: GuardId },
};
pub const GuardedValue = struct { guard: GuardId, value: NodeId };
pub const Binding = struct { input: NodeId, value: NodeId };
pub const Call = struct { provenance: CallSite, summary: SummaryId, bindings: []const Binding, guard: GuardId };
pub const FieldValue = struct { location: LocationId, value: NodeId };
pub const Returned = struct {
    site: Site,
    guard: GuardId,
    scalar: ?NodeId = null,
    /// Typed tag/payload projections for an aggregate result.
    result_fields: []const FieldValue = &.{},
    /// Final values for the queried incoming storage projections, including
    /// unchanged inputs. An absent projection is not an unknown write licence.
    state_fields: []const FieldValue = &.{},
};
pub const Obligation = struct { site: Site, guard: GuardId, value: NodeId };
pub const Summary = struct {
    function: mir.FunctionId,
    inputs: []const NodeId,
    returns: []const Returned,
    /// Checks are retained under their execution guards, never assumed safe.
    obligations: []const Obligation,
    calls: []const CallId,
    /// Actual incoming-storage write ranges, including whole copies whose
    /// scalar projection values are not in this summary's queried domain.
    /// An absent scalar value relation is never evidence of no write.
    writes: []const LocationId = &.{},
};
pub const Reason = enum {
    invalid_call,
    invalid_projection,
    opaque_call,
    recursive_call,
    cyclic_control_flow,
    dynamic_address,
    unresolved_alias,
    missing_definition,
    unsupported_operation,
};
pub const Refusal = struct { reason: Reason, site: Site, call_chain: []const CallSite = &.{} };
pub const Stats = struct {
    functions: usize = 0,
    instructions: usize = 0,
    locations: usize = 0,
    reaching_queries: usize = 0,
    predecessor_visits: usize = 0,
    memory_queries: usize = 0,
    memory_version_visits: usize = 0,
    nodes: usize = 0,
    edges: usize = 0,
};
pub const Report = struct {
    outcome: union(enum) { accepted: SummaryId, points, refused: Refusal },
    root_call: ?CallSite = null,
    summaries: []const Summary = &.{},
    locations: []const Location = &.{},
    nodes: []const Node = &.{},
    guards: []const Guard = &.{},
    calls: []const Call = &.{},
    points: []const Point = &.{},
    /// Scalar call results emitted by the prefix's own function. Their
    /// symbolic return facts can simplify independently of this identity.
    prefix_scalar_calls: std.AutoHashMapUnmanaged(NodeId, Site) = .empty,
    stats: Stats = .{},
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Report) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// Export a typed incoming-storage path already retained from checked MIR.
/// The returned view borrows source, and both inputs must have the same Module
/// owner. Active-variant payloads need additional availability evidence.
pub fn parameterProjection(module: *const mir.Module, source: *const Report, id: LocationId) ?ResultProjection {
    if (source.outcome != .accepted or @intFromEnum(source.outcome.accepted) >= source.summaries.len or @intFromEnum(id) >= source.locations.len) return null;
    const location_value = source.locations[@intFromEnum(id)];
    if (location_value.root != .parameter or location_value.function != source.summaries[@intFromEnum(source.outcome.accepted)].function or
        location_value.function == .none or location_value.function.index() >= module.functions.len or location_value.projections.len == 0) return null;
    const body = module.functionOf(location_value.function);
    if (location_value.root.parameter.index() >= body.param_count) return null;
    for (location_value.projections) |projection| if (projection.variant != .none) return null;
    return .{ .root_type = body.locals[location_value.root.parameter.index()], .path = location_value.projections };
}

/// Program-point facts, not a summary claiming that a cyclic caller returns.
/// Only demanded memory routes materialize calls; unqueried effects remain
/// barriers rather than requiring a summary of an unrelated cyclic producer.
pub fn analyzePrefixes(gpa: std.mem.Allocator, module: *const mir.Module, function: mir.FunctionId, requests: []const PrefixRequest) std.mem.Allocator.Error!Report {
    const site: Site = .{ .function = function, .instruction = if (requests.len == 0) .none else requests[0].before };
    var report: Report = .{
        .outcome = .{ .refused = .{ .site = site, .reason = .invalid_call } },
        .arena = std.heap.ArenaAllocator.init(gpa),
    };
    if (function == .none or function.index() >= module.functions.len or module.external[function.index()]) return report;
    errdefer report.deinit();
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    var engine: Engine = .{ .module = module, .gpa = report.arena.allocator(), .scratch = scratch.allocator(), .result_function = .none, .result_projections = &.{} };
    const points = engine.prefixPoints(function, requests) catch |err| switch (err) {
        error.Refused => {
            report.outcome = .{ .refused = engine.failure.? };
            return report;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };
    report.points = points;
    report.outcome = .points;
    try engine.publish(&report);
    return report;
}

/// Read-only relational queries. Assumptions are supplied proof inputs, never
/// evidence that a source loop satisfies them. Scalar operations remain MIR.
/// Values/guards are memoized by the actual queried binding context; callee
/// DAGs are shared rather than cloned into their callers.
pub const Query = struct {
    gpa: std.mem.Allocator,
    report: *const Report,
    assumptions: []const Assumption = &.{},
    // A prefix origin query follows transfers but stops at the caller's SSA
    // result. Ordinary value queries continue into the callee's summary.
    preserve_prefix_scalar_calls: bool = false,
    contexts: std.ArrayList(Context) = .empty,
    context_index: std.AutoHashMapUnmanaged(Context, ContextId) = .empty,
    values: std.AutoHashMapUnmanaged(View, View) = .empty,
    guards: std.AutoHashMapUnmanaged(GuardKey, Truth) = .empty,
    assumed: std.AutoHashMapUnmanaged(AssumptionKey, Truth) = .empty,
    stats: QueryStats = .{},
    const Context = struct { parent: ContextId, call: CallId };
    const GuardKey = struct { guard: GuardId, context: ContextId };
    const AssumptionKey = struct { site: Site, context: ContextId };
    pub const QueryStats = struct {
        value_queries: usize = 0,
        guard_queries: usize = 0,
        binding_steps: usize = 0,
        contexts: usize = 0,
    };

    pub fn init(gpa: std.mem.Allocator, report: *const Report, assumptions: []const Assumption) std.mem.Allocator.Error!Query {
        var query: Query = .{ .gpa = gpa, .report = report };
        errdefer query.deinit();
        query.assumptions = try gpa.dupe(Assumption, assumptions);
        for (assumptions) |assumption| {
            const entry = try query.assumed.getOrPut(gpa, .{ .site = assumption.site, .context = assumption.context });
            const truth: Truth = if (assumption.taking_true) .yes else .no;
            if (!entry.found_existing) entry.value_ptr.* = truth else if (entry.value_ptr.* != truth) entry.value_ptr.* = .unknown;
        }
        return query;
    }
    pub fn deinit(self: *Query) void {
        self.gpa.free(self.assumptions);
        self.contexts.deinit(self.gpa);
        self.context_index.deinit(self.gpa);
        self.values.deinit(self.gpa);
        self.guards.deinit(self.gpa);
        self.assumed.deinit(self.gpa);
        self.* = undefined;
    }
    /// Call identity and parent binding context together distinguish two uses
    /// of the same generic callee. No function/body spelling participates.
    pub fn callContext(self: *Query, parent: ContextId, id: CallId) std.mem.Allocator.Error!ContextId {
        const key: Context = .{ .parent = parent, .call = id };
        if (self.context_index.get(key)) |known| return known;
        const context: ContextId = @enumFromInt(self.contexts.items.len + 1);
        try self.contexts.append(self.gpa, key);
        try self.context_index.put(self.gpa, key, context);
        self.stats.contexts += 1;
        return context;
    }
    pub fn resolve(self: *Query, node: NodeId) std.mem.Allocator.Error!View {
        return self.resolveView(.{ .node = node });
    }
    fn binding(self: *Query, context: Context, input: NodeId) ?NodeId {
        const bindings = self.report.calls[@intFromEnum(context.call)].bindings;
        // Inputs are retained in monotonically allocated NodeId order by the
        // producer. A query is an index lookup, not a scan of callee fields.
        var lo: usize = 0;
        var hi = bindings.len;
        while (lo < hi) {
            self.stats.binding_steps += 1;
            const mid = lo + (hi - lo) / 2;
            if (@intFromEnum(bindings[mid].input) < @intFromEnum(input)) lo = mid + 1 else hi = mid;
        }
        return if (lo < bindings.len and bindings[lo].input == input) bindings[lo].value else null;
    }
    pub fn resolveView(self: *Query, view: View) std.mem.Allocator.Error!View {
        if (self.preserve_prefix_scalar_calls and view.context == .root and self.report.prefix_scalar_calls.contains(view.node))
            return view;
        if (self.values.get(view)) |known| return known;
        self.stats.value_queries += 1;
        const node = self.report.nodes[@intFromEnum(view.node)];
        const resolved = switch (node.value) {
            .parameter, .initial => input: {
                if (view.context == .root) break :input view;
                const context = self.contexts.items[@intFromEnum(view.context) - 1];
                const bound = self.binding(context, view.node) orelse break :input view;
                break :input try self.resolveView(.{ .node = bound, .context = context.parent });
            },
            .scalar, .uninitialized, .boundary => view,
            .call_output => |output| try self.resolveView(.{ .node = output.value, .context = try self.callContext(view.context, output.call) }),
            .join => |joined| join: {
                var selected: ?View = null;
                for (joined.incoming) |incoming| {
                    if (try self.guardTruth(incoming.guard, view.context) == .no) continue;
                    const candidate = try self.resolveView(.{ .node = incoming.value, .context = view.context });
                    if (selected) |prior| {
                        if (!std.meta.eql(prior, candidate)) break :join view;
                    } else selected = candidate;
                }
                break :join selected orelse view;
            },
            .alternatives => |alternatives| joined: {
                var selected: ?View = null;
                for (alternatives) |alternative| {
                    if (try self.guardTruth(alternative.guard, view.context) == .no) continue;
                    const candidate = try self.resolveView(.{ .node = alternative.value, .context = view.context });
                    if (selected) |prior| {
                        if (!std.meta.eql(prior, candidate)) break :joined view;
                    } else selected = candidate;
                }
                break :joined selected orelse view;
            },
        };
        try self.values.put(self.gpa, view, resolved);
        return resolved;
    }
    pub fn operand(self: *Query, view: View, index: usize) std.mem.Allocator.Error!?View {
        const resolved = try self.resolveView(view);
        const node = self.report.nodes[@intFromEnum(resolved.node)];
        if (node.value != .scalar or index >= node.value.scalar.operands.len) return null;
        return try self.resolveView(.{ .node = node.value.scalar.operands[index], .context = resolved.context });
    }
    pub fn guardTruth(self: *Query, guard: GuardId, context: ContextId) std.mem.Allocator.Error!Truth {
        const key: GuardKey = .{ .guard = guard, .context = context };
        if (self.guards.get(key)) |known| return known;
        self.stats.guard_queries += 1;
        const truth: Truth = switch (self.report.guards[@intFromEnum(guard)]) {
            .always => .yes,
            .never => .no,
            .branch => |branch| branch: {
                const assumed = self.assumed.get(.{ .site = branch.site, .context = context }) orelse break :branch .unknown;
                break :branch if (branch.taking_true) assumed else switch (assumed) {
                    .yes => .no,
                    .no => .yes,
                    .unknown => .unknown,
                };
            },
            .all => |parts| all: {
                var answer: Truth = .yes;
                for (parts) |part| switch (try self.guardTruth(part, context)) {
                    .no => break :all .no,
                    .unknown => answer = .unknown,
                    .yes => {},
                };
                break :all answer;
            },
            .any => |parts| any: {
                var answer: Truth = .no;
                for (parts) |part| switch (try self.guardTruth(part, context)) {
                    .yes => break :any .yes,
                    .unknown => answer = .unknown,
                    .no => {},
                };
                break :any answer;
            },
            .call => |called| try self.guardTruth(called.guard, try self.callContext(context, called.call)),
        };
        try self.guards.put(self.gpa, key, truth);
        return truth;
    }
};
/// Consumes verified MIR. Scalar slot snapshots and reachable CFG facts have
/// shared owners; this producer adds persistent memory versions and guarded
/// call/return relations. It does not interpret exposed memory as a named slot.
pub fn analyze(gpa: std.mem.Allocator, module: *const mir.Module, request: Request) std.mem.Allocator.Error!Report {
    const site: Site = .{ .function = request.caller, .instruction = request.call };
    var report: Report = .{
        .outcome = .{ .refused = .{ .reason = .invalid_call, .site = site } },
        .arena = std.heap.ArenaAllocator.init(gpa),
    };
    if (request.caller == .none or request.caller.index() >= module.functions.len) return report;
    const body = module.functionOf(request.caller);
    if (request.call == .none or request.call.index() >= body.insts.len or body.tagOf(request.call) != .call) return report;
    const target = body.callOf(request.call).func;
    if (target == .none or target.index() >= module.functions.len) return report;
    report.root_call = .{ .site = site, .target = target };
    errdefer report.deinit();
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    var engine: Engine = .{ .module = module, .gpa = report.arena.allocator(), .scratch = scratch.allocator(), .result_function = target, .result_projections = request.result_projections };
    const root = engine.run(target) catch |err| switch (err) {
        error.Refused => {
            report.outcome = .{ .refused = engine.failure.? };
            return report;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };
    report.outcome = .{ .accepted = root };
    try engine.publish(&report);
    return report;
}

/// Shared typed storage identity used by producers and proof consumers.
pub fn sameLocation(module: *const mir.Module, report: *const Report, a: LocationId, b: LocationId) bool {
    return sameLocationIn(module, report.locations, a, b);
}

fn sameLocationIn(module: *const mir.Module, locations: []const Location, a: LocationId, b: LocationId) bool {
    const x = locations[@intFromEnum(a)];
    const y = locations[@intFromEnum(b)];
    if (x.function != y.function or !std.meta.eql(x.root, y.root) or x.byte_offset != y.byte_offset or x.ty != y.ty) return false;
    // Constructors may address a primitive field by its verified byte
    // offset, while a later accessor also carries its named Part. Both
    // read the same positive storage range when no variant makes either
    // route conditional. Keep the original paths in the retained facts;
    // aggregate and zero-sized identities still require exact paths.
    if ((x.ty == .bool_ or x.ty.integerInfo() != null or x.ty.isFloat()) and module.layoutOf(x.ty).size != 0) {
        var unconditional = true;
        for (x.projections) |projection| if (projection.variant != .none) {
            unconditional = false;
            break;
        };
        for (y.projections) |projection| if (projection.variant != .none) {
            unconditional = false;
            break;
        };
        if (unconditional) return true;
    }
    if (x.projections.len != y.projections.len) return false;
    for (x.projections, y.projections) |left, right| if (!std.meta.eql(left, right)) return false;
    return true;
}

const Error = std.mem.Allocator.Error || error{Refused};
const ProjectionContext = struct {
    pub fn hash(_: @This(), projection: ResultProjection) u64 {
        var hasher = std.hash.Wyhash.init(@intFromEnum(projection.root_type));
        for (projection.path) |part| {
            std.hash.autoHash(&hasher, part.part);
            std.hash.autoHash(&hasher, part.variant);
            std.hash.autoHash(&hasher, part.offset);
            std.hash.autoHash(&hasher, part.ty);
        }
        return hasher.final();
    }
    pub fn eql(_: @This(), a: ResultProjection, b: ResultProjection) bool {
        if (a.root_type != b.root_type or a.path.len != b.path.len) return false;
        for (a.path, b.path) |left, right| if (!std.meta.eql(left, right)) return false;
        return true;
    }
};
const Root = struct { function: mir.FunctionId, kind: enum { parameter, local, result, call_result }, index: u32 };
const LocationKey = struct { root: Root, offset: u32, ty: TypeId, parent: ?LocationId, part: mir.Inst.Part, variant: mir.Inst.Variant };
const MemoryId = enum(u32) { _ };
const MemoryIncoming = struct { block: mir.BlockId, guard: GuardId, memory: MemoryId };
const Memory = union(enum) {
    entry,
    boundary: Site,
    pending_store: struct { prior: MemoryId, instruction: mir.InstId },
    pending_copy: struct { prior: MemoryId, instruction: mir.InstId },
    pending_call: struct { prior: MemoryId, instruction: mir.InstId },
    join: struct { block: mir.BlockId, incoming: []const MemoryIncoming },
    store: struct { prior: MemoryId, location: LocationId, value: NodeId },
    copy: struct { prior: MemoryId, destination: LocationId, source: LocationId, extent: u32 },
    call: struct { prior: MemoryId, call: CallId },
};
const MemoryKey = struct { memory: MemoryId, location: LocationId };
const Prepared = struct {
    function: mir.FunctionId,
    flow: control_flow.Facts,
    snapshots: local_values.Snapshot,
    summary: ?SummaryId,
    calls: []const CallSite,
    active: bool = true,
};
const Engine = struct {
    module: *const mir.Module,
    gpa: std.mem.Allocator,
    scratch: std.mem.Allocator,
    result_function: mir.FunctionId,
    result_projections: []const ResultProjection,
    summaries: std.ArrayList(Summary) = .empty,
    locations: std.ArrayList(Location) = .empty,
    nodes: std.ArrayList(Node) = .empty,
    guards: std.ArrayList(Guard) = .empty,
    calls: std.ArrayList(Call) = .empty,
    prefix_scalar_calls: std.AutoHashMapUnmanaged(NodeId, Site) = .empty,
    location_index: std.AutoHashMapUnmanaged(LocationKey, LocationId) = .empty,
    functions: std.AutoHashMapUnmanaged(mir.FunctionId, *Prepared) = .empty,
    failure: ?Refusal = null,
    stats: Stats = .{},

    fn publish(self: *Engine, report: *Report) std.mem.Allocator.Error!void {
        report.summaries = try self.summaries.toOwnedSlice(self.gpa);
        report.locations = try self.locations.toOwnedSlice(self.gpa);
        report.nodes = try self.nodes.toOwnedSlice(self.gpa);
        report.guards = try self.guards.toOwnedSlice(self.gpa);
        report.calls = try self.calls.toOwnedSlice(self.gpa);
        report.prefix_scalar_calls = self.prefix_scalar_calls;
        report.stats = self.stats;
    }
    fn prefixPoints(self: *Engine, function: mir.FunctionId, requests: []const PrefixRequest) Error![]const Point {
        var body = try Body.initPrefix(self, function, requests);
        const points = try self.gpa.alloc(Point, requests.len);
        for (requests, points) |request, *point| {
            const memory = try body.collectPrefix(request);
            const root = try body.address(request.address);
            const fields = try self.gpa.alloc(FieldValue, request.projections.len);
            for (request.projections, fields) |projection, *field| {
                const location_value = try body.project(root, projection);
                field.* = .{ .location = location_value, .value = try body.read(memory, location_value) };
            }
            point.* = .{ .before = .{ .function = function, .instruction = request.before }, .root = root, .fields = fields };
        }
        return points;
    }

    fn reject(self: *Engine, site: Site, reason: Reason) error{Refused} {
        self.failure = .{ .site = site, .reason = reason };
        return error.Refused;
    }
    fn node(self: *Engine, ty: TypeId, value: @FieldType(Node, "value")) Error!NodeId {
        const id: NodeId = @enumFromInt(self.nodes.items.len);
        try self.nodes.append(self.gpa, .{ .ty = ty, .value = value });
        self.stats.nodes += 1;
        return id;
    }
    fn guard(self: *Engine, value: Guard) Error!GuardId {
        const id: GuardId = @enumFromInt(self.guards.items.len);
        try self.guards.append(self.gpa, value);
        return id;
    }
    fn location(self: *Engine, key: LocationKey) Error!LocationId {
        if (self.location_index.get(key)) |id| return id;
        var projections: []const Projection = &.{};
        if (key.parent) |parent| {
            const before = self.locations.items[@intFromEnum(parent)].projections;
            const held = try self.gpa.alloc(Projection, before.len + 1);
            @memcpy(held[0..before.len], before);
            held[before.len] = .{ .part = key.part, .variant = key.variant, .offset = key.offset - self.locations.items[@intFromEnum(parent)].byte_offset, .ty = key.ty };
            projections = held;
        }
        const id: LocationId = @enumFromInt(self.locations.items.len);
        try self.locations.append(self.gpa, .{
            .function = key.root.function,
            .root = switch (key.root.kind) {
                .parameter => .{ .parameter = .at(key.root.index) },
                .local => .{ .local = .at(key.root.index) },
                .result => .result,
                .call_result => .{ .call_result = .at(key.root.index) },
            },
            .projections = projections,
            .ty = key.ty,
            .byte_offset = key.offset,
        });
        try self.location_index.put(self.scratch, key, id);
        self.stats.locations += 1;
        return id;
    }
    fn rootOf(self: *const Engine, location_id: LocationId) Root {
        const loc = self.locations.items[@intFromEnum(location_id)];
        return .{ .function = loc.function, .kind = switch (loc.root) {
            .parameter => .parameter,
            .local => .local,
            .result => .result,
            .call_result => .call_result,
        }, .index = switch (loc.root) {
            .parameter, .local => |id| id.index(),
            .result => 0,
            .call_result => |id| id.index(),
        } };
    }
    fn extent(self: *const Engine, id: LocationId) u32 {
        return self.module.layoutOf(self.locations.items[@intFromEnum(id)].ty).size;
    }
    fn sameRoot(self: *const Engine, a: LocationId, b: LocationId) bool {
        return std.meta.eql(self.rootOf(a), self.rootOf(b));
    }
    fn overlaps(self: *const Engine, a: LocationId, b: LocationId) bool {
        if (!self.sameRoot(a, b)) return false;
        const x = self.locations.items[@intFromEnum(a)].byte_offset;
        const y = self.locations.items[@intFromEnum(b)].byte_offset;
        return @as(u64, x) < @as(u64, y) + self.extent(b) and @as(u64, y) < @as(u64, x) + self.extent(a);
    }
    fn sameField(self: *const Engine, a: LocationId, b: LocationId) bool {
        return sameLocationIn(self.module, self.locations.items, a, b);
    }
    fn rebase(self: *Engine, field: LocationId, from: LocationId, to: LocationId) Error!LocationId {
        const location_value = self.locations.items[@intFromEnum(field)];
        const source = self.locations.items[@intFromEnum(from)];
        const destination = self.locations.items[@intFromEnum(to)];
        if (location_value.byte_offset < source.byte_offset or source.projections.len > location_value.projections.len)
            return self.reject(.{ .function = source.function, .instruction = .none }, .unresolved_alias);
        var at = to;
        for (location_value.projections[source.projections.len..]) |projection| {
            const parent = self.locations.items[@intFromEnum(at)];
            const added = @addWithOverflow(parent.byte_offset, projection.offset);
            if (added[1] != 0) return self.reject(.{ .function = source.function, .instruction = .none }, .dynamic_address);
            const offset = added[0];
            at = try self.location(.{ .root = self.rootOf(to), .offset = offset, .ty = projection.ty, .parent = at, .part = projection.part, .variant = projection.variant });
        }
        if (self.locations.items[@intFromEnum(at)].byte_offset != destination.byte_offset + location_value.byte_offset - source.byte_offset or
            self.locations.items[@intFromEnum(at)].ty != location_value.ty)
            return self.reject(.{ .function = source.function, .instruction = .none }, .unresolved_alias);
        return at;
    }
    fn prepare(self: *Engine, function: mir.FunctionId) Error!*Prepared {
        const f = self.module.functionOf(function);
        const site: Site = .{ .function = function, .instruction = .none };
        if (self.module.external[function.index()]) return self.reject(site, .opaque_call);
        const flow = try control_flow.analyze(self.scratch, f);
        if (!flow.acyclic()) return self.reject(.{ .function = function, .instruction = f.terminatorOf(flow.cycle_edge.?.from) }, .cyclic_control_flow);
        const snapshots = switch (try local_values.analyze(self.scratch, self.scratch, f, &flow)) {
            .accepted => |answer| answer,
            .refused => |failure| return self.reject(.{ .function = function, .instruction = failure.instruction }, switch (failure.reason) {
                .cyclic_control_flow => .cyclic_control_flow,
                .missing_definition => .missing_definition,
            }),
        };
        var calls: std.ArrayList(CallSite) = .empty;
        for (flow.reversePostorder()) |block| for (f.instsOf(block)) |instruction| switch (f.tagOf(instruction)) {
            .call => try calls.append(self.scratch, .{ .site = .{ .function = function, .instruction = instruction }, .target = f.callOf(instruction).func }),
            .call_indirect, .call_indirect_noreturn => return self.reject(.{ .function = function, .instruction = instruction }, .opaque_call),
            else => {},
        };
        const prepared = try self.scratch.create(Prepared);
        const summary: SummaryId = @enumFromInt(self.summaries.items.len);
        try self.summaries.append(self.gpa, .{ .function = function, .inputs = &.{}, .returns = &.{}, .obligations = &.{}, .calls = &.{} });
        prepared.* = .{ .function = function, .flow = flow, .snapshots = snapshots, .summary = summary, .calls = try calls.toOwnedSlice(self.scratch) };
        try self.functions.put(self.scratch, function, prepared);
        return prepared;
    }
    fn run(self: *Engine, root: mir.FunctionId) Error!SummaryId {
        if (self.functions.get(root)) |known| {
            if (known.active) return self.reject(.{ .function = root, .instruction = .none }, .recursive_call);
            return known.summary.?;
        }
        const Frame = struct { prepared: *Prepared, next: usize = 0 };
        var stack: std.ArrayList(Frame) = .empty;
        const first = try self.prepare(root);
        try stack.append(self.scratch, .{ .prepared = first });
        while (stack.items.len != 0) {
            const top = &stack.items[stack.items.len - 1];
            var dependency: ?mir.FunctionId = null;
            while (top.next < top.prepared.calls.len) {
                const invoked = top.prepared.calls[top.next];
                top.next += 1;
                dependency = invoked.target;
                if (self.functions.get(dependency.?)) |prior| {
                    if (prior.active) return self.reject(invoked.site, .recursive_call);
                    dependency = null;
                    continue;
                }
                break;
            }
            if (dependency) |callee| {
                const prepared = try self.prepare(callee);
                try stack.append(self.scratch, .{ .prepared = prepared });
                continue;
            }
            var body = try Body.init(self, top.prepared);
            try body.build();
            top.prepared.active = false;
            self.stats.functions += 1;
            _ = stack.pop();
        }
        return first.summary.?;
    }
};

const Body = struct {
    engine: *Engine,
    prepared: *Prepared,
    f: *const mir.Mir,
    values: []?NodeId,
    addresses: []?LocationId,
    call_ids: []?CallId,
    before: []MemoryId,
    block_memory: []?MemoryId,
    block_guards: []?GuardId,
    memories: std.ArrayList(Memory) = .empty,
    memory_answers: std.AutoHashMapUnmanaged(MemoryKey, NodeId) = .empty,
    initial_values: std.AutoHashMapUnmanaged(LocationId, NodeId) = .empty,
    parameter_values: std.AutoHashMapUnmanaged(mir.LocalId, NodeId) = .empty,
    named_joins: std.AutoHashMapUnmanaged(local_values.JoinId, NodeId) = .empty,
    fields_cache: std.AutoHashMapUnmanaged(MemoryKey, []const LocationId) = .empty,
    input_ids: std.ArrayList(NodeId) = .empty,
    parameter_fields: std.AutoHashMapUnmanaged(LocationId, void) = .empty,
    written_fields: std.AutoHashMapUnmanaged(LocationId, void) = .empty,
    obligations: std.ArrayList(Obligation) = .empty,
    calls: std.ArrayList(CallId) = .empty,
    return_points: std.ArrayList(ReturnPoint) = .empty,
    prefix: bool = false,
    prefix_requests: []const PrefixRequest = &.{},
    prefix_loads: ?[]?local_values.SourceValue = null,
    prefix_memory_loads: ?[]bool = null,
    prefix_definitions: ?local_values.BlockDefinitions = null,
    prefix_exposed: []const bool = &.{},
    prefix_parameter_written: []const bool = &.{},
    prefix_domains: std.AutoHashMapUnmanaged(TypeId, std.ArrayList(ResultProjection)) = .empty,
    prefix_seen: std.AutoHashMapUnmanaged(mir.InstId, void) = .empty,
    const ReturnPoint = struct { site: Site, guard: GuardId, memory: MemoryId, scalar: ?NodeId = null, address: ?LocationId = null };

    fn init(engine: *Engine, prepared: *Prepared) Error!Body {
        const f = engine.module.functionOf(prepared.function);
        const values = try engine.scratch.alloc(?NodeId, f.insts.len);
        const addresses = try engine.scratch.alloc(?LocationId, f.insts.len);
        const call_ids = try engine.scratch.alloc(?CallId, f.insts.len);
        const before = try engine.scratch.alloc(MemoryId, f.insts.len);
        const block_memory = try engine.scratch.alloc(?MemoryId, f.blocks.len);
        const block_guards = try engine.scratch.alloc(?GuardId, f.blocks.len);
        @memset(values, null);
        @memset(addresses, null);
        @memset(call_ids, null);
        @memset(before, @enumFromInt(0));
        @memset(block_memory, null);
        @memset(block_guards, null);
        var body: Body = .{ .engine = engine, .prepared = prepared, .f = f, .values = values, .addresses = addresses, .call_ids = call_ids, .before = before, .block_memory = block_memory, .block_guards = block_guards };
        try body.memories.append(engine.scratch, .entry);
        return body;
    }
    fn site(self: *const Body, instruction: mir.InstId) Site {
        return .{ .function = self.prepared.function, .instruction = instruction };
    }
    fn rootLocation(self: *Body, kind: @FieldType(Root, "kind"), index: u32, ty: TypeId) Error!LocationId {
        return self.engine.location(.{ .root = .{ .function = self.prepared.function, .kind = kind, .index = index }, .offset = 0, .ty = ty, .parent = null, .part = .none, .variant = .none });
    }
    fn address(self: *Body, instruction: mir.InstId) Error!LocationId {
        if (self.addresses[instruction.index()]) |known| return known;
        const location_value = switch (self.f.tagOf(instruction)) {
            .addr_of => address: {
                const local = self.f.localOf(instruction);
                // A by-value aggregate parameter already contains its incoming
                // value at entry. Its address is not uninitialised private
                // storage merely because its slot owns bytes, rather than a
                // managed pointer to a caller's place.
                const incoming = local.index() < self.f.param_count and self.f.slotRoleOf(local) == .value and self.engine.module.layoutOf(self.f.locals[local.index()]).isAggregate();
                break :address try self.rootLocation(if (incoming) .parameter else .local, local.index(), self.f.typeOf(instruction));
            },
            .load => load: {
                const local = self.f.localOf(instruction);
                if (self.f.slotRoleOf(local) != .managed_address) return self.engine.reject(self.site(instruction), .unsupported_operation);
                switch (self.prepared.snapshots.loadOf(instruction)) {
                    .known => |source| switch (source) {
                        .parameter => |parameter| break :load try self.rootLocation(.parameter, parameter.index(), self.f.typeOf(instruction)),
                        .instruction => |source_instruction| break :load try self.address(source_instruction),
                        .join => return self.engine.reject(self.site(instruction), .unresolved_alias),
                    },
                    else => return self.engine.reject(self.site(instruction), .unresolved_alias),
                }
            },
            .field_addr => field: {
                const selected = self.f.fieldAddrOf(instruction);
                const base = try self.address(selected.base);
                if (self.f.tagOf(selected.offset) != .constant) return self.engine.reject(self.site(instruction), .dynamic_address);
                const amount = self.f.constantOf(selected.offset);
                if (amount < 0 or amount > std.math.maxInt(u32)) return self.engine.reject(self.site(instruction), .dynamic_address);
                const parent = self.engine.locations.items[@intFromEnum(base)];
                const added = @addWithOverflow(parent.byte_offset, @as(u32, @intCast(amount)));
                if (added[1] != 0) return self.engine.reject(self.site(instruction), .dynamic_address);
                const offset = added[0];
                break :field try self.engine.location(.{ .root = self.engine.rootOf(base), .offset = offset, .ty = self.f.typeOf(instruction), .parent = base, .part = selected.part, .variant = selected.variant });
            },
            .call => try self.rootLocation(.call_result, instruction.index(), self.f.typeOf(instruction)),
            .check => try self.address(self.f.checkOf(instruction).value),
            else => return self.engine.reject(self.site(instruction), .unsupported_operation),
        };
        self.addresses[instruction.index()] = location_value;
        return location_value;
    }
    fn scalar(self: *Body, instruction: mir.InstId, operands: []const mir.InstId) Error!NodeId {
        const nodes = try self.engine.gpa.alloc(NodeId, operands.len);
        for (operands, nodes) |operand, *node| node.* = try self.value(operand);
        self.engine.stats.edges += nodes.len;
        return self.engine.node(self.f.typeOf(instruction), .{ .scalar = .{ .site = self.site(instruction), .operands = nodes } });
    }
    fn access(self: *Body, base: LocationId, ty: TypeId) Error!LocationId {
        const location_value = self.engine.locations.items[@intFromEnum(base)];
        if (location_value.ty == ty) return base;
        // A tag store/load names the aggregate's base address but accesses
        // only the instruction's scalar type, as ordinary MIR emission does.
        return self.engine.location(.{ .root = self.engine.rootOf(base), .offset = location_value.byte_offset, .ty = ty, .parent = base, .part = .none, .variant = .none });
    }
    fn named(self: *Body, source: local_values.SourceValue) Error!NodeId {
        return switch (source) {
            .parameter => |local| parameter: {
                if (self.parameter_values.get(local)) |known| break :parameter known;
                const node = try self.engine.node(self.f.locals[local.index()], .{ .parameter = .{ .function = self.prepared.function, .local = local } });
                try self.parameter_values.put(self.engine.scratch, local, node);
                try self.input_ids.append(self.engine.gpa, node);
                break :parameter node;
            },
            .instruction => |instruction| self.value(instruction),
            .join => |id| join: {
                if (self.named_joins.get(id)) |known| break :join known;
                const source_join = self.prepared.snapshots.joins[@intFromEnum(id)];
                const sources = self.prepared.snapshots.incoming[source_join.start..source_join.end];
                const incoming = try self.engine.gpa.alloc(Incoming, sources.len);
                for (sources, incoming) |input, *held| held.* = .{ .predecessor = input.predecessor, .guard = try self.edgeGuard(input.predecessor, source_join.block), .value = try self.named(input.value) };
                const node = try self.engine.node(self.f.locals[source_join.local.index()], .{ .join = .{ .function = self.prepared.function, .block = source_join.block, .incoming = incoming } });
                try self.named_joins.put(self.engine.scratch, id, node);
                self.engine.stats.edges += incoming.len;
                break :join node;
            },
        };
    }
    fn value(self: *Body, instruction: mir.InstId) Error!NodeId {
        if (self.values[instruction.index()]) |known| return known;
        const node = switch (self.f.tagOf(instruction)) {
            .constant => try self.scalar(instruction, &.{}),
            .load => switch (self.prepared.snapshots.loadOf(instruction)) {
                .known => |source| try self.named(source),
                .memory => try self.read(self.before[instruction.index()], try self.rootLocation(.local, self.f.localOf(instruction).index(), self.f.typeOf(instruction))),
                else => if (self.prefix) try self.engine.node(self.f.typeOf(instruction), .{ .boundary = .{ .site = self.site(instruction), .location = try self.rootLocation(.local, self.f.localOf(instruction).index(), self.f.typeOf(instruction)) } }) else return self.engine.reject(self.site(instruction), .missing_definition),
            },
            .load_indirect => try self.read(self.before[instruction.index()], try self.access(try self.address(self.f.unaryOf(instruction)), self.f.typeOf(instruction))),
            .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => binary: {
                const operands = self.f.binaryOf(instruction);
                break :binary try self.scalar(instruction, &.{ operands.lhs, operands.rhs });
            },
            .neg, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast => try self.scalar(instruction, &.{self.f.unaryOf(instruction)}),
            .check => try self.scalar(instruction, &.{self.f.checkOf(instruction).value}),
            .call => call: {
                const id = self.call_ids[instruction.index()] orelse if (self.prefix) try self.prefixCall(instruction) else return self.engine.reject(self.site(instruction), .missing_definition);
                const selected = self.engine.calls.items[@intFromEnum(id)];
                const summary = self.engine.summaries.items[@intFromEnum(selected.summary)];
                var alternatives: std.ArrayList(GuardedValue) = .empty;
                for (summary.returns) |returned| if (returned.scalar) |result| {
                    const instantiated = try self.engine.node(self.f.typeOf(instruction), .{ .call_output = .{ .call = id, .value = result } });
                    try alternatives.append(self.engine.gpa, .{ .guard = try self.engine.guard(.{ .call = .{ .call = id, .guard = returned.guard } }), .value = instantiated });
                };
                if (alternatives.items.len == 0) return self.engine.reject(self.site(instruction), .missing_definition);
                const result = try self.engine.node(self.f.typeOf(instruction), .{ .alternatives = try alternatives.toOwnedSlice(self.engine.gpa) });
                if (self.prefix) try self.engine.prefix_scalar_calls.put(self.engine.gpa, result, self.site(instruction));
                break :call result;
            },
            else => return self.engine.reject(self.site(instruction), .unsupported_operation),
        };
        self.values[instruction.index()] = node;
        return node;
    }
    fn edgeGuard(self: *Body, predecessor: mir.BlockId, target: mir.BlockId) Error!GuardId {
        const prior = self.block_guards[predecessor.index()] orelse return self.engine.reject(self.site(.none), .missing_definition);
        const terminal = self.f.terminatorOf(predecessor);
        if (self.f.tagOf(terminal) == .jump) return prior;
        const branch = self.f.branchOf(terminal);
        if (branch.then_block == branch.else_block) return prior;
        const condition = try self.value(branch.cond);
        const edge = try self.engine.guard(.{ .branch = .{ .site = self.site(terminal), .condition = condition, .taking_true = branch.then_block == target } });
        return self.engine.guard(.{ .all = try self.engine.gpa.dupe(GuardId, &.{ prior, edge }) });
    }
    fn memory(self: *Body, version_value: Memory) Error!MemoryId {
        const id: MemoryId = @enumFromInt(self.memories.items.len);
        try self.memories.append(self.engine.scratch, version_value);
        return id;
    }
    fn initial(self: *Body, location_id: LocationId) Error!NodeId {
        if (self.initial_values.get(location_id)) |known| return known;
        const location_value = self.engine.locations.items[@intFromEnum(location_id)];
        const node = if (location_value.root == .parameter)
            try self.engine.node(location_value.ty, .{ .initial = location_id })
        else
            try self.engine.node(location_value.ty, .{ .uninitialized = location_id });
        try self.initial_values.put(self.engine.scratch, location_id, node);
        if (location_value.root == .parameter) {
            try self.input_ids.append(self.engine.gpa, node);
            try self.parameter_fields.put(self.engine.scratch, location_id, {});
        }
        return node;
    }
    fn read(self: *Body, version: MemoryId, location_id: LocationId) Error!NodeId {
        const key: MemoryKey = .{ .memory = version, .location = location_id };
        if (self.memory_answers.get(key)) |known| return known;
        self.engine.stats.memory_queries += 1;
        self.engine.stats.memory_version_visits += 1;
        const target = self.engine.locations.items[@intFromEnum(location_id)];
        const node = switch (self.memories.items[@intFromEnum(version)]) {
            .entry => if (target.root == .call_result) try self.callResult(target.root.call_result, location_id) else try self.initial(location_id),
            .boundary => |at| if (target.root == .call_result and self.prefix) try self.callResult(target.root.call_result, location_id) else try self.engine.node(target.ty, .{ .boundary = .{ .site = at, .location = location_id } }),
            .pending_store => |written| store: {
                const instruction = written.instruction;
                const destination = if (self.f.tagOf(instruction) == .store)
                    try self.rootLocation(.local, self.f.storeOf(instruction).local.index(), self.f.locals[self.f.storeOf(instruction).local.index()])
                else
                    try self.access(try self.address(self.f.binaryOf(instruction).lhs), self.f.typeOf(instruction));
                if (self.engine.sameField(destination, location_id)) {
                    const source = if (self.f.tagOf(instruction) == .store) self.f.storeOf(instruction).value else self.f.binaryOf(instruction).rhs;
                    break :store try self.value(source);
                }
                if (self.engine.overlaps(destination, location_id)) break :store try self.engine.node(target.ty, .{ .boundary = .{ .site = self.site(instruction), .location = location_id } });
                break :store try self.read(written.prior, location_id);
            },
            .pending_copy => |copied| copy: {
                const operands = self.f.binaryOf(copied.instruction);
                const destination_id = try self.address(operands.lhs);
                if (!self.engine.overlaps(destination_id, location_id)) break :copy try self.read(copied.prior, location_id);
                const destination = self.engine.locations.items[@intFromEnum(destination_id)];
                const extent = self.engine.module.layoutOf(self.f.typeOf(copied.instruction)).size;
                if (target.byte_offset < destination.byte_offset or @as(u64, target.byte_offset) + self.engine.extent(location_id) > @as(u64, destination.byte_offset) + extent)
                    return self.engine.reject(self.site(copied.instruction), .unresolved_alias);
                const source = try self.engine.rebase(location_id, destination_id, try self.address(operands.rhs));
                break :copy try self.read(copied.prior, source);
            },
            .pending_call => |called| if (target.root == .call_result and target.root.call_result == called.instruction)
                try self.callResult(called.instruction, location_id)
            else if (self.f.tagOf(called.instruction) == .call)
                try self.afterCall(try self.prefixCall(called.instruction), called.prior, location_id)
            else
                try self.engine.node(target.ty, .{ .boundary = .{ .site = self.site(called.instruction), .location = location_id } }),
            .store => |written| if (self.engine.sameField(written.location, location_id)) written.value else if (self.engine.overlaps(written.location, location_id))
                try self.engine.node(target.ty, .{ .uninitialized = location_id })
            else
                try self.read(written.prior, location_id),
            .copy => |copied| copy: {
                if (!self.engine.overlaps(copied.destination, location_id)) break :copy try self.read(copied.prior, location_id);
                const destination = self.engine.locations.items[@intFromEnum(copied.destination)];
                if (target.byte_offset < destination.byte_offset or @as(u64, target.byte_offset) + self.engine.extent(location_id) > @as(u64, destination.byte_offset) + copied.extent)
                    return self.engine.reject(self.site(.none), .unresolved_alias);
                const source = try self.engine.rebase(location_id, copied.destination, copied.source);
                break :copy try self.read(copied.prior, source);
            },
            .join => |joined| join: {
                const incoming = try self.engine.gpa.alloc(Incoming, joined.incoming.len);
                for (joined.incoming, incoming) |input, *held| held.* = .{ .predecessor = input.block, .guard = input.guard, .value = try self.read(input.memory, location_id) };
                self.engine.stats.edges += incoming.len;
                break :join try self.engine.node(target.ty, .{ .join = .{ .function = self.prepared.function, .block = joined.block, .incoming = incoming } });
            },
            .call => |invoked| try self.afterCall(invoked.call, invoked.prior, location_id),
        };
        try self.memory_answers.put(self.engine.scratch, key, node);
        return node;
    }
    fn parameterBase(self: *Body, function: mir.FunctionId, local: mir.LocalId) Error!LocationId {
        const callee = self.engine.module.functionOf(function);
        return self.engine.location(.{ .root = .{ .function = function, .kind = .parameter, .index = local.index() }, .offset = 0, .ty = callee.locals[local.index()], .parent = null, .part = .none, .variant = .none });
    }
    fn actualLocation(self: *Body, id: CallId, formal: LocationId) Error!LocationId {
        const call = self.engine.calls.items[@intFromEnum(id)];
        const location_value = self.engine.locations.items[@intFromEnum(formal)];
        if (location_value.root != .parameter) return self.engine.reject(call.provenance.site, .unresolved_alias);
        const parameter = location_value.root.parameter;
        const arguments = self.f.callOf(call.provenance.site.instruction).args;
        if (parameter.index() >= arguments.len) return self.engine.reject(call.provenance.site, .unresolved_alias);
        const actual = try self.address(arguments[parameter.index()]);
        return self.engine.rebase(formal, try self.parameterBase(call.provenance.target, parameter), actual);
    }
    fn afterCall(self: *Body, id: CallId, prior: MemoryId, location_id: LocationId) Error!NodeId {
        const call = self.engine.calls.items[@intFromEnum(id)];
        const summary = self.engine.summaries.items[@intFromEnum(call.summary)];
        var alternatives: std.ArrayList(GuardedValue) = .empty;
        for (summary.returns) |returned| {
            var selected: ?NodeId = null;
            for (returned.state_fields) |field| {
                const actual = try self.actualLocation(id, field.location);
                if (self.engine.sameField(actual, location_id)) {
                    if (selected != null) return self.engine.reject(call.provenance.site, .unresolved_alias);
                    selected = try self.engine.node(self.engine.locations.items[@intFromEnum(location_id)].ty, .{ .call_output = .{ .call = id, .value = field.value } });
                } else if (self.engine.overlaps(actual, location_id)) return self.engine.reject(call.provenance.site, .unresolved_alias);
            }
            if (selected) |node| try alternatives.append(self.engine.gpa, .{ .guard = try self.engine.guard(.{ .call = .{ .call = id, .guard = returned.guard } }), .value = node });
        }
        if (alternatives.items.len == 0) {
            for (summary.writes) |written| {
                const actual = try self.actualLocation(id, written);
                if (self.engine.overlaps(actual, location_id)) return self.engine.reject(call.provenance.site, .unresolved_alias);
            }
            return self.read(prior, location_id);
        }
        // Every normally returning branch must account for this field. The
        // generic summary explicitly retains unchanged inputs as well.
        if (alternatives.items.len != summary.returns.len) return self.engine.reject(call.provenance.site, .unresolved_alias);
        self.engine.stats.edges += alternatives.items.len;
        return self.engine.node(self.engine.locations.items[@intFromEnum(location_id)].ty, .{ .alternatives = try alternatives.toOwnedSlice(self.engine.gpa) });
    }
    fn callResult(self: *Body, instruction: mir.InstId, location_id: LocationId) Error!NodeId {
        const id = self.call_ids[instruction.index()] orelse if (self.prefix) try self.prefixCall(instruction) else return self.engine.reject(self.site(instruction), .missing_definition);
        const call = self.engine.calls.items[@intFromEnum(id)];
        const summary = self.engine.summaries.items[@intFromEnum(call.summary)];
        const base = try self.address(instruction);
        const result_base = try self.engine.location(.{ .root = .{ .function = summary.function, .kind = .result, .index = 0 }, .offset = 0, .ty = self.engine.module.functionOf(summary.function).return_type, .parent = null, .part = .none, .variant = .none });
        const requested = try self.engine.rebase(location_id, base, result_base);
        var alternatives: std.ArrayList(GuardedValue) = .empty;
        for (summary.returns) |returned| {
            var selected: ?NodeId = null;
            for (returned.result_fields) |field| if (self.engine.sameField(field.location, requested)) {
                selected = field.value;
                break;
            };
            const result = if (selected) |node| try self.engine.node(self.engine.locations.items[@intFromEnum(location_id)].ty, .{ .call_output = .{ .call = id, .value = node } }) else try self.engine.node(self.engine.locations.items[@intFromEnum(location_id)].ty, .{ .uninitialized = location_id });
            try alternatives.append(self.engine.gpa, .{ .guard = try self.engine.guard(.{ .call = .{ .call = id, .guard = returned.guard } }), .value = result });
        }
        self.engine.stats.edges += alternatives.items.len;
        return self.engine.node(self.engine.locations.items[@intFromEnum(location_id)].ty, .{ .alternatives = try alternatives.toOwnedSlice(self.engine.gpa) });
    }
    fn invoke(self: *Body, instruction: mir.InstId, prior: MemoryId, guard: GuardId) Error!CallId {
        const target = self.f.callOf(instruction).func;
        const prepared = self.engine.functions.get(target).?;
        const summary = self.engine.summaries.items[@intFromEnum(prepared.summary.?)];
        const arguments = self.f.callOf(instruction).args;
        const id: CallId = @enumFromInt(self.engine.calls.items.len);
        // Publish the identity before binding incoming memory; query nodes
        // retain only this stable ID, never a builder pointer.
        try self.engine.calls.append(self.engine.gpa, .{ .provenance = .{ .site = self.site(instruction), .target = target }, .summary = prepared.summary.?, .bindings = &.{}, .guard = guard });
        self.call_ids[instruction.index()] = id;
        const bindings = try self.engine.gpa.alloc(Binding, summary.inputs.len);
        for (summary.inputs, bindings) |input, *binding| {
            const node = self.engine.nodes.items[@intFromEnum(input)];
            const bound = switch (node.value) {
                .parameter => |parameter| if (parameter.local.index() < arguments.len) try self.value(arguments[parameter.local.index()]) else return self.engine.reject(self.site(instruction), .missing_definition),
                .initial => |formal| try self.read(prior, try self.actualLocation(id, formal)),
                else => return self.engine.reject(self.site(instruction), .missing_definition),
            };
            binding.* = .{ .input = input, .value = bound };
        }
        self.engine.calls.items[@intFromEnum(id)].bindings = bindings;
        // A write-only helper may have no incoming value bindings. Its
        // outgoing projections still belong to the caller's final-state
        // domain. This walks actual retained outputs, never the type layout.
        for (summary.returns) |returned| for (returned.state_fields) |field| {
            const actual = try self.actualLocation(id, field.location);
            if (self.engine.locations.items[@intFromEnum(actual)].root == .parameter)
                try self.parameter_fields.put(self.engine.scratch, actual, {});
        };
        // Unknown whole-copy projections retain their physical write range,
        // so a later field query cannot fall through to an unchanged input.
        for (summary.writes) |written| {
            const actual = try self.actualLocation(id, written);
            if (self.engine.locations.items[@intFromEnum(actual)].root == .parameter)
                try self.written_fields.put(self.engine.scratch, actual, {});
        }
        self.engine.stats.edges += bindings.len;
        try self.calls.append(self.engine.gpa, id);
        return id;
    }
    fn addField(self: *Body, set: *std.AutoHashMapUnmanaged(LocationId, void), location_id: LocationId) Error!void {
        _ = try set.getOrPut(self.engine.scratch, location_id);
    }
    fn contained(self: *const Body, base: LocationId, field: LocationId) bool {
        if (!self.engine.sameRoot(base, field)) return false;
        const outer = self.engine.locations.items[@intFromEnum(base)];
        const inner = self.engine.locations.items[@intFromEnum(field)];
        return inner.byte_offset >= outer.byte_offset and @as(u64, inner.byte_offset) + self.engine.extent(field) <= @as(u64, outer.byte_offset) + self.engine.extent(base);
    }
    fn demandedResults(self: *Body) Error![]const LocationId {
        if (self.prepared.function != self.engine.result_function or self.engine.result_projections.len == 0) return &.{};
        if (!self.engine.module.returnsByAddress(self.f.return_type)) return self.engine.reject(self.site(.none), .invalid_projection);
        const base = try self.rootLocation(.result, 0, self.f.return_type);
        var domain: std.AutoHashMapUnmanaged(LocationId, void) = .empty;
        for (self.engine.result_projections) |demand| {
            try domain.put(self.engine.scratch, try self.project(base, demand), {});
        }
        const held = try self.engine.scratch.alloc(LocationId, domain.count());
        var iterator = domain.keyIterator();
        var index: usize = 0;
        while (iterator.next()) |location_id| : (index += 1) held[index] = location_id.*;
        std.mem.sort(LocationId, held, {}, struct {
            fn less(_: void, a: LocationId, b: LocationId) bool {
                return @intFromEnum(a) < @intFromEnum(b);
            }
        }.less);
        return held;
    }
    fn project(self: *Body, base: LocationId, demand: ResultProjection) Error!LocationId {
        if (demand.root_type != self.engine.locations.items[@intFromEnum(base)].ty or demand.path.len == 0)
            return self.engine.reject(self.site(.none), .invalid_projection);
        var parent_id = base;
        for (demand.path) |projection| {
            if (projection.variant != .none or @intFromEnum(projection.ty) >= self.engine.module.layouts.len)
                return self.engine.reject(self.site(.none), .invalid_projection);
            const parent = self.engine.locations.items[@intFromEnum(parent_id)];
            if (@as(u64, projection.offset) + self.engine.module.layoutOf(projection.ty).size > self.engine.module.layoutOf(parent.ty).size)
                return self.engine.reject(self.site(.none), .invalid_projection);
            const added = @addWithOverflow(parent.byte_offset, projection.offset);
            if (added[1] != 0) return self.engine.reject(self.site(.none), .invalid_projection);
            parent_id = try self.engine.location(.{ .root = self.engine.rootOf(base), .offset = added[0], .ty = projection.ty, .parent = parent_id, .part = projection.part, .variant = projection.variant });
        }
        return parent_id;
    }
    fn initPrefix(engine: *Engine, function: mir.FunctionId, requests: []const PrefixRequest) Error!Body {
        const f = engine.module.functionOf(function);
        const loads = try engine.scratch.alloc(?local_values.SourceValue, f.insts.len);
        const memory_loads = try engine.scratch.alloc(bool, f.insts.len);
        @memset(loads, null);
        @memset(memory_loads, false);
        const prepared = try engine.scratch.create(Prepared);
        prepared.* = .{ .function = function, .flow = .{ .entry = f.entry }, .snapshots = .{ .loads = loads, .memory_loads = memory_loads }, .summary = null, .calls = &.{}, .active = false };
        var body = try Body.init(engine, prepared);
        body.prefix = true;
        body.prefix_requests = requests;
        body.prefix_loads = loads;
        body.prefix_memory_loads = memory_loads;
        body.prefix_definitions = try local_values.BlockDefinitions.init(engine.scratch, f.locals.len);
        const exposed = try engine.scratch.alloc(bool, f.locals.len);
        @memset(exposed, false);
        const parameter_written = try engine.scratch.alloc(bool, f.param_count);
        @memset(parameter_written, false);
        for (0..f.insts.len) |i| {
            const instruction: mir.InstId = .at(@intCast(i));
            if (f.tagOf(instruction) == .addr_of) exposed[f.localOf(instruction).index()] = true;
            if (f.tagOf(instruction) == .store) {
                const local = f.storeOf(instruction).local;
                if (local.index() < parameter_written.len) parameter_written[local.index()] = true;
            }
        }
        body.prefix_exposed = exposed;
        body.prefix_parameter_written = parameter_written;
        const boundary: Site = .{ .function = function, .instruction = if (requests.len == 0) .none else requests[0].before };
        body.memories.items[0] = .{ .boundary = boundary };
        var seen: std.HashMapUnmanaged(ResultProjection, void, ProjectionContext, 80) = .empty;
        for (requests) |request| for (request.projections) |projection| {
            const entry = try seen.getOrPut(engine.scratch, projection);
            if (entry.found_existing) continue;
            const domain = try body.prefix_domains.getOrPut(engine.scratch, projection.root_type);
            if (!domain.found_existing) domain.value_ptr.* = .empty;
            try domain.value_ptr.append(engine.scratch, projection);
        };
        return body;
    }
    fn collectPrefix(self: *Body, request: PrefixRequest) Error!MemoryId {
        if (request.block.index() >= self.f.blocks.len or request.before.index() >= self.f.insts.len or request.address.index() >= self.f.insts.len or self.f.terminatorOf(request.block) != request.before)
            return self.engine.reject(self.site(request.before), .invalid_projection);
        if (self.block_memory[request.block.index()]) |known| return known;
        const guard = try self.engine.guard(.always);
        self.block_guards[request.block.index()] = guard;
        var current = try self.memory(.{ .boundary = self.site(request.before) });
        for (self.f.instsOf(request.block)) |instruction| {
            try self.prefix_seen.put(self.engine.scratch, instruction, {});
            self.before[instruction.index()] = current;
            self.engine.stats.instructions += 1;
            switch (self.f.tagOf(instruction)) {
                .store => {
                    const stored = self.f.storeOf(instruction);
                    if (!self.prefix_exposed[stored.local.index()]) self.prefix_definitions.?.put(request.block, stored.local, stored.value);
                    current = try self.memory(.{ .pending_store = .{ .prior = current, .instruction = instruction } });
                },
                .store_indirect => current = try self.memory(.{ .pending_store = .{ .prior = current, .instruction = instruction } }),
                .copy_value, .move_value => current = try self.memory(.{ .pending_copy = .{ .prior = current, .instruction = instruction } }),
                .load => {
                    const local = self.f.localOf(instruction);
                    if (!self.prefix_exposed[local.index()]) {
                        if (self.prefix_definitions.?.get(request.block, local)) |known| {
                            self.prefix_loads.?[instruction.index()] = .{ .instruction = known };
                        } else if (local.index() < self.prefix_parameter_written.len and
                            (self.f.slotRoleOf(local) == .value or self.f.slotRoleOf(local) == .managed_address) and
                            (request.block == self.f.entry or !self.prefix_parameter_written[local.index()]))
                        {
                            self.prefix_loads.?[instruction.index()] = .{ .parameter = local };
                        }
                    } else self.prefix_memory_loads.?[instruction.index()] = true;
                },
                .call, .call_indirect, .store_raw, .benchmark_barrier => current = try self.memory(.{ .pending_call = .{ .prior = current, .instruction = instruction } }),
                // Pure scalar/address values are evaluated only if demanded.
                .constant, .addr_of, .field_addr, .load_indirect, .load_raw, .borrow, .observe, .storage_addr, .address_bits, .static_addr, .bytes_addr, .source_site, .function_addr, .foreign_function_addr, .add, .sub, .mul, .div, .rem, .neg, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast, .check => {},
                else => current = try self.memory(.{ .pending_call = .{ .prior = current, .instruction = instruction } }),
            }
        }
        self.before[request.before.index()] = current;
        self.block_memory[request.block.index()] = current;
        return current;
    }
    fn prefixCall(self: *Body, instruction: mir.InstId) Error!CallId {
        if (self.call_ids[instruction.index()]) |known| return known;
        if (!self.prefix_seen.contains(instruction)) return self.engine.reject(self.site(instruction), .missing_definition);
        if (self.f.tagOf(instruction) != .call) return self.engine.reject(self.site(instruction), .opaque_call);
        const target = self.f.callOf(instruction).func;
        const result_type = self.engine.module.functionOf(target).return_type;
        const prior_function = self.engine.result_function;
        const prior_projections = self.engine.result_projections;
        self.engine.result_function = target;
        self.engine.result_projections = if (self.prefix_domains.get(result_type)) |domain| domain.items else &.{};
        defer {
            self.engine.result_function = prior_function;
            self.engine.result_projections = prior_projections;
        }
        _ = try self.engine.run(target);
        // Materialized calls precede this point on the queried SSA route. The
        // original prefix still executes all its effects in its original order.
        return self.invoke(instruction, self.before[instruction.index()], try self.engine.guard(.always));
    }
    /// Only the fields actually written/copied in this memory graph form the
    /// returned projection domain. An array type's whole extent is never
    /// expanded into a table of latent elements.
    fn fields(self: *Body, version: MemoryId, base: LocationId) Error![]const LocationId {
        const key: MemoryKey = .{ .memory = version, .location = base };
        if (self.fields_cache.get(key)) |known| return known;
        var set: std.AutoHashMapUnmanaged(LocationId, void) = .empty;
        switch (self.memories.items[@intFromEnum(version)]) {
            .boundary, .pending_store, .pending_copy, .pending_call => return self.engine.reject(self.site(.none), .unsupported_operation),
            .entry => {
                const location_value = self.engine.locations.items[@intFromEnum(base)];
                if (location_value.root == .call_result) {
                    const call_id = self.call_ids[location_value.root.call_result.index()] orelse return self.engine.reject(self.site(.none), .missing_definition);
                    const invoked = self.engine.calls.items[@intFromEnum(call_id)];
                    const summary = self.engine.summaries.items[@intFromEnum(invoked.summary)];
                    const source_base = try self.engine.location(.{ .root = .{ .function = summary.function, .kind = .result, .index = 0 }, .offset = 0, .ty = self.engine.module.functionOf(summary.function).return_type, .parent = null, .part = .none, .variant = .none });
                    for (summary.returns) |returned| for (returned.result_fields) |field| try self.addField(&set, try self.engine.rebase(field.location, source_base, base));
                }
            },
            .store => |written| {
                for (try self.fields(written.prior, base)) |field| try self.addField(&set, field);
                if (self.contained(base, written.location)) try self.addField(&set, written.location);
            },
            .copy => |copied| {
                for (try self.fields(copied.prior, base)) |field| try self.addField(&set, field);
                if (self.contained(base, copied.destination)) {
                    for (try self.fields(copied.prior, copied.source)) |field| try self.addField(&set, try self.engine.rebase(field, copied.source, copied.destination));
                } else if (self.contained(copied.destination, base)) {
                    const source = try self.engine.rebase(base, copied.destination, copied.source);
                    for (try self.fields(copied.prior, source)) |field| try self.addField(&set, try self.engine.rebase(field, source, base));
                }
            },
            .join => |joined| for (joined.incoming) |input| {
                for (try self.fields(input.memory, base)) |field| try self.addField(&set, field);
            },
            .call => |invoked| {
                for (try self.fields(invoked.prior, base)) |field| try self.addField(&set, field);
                const selected = self.engine.calls.items[@intFromEnum(invoked.call)];
                const summary = self.engine.summaries.items[@intFromEnum(selected.summary)];
                for (summary.returns) |returned| for (returned.state_fields) |field| {
                    const actual = try self.actualLocation(invoked.call, field.location);
                    if (self.contained(base, actual)) try self.addField(&set, actual);
                };
            },
        }
        const held = try self.engine.scratch.alloc(LocationId, set.count());
        var iterator = set.keyIterator();
        var i: usize = 0;
        while (iterator.next()) |field| : (i += 1) held[i] = field.*;
        // Stable location creation order, independent of hash iteration order.
        std.mem.sort(LocationId, held, {}, struct {
            fn less(_: void, a: LocationId, b: LocationId) bool {
                return @intFromEnum(a) < @intFromEnum(b);
            }
        }.less);
        try self.fields_cache.put(self.engine.scratch, key, held);
        return held;
    }
    fn build(self: *Body) Error!void {
        var mutable_parameters: usize = 0;
        for (0..self.f.param_count) |i| if (self.f.slotRoleOf(.at(@intCast(i))) == .managed_address) {
            mutable_parameters += 1;
        };
        // This first relational domain has no cross-parameter no-alias proof.
        // One address parameter suffices for stateful iterators and helpers;
        // multiple potentially aliasing incoming places remain conservative.
        if (mutable_parameters > 1) return self.engine.reject(self.site(.none), .unresolved_alias);
        self.engine.stats.reaching_queries += self.prepared.snapshots.stats.reaching_queries;
        self.engine.stats.predecessor_visits += self.prepared.snapshots.stats.predecessor_visits;
        for (self.prepared.flow.reversePostorder()) |block| {
            var current: MemoryId = @enumFromInt(0);
            if (block == self.f.entry) {
                self.block_guards[block.index()] = try self.engine.guard(.always);
            } else {
                var predecessors = self.prepared.flow.predecessors(block);
                var incoming: std.ArrayList(MemoryIncoming) = .empty;
                var guards: std.ArrayList(GuardId) = .empty;
                while (predecessors.next()) |predecessor| {
                    const guard = try self.edgeGuard(predecessor, block);
                    try incoming.append(self.engine.scratch, .{ .block = predecessor, .guard = guard, .memory = self.block_memory[predecessor.index()].? });
                    try guards.append(self.engine.gpa, guard);
                }
                self.block_guards[block.index()] = try self.engine.guard(.{ .any = try guards.toOwnedSlice(self.engine.gpa) });
                current = try self.memory(.{ .join = .{ .block = block, .incoming = try incoming.toOwnedSlice(self.engine.scratch) } });
            }
            const guard = self.block_guards[block.index()].?;
            for (self.f.instsOf(block)) |instruction| {
                self.engine.stats.instructions += 1;
                self.before[instruction.index()] = current;
                switch (self.f.tagOf(instruction)) {
                    .store => {
                        const store = self.f.storeOf(instruction);
                        const location_value = try self.rootLocation(.local, store.local.index(), self.f.locals[store.local.index()]);
                        current = try self.memory(.{ .store = .{ .prior = current, .location = location_value, .value = try self.value(store.value) } });
                    },
                    .store_indirect => {
                        const store = self.f.binaryOf(instruction);
                        const location_value = try self.access(try self.address(store.lhs), self.f.typeOf(instruction));
                        if (self.engine.locations.items[@intFromEnum(location_value)].root == .parameter) {
                            try self.parameter_fields.put(self.engine.scratch, location_value, {});
                            try self.written_fields.put(self.engine.scratch, location_value, {});
                        }
                        current = try self.memory(.{ .store = .{ .prior = current, .location = location_value, .value = try self.value(store.rhs) } });
                    },
                    .copy_value, .move_value => {
                        const copy = self.f.binaryOf(instruction);
                        const destination = try self.address(copy.lhs);
                        if (self.engine.locations.items[@intFromEnum(destination)].root == .parameter)
                            try self.written_fields.put(self.engine.scratch, destination, {});
                        current = try self.memory(.{ .copy = .{ .prior = current, .destination = destination, .source = try self.address(copy.rhs), .extent = self.engine.module.layoutOf(self.f.typeOf(instruction)).size } });
                    },
                    .call => current = try self.memory(.{ .call = .{ .prior = current, .call = try self.invoke(instruction, current, guard) } }),
                    .addr_of, .field_addr => _ = try self.address(instruction),
                    .load => if (self.f.resultRoleOf(instruction) == .managed_address) {
                        _ = try self.address(instruction);
                    } else {
                        _ = try self.value(instruction);
                    },
                    // Float-to-integer conversion carries its own failure
                    // semantics even when no explicit check node consumes it.
                    .check, .float_to_int => {
                        const node = try self.value(instruction);
                        try self.obligations.append(self.engine.gpa, .{ .site = self.site(instruction), .guard = guard, .value = node });
                    },
                    .constant, .load_indirect, .add, .sub, .mul, .div, .rem, .neg, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge, .int_to_float, .float_extend, .float_truncate, .bit_cast => _ = try self.value(instruction),
                    else => return self.engine.reject(self.site(instruction), .unsupported_operation),
                }
            }
            self.block_memory[block.index()] = current;
            const terminal = self.f.terminatorOf(block);
            self.before[terminal.index()] = current;
            switch (self.f.tagOf(terminal)) {
                .jump => {},
                .branch => _ = try self.value(self.f.branchOf(terminal).cond),
                .ret => {
                    const returned = self.f.unaryOf(terminal);
                    if (self.engine.module.returnsByAddress(self.f.return_type)) {
                        try self.return_points.append(self.engine.scratch, .{ .site = self.site(terminal), .guard = guard, .memory = current, .address = try self.address(returned) });
                    } else {
                        try self.return_points.append(self.engine.scratch, .{ .site = self.site(terminal), .guard = guard, .memory = current, .scalar = try self.value(returned) });
                    }
                },
                else => return self.engine.reject(self.site(terminal), .unsupported_operation),
            }
        }
        const demands = try self.demandedResults();
        // Evaluate every requested return projection before freezing incoming
        // and final-state domains. These are ordinary memory-version queries
        // through the actual copy/move graph, not a walk over type members.
        for (self.return_points.items) |point| if (point.address) |base| {
            const output_base = try self.rootLocation(.result, 0, self.f.return_type);
            for (demands) |demand| _ = try self.read(point.memory, try self.engine.rebase(demand, output_base, base));
        };
        var returns: std.ArrayList(Returned) = .empty;
        for (self.return_points.items) |point| {
            var result_fields: std.ArrayList(FieldValue) = .empty;
            var result_domain: std.AutoHashMapUnmanaged(LocationId, void) = .empty;
            if (point.address) |base| {
                const output_base = try self.rootLocation(.result, 0, self.f.return_type);
                for (try self.fields(point.memory, base)) |field| {
                    const output = try self.engine.rebase(field, base, output_base);
                    try result_domain.put(self.engine.scratch, output, {});
                    try result_fields.append(self.engine.gpa, .{ .location = output, .value = try self.read(point.memory, field) });
                }
                for (demands) |demand| {
                    const entry = try result_domain.getOrPut(self.engine.scratch, demand);
                    if (!entry.found_existing) try result_fields.append(self.engine.gpa, .{ .location = demand, .value = try self.read(point.memory, try self.engine.rebase(demand, output_base, base)) });
                }
            }
            var state_fields: std.ArrayList(FieldValue) = .empty;
            // Snapshot the domain before reads can intern additional nodes.
            const domain = try self.engine.scratch.alloc(LocationId, self.parameter_fields.count());
            var iterator = self.parameter_fields.keyIterator();
            var i: usize = 0;
            while (iterator.next()) |field| : (i += 1) domain[i] = field.*;
            std.mem.sort(LocationId, domain, {}, struct {
                fn less(_: void, a: LocationId, b: LocationId) bool {
                    return @intFromEnum(a) < @intFromEnum(b);
                }
            }.less);
            for (domain) |field| try state_fields.append(self.engine.gpa, .{ .location = field, .value = try self.read(point.memory, field) });
            try returns.append(self.engine.gpa, .{ .site = point.site, .guard = point.guard, .scalar = point.scalar, .result_fields = try result_fields.toOwnedSlice(self.engine.gpa), .state_fields = try state_fields.toOwnedSlice(self.engine.gpa) });
        }
        const writes = try self.engine.gpa.alloc(LocationId, self.written_fields.count());
        var written_iterator = self.written_fields.keyIterator();
        var write_index: usize = 0;
        while (written_iterator.next()) |written| : (write_index += 1) writes[write_index] = written.*;
        std.mem.sort(LocationId, writes, {}, struct {
            fn less(_: void, a: LocationId, b: LocationId) bool {
                return @intFromEnum(a) < @intFromEnum(b);
            }
        }.less);
        self.engine.summaries.items[@intFromEnum(self.prepared.summary.?)] = .{ .function = self.prepared.function, .inputs = try self.input_ids.toOwnedSlice(self.engine.gpa), .returns = try returns.toOwnedSlice(self.engine.gpa), .obligations = try self.obligations.toOwnedSlice(self.engine.gpa), .calls = try self.calls.toOwnedSlice(self.engine.gpa), .writes = writes };
    }
};
