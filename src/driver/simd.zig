//! Production orchestration of MIR admission, target costs and vector emission.
//! Requests and numerical legality remain owned by their MIR analyses.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const regions = @import("../backend/lane_regions.zig");
const vectors = @import("../backend/lane_region_vector.zig");
const lanes = @import("../backend/lane_functions.zig");
const lane_vector = @import("../backend/lane_vector.zig");
const target = @import("target_plan.zig");
const tools = @import("toolchain.zig");
const Sink = @import("../diagnostics/sink.zig").Sink;
const Allocator = std.mem.Allocator;
const callables = @import("../mir/callables.zig");

const refresh_planner = "refresh the toolchain with `nix develop -c zig build` from the current checkout";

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

    fn instruction(self: *Costs, f: *const mir.Mir, id: mir.InstId, narrow_conversion: bool, comparison_bits: ?u8) !void {
        const tag = f.tagOf(id);
        const ty = f.typeOf(id);
        switch (tag) {
            .add, .sub, .mul => if (ty.floatBits()) |bits| {
                try self.add(@tagName(tag), .float, bits, null, null);
                try self.canonical(bits);
            } else if (ty.integerInfo() != null) {
                try self.add(@tagName(tag), .integer, 64, null, null);
            },
            .bit_and => try self.add("and", .integer, 64, null, null),
            .bit_or => try self.add("or", .integer, 64, null, null),
            .bit_xor => try self.add("xor", .integer, 64, null, null),
            .shift_left, .shift_right => {
                try self.add("ult", .integer, 64, null, null);
                try self.add("select", .integer, 64, null, null);
                try self.add(if (tag == .shift_left) "shl" else "lshr", .integer, 64, null, null);
                if (tag == .shift_left and ty != .u64) try self.add("and", .integer, 64, null, null);
                try self.add("select", .integer, 64, null, null);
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
                    const name = lane_vector.integerPredicate(tag, operand);
                    try self.add(name, .integer, if (operand == .bool_) 1 else comparison_bits orelse 64, null, null);
                }
            },
            .int_to_float => {
                const source = f.typeOf(f.unaryOf(id)).integerInfo().?;
                try self.add(if (source.signed) "sitofp" else "uitofp", .float, ty.floatBits().?, null, source.bits);
            },
            .float_to_int => {
                const bits = f.typeOf(f.unaryOf(id)).floatBits().?;
                const integer = ty.integerInfo().?;
                try self.add("ge", .float, bits, null, null);
                try self.add("lt", .float, bits, null, null);
                try self.add("select", .float, bits, null, null);
                try self.add(if (integer.signed) "fptosi" else "fptoui", .integer, if (narrow_conversion or integer.bits <= 32) 32 else 64, null, bits);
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

const CostsForSelection = struct {
    ordinary: target.RegionId,
    paired: ?target.RegionId = null,
};

fn appendCost(regions_cost: *std.ArrayList(target.Region), cost: *Costs, count: u64, split_wider_vectors: bool) !target.RegionId {
    const id: target.RegionId = @enumFromInt(regions_cost.items.len);
    try regions_cost.append(cost.gpa, .{
        .id = id,
        .count = count,
        .operations = try cost.operations.toOwnedSlice(cost.gpa),
        .split_wider_vectors = split_wider_vectors,
    });
    return id;
}

fn canSplitWiderVectors(region: regions.Region) bool {
    if (region.conditional or region.calls.len != 0) return false;
    var narrowest: u64 = std.math.maxInt(u64);
    var widest: u64 = 0;
    for (region.accesses) |access| {
        if (access.stride != access.bytes or access.indexed != null or access.guarded) return false;
        narrowest = @min(narrowest, access.bytes);
        widest = @max(widest, access.bytes);
    }
    // The full logical packet still uses the same commit guard and scalar
    // replay. Only the target's legalization of its wider values changes.
    return narrowest < widest;
}

fn addLiftedCost(cost: *Costs, plan: *const lanes.FunctionPlan, f: *const mir.Mir, id: mir.InstId) !void {
    if (plan.staticRead(id)) |access| {
        const kind: target.NumericKind = if (f.typeOf(id).isFloat()) .float else .integer;
        try cost.add("gather", kind, @intCast(access.bytes * 8), @intCast(access.bytes), null);
        try cost.add("mul", .integer, access.offset_bits, null, null);
        try cost.add("and", .integer, 1, null, null);
    } else {
        try cost.instruction(f, id, false, null);
    }
}

fn selectPaired(module: *const mir.Module, selection: *vectors.Selection, plan: target.Plan) bool {
    if (!vectors.canInterleaveDivergent(module, selection.*)) return false;
    for (plan.candidates) |candidate| {
        if (candidate.vf != selection.width or candidate.max_interleave < 2) continue;
        selection.interleave_divergent = true;
        const functions = &selection.report.functions.?;
        if (candidate.max_interleave >= 4 and lane_vector.boundedPair(module, functions, functions.roots[0])) {
            // The certified integer-count leaf needs no budget check. LLVM
            // can legalize each wider value into two target packets.
            var wider = selection.*;
            wider.width *= 2;
            if (vectors.canInterleaveDivergent(module, wider)) selection.width = wider.width;
        }
        selection.paired_reduction = .{
            .prefer_umax_i32 = candidate.prefer_umax_i32,
            .prefer_umax_i64 = candidate.prefer_umax_i64,
        };
        return true;
    }
    return false;
}

/// Every requested loop is admitted before target selection. A refused request
/// cannot become a scalar vectorization hint or disappear during inspection.
pub fn prepare(gpa: Allocator, io: std.Io, environ: std.process.Environ, temporary_directory: []const u8, module: *const mir.Module, table: *const @import("../support/source.zig").FileTable, sink: *Sink) !Preparation {
    var result: Preparation = .{ .arena = std.heap.ArenaAllocator.init(gpa) };
    errdefer result.deinit(gpa);
    const retained = result.arena.allocator();
    var costs: std.ArrayList(target.Region) = .empty;
    var alternatives: std.ArrayList(CostsForSelection) = .empty;
    var selections: std.ArrayList(vectors.Selection) = .empty;
    const has_requests = for (module.functions) |function| {
        if (function.loop_requests.len != 0) break true;
    } else false;
    if (!has_requests) return result;
    var callable_facts = try callables.analyze(gpa, module);
    defer callable_facts.deinit();
    var diagnostic: @import("simd_diagnostics.zig").Reporter = .{ .module = module, .facts = &callable_facts, .table = table, .sink = sink, .arena = .init(gpa) };
    defer diagnostic.deinit();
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
                try diagnostic.region(report);
                result.ready = false;
                continue;
            }
            const region = report.outcome.accepted;
            // Empty work and a single scalar lane need no packed execution.
            if (region.count < 2) continue;
            if (region.accesses.len == 0) {
                try diagnostic.unsupportedMemory(owner, function.terminatorOf(request.header));
                result.ready = false;
                continue;
            }
            var selection: vectors.Selection = .{ .function = owner, .report = report, .width = 0 };
            selection.exact_count = vectors.exactCount(module, selection);
            var body: Costs = .{ .gpa = retained };
            const group_stores = vectors.groupsAdjacentStores(function, region);
            var paired_store: ?usize = null;
            for (region.accesses, 0..) |access, access_index| {
                const kind: target.NumericKind = if (function.typeOf(access.instruction).isFloat()) .float else .integer;
                if (group_stores and access.writes) {
                    if (paired_store == access_index) {
                        paired_store = null;
                        continue;
                    }
                    // The emitter pairs consecutive pending stores. Reads between
                    // them still incur their own costs and retain their order.
                    var next = access_index + 1;
                    while (next < region.accesses.len and !region.accesses[next].writes) : (next += 1) {}
                    if (next < region.accesses.len and vectors.adjacentStoreBase(function, access, region.accesses[next]) != null) {
                        try body.add("affine_store_pair", kind, @intCast(access.bytes * 8), @intCast(access.bytes), null);
                        paired_store = next;
                        continue;
                    }
                }
                if (access.indexed != null) {
                    try body.add("gather", kind, @intCast(access.bytes * 8), @intCast(access.bytes), null);
                    try body.add("mul", .integer, access.indexedOffsetBits(), null, null);
                    if (access.guarded) try body.add("and", .integer, 1, null, null);
                } else {
                    const strided = access.record_field and access.stride != access.bytes;
                    const operation = if (!strided)
                        (if (access.writes) "store" else "load")
                    else if (region.conditional)
                        (if (access.writes) "scatter" else "gather")
                    else
                        (if (access.writes) "affine_store" else "affine_load");
                    const alignment = if (access.borrowed != null) 1 else access.bytes;
                    try body.add(operation, kind, @intCast(access.bytes * 8), @intCast(alignment), null);
                }
            }
            if (region.reduction) |reduction|
                try body.add("or", .integer, function.locals[reduction.local.index()].integerInfo().?.bits, null, null);
            for (region.blocks) |block| for (function.instsOf(block)) |id| {
                if (region.roles[id.index()] == null) continue;
                if (selection.exact_count) |count| {
                    if (count.provesComparison(function, region, id)) continue;
                }
                try body.instruction(function, id, if (selection.exact_count) |count| count.conversion == id else false, lane_vector.integerComparisonBits(function, id));
            };
            for (region.checked) |id| {
                if (function.tagOf(id) == .float_to_int) continue;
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
                const check = function.checkOf(id);
                if (check.kind == .index_out_of_bounds) {
                    if (selection.exact_count == null or !selection.exact_count.?.provesIndex(function, region, id))
                        try body.add("eq", .integer, 1, null, null);
                    continue;
                }
                const integer = function.typeOf(id).integerInfo().?;
                if (integer.bits == 64) {
                    if (check.kind == .conversion_out_of_range) try body.add("slt", .integer, 64, null, null);
                    continue;
                }
                const signed = integer.signed and function.typeOf(check.value).integerInfo().?.signed;
                try body.add(if (signed) "sgt" else "ugt", .integer, 64, null, null);
                if (signed) try body.add("slt", .integer, 64, null, null);
            }
            var paired: Costs = .{ .gpa = retained };
            const epilogues = if (vectors.supportsInterleaving(module, selection)) blk: {
                const functions = &report.functions.?;
                break :blk try lane_vector.pairedCostEpilogues(retained, module, functions, functions.roots[0]);
            } else &.{};
            if (epilogues.len != 0) try paired.operations.appendSlice(retained, body.operations.items);
            if (report.functions) |functions| for (functions.recipes, 0..) |recipe, i| {
                const callee = module.functionOf(recipe.function);
                const plan = &functions.plans[recipe.plan.index()];
                for (plan.blocks) |block| for (callee.instsOf(block)) |id| {
                    if (plan.omits(id)) continue;
                    try addLiftedCost(&body, plan, callee, id);
                    if (epilogues.len != 0) {
                        const omit = if (epilogues[i]) |proof| proof.removes(callee, id) else false;
                        if (!omit) try addLiftedCost(&paired, plan, callee, id);
                    }
                };
            };
            try alternatives.append(retained, .{
                .ordinary = try appendCost(&costs, &body, region.count, canSplitWiderVectors(region)),
                .paired = if (epilogues.len != 0) try appendCost(&costs, &paired, region.count, false) else null,
            });
            try selections.append(retained, selection);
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
            try sink.add(.{
                .severity = .err,
                .message = try std.fmt.allocPrint(sink.arena, "SIMD target planner failed: {s}", .{failure.output}),
                .notes = &.{refresh_planner},
            });
            result.ready = false;
            result.failure = .tool;
        },
        .reply => |reply| {
            defer reply.deinit();
            var chains: ?[]?@import("../backend/bulk.zig").Chain = null;
            defer if (chains) |summaries| gpa.free(summaries);
            for (alternatives.items, selections.items) |choice, *selection| {
                if (selection.report.functions != null and chains == null)
                    chains = try @import("../backend/bulk.zig").chains(gpa, module);
                if (choice.paired) |paired_id| {
                    const paired = reply.value.ready.get(paired_id).?.outcome;
                    if (paired == .plan) {
                        var proposal = selection.*;
                        proposal.width = paired.plan.vf;
                        proposal.stages = vectors.Stages.plan(module, proposal, chains.?);
                        if (selectPaired(module, &proposal, paired.plan)) {
                            selection.* = proposal;
                            continue;
                        }
                    }
                }
                const cost = costs.items[@intFromEnum(choice.ordinary)];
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
                            .notes = &.{refresh_planner},
                        });
                        result.failure = .tool;
                    } else {
                        const position = selection.report.outcome.accepted.position;
                        switch (reason) {
                            .no_fixed_vector_candidate => try diagnostic.targetWidth(selection.function, position),
                            .invalid_vector_costs => {
                                try diagnostic.targetCosts(selection.function, position);
                                result.failure = .tool;
                            },
                            .unsupported_operation => unreachable,
                        }
                    }
                    result.ready = false;
                } else {
                    const plan = answer.outcome.plan;
                    selection.width = plan.vf;
                    for (plan.candidates) |candidate| {
                        if (candidate.vf == plan.vf) {
                            selection.scalar_affine = candidate.scalar_affine;
                            selection.packet_interleave = candidate.max_interleave;
                            selection.or_packets = vectors.orPacketCount(selection.*, candidate.max_interleave);
                            break;
                        }
                    }
                    if (selection.report.functions == null) continue;
                    selection.stages = vectors.Stages.plan(module, selection.*, chains.?);
                    _ = selectPaired(module, selection, answer.outcome.plan);
                }
            }
        },
    }
    result.selections = try selections.toOwnedSlice(retained);
    return result;
}
