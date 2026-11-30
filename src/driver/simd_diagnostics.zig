//! Source and toolchain explanations for rejected SIMD execution plans.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const regions = @import("../backend/lane_regions.zig");
const lanes = @import("../backend/lane_functions.zig");
const callables = @import("../mir/callables.zig");
const Diagnostic = @import("../diagnostics/diagnostic.zig");
const Sink = @import("../diagnostics/sink.zig").Sink;
const source = @import("../support/source.zig");
const Loc = @import("../support/span.zig").Loc;
const library = @import("library.zig");
const Allocator = std.mem.Allocator;

const standard_opt_out = "use an ordinary array for this computation by removing its `@simd` qualifier";
const unsupported = "cannot satisfy explicit SIMD execution request";
const Explanation = struct { label: []const u8, help: []const u8 = standard_opt_out };

fn regionExplanation(reason: regions.Reason) Explanation {
    return switch (reason) {
        .unsupported_induction => .{ .label = "cannot prove the loop's iteration range and step", .help = "use a counted range with a step of one and a fixed bound, or bind the incoming count to the array extent with `where requires(count <= N)`" },
        .unsupported_access => .{ .label = "cannot prove this memory access stays within independent array elements", .help = "index the array with the loop counter, or remove `@simd` for this computation" },
        .unsupported_control => .{ .label = "cannot preserve this control flow across SIMD lanes" },
        .unsupported_operation => .{ .label = "this operation has no supported lowering across SIMD lanes" },
        .opaque_call => helperExplanation(.opaque_call),
        .dependency => .{ .label = "cannot prove that these iterations access storage independently", .help = "make each iteration read and write independent elements, or remove `@simd`" },
        .numerical => .{ .label = "cannot lift this numerical helper across SIMD lanes" },
        .observation_effect => .{
            .label = "cannot prove this ordered observation helper is free of external effects",
            .help = "use a predicate helper that only reads input and writes private storage, or remove `@simd` for this scan",
        },
    };
}

fn helperExplanation(reason: lanes.Reason) Explanation {
    return switch (reason) {
        .opaque_call => .{ .label = "the compiler cannot find a Linea body to lift for this call", .help = "pass a known Linea function whose body is available, or remove `@simd` for this computation" },
        .unsupported_abi => .{ .label = "this helper's parameters or result cannot use the lane calling convention", .help = "use a helper that takes and returns supported scalar values, or remove `@simd`" },
        .unsupported_memory => .{ .label = "cannot prove this helper's memory operation is safe across SIMD lanes" },
        .unsupported_operation => .{ .label = "this helper operation has no supported lowering across SIMD lanes" },
        .trapping_operation => .{ .label = "cannot preserve this operation's failure behavior across SIMD lanes" },
        .recursive_call => .{ .label = "cannot lift a recursive helper across SIMD lanes", .help = "use a nonrecursive numerical helper, or remove `@simd`" },
        .cyclic_control_flow => .{ .label = "cannot prove this helper loop has a uniform counted range", .help = "give the inner loop a counted range that is the same for every lane, or remove `@simd`" },
        .varying_loop_control => .{ .label = "this inner loop's bound can differ by lane", .help = "use a single bound shared by all iterations of the outer loop, or remove `@simd`" },
        .missing_definition => .{ .label = "cannot establish the scalar value that reaches this operation" },
        .incompatible_target => .{ .label = "the selected helper does not match the call's scalar signature" },
    };
}

/// Index written calls only when a failure originates in a carried library
/// file. A successful compile does no work for diagnostic caller recovery.
const Incoming = struct {
    const Call = struct { owner: mir.FunctionId, location: Loc, previous: ?usize };

    heads: []?usize,
    calls: []const Call,

    fn build(gpa: Allocator, module: *const mir.Module, facts: *const callables.Facts) Allocator.Error!Incoming {
        const heads = try gpa.alloc(?usize, module.functions.len);
        @memset(heads, null);
        var calls: std.ArrayList(Call) = .empty;
        for (module.functions, 0..) |*function, ordinal| {
            const owner: mir.FunctionId = .at(@intCast(ordinal));
            for (function.call_sites) |site| {
                const call = site.call;
                const callee = switch (function.tagOf(call)) {
                    .call, .call_noreturn => function.callOf(call).func,
                    .call_indirect, .call_indirect_noreturn => facts.target(module, owner, call) orelse continue,
                    else => continue,
                };
                const location = function.instructionLocation(call);
                if (location.isNowhere() or location.span.len() == 0) continue;
                const index = calls.items.len;
                try calls.append(gpa, .{ .owner = owner, .location = location, .previous = heads[callee.index()] });
                heads[callee.index()] = index;
            }
        }
        return .{ .heads = heads, .calls = try calls.toOwnedSlice(gpa) };
    }

    fn applicationCall(self: Incoming, gpa: Allocator, table: *const source.FileTable, owner: mir.FunctionId) Allocator.Error!?Loc {
        var scratch = std.heap.ArenaAllocator.init(gpa);
        defer scratch.deinit();
        const a = scratch.allocator();
        var visited: std.AutoHashMapUnmanaged(mir.FunctionId, void) = .empty;
        var queue: std.ArrayList(mir.FunctionId) = .empty;
        try visited.put(a, owner, {});
        try queue.append(a, owner);
        var cursor: usize = 0;
        while (cursor < queue.items.len) : (cursor += 1) {
            var incoming = self.heads[queue.items[cursor].index()];
            while (incoming) |index| {
                const call = self.calls[index];
                incoming = call.previous;
                if (!carriedLibrary(table, call.location)) return call.location;
                if (!(try visited.getOrPut(a, call.owner)).found_existing) try queue.append(a, call.owner);
            }
        }
        return null;
    }
};

