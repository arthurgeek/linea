//! Production orchestration of MIR admission, target costs and vector emission.
//! Requests and numerical legality remain owned by their MIR analyses.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const regions = @import("../backend/lane_regions.zig");
const vectors = @import("../backend/lane_region_vector.zig");
const target = @import("target_plan.zig");
const tools = @import("toolchain.zig");
const Sink = @import("../diagnostics/sink.zig").Sink;
const Allocator = std.mem.Allocator;
const callables = @import("../mir/callables.zig");

const CallableContext = struct {
    facts: *const callables.Facts,
    module: *const mir.Module,

    fn resolve(context: ?*const anyopaque, owner: mir.FunctionId, instruction: mir.InstId) ?mir.FunctionId {
        const self: *const CallableContext = @ptrCast(@alignCast(context.?));
        return self.facts.target(self.module, owner, instruction);
    }
};

pub const Preparation = struct {
    reports: std.ArrayList(*regions.Report) = .empty,
    selections: []const vectors.Selection = &.{},
    ready: bool = true,
    failure: enum { source, tool } = .source,
    arena: std.heap.ArenaAllocator,

    pub fn deinit(self: *Preparation, gpa: Allocator) void {
        for (self.reports.items) |report| report.deinit();
        self.reports.deinit(gpa);
        self.arena.deinit();
        self.* = undefined;
    }
};

fn refuse(sink: *Sink, module: *const mir.Module, owner: mir.FunctionId, instruction: mir.InstId, reason: []const u8) !void {
    const function = module.functionOf(owner);
    const at = function.instructionLocation(if (instruction == .none) function.terminatorOf(function.entry) else instruction);
    try sink.addError(.t_simd_execution, at.file, at.span, "cannot satisfy explicit SIMD execution request", reason);
}

fn refuseRegion(sink: *Sink, module: *const mir.Module, report: *const regions.Report) !void {
    if (report.functions) |functions| if (functions.outcome == .refused) {
        const failure = functions.outcome.refused;
        const chain = failure.call_chain;
        var owner = failure.function;
        var instruction = failure.instruction;
        if (instruction == .none and chain.len != 0) {
            owner = chain[chain.len - 1].function;
            instruction = chain[chain.len - 1].instruction;
        }
        if (instruction != .none and owner != .none) {
            const labels = try sink.arena.alloc(@import("../diagnostics/diagnostic.zig").Label, chain.len + 1);
            const at = module.functionOf(owner).instructionLocation(instruction);
            labels[0] = .{ .file = at.file, .span = at.span, .message = @tagName(failure.reason) };
            for (chain, labels[1..]) |edge, *label| {
                const call = module.functionOf(edge.function).instructionLocation(edge.instruction);
                label.* = .{ .file = call.file, .span = call.span, .style = .secondary, .message = "requested SIMD computation calls this function" };
            }
            try sink.add(.{ .severity = .err, .code = .t_simd_execution, .message = "cannot satisfy explicit SIMD execution request", .labels = labels, .notes = &.{"provide an available implementation that can execute across lanes, or use an ordinary array for this computation"} });
            return;
        }
    };
    const failure = report.outcome.refused;
    try refuse(sink, module, report.function, failure.instruction, @tagName(failure.reason));
}

const Costs = struct {
    gpa: Allocator,
    operations: std.ArrayList(target.Operation) = .empty,

    fn add(self: *Costs, name: []const u8, kind: target.NumericKind, bits: u16, alignment: ?u32, source_bits: ?u16) !void {
        try self.operations.append(self.gpa, .{ .id = @enumFromInt(self.operations.items.len), .name = name, .kind = kind, .bits = bits, .alignment = alignment, .source_bits = source_bits });
    }

    fn canonical(self: *Costs, bits: u16) !void {
        try self.add("uno", .float, bits, null, null);
        try self.add("select", .float, bits, null, null);
    }

    fn instruction(self: *Costs, f: *const mir.Mir, id: mir.InstId) !void {
        const tag = f.tagOf(id);
        const ty = f.typeOf(id);
        switch (tag) {
            .add, .sub, .mul => if (ty.floatBits()) |bits| {
                try self.add(@tagName(tag), .float, bits, null, null);
                try self.canonical(bits);
            } else if (ty.integerInfo() != null) {
                try self.add(@tagName(tag), .integer, 64, null, null);
            },
            .div, .rem => if (ty.integerInfo()) |integer| {
                const name = if (tag == .div) (if (integer.signed) "sdiv" else "udiv") else (if (integer.signed) "srem" else "urem");
                try self.add(name, .integer, 64, null, null);
            } else if (ty.floatBits()) |bits| {
                try self.add("div", .float, bits, null, null);
                try self.canonical(bits);
            },
            .neg => if (ty.floatBits()) |bits|
                try self.add("neg", .float, bits, null, null)
            else if (ty.integerInfo() != null)
                try self.add("sub", .integer, 64, null, null),
            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                const operand = f.typeOf(f.binaryOf(id).lhs);
                if (operand.floatBits()) |bits| {
                    try self.add(@tagName(tag)[4..], .float, bits, null, null);
                } else if (operand == .bool_ or operand.integerInfo() != null) {
                    const name = @import("../backend/lane_vector.zig").integerPredicate(tag, operand);
                    try self.add(name, .integer, if (operand == .bool_) 1 else 64, null, null);
                }
            },
            .int_to_float => {
                const source = f.typeOf(f.unaryOf(id)).integerInfo().?;
                try self.add(if (source.signed) "sitofp" else "uitofp", .float, ty.floatBits().?, null, source.bits);
            },
            .float_extend, .float_truncate => {
                const bits = ty.floatBits().?;
                try self.add(@tagName(tag), .float, bits, null, f.typeOf(f.unaryOf(id)).floatBits().?);
                try self.canonical(bits);
            },
            else => {},
        }
    }
};