fn carriedLibrary(table: *const source.FileTable, at: Loc) bool {
    if (at.isNowhere()) return false;
    const file = table.get(at.file);
    const prefix = library.prelude_dir ++ "/";
    if (!std.mem.startsWith(u8, file.path, prefix)) return false;
    const text = library.carriedText(file.path[prefix.len..]) orelse return false;
    return std.mem.eql(u8, text, file.text);
}

const Site = struct { function: mir.FunctionId, instruction: mir.InstId };

pub const Reporter = struct {
    module: *const mir.Module,
    facts: *const callables.Facts,
    table: *const source.FileTable,
    sink: *Sink,
    arena: std.heap.ArenaAllocator,
    incoming: ?Incoming = null,

    pub fn deinit(self: *Reporter) void {
        self.arena.deinit();
    }

    fn location(self: *const Reporter, site: Site) Loc {
        if (site.function == .none or site.instruction == .none) return .nowhere;
        return self.module.functionOf(site.function).instructionLocation(site.instruction);
    }

    fn requestingLocation(self: *Reporter, site: Site, at: Loc) Allocator.Error!Loc {
        if (!carriedLibrary(self.table, at)) return at;
        const a = self.arena.allocator();
        if (self.incoming == null) self.incoming = try Incoming.build(a, self.module, self.facts);
        return (try self.incoming.?.applicationCall(a, self.table, site.function)) orelse at;
    }

    fn label(self: *Reporter, labels: *std.ArrayList(Diagnostic.Label), at: Loc, message: []const u8, style: Diagnostic.LabelStyle) Allocator.Error!void {
        if (at.isNowhere()) return;
        for (labels.items) |prior| if (prior.file == at.file and std.meta.eql(prior.span, at.span)) return;
        try labels.append(self.sink.arena, .{ .file = at.file, .span = at.span, .message = message, .style = style });
    }

    pub fn region(self: *Reporter, report: *const regions.Report) !void {
        const refused = report.outcome.refused;
        const site: Site = .{ .function = report.function, .instruction = refused.instruction };
        const at = self.location(site);
        const request = try self.requestingLocation(site, at);
        var blocking = at;
        var explanation = regionExplanation(refused.reason);
        var chain: []const lanes.CallSite = &.{};
        if (report.functions) |functions| if (functions.outcome == .refused) {
            const failure = functions.outcome.refused;
            const leaf = self.location(.{ .function = failure.function, .instruction = failure.instruction });
            if (!leaf.isNowhere()) blocking = leaf;
            explanation = helperExplanation(failure.reason);
            chain = failure.call_chain;
        };
        if (report.observation_failure) |failure| {
            const leaf = self.location(.{ .function = failure.function, .instruction = failure.instruction });
            if (!leaf.isNowhere()) blocking = leaf;
            chain = failure.call_chain;
        }
        var labels: std.ArrayList(Diagnostic.Label) = .empty;
        const application = !std.meta.eql(request, at);
        const primary = if (application) request else if (refused.reason == .observation_effect) at else blocking;
        try self.label(&labels, primary, if (application) "SIMD is requested for this call" else explanation.label, .primary);
        try self.label(&labels, blocking, if (refused.reason == .observation_effect) "the predicate's effect is unproved at this operation" else explanation.label, .secondary);
        try self.label(&labels, at, "the requested region reaches the blocking operation here", .secondary);
        for (chain) |edge| try self.label(&labels, self.location(.{ .function = edge.function, .instruction = edge.instruction }), "the SIMD computation calls this helper", .secondary);
        try self.emit(unsupported, .t_simd_execution, labels, explanation.help);
    }

    pub fn unsupportedMemory(self: *Reporter, function: mir.FunctionId, instruction: mir.InstId) !void {
        return self.atRequest(.{ .function = function, .instruction = instruction }, unsupported, .t_simd_execution, .{ .label = "the region has no supported numerical array access" });
    }

    pub fn targetWidth(self: *Reporter, function: mir.FunctionId, instruction: mir.InstId) !void {
        return self.atRequest(.{ .function = function, .instruction = instruction }, unsupported, .t_simd_execution, .{
            .label = "the compilation target reports no usable fixed-width vector shape",
            .help = "select a target with fixed-width vectors or remove `@simd` for this computation",
        });
    }

    pub fn targetCosts(self: *Reporter, function: mir.FunctionId, instruction: mir.InstId) !void {
        return self.atRequest(.{ .function = function, .instruction = instruction }, "SIMD target planner could not estimate a vector shape", null, .{
            .label = "no vector cost estimate is available for this computation",
            .help = "try a different compilation target or report the planner failure",
        });
    }

    fn atRequest(self: *Reporter, site: Site, message: []const u8, code: ?Diagnostic.Code, explanation: Explanation) !void {
        var labels: std.ArrayList(Diagnostic.Label) = .empty;
        try self.label(&labels, try self.requestingLocation(site, self.location(site)), explanation.label, .primary);
        try self.emit(message, code, labels, explanation.help);
    }

    fn emit(self: *Reporter, message: []const u8, code: ?Diagnostic.Code, labels: std.ArrayList(Diagnostic.Label), help: []const u8) !void {
        const helps = try self.sink.arena.dupe([]const u8, &.{help});
        try self.sink.add(.{ .severity = .err, .code = code, .message = message, .labels = labels.items, .notes = helps });
    }
};