/// Every requested loop is admitted before target selection. A refused request
/// cannot become a scalar vectorization hint or disappear during inspection.
pub fn prepare(gpa: Allocator, io: std.Io, environ: std.process.Environ, temporary_directory: []const u8, module: *const mir.Module, sink: *Sink) !Preparation {
    var result: Preparation = .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    errdefer result.deinit(gpa);
    const retained = result.arena.allocator();
    var costs: std.ArrayList(target.Region) = .empty;
    var selections: std.ArrayList(vectors.Selection) = .empty;
    const has_requests = for (module.functions) |function| {
        if (function.loop_requests.len != 0) break true;
    } else false;
    if (!has_requests) return result;
    var callable_facts = try callables.analyze(gpa, module);
    defer callable_facts.deinit();
    const callable_context: CallableContext = .{ .facts = &callable_facts, .module = module };
    for (module.functions, 0..) |*function, ordinal| {
        if (function.loop_requests.len == 0 or module.external[ordinal]) continue;
        const owner: mir.FunctionId = .at(@intCast(ordinal));
        var cfg = try @import("../mir/control_flow.zig").analyze(gpa, function);
        defer cfg.deinit(gpa);
        var headers: std.AutoHashMapUnmanaged(mir.BlockId, void) = .empty;
        defer headers.deinit(gpa);
        for (function.loop_requests) |request| {
            const seen = try headers.getOrPut(gpa, request.header);
            if (seen.found_existing) continue;
            const report = try retained.create(regions.Report);
            report.* = try regions.analyze(gpa, module, owner, &cfg, request, .{ .context = &callable_context, .resolve = CallableContext.resolve });
            result.reports.append(gpa, report) catch |err| {
                report.deinit();
                return err;
            };
            if (report.outcome == .sequential) continue;
            if (report.outcome == .refused) {
                try refuseRegion(sink, module, report);
                result.ready = false;
                continue;
            }
            const region = report.outcome.accepted;
            // Empty work and a single scalar lane need no packed execution.
            if (region.count < 2) continue;
            if (region.accesses.len == 0) {
                try refuse(sink, module, owner, function.terminatorOf(request.header), "requested region has no supported numerical memory operation");
                result.ready = false;
                continue;
            }
            var body: Costs = .{ .gpa = retained };
            for (region.accesses) |access| {
                const kind: target.NumericKind = if (function.typeOf(access.instruction).isFloat()) .float else .integer;
                try body.add(if (access.writes) "store" else "load", kind, @intCast(access.bytes * 8), @intCast(access.bytes), null);
            }
            for (region.blocks) |block| for (function.instsOf(block)) |id| {
                if (region.roles[id.index()] != null) try body.instruction(function, id);
            };
            for (region.checked) |id| {
                if (function.tagOf(id) != .check) {
                    try body.add("sle", .integer, 64, null, null);
                    try body.add("eq", .integer, 64, null, null);
                    try body.add("select", .integer, 64, null, null);
                    continue;
                }
                if (function.checkOf(id).kind == .division_by_zero) {
                    try body.add("eq", .integer, 64, null, null);
                    try body.add("select", .integer, 64, null, null);
                    continue;
                }
                const integer = function.typeOf(id).integerInfo().?;
                const check = function.checkOf(id);
                if (integer.bits == 64) {
                    if (check.kind == .conversion_out_of_range) try body.add("slt", .integer, 64, null, null);
                    continue;
                }
                const signed = integer.signed and function.typeOf(check.value).integerInfo().?.signed;
                try body.add(if (signed) "sgt" else "ugt", .integer, 64, null, null);
                if (signed) try body.add("slt", .integer, 64, null, null);
            }
            if (report.functions) |functions| for (functions.recipes) |recipe| {
                const callee = module.functionOf(recipe.function);
                const plan = &functions.plans[recipe.plan.index()];
                for (plan.blocks) |block| for (callee.instsOf(block)) |id| {
                    if (!plan.omits(id)) try body.instruction(callee, id);
                };
            };
            try costs.append(retained, .{ .id = @enumFromInt(costs.items.len), .count = region.count, .operations = try body.operations.toOwnedSlice(retained) });
            try selections.append(retained, .{ .function = owner, .report = report, .width = 0 });
        }
    }
    if (!result.ready or costs.items.len == 0) return result;
    const prefix = try std.fs.path.join(retained, &.{ temporary_directory, "linea-vector-plan" });
    const cc = (try tools.Tool.cc.resolve(gpa, io, environ.getPosix("PATH"))) orelse {
        try sink.add(.{ .severity = .err, .message = "cannot find cc for SIMD target planning" });
        result.ready = false;
        result.failure = .tool;
        return result;
    };
    defer gpa.free(cc);
    const described = try tools.describeTarget(gpa, io, prefix, cc);
    if (described == .failure) {
        defer gpa.free(described.failure.output);
        try sink.add(.{ .severity = .err, .message = try std.fmt.allocPrint(sink.arena, "SIMD target probe failed: {s}", .{described.failure.output}) });
        result.ready = false;
        result.failure = .tool;
        return result;
    }
    const facts = described.target;
    defer facts.deinit(gpa);
    var discarded: std.Io.Writer.Discarding = .init(&.{});
    var buffer: [4096]u8 = undefined;
    var binding = discarded.writer.hashed(std.crypto.hash.sha2.Sha256.init(.{}), &buffer);
    try @import("../mir/dump.zig").dumpModule(&binding.writer, module);
    try target.writeRequest(gpa, &binding.writer, .{ .target = &facts, .digest = "body-binding", .regions = costs.items });
    try binding.writer.flush();
    var fingerprint: [32]u8 = undefined;
    binding.hasher.final(&fingerprint);
    const digest = try retained.dupe(u8, &std.fmt.bytesToHex(fingerprint, .lower));
    switch (try tools.planVectors(gpa, io, prefix, .{ .target = &facts, .digest = digest, .regions = costs.items })) {
        .failure => |failure| {
            defer gpa.free(failure.output);
            try sink.add(.{ .severity = .err, .message = try std.fmt.allocPrint(sink.arena, "SIMD target planner failed: {s}", .{failure.output}) });
            result.ready = false;
            result.failure = .tool;
        },
        .reply => |reply| {
            defer reply.deinit();
            var chains: ?[]?@import("../backend/bulk.zig").Chain = null;
            defer if (chains) |summaries| gpa.free(summaries);
            for (costs.items, selections.items) |cost, *selection| {
                const answer = reply.value.ready.get(cost.id).?;
                if (answer.outcome == .refused) {
                    const reason = answer.outcome.refused;
                    if (reason == .unsupported_operation) {
                        // The protocol adapter has checked that this ID
                        // belongs to the exact query sent to the helper.
                        const operation = cost.operations[@intFromEnum(reason.unsupported_operation)];
                        try sink.add(.{
                            .severity = .err,
                            .message = try std.fmt.allocPrint(sink.arena, "linea-target-plan does not recognize the SIMD operation `{s}`", .{operation.name}),
                            .notes = &.{"refresh the toolchain with `nix develop -c zig build` from the current checkout"},
                        });
                        result.failure = .tool;
                    } else {
                        const label: []const u8 = switch (reason) {
                            .no_fixed_vector_candidate => "the target reports no usable fixed-width vector shape",
                            .invalid_vector_costs => "the target planner could not estimate the cost of any vector shape",
                            .unsupported_operation => unreachable,
                        };
                        try refuse(sink, module, selection.function, selection.report.outcome.accepted.position, label);
                    }
                    result.ready = false;
                } else {
                    selection.width = answer.outcome.plan.vf;
                    if (selection.report.functions == null) continue;
                    if (chains == null) chains = try @import("../backend/bulk.zig").chains(gpa, module);
                    selection.stages = vectors.Stages.plan(module, selection.*, chains.?);
                }
            }
        },
    }
    result.selections = try selections.toOwnedSlice(retained);
    return result;
}
