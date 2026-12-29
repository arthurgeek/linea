//! Explicit vector SSA for admitted scalar lane functions. This consumes lane
//! recipes, not source names, collection identities or LLVM vectorizer hints.
//! Memory-region legality and target shape selection belong to its callers.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const lanes = @import("lane_functions.zig");
const floating = @import("floating.zig");
const runtime_symbols = @import("../support/runtime_symbols.zig");
const address_bounds = @import("address_bounds.zig");
const TypeId = @import("../sema/types.zig").TypeId;

pub const ComputationError = std.mem.Allocator.Error || std.Io.Writer.Error;
pub const speculation_budget: u64 = 16_384;
pub const Error = ComputationError || error{
    InvalidShape,
    RefusedRecipe,
    UnsupportedRecipe,
};

pub const CapabilityRefusal = struct {
    recipe: lanes.RecipeId,
    source: lanes.Refusal,
};

/// Multiple requested regions can own different role graphs in one module.
/// This identifies the source region, not an alternative admission rule.
pub const Namespace = struct { function: mir.FunctionId, header: mir.BlockId };

pub fn emitScoped(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const mir.Module, report: *const lanes.Report, width: u32, namespace: Namespace, bounded: bool) Error!void {
    return emitIn(gpa, w, module, report, width, namespace, bounded);
}

/// Internal clone identity is the admitted role context and selected shape.
/// Source display names and ordinary linkage never participate in admission.
pub fn writeSymbol(w: *std.Io.Writer, recipe: lanes.RecipeId, width: u32) std.Io.Writer.Error!void {
    try writeScopedSymbol(w, recipe, width, null);
}

pub fn writeScopedSymbol(w: *std.Io.Writer, recipe: lanes.RecipeId, width: u32, namespace: ?Namespace) std.Io.Writer.Error!void {
    try w.writeAll("@linea.lanes.");
    if (namespace) |scope| try w.print("f{d}.b{d}.", .{ scope.function.index(), scope.header.index() });
    try w.print("r{d}.w{d}", .{ recipe.index(), width });
}

fn writeSqrtSymbol(w: *std.Io.Writer, width: u32, namespace: ?Namespace) std.Io.Writer.Error!void {
    try w.writeAll("@linea.lanes.sqrt.");
    if (namespace) |scope| try w.print("f{d}.b{d}.", .{ scope.function.index(), scope.header.index() });
    try w.print("w{d}", .{width});
}

/// The packet helper owns its scratch slot for one invocation, including when
/// a lifted caller executes inside a loop. Its width comes from target planning.
pub fn needsSqrtPacket(module: *const mir.Module, report: *const lanes.Report) bool {
    for (report.recipes) |recipe| {
        const f = module.functionOf(recipe.function);
        const plan = &report.plans[recipe.plan.index()];
        for (plan.blocks) |block| for (f.instsOf(block)) |id| {
            if (!plan.omits(id) and f.tagOf(id) == .float_math and f.floatMathOf(id).operation == .sqrt) return true;
        };
    }
    return false;
}

fn emitSqrtPacket(w: *std.Io.Writer, width: u32, namespace: ?Namespace) std.Io.Writer.Error!void {
    try w.writeAll("  func.func private ");
    try writeSqrtSymbol(w, width, namespace);
    try w.print("(%values: vector<{d}xf64>) -> vector<{d}xf64> attributes {{llvm.linkage = #llvm.linkage<internal>}} {{\n", .{ width, width });
    try w.print("    %width = arith.constant {d} : i64\n", .{width});
    try w.writeAll("    %storage = llvm.alloca %width x f64 {alignment = 8 : i64} : (i64) -> !llvm.ptr\n");
    try w.print("    llvm.store %values, %storage {{alignment = 8 : i64}} : vector<{d}xf64>, !llvm.ptr\n", .{width});
    try w.print("    func.call @{s}(%storage, %storage, %width) : (!llvm.ptr, !llvm.ptr, i64) -> ()\n", .{runtime_symbols.math_sqrt_packet_signature.symbol});
    try w.print("    %roots = llvm.load %storage {{alignment = 8 : i64}} : !llvm.ptr -> vector<{d}xf64>\n", .{width});
    try w.print("    func.return %roots : vector<{d}xf64>\n  }}\n", .{width});
}

pub fn writePairedSymbol(w: *std.Io.Writer, recipe: lanes.RecipeId, width: u32, namespace: Namespace) std.Io.Writer.Error!void {
    try writeScopedSymbol(w, recipe, width, namespace);
    try w.writeAll(".p2");
}

const PairStep = union(enum) {
    loop: @import("../mir/local_values.zig").Loop,
    call: lanes.Call,
};

/// A single iterative call per wrapper preserves a common countdown: there
/// is no earlier or later iterative work which can spend one packet's budget.
fn pairStep(module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId) ?PairStep {
    const recipe = report.recipes[root.index()];
    const plan = &report.plans[recipe.plan.index()];
    if (recipe.result != .varying or plan.counted != null) return null;
    const f = module.functionOf(recipe.function);
    const Site = struct { call: lanes.Call, block: mir.BlockId, position: usize };
    var iterative: ?Site = null;
    for (plan.blocks) |block| for (f.instsOf(block), 0..) |id, position| {
        const tag = f.tagOf(id);
        if (tag != .call and tag != .call_indirect) continue;
        const call = report.calls[recipe.call_ids[id.index()].?.index()];
        const callee = report.recipes[call.callee.index()];
        if (!report.plans[callee.plan.index()].may_iterate) continue;
        if (iterative != null or plan.divergent != null) return null;
        iterative = .{ .call = call, .block = block, .position = position };
    };

    for (plan.blocks) |block| for (f.instsOf(block), 0..) |id, position| {
        if (plan.omits(id)) continue;
        const tag = f.tagOf(id);
        const may_fail = if (tag == .call or tag == .call_indirect) blk: {
            const call = report.calls[recipe.call_ids[id.index()].?.index()];
            const callee = report.recipes[call.callee.index()];
            const callee_plan = &report.plans[callee.plan.index()];
            break :blk !callee_plan.may_iterate and callee_plan.may_fail;
        } else lanes.packetMayFail(f, id) or ((tag == .div or tag == .rem) and !f.typeOf(id).isFloat());
        if (!may_fail) continue;

        // A fallible epilogue must follow the call along every path that
        // reaches it. A later block in the emission order can still be
        // a sibling branch that did not execute the iterative call.
        const site = iterative orelse return null;
        if (block == site.block) {
            if (position <= site.position) return null;
        } else if (!plan.flow.dominates(site.block, block)) return null;
    };
    if (plan.divergent) |loop| return .{ .loop = loop };
    return if (iterative) |site| .{ .call = site.call } else null;
}

pub fn canPairDivergent(module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId) bool {
    var recipe = root;
    while (pairStep(module, report, recipe)) |step| switch (step) {
        .loop => return true,
        .call => |call| recipe = call.callee,
    };
    return false;
}

/// A paired count may cross a wrapper as an integer only when the
/// wrapper consumes it as a direct return and each other exit is an exact count.
pub fn pairedCountRange(module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId) ?floating.ExactCountRange {
    var count_range: ?floating.ExactCountRange = null;
    var current = root;
    while (pairStep(module, report, current)) |step| {
        const recipe = report.recipes[current.index()];
        const f = module.functionOf(recipe.function);
        const plan = &report.plans[recipe.plan.index()];
        switch (step) {
            .loop => |loop| {
                const induction = lanes.divergentInduction(module, plan, loop) orelse return null;
                const initial = (induction.count_result orelse return null).initial;
                if (induction.steps > speculation_budget) return null;
                const counter: floating.ExactCountRange = .counter(initial, induction.limit);
                return if (count_range) |known| counter.join(known) else counter;
            },
            .call => |call| {
                for (plan.blocks) |block| {
                    const terminal = f.terminatorOf(block);
                    if (f.tagOf(terminal) == .ret) {
                        const result = f.unaryOf(terminal);
                        if (result != call.instruction) {
                            const literal = lanes.selectedFloatLiteral(module, plan, result) orelse return null;
                            const exit_count: floating.ExactCountRange = .singleton(lanes.exactCount(literal) orelse return null);
                            count_range = if (count_range) |known| known.join(exit_count) else exit_count;
                        }
                    }
                    for (f.instsOf(block)) |id| {
                        if (f.tagOf(id) == .ret) continue;
                        var scratch: [6]mir.InstId = undefined;
                        const refs = f.operandRefs(id, &scratch);
                        if (std.mem.indexOfScalar(mir.InstId, refs.fixed, call.instruction) != null or
                            std.mem.indexOfScalar(mir.InstId, refs.args, call.instruction) != null) return null;
                    }
                }
                current = call.callee;
            },
        }
    }
    return null;
}

/// A certified integer-count leaf can run without sharing a speculative
/// countdown with the other packet. Its callers may consume a checked
/// epilogue or return the count.
pub fn boundedPair(module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId) bool {
    var recipe = root;
    while (pairStep(module, report, recipe)) |step| switch (step) {
        .loop => |loop| {
            const plan = &report.plans[report.recipes[recipe.index()].plan.index()];
            const proof = lanes.divergentInduction(module, plan, loop) orelse return false;
            return proof.count_result != null and proof.steps <= speculation_budget;
        },
        .call => |call| recipe = call.callee,
    };
    return false;
}

pub const CountEpilogue = struct {
    conversion: mir.InstId,
    range: floating.ExactCountRange,

    fn provesComparison(self: CountEpilogue, f: *const mir.Mir, id: mir.InstId) bool {
        const comparison = address_bounds.UnsignedLimit.fromComparison(f, id) orelse return false;
        return comparison.admits(self.conversion, self.range.max);
    }

    pub fn removes(self: CountEpilogue, f: *const mir.Mir, id: mir.InstId) bool {
        return id == self.conversion or self.provesComparison(f, id);
    }
};

/// Visit only the call path that paired emission follows. The exact count
/// proof then visits direct-return wrappers below an epilogue until the
/// next conversion or the leaf, so each interval is visited once.
pub fn pairedCostEpilogues(gpa: std.mem.Allocator, module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId) ![]const ?CountEpilogue {
    var proofs: []?CountEpilogue = &.{};
    var current = root;
    while (pairStep(module, report, current)) |step| switch (step) {
        .loop => break,
        .call => |call| {
            if (countEpilogue(module, report, current, call)) |proof| {
                if (proofs.len == 0) {
                    proofs = try gpa.alloc(?CountEpilogue, report.recipes.len);
                    @memset(proofs, null);
                }
                proofs[current.index()] = proof;
            }
            current = call.callee;
        },
    };
    return proofs;
}

fn countEpilogue(module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId, call: lanes.Call) ?CountEpilogue {
    const recipe = report.recipes[root.index()];
    const plan = &report.plans[recipe.plan.index()];
    const f = module.functionOf(recipe.function);
    var conversion: mir.InstId = .none;
    for (plan.blocks) |block| {
        if (f.tagOf(f.terminatorOf(block)) == .ret and f.unaryOf(f.terminatorOf(block)) == call.instruction) return null;
        for (f.instsOf(block)) |id| {
            var storage: [6]mir.InstId = undefined;
            const refs = f.operandRefs(id, &storage);
            if (std.mem.indexOfScalar(mir.InstId, refs.fixed, call.instruction) == null and
                std.mem.indexOfScalar(mir.InstId, refs.args, call.instruction) == null) continue;
            if (conversion != .none or f.tagOf(id) != .float_to_int) return null;
            conversion = id;
        }
    }
    if (conversion == .none) return null;
    const range = pairedCountRange(module, report, call.callee) orelse return null;
    if (!range.fitsInteger(f.typeOf(conversion))) return null;
    return .{ .conversion = conversion, .range = range };
}

pub const PairedReduction = struct {
    prefer_umax_i32: bool = false,
    prefer_umax_i64: bool = false,

    fn useMaximum(self: PairedReduction, mask_bits: u8) bool {
        return switch (mask_bits) {
            32 => self.prefer_umax_i32,
            64 => self.prefer_umax_i64,
            else => false,
        };
    }
};

pub fn emitPairedScoped(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId, width: u32, namespace: Namespace, integer_count: bool, reduction: PairedReduction) Error!void {
    if (!canPairDivergent(module, report, root)) return error.UnsupportedRecipe;
    if (needsSqrtPacket(module, report)) try emitSqrtPacket(w, width, namespace);
    for (report.recipes, 0..) |*recipe, index| {
        if (report.plans[recipe.plan.index()].may_iterate) continue;
        var function = try Function.init(gpa, w, module, report, recipe, width, namespace, false);
        defer function.deinit();
        try function.run(.at(index));
    }
    var current = root;
    var return_count = integer_count;
    while (true) {
        const step = pairStep(module, report, current).?;
        const epilogue = if (!return_count and step == .call) countEpilogue(module, report, current, step.call) else null;
        try emitPairedRecipe(gpa, w, module, report, current, width, namespace, step, return_count, epilogue, reduction);
        switch (step) {
            .loop => break,
            .call => |call| {
                current = call.callee;
                return_count = return_count or epilogue != null;
            },
        }
    }
}

fn emitPairedRecipe(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const mir.Module, report: *const lanes.Report, root: lanes.RecipeId, width: u32, namespace: Namespace, step: PairStep, integer_count: bool, epilogue: ?CountEpilogue, reduction: PairedReduction) Error!void {
    const recipe = &report.recipes[root.index()];
    var packets: [2]Function = undefined;
    var initialized: usize = 0;
    defer for (packets[0..initialized]) |*packet| packet.deinit();
    for (&packets, 0..) |*packet, ordinal| {
        packet.* = try Function.init(gpa, w, module, report, recipe, width, namespace, true);
        initialized += 1;
        packet.packet = @intCast(ordinal);
        packet.budget = Value.named("%pair_budget", .{}, .u64, .uniform);
    }
    const first = &packets[0];
    try w.writeAll("  func.func private ");
    try writePairedSymbol(w, root, width, namespace);
    try w.writeByte('(');
    for (&packets, 0..) |*packet, ordinal| {
        for (0..packet.f.param_count) |parameter| {
            if (ordinal != 0 or parameter != 0) try w.writeAll(", ");
            const value = packet.parameter(.at(@intCast(parameter)));
            var buffer: [40]u8 = undefined;
            try w.print("{s}: {s}", .{ value.text(), packet.valueType(&buffer, value) });
        }
    }
    if (first.f.param_count != 0) try w.writeAll(", ");
    for (&packets, 0..) |*packet, ordinal| {
        packet.active = Value.named("%p{d}_active", .{ordinal}, .bool_, .varying);
        var buffer: [40]u8 = undefined;
        try w.print("{s}: {s}, ", .{ packet.active.?.text(), packet.valueType(&buffer, packet.active.?) });
    }
    try w.writeAll("%pair_budget: i64) -> (");
    var returns: [4]Value = undefined;
    for (&packets, 0..) |*packet, ordinal| {
        returns[ordinal * 2] = Value.named("", .{}, if (integer_count) .u64 else packet.f.return_type, .varying);
        returns[ordinal * 2 + 1] = Value.named("", .{}, .bool_, .varying);
    }
    try first.writeCarries(&returns, true);
    try w.writeAll(") attributes {llvm.linkage = #llvm.linkage<internal>} {\n");
    switch (step) {
        .loop => |loop| try emitPairedLoop(gpa, w, &packets, loop, &returns, integer_count, reduction),
        .call => |call| try emitPairedWrapper(gpa, &packets, call, &returns, integer_count, epilogue),
    }
    try w.writeAll("    func.return ");
    try first.writeCarries(&returns, false);
    try w.writeAll(" : ");
    try first.writeCarries(&returns, true);
    try w.writeAll("\n  }\n");
}

const UniformDivergentStep = struct {
    proof: lanes.DivergentInduction,
    snapshot: Value,
    next: Value,
    update: Value,
    guard: Value,

    fn compare(operations: *Operations, limit: u32, counter: Value) Error!Value {
        var buffer: [40]u8 = undefined;
        const ty = operations.valueType(&buffer, counter);
        const in_range = Value.named("%pair_counter_in_range", .{}, .bool_, .uniform);
        const fraction = if (counter.ty.isFloat()) ".0" else "";
        const comparison = if (counter.ty.isFloat()) "cmpf olt" else "cmpi ult";
        try operations.w.print("      %pair_counter_limit = arith.constant {d}{s} : {s}\n", .{ limit, fraction, ty });
        try operations.w.print("      {s} = arith.{s}, {s}, %pair_counter_limit : {s}\n", .{ in_range.text(), comparison, counter.text(), ty });
        return in_range;
    }

    fn emit(operations: *Operations, proof: lanes.DivergentInduction, counter: Value, float_type: TypeId, second_step: bool) Error!UniformDivergentStep {
        std.debug.assert(counter.role == .uniform);
        var buffer: [40]u8 = undefined;
        const ty = operations.valueType(&buffer, counter);
        const suffix = stepSuffix(second_step);
        const one = Value.named("%pair_counter_one{s}", .{suffix}, counter.ty, .uniform);
        var next = Value.named("%pair_counter_next{s}", .{suffix}, counter.ty, .uniform);
        next.integer_bits = counter.integer_bits;
        if (proof.count_result != null) {
            const snapshot = Value.named("%pair_counter_snapshot{s}", .{suffix}, float_type, .uniform);
            const update = Value.named("%pair_counter_update{s}", .{suffix}, float_type, .uniform);
            var float_buffer: [40]u8 = undefined;
            const float_ty = operations.valueType(&float_buffer, snapshot);
            try operations.w.print("      {s} = arith.constant 1 : {s}\n", .{ one.text(), ty });
            try operations.w.print("      {s} = arith.addi {s}, {s} : {s}\n", .{ next.text(), counter.text(), one.text(), ty });
            // A source use of the counter still sees the original float.
            // The exact range proof covers both snapshots of each taken step.
            try operations.w.print("      {s} = arith.uitofp {s} : {s} to {s}\n", .{ snapshot.text(), counter.text(), ty, float_ty });
            try operations.w.print("      {s} = arith.uitofp {s} : {s} to {s}\n", .{ update.text(), next.text(), ty, float_ty });
            return .{
                .proof = proof,
                .snapshot = try operations.promote(snapshot, .varying),
                .next = next,
                .update = try operations.promote(update, .varying),
                .guard = try operations.allLanes(),
            };
        }
        try operations.w.print("      {s} = arith.constant 1.0 : {s}\n", .{ one.text(), ty });
        try operations.w.print("      {s} = arith.addf {s}, {s} : {s}\n", .{ next.text(), counter.text(), one.text(), ty });
        return .{
            .proof = proof,
            .snapshot = try operations.promote(counter, .varying),
            .next = next,
            .update = try operations.promote(next, .varying),
            .guard = try operations.promote(try compare(operations, proof.limit, counter), .varying),
        };
    }
};

fn stepSuffix(second_step: bool) []const u8 {
    return if (second_step) "_second" else "";
}

fn emitPairedLoop(gpa: std.mem.Allocator, w: *std.Io.Writer, packets: *[2]Function, loop: @import("../mir/local_values.zig").Loop, returns: *[4]Value, integer_count: bool, reduction: PairedReduction) Error!void {
    const first = &packets[0];
    // The region starts a full budget, and every paired wrapper has only
    // one iterative call. No caller can spend this budget before the leaf.
    const induction = lanes.divergentInduction(first.module, first.plan, loop);
    const bounded = if (induction) |proof| proof.steps <= speculation_budget else false;
    const exact = if (bounded) induction else null;
    const counter = if (exact) |proof| proof.counter else null;
    const carried = first.plan.block_joins[first.plan.join_offsets[loop.header.index()]..first.plan.join_offsets[loop.header.index() + 1]];
    const stride = Function.DivergentState.carries.index() + carried.len;
    const state = try gpa.alloc(Value, 2 * stride);
    defer gpa.free(state);
    for (packets, 0..) |*packet, ordinal|
        try packet.initializeDivergent(carried, state[ordinal * stride ..][0..stride], exact);
    const counter_slot = if (counter) |id| Function.DivergentState.carries.index() + std.mem.indexOfScalar(lanes.JoinId, carried, id).? else null;
    const counter_type = if (counter_slot) |slot| state[slot].ty else .unit;
    if (counter_slot) |slot| {
        if (exact.?.count_result) |count| {
            state[slot] = Value.named("%pair_counter_initial", .{}, .u32, .uniform);
            state[slot].integer_bits = 32;
            try w.print("    %pair_counter_initial = arith.constant {d} : i32\n", .{count.initial});
        }
        state[stride + slot] = state[slot];
    }
    try w.print("    %pair_result:{d} = scf.while (", .{state.len});
    for (state, 0..) |value, i| {
        if (i != 0) try w.writeAll(", ");
        try w.print("{s} = {s}", .{ Function.divergentValue("test", i, value).text(), value.text() });
    }
    try w.writeAll(") : (");
    try first.writeCarries(state, true);
    try w.writeAll(") -> (");
    try first.writeCarries(state, true);
    try w.writeAll(") {\n");
    var operations = first.primitiveEmitter();
    const active = try first.boolean("ori", Function.divergentValue("test", 0, state[0]), Function.divergentValue("test", stride, state[stride]));
    const any = try operations.anyLaneWithReduction(active, reduction.useMaximum(active.predicate_bits));
    const enter = within: {
        if (exact) |proof| {
            if (proof.count_result != null) {
                // The integer carries already hold the answer on the false
                // guard, so the body need not visit its return edge.
                const slot = counter_slot.?;
                const in_range = try UniformDivergentStep.compare(&operations, proof.limit, Function.divergentValue("test", slot, state[slot]));
                break :within try first.boolean("andi", any, in_range);
            }
            break :within any;
        }
        try w.print("      %pair_zero = arith.constant 0 : i64\n      %pair_more = arith.cmpi ne, %div_test3, %pair_zero : i64\n      %pair_enter = arith.andi {s}, %pair_more : i1\n", .{any.text()});
        break :within Value.named("%pair_enter", .{}, .bool_, .uniform);
    };
    try w.print("      scf.condition({s}) ", .{enter.text()});
    for (state, 0..) |value, i| {
        if (i != 0) try w.writeAll(", ");
        try w.writeAll(Function.divergentValue("test", i, value).text());
    }
    try w.writeAll(" : ");
    try first.writeCarries(state, true);
    try w.writeAll("\n    } do {\n    ^bb0(");
    for (state, 0..) |*value, i| {
        if (i != 0) try w.writeAll(", ");
        value.* = Function.divergentValue("body", i, value.*);
        var buffer: [40]u8 = undefined;
        try w.print("{s}: {s}", .{ value.text(), first.valueType(&buffer, value.*) });
    }
    try w.writeAll("):\n");
    if (!bounded)
        try w.writeAll("      %pair_one = arith.constant 1 : i64\n      %pair_remaining = arith.subi %div_body3, %pair_one : i64\n");
    const remaining = if (bounded) state[Function.DivergentState.budget.index()] else Value.named("%pair_remaining", .{}, .u64, .uniform);
    const step_count: usize = steps: {
        const proof = exact orelse break :steps 1;
        const count = proof.count_result orelse break :steps 1;
        const trips = proof.limit -| count.initial;
        // Only enter on a complete pair of steps. The helper has no effects
        // or checked operations, and each step retains its own activity mask
        // for lane results, even if all lanes finish on the first step.
        break :steps if (trips != 0 and trips % 2 == 0) 2 else 1;
    };
    for (0..step_count) |step| {
        const second_step = step != 0;
        const uniform = if (counter_slot) |slot| try UniformDivergentStep.emit(&operations, exact.?, state[slot], counter_type, second_step) else null;
        for (packets, 0..) |*packet, ordinal| {
            packet.second_step = second_step;
            try packet.stepDivergent(loop, carried, state[ordinal * stride ..][0..stride], remaining, uniform);
        }
    }
    try w.writeAll("      scf.yield ");
    try first.writeCarries(state, false);
    try w.writeAll(" : ");
    try first.writeCarries(state, true);
    try w.writeAll("\n    }\n");
    if (!bounded) {
        const zero = try operations.constantZero(.u64, .uniform);
        try w.print("    %pair_exhausted = arith.cmpi eq, %pair_result#3, {s} : i64\n", .{zero.text()});
    }
    for (packets, 0..) |*packet, ordinal| {
        const offset = ordinal * stride;
        var active_mask = Value.named("%pair_result#{d}", .{offset}, .bool_, .varying);
        active_mask.predicate_bits = state[offset].predicate_bits;
        var packet_operations = packet.primitiveEmitter();
        const answer = state[offset + 1];
        var stored = Value.named("%pair_result#{d}", .{offset + 1}, answer.ty, answer.role);
        stored.integer_bits = answer.integer_bits;
        if (exact != null and exact.?.count_result != null and (!integer_count or stored.integer_bits != 64)) {
            const value = packet_operations.fresh(returns[ordinal * 2].ty, .varying);
            var from: [40]u8 = undefined;
            var to: [40]u8 = undefined;
            try w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{
                value.text(),                               if (integer_count) "extui" else "uitofp", stored.text(),
                packet_operations.valueType(&from, stored), packet_operations.valueType(&to, value),
            });
            returns[ordinal * 2] = value;
        } else returns[ordinal * 2] = stored;
        if (bounded) {
            returns[ordinal * 2 + 1] = try packet_operations.constantZero(.bool_, .varying);
            continue;
        }
        const exhausted = try packet_operations.promote(Value.named("%pair_exhausted", .{}, .bool_, .uniform), .varying);
        returns[ordinal * 2 + 1] = try combineMask(&packet_operations, "andi", try packet_operations.maskAs(active_mask, 1), exhausted);
    }
}

fn emitPairedWrapper(gpa: std.mem.Allocator, packets: *[2]Function, call: lanes.Call, returns: *[4]Value, integer_count: bool, epilogue: ?CountEpilogue) Error!void {
    const first = &packets[0];
    const target = first.report.recipes[call.callee.index()];
    const f = first.f;
    const args = if (f.tagOf(call.instruction) == .call)
        f.callOf(call.instruction).args
    else
        f.indirectCallOf(call.instruction).args;
    const supplied = try gpa.alloc(Value, 2 * args.len + 3);
    defer gpa.free(supplied);
    for (first.plan.blocks) |block| {
        for (packets) |*packet| try packet.beginBlock(block);
        for (f.instsOf(block)) |id| {
            if (epilogue) |count| {
                if (id == count.conversion) {
                    for (packets) |*packet| {
                        packet.values[id.index()] = packet.values[call.instruction.index()].?;
                        packet.values[id.index()].?.ty = f.typeOf(id);
                    }
                    continue;
                }
                if (count.provesComparison(f, id)) {
                    for (packets) |*packet| {
                        var operations = packet.primitiveEmitter();
                        packet.values[id.index()] = try operations.allLanes();
                    }
                    continue;
                }
            }
            if (id != call.instruction) {
                for (packets) |*packet| try packet.instruction(id);
                continue;
            }
            for (packets, 0..) |*packet, ordinal| {
                for (args, target.parameters, supplied[ordinal * args.len ..][0..args.len]) |arg, role, *value|
                    value.* = try packet.promote(packet.values[arg.index()].?, role);
                var operations = packet.primitiveEmitter();
                supplied[2 * args.len + ordinal] = try operations.maskAs(packet.active.?, 1);
            }
            supplied[supplied.len - 1] = first.budget.?;
            var operations = first.primitiveEmitter();
            const called = try operations.invokePaired(call.callee, first.namespace.?, if (integer_count or epilogue != null) .u64 else f.typeOf(id), supplied);
            for (packets, 0..) |*packet, ordinal| {
                packet.values[id.index()] = called[ordinal * 2];
                var packet_operations = packet.primitiveEmitter();
                try addIncomingMask(&packet_operations, &packet.failed, called[ordinal * 2 + 1]);
            }
        }
        const terminal = f.terminatorOf(block);
        if (integer_count and f.tagOf(terminal) == .ret and f.unaryOf(terminal) != call.instruction) {
            const literal = lanes.selectedFloatLiteral(first.module, first.plan, f.unaryOf(terminal)).?;
            const count = lanes.exactCount(literal).?;
            for (packets) |*packet| {
                var operations = packet.primitiveEmitter();
                const value = operations.fresh(.u64, .uniform);
                try packet.w.print("    {s} = arith.constant {d} : i64\n", .{ value.text(), count });
                try packet.mergeReturn(block, value);
            }
        } else for (packets) |*packet| try packet.endBlock(block);
    }
    for (packets, 0..) |*packet, ordinal| {
        returns[ordinal * 2] = packet.result.?;
        returns[ordinal * 2 + 1] = try packet.failureMask();
    }
}

/// Writes private lane variants only; it does not change the ordinary array
/// ABI or replace a surrounding loop without an independent region proof.
/// `width` is supplied by target planning, never chosen by this emitter.
pub fn emit(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const mir.Module, report: *const lanes.Report, width: u32) Error!void {
    return emitIn(gpa, w, module, report, width, null, false);
}

fn emitIn(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const mir.Module, report: *const lanes.Report, width: u32, namespace: ?Namespace, bounded: bool) Error!void {
    if (width < 2 or !std.math.isPowerOfTwo(width)) return error.InvalidShape;
    if (report.outcome != .accepted) return error.RefusedRecipe;
    if (unsupported(module, report) != null) return error.UnsupportedRecipe;
    if (!bounded) for (report.plans) |plan| {
        if (plan.divergent != null) return error.UnsupportedRecipe;
    };
    if (needsSqrtPacket(module, report)) try emitSqrtPacket(w, width, namespace);
    for (report.recipes, 0..) |*recipe, ordinal| {
        var function = try Function.init(gpa, w, module, report, recipe, width, namespace, bounded);
        defer function.deinit();
        try function.run(.at(ordinal));
    }
}

/// Located capability refusal, distinct from the lane analysis and from cost.
/// No unsupported operation can leave a partially emitted graph of clones.
pub fn unsupported(module: *const mir.Module, report: *const lanes.Report) ?CapabilityRefusal {
    for (report.recipes, 0..) |recipe, ordinal| {
        const f = module.functionOf(recipe.function);
        for (f.locals[0..f.param_count]) |ty| if (!lanes.scalarValue(ty)) return .{ .recipe = .at(ordinal), .source = .{ .reason = .unsupported_abi, .function = recipe.function, .instruction = .none } };
        const plan = &report.plans[recipe.plan.index()];
        for (plan.blocks) |block| for (f.instsOf(block)) |id| {
            if (plan.omits(id)) continue;
            const supported = switch (f.tagOf(id)) {
                .load => lanes.scalarValue(f.typeOf(id)),
                .constant => lanes.scalarValue(f.typeOf(id)) or f.typeOf(id) == .unit,
                .store, .call, .call_indirect => true,
                .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right => true,
                .add, .sub, .mul, .div, .rem, .neg => f.typeOf(id).isFloat() or lanes.integerArithmetic(f, id),
                .check => lanes.packetCheck(f, id) or lanes.boundsCheck(f, id),
                .load_indirect => plan.staticRead(id) != null,
                .int_to_float, .float_extend, .float_truncate, .bit_cast => true,
                .float_math => f.floatMathOf(id).operation == .sqrt,
                .float_to_int => f.typeOf(id).integerInfo() != null,
                .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => lanes.scalarValue(f.typeOf(f.binaryOf(id).lhs)),
                else => false,
            };
            if (!supported) return .{ .recipe = .at(ordinal), .source = .{ .reason = .unsupported_operation, .function = recipe.function, .instruction = id } };
        };
    }
    return null;
}

/// Names alias already computed snapshots; a MIR local never implies a stack
/// slot here. Only the normalizing producer decides which definition a load sees.
pub const Value = struct {
    bytes: [40]u8 = undefined,
    len: u8,
    ty: TypeId,
    role: lanes.Role,
    predicate_bits: u8 = 1,
    integer_bits: u8 = 64,

    pub fn named(comptime format: []const u8, args: anytype, ty: TypeId, role: lanes.Role) Value {
        var result: Value = .{ .len = 0, .ty = ty, .role = role };
        const rendered = std.fmt.bufPrint(&result.bytes, format, args) catch @panic("bounded lane SSA name exceeded its buffer");
        result.len = @intCast(rendered.len);
        return result;
    }
    pub fn text(self: *const Value) []const u8 {
        return self.bytes[0..self.len];
    }

    fn callResult(self: Value, ordinal: u8, ty: TypeId, role: lanes.Role) Value {
        return Value.named("{s}#{d}", .{ self.text(), ordinal }, ty, role);
    }
};

const CallResult = struct { value: Value, failure: ?Value, budget: ?Value = null };

pub fn integerPredicate(tag: mir.Inst.Tag, ty: TypeId) []const u8 {
    const signed = if (ty.integerInfo()) |integer| integer.signed else false;
    return switch (tag) {
        .cmp_eq => "eq",
        .cmp_ne => "ne",
        .cmp_lt => if (signed) "slt" else "ult",
        .cmp_le => if (signed) "sle" else "ule",
        .cmp_gt => if (signed) "sgt" else "ugt",
        .cmp_ge => if (signed) "sge" else "uge",
        else => unreachable,
    };
}

/// A stored integer is already in its declared range. MIR arithmetic may
/// still hold a widened result awaiting its check, so its type alone does
/// not justify narrowing the comparison.
pub fn integerComparisonBits(f: *const mir.Mir, id: mir.InstId) ?u8 {
    switch (f.tagOf(id)) {
        .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {},
        else => return null,
    }
    const pair = f.binaryOf(id);
    const ty = f.typeOf(pair.lhs);
    const integer = ty.integerInfo() orelse return null;
    if (integer.bits == 64 or f.typeOf(pair.rhs) != ty) return null;
    const bounds = ty.bounds().?;
    for ([_]mir.InstId{ pair.lhs, pair.rhs }) |operand| switch (f.tagOf(operand)) {
        .load, .load_indirect => {},
        .constant => {
            const value = f.constantOf(operand);
            if (value < bounds.min or value > bounds.max) return null;
        },
        else => return null,
    };
    return integer.bits;
}

/// Shared primitive vector/scalar text for lifted functions and loop bodies.
/// Semantic admission, SSA operands and target shape are supplied by consumers.
pub const Operations = struct {
    w: *std.Io.Writer,
    width: u32,
    temporary: *u64,
    prefix: ?mir.BlockId = null,
    packet: ?u8 = null,
    observe_float_bits: bool = true,

    pub fn fresh(self: *Operations, ty: TypeId, role: lanes.Role) Value {
        const result = if (self.prefix) |header|
            Value.named("%l{d}_t{d}", .{ header.index(), self.temporary.* }, ty, role)
        else if (self.packet) |packet|
            Value.named("%p{d}_t{d}", .{ packet, self.temporary.* }, ty, role)
        else
            Value.named("%t{d}", .{self.temporary.*}, ty, role);
        self.temporary.* += 1;
        return result;
    }
    pub fn shape(self: *const Operations, role: lanes.Role) floating.Shape {
        return if (role == .varying) .{ .vector = self.width } else .scalar;
    }

    fn answerType(self: *const Operations, answer: Value, may_fail: bool, bounded: bool) std.Io.Writer.Error!void {
        var buffer: [40]u8 = undefined;
        if (!may_fail) return self.w.writeAll(self.valueType(&buffer, answer));
        const mask: Value = .{ .len = 0, .ty = .bool_, .role = .varying };
        var mask_buffer: [40]u8 = undefined;
        try self.w.print("({s}, {s}{s})", .{ self.valueType(&buffer, answer), self.valueType(&mask_buffer, mask), if (bounded) ", i64" else "" });
    }

    fn constantZero(self: *Operations, ty: TypeId, role: lanes.Role) std.Io.Writer.Error!Value {
        const value = self.fresh(ty, role);
        var buffer: [40]u8 = undefined;
        const zero = if (ty.isFloat()) "0x0" else "0";
        const value_type = self.valueType(&buffer, value);
        if (role == .varying)
            try self.w.print("    {s} = arith.constant dense<{s}> : {s}\n", .{ value.text(), zero, value_type })
        else
            try self.w.print("    {s} = arith.constant {s} : {s}\n", .{ value.text(), zero, value_type });
        return value;
    }

    pub fn allLanes(self: *Operations) std.Io.Writer.Error!Value {
        const mask = self.fresh(.bool_, .varying);
        var buffer: [40]u8 = undefined;
        try self.w.print("    {s} = arith.constant dense<true> : {s}\n", .{ mask.text(), self.valueType(&buffer, mask) });
        return mask;
    }

    fn anyLane(self: *Operations, mask: Value) std.Io.Writer.Error!Value {
        return self.anyLaneWithReduction(mask, false);
    }

    fn anyLaneWithReduction(self: *Operations, mask: Value, unsigned_max: bool) std.Io.Writer.Error!Value {
        const any = self.fresh(.bool_, .uniform);
        var buffer: [40]u8 = undefined;
        var word_buffer: [40]u8 = undefined;
        var word = any;
        if (mask.predicate_bits != 1) {
            word = self.fresh(.bool_, .uniform);
            word.predicate_bits = mask.predicate_bits;
        }
        const word_type = self.valueType(&word_buffer, word);
        try self.w.print("    {s} = vector.reduction <{s}>, {s} : {s} into {s}\n", .{ word.text(), if (unsigned_max) "maxui" else "or", mask.text(), self.valueType(&buffer, mask), word_type });
        if (mask.predicate_bits != 1) {
            const zero = self.fresh(.bool_, .uniform);
            try self.w.print("    {s} = arith.constant 0 : {s}\n", .{ zero.text(), word_type });
            try self.w.print("    {s} = arith.cmpi ne, {s}, {s} : {s}\n", .{ any.text(), word.text(), zero.text(), word_type });
        }
        return any;
    }

    fn maskAs(self: *Operations, mask: Value, bits: u8) std.Io.Writer.Error!Value {
        if (mask.predicate_bits == bits) return mask;
        var result = self.fresh(.bool_, mask.role);
        result.predicate_bits = bits;
        var from: [40]u8 = undefined;
        var to: [40]u8 = undefined;
        try self.w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{
            result.text(),               if (bits > mask.predicate_bits) "extsi" else "trunci",
            mask.text(),                 self.valueType(&from, mask),
            self.valueType(&to, result),
        });
        return result;
    }

    fn results(answer: Value, may_fail: bool, bounded: bool) CallResult {
        return if (may_fail) .{
            .value = answer.callResult(0, answer.ty, answer.role),
            .failure = answer.callResult(1, .bool_, .varying),
            .budget = if (bounded) answer.callResult(2, .u64, .uniform) else null,
        } else .{ .value = answer, .failure = null };
    }

    fn invoke(self: *Operations, recipe: lanes.RecipeId, scope: ?Namespace, answer: Value, args: []const Value, active: ?Value, budget: ?Value) std.Io.Writer.Error!CallResult {
        const may_fail = active != null;
        const result_count: []const u8 = if (budget != null) ":3" else if (may_fail) ":2" else "";
        try self.w.print("    {s}{s} = func.call ", .{ answer.text(), result_count });
        try writeScopedSymbol(self.w, recipe, self.width, scope);
        try self.w.writeByte('(');
        for (args, 0..) |arg, i| {
            if (i != 0) try self.w.writeAll(", ");
            try self.w.writeAll(arg.text());
        }
        if (active) |mask| {
            if (args.len != 0) try self.w.writeAll(", ");
            try self.w.writeAll(mask.text());
        }
        if (budget) |remaining| try self.w.print(", {s}", .{remaining.text()});
        try self.w.writeAll(") : (");
        for (args, 0..) |arg, i| {
            if (i != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.writeAll(self.valueType(&buffer, arg));
        }
        if (active) |mask| {
            if (args.len != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.writeAll(self.valueType(&buffer, mask));
        }
        if (budget != null) try self.w.writeAll(", i64");
        try self.w.writeAll(") -> ");
        try self.answerType(answer, may_fail, budget != null);
        try self.w.writeByte('\n');
        return results(answer, may_fail, budget != null);
    }

    fn yieldAnswer(self: *Operations, returned: CallResult) std.Io.Writer.Error!void {
        var buffer: [40]u8 = undefined;
        const ty = self.valueType(&buffer, returned.value);
        if (returned.failure) |failure| {
            var failed_buffer: [40]u8 = undefined;
            const mask_type = self.valueType(&failed_buffer, failure);
            if (returned.budget) |remaining| {
                try self.w.print("      scf.yield {s}, {s}, {s} : {s}, {s}, i64\n", .{ returned.value.text(), failure.text(), remaining.text(), ty, mask_type });
            } else try self.w.print("      scf.yield {s}, {s} : {s}, {s}\n", .{ returned.value.text(), failure.text(), ty, mask_type });
        } else try self.w.print("      scf.yield {s} : {s}\n", .{ returned.value.text(), ty });
    }

    pub fn call(self: *Operations, recipe: lanes.RecipeId, scope: ?Namespace, answer: Value, args: []const Value, plan: *const lanes.FunctionPlan, active: ?Value, prior_failure: ?Value, budget: ?Value) std.Io.Writer.Error!CallResult {
        const remaining = if (plan.may_iterate) budget else null;
        const may_fail = plan.may_fail or remaining != null;
        const incoming = if (may_fail) try self.maskAs(active orelse try self.allLanes(), 1) else null;
        if (!plan.may_iterate or (active == null and prior_failure == null)) return self.invoke(recipe, scope, answer, args, incoming, remaining);

        // A speculative scalar result can be a later loop bound. Stay out of
        // dynamic work once replay is certain, or when no lane takes the call.
        var run = if (active) |mask| try self.anyLane(mask) else null;
        if (prior_failure) |mask| {
            const failed = try self.anyLane(mask);
            const false_value = try self.constantZero(.bool_, .uniform);
            const passed = self.fresh(.bool_, .uniform);
            try self.w.print("    {s} = arith.cmpi eq, {s}, {s} : i1\n", .{ passed.text(), failed.text(), false_value.text() });
            if (run) |entered| {
                const both = self.fresh(.bool_, .uniform);
                try self.w.print("    {s} = arith.andi {s}, {s} : i1\n", .{ both.text(), entered.text(), passed.text() });
                run = both;
            } else run = passed;
        }
        const result_count: []const u8 = if (remaining != null) ":3" else if (may_fail) ":2" else "";
        try self.w.print("    {s}{s} = scf.if {s} -> ", .{ answer.text(), result_count, run.?.text() });
        if (!may_fail) try self.w.writeByte('(');
        try self.answerType(answer, may_fail, remaining != null);
        if (!may_fail) try self.w.writeByte(')');
        try self.w.writeAll(" {\n");
        const inner = self.fresh(answer.ty, answer.role);
        try self.yieldAnswer(try self.invoke(recipe, scope, inner, args, incoming, remaining));
        try self.w.writeAll("    } else {\n");
        try self.yieldAnswer(.{
            .value = try self.constantZero(answer.ty, answer.role),
            .failure = if (may_fail) try self.constantZero(.bool_, .varying) else null,
            .budget = remaining,
        });
        try self.w.writeAll("    }\n");
        return results(answer, may_fail, remaining != null);
    }

    fn invokePaired(self: *Operations, recipe: lanes.RecipeId, scope: Namespace, ty: TypeId, supplied: []const Value) std.Io.Writer.Error![4]Value {
        const pair = self.fresh(ty, .varying);
        const returns: [4]Value = .{
            pair.callResult(0, ty, .varying), pair.callResult(1, .bool_, .varying),
            pair.callResult(2, ty, .varying), pair.callResult(3, .bool_, .varying),
        };
        try self.w.print("    {s}:4 = func.call ", .{pair.text()});
        try writePairedSymbol(self.w, recipe, self.width, scope);
        try self.w.writeByte('(');
        for (supplied, 0..) |arg, i| {
            if (i != 0) try self.w.writeAll(", ");
            try self.w.writeAll(arg.text());
        }
        try self.w.writeAll(") : (");
        for (supplied, 0..) |arg, i| {
            if (i != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.writeAll(self.valueType(&buffer, arg));
        }
        try self.w.writeAll(") -> (");
        for (returns, 0..) |part, i| {
            if (i != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.writeAll(self.valueType(&buffer, part));
        }
        try self.w.writeAll(")\n");
        return returns;
    }

    pub fn pairedCall(self: *Operations, gpa: std.mem.Allocator, recipe: lanes.RecipeId, scope: Namespace, answer: Value, args: []const Value, budget: Value) ComputationError!CallResult {
        const width = self.width / 2;
        var packet = self.*;
        packet.width = width;
        const supplied = try gpa.alloc(Value, 2 * args.len + 3);
        defer gpa.free(supplied);
        for (0..2) |ordinal| for (args, supplied[ordinal * args.len ..][0..args.len]) |arg, *part| {
            part.* = arg;
            if (arg.role == .uniform) continue;
            part.* = packet.fresh(arg.ty, .varying);
            var wide: [40]u8 = undefined;
            var narrow: [40]u8 = undefined;
            try self.w.print("    {s} = vector.extract_strided_slice {s} {{offsets = [{d}], sizes = [{d}], strides = [1]}} : {s} to {s}\n", .{
                part.text(), arg.text(), ordinal * width, width, self.valueType(&wide, arg), packet.valueType(&narrow, part.*),
            });
        };
        const active = try packet.allLanes();
        supplied[supplied.len - 3 ..][0..3].* = .{ active, active, budget };
        const returns = try packet.invokePaired(recipe, scope, answer.ty, supplied);
        const mask = self.fresh(.bool_, .varying);
        for ([_]Value{ answer, mask }, 0..) |result, i| {
            var intermediate = try self.constantZero(result.ty, .varying);
            for (0..2) |ordinal| {
                const part = returns[ordinal * 2 + i];
                const merged = if (ordinal == 1) result else self.fresh(result.ty, .varying);
                var narrow: [40]u8 = undefined;
                var wide: [40]u8 = undefined;
                try self.w.print("    {s} = vector.insert_strided_slice {s}, {s} {{offsets = [{d}], strides = [1]}} : {s} into {s}\n", .{
                    merged.text(), part.text(), intermediate.text(), ordinal * width, packet.valueType(&narrow, part), self.valueType(&wide, result),
                });
                intermediate = merged;
            }
        }
        return .{ .value = answer, .failure = mask };
    }

    pub fn valueType(self: *const Operations, buffer: *[40]u8, value: Value) []const u8 {
        return typeName(buffer, value, self.width);
    }
    pub fn typeName(buffer: *[40]u8, value: Value, width: u32) []const u8 {
        const element = if (value.ty == .bool_) switch (value.predicate_bits) {
            1 => "i1",
            32 => "i32",
            64 => "i64",
            else => unreachable,
        } else if (value.ty.isFloat()) floating.floatType(value.ty.floatBits().?) else switch (value.integer_bits) {
            8 => "i8",
            16 => "i16",
            32 => "i32",
            64 => "i64",
            128 => "i128",
            else => unreachable,
        };
        return floating.shapedType(buffer, element, if (value.role == .varying) .{ .vector = width } else .scalar);
    }
    pub fn promote(self: *Operations, value: Value, role: lanes.Role) ComputationError!Value {
        if (value.role == role) return value;
        std.debug.assert(value.role == .uniform and role == .varying);
        var result = self.fresh(value.ty, role);
        result.predicate_bits = value.predicate_bits;
        result.integer_bits = value.integer_bits;
        var from: [40]u8 = undefined;
        var to: [40]u8 = undefined;
        try self.w.print("    {s} = vector.broadcast {s} : {s} to {s}\n", .{ result.text(), value.text(), self.valueType(&from, value), self.valueType(&to, result) });
        return result;
    }

    pub fn resizeInteger(self: *Operations, value: Value, bits: u8) std.Io.Writer.Error!Value {
        const integer = value.ty.integerInfo() orelse return value;
        if (value.integer_bits == bits) return value;
        var result = self.fresh(value.ty, value.role);
        result.integer_bits = bits;
        const operation = if (bits < value.integer_bits) "trunci" else if (integer.signed) "extsi" else "extui";
        var from: [40]u8 = undefined;
        var to: [40]u8 = undefined;
        try self.w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{
            result.text(), operation, value.text(), self.valueType(&from, value), self.valueType(&to, result),
        });
        return result;
    }

    pub fn canonical(self: *Operations, result: Value, raw: Value) ComputationError!void {
        const unordered = self.fresh(.bool_, result.role);
        const quiet = self.fresh(result.ty, result.role);
        try floating.writeCanonicalNan(self.w, .{ .raw = raw.text()[1..], .result = result.text()[1..], .unordered = unordered.text()[1..], .quiet = quiet.text()[1..] }, result.ty.floatBits().?, .{ .shape = self.shape(result.role), .select_types = .predicate_and_value }, {}, newline);
    }
    pub fn write(self: *Operations, f: *const mir.Mir, id: mir.InstId, result: Value, operands: [2]?Value) ComputationError!void {
        const tag = f.tagOf(id);
        const role = result.role;
        var buffer: [40]u8 = undefined;
        const ty = self.valueType(&buffer, result);
        switch (f.tagOf(id)) {
            .constant => {
                if (result.ty == .bool_) {
                    try self.w.print("    {s} = arith.constant {d} : i1\n", .{ result.text(), @intFromBool(f.constantOf(id) != 0) });
                } else if (result.ty.isFloat()) {
                    try self.w.print("    {s} = arith.constant 0x{X} : {s}\n", .{ result.text(), floating.constantBits(f.floatConstantOf(id), result.ty.floatBits().?), ty });
                } else {
                    // Scalar MIR holds checked integers in widened words;
                    // preserve that reading until a conversion boundary.
                    const word: i64 = @truncate(f.constantOf(id));
                    try self.w.print("    {s} = arith.constant {d} : {s}\n", .{ result.text(), word, ty });
                }
            },
            .int_to_float => {
                const value = operands[0].?;
                const integer = value.ty.integerInfo().?;
                var from_buffer: [40]u8 = undefined;
                const from = self.valueType(&from_buffer, value);
                var narrowed: [40]u8 = undefined;
                var element_buffer: [8]u8 = undefined;
                var element_writer = std.Io.Writer.fixed(&element_buffer);
                try element_writer.print("i{d}", .{integer.bits});
                const storage_type = floating.shapedType(&narrowed, element_writer.buffered(), self.shape(value.role));
                const operand = if (integer.bits < 64) make: {
                    const temporary = self.fresh(value.ty, value.role);
                    try self.w.print("    {s} = arith.trunci {s} : {s} to {s}\n", .{ temporary.text(), value.text(), from, storage_type });
                    break :make temporary;
                } else value;
                try self.w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{ result.text(), if (integer.signed) "sitofp" else "uitofp", operand.text(), storage_type, ty });
            },
            .float_extend, .float_truncate => {
                const value = operands[0].?;
                const raw = if (self.observe_float_bits) self.fresh(result.ty, role) else result;
                var from_buffer: [40]u8 = undefined;
                try self.w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{ raw.text(), if (tag == .float_extend) "extf" else "truncf", value.text(), self.valueType(&from_buffer, value), ty });
                if (self.observe_float_bits) try self.canonical(result, raw);
            },
            .bit_cast => {
                const value = operands[0].?;
                var from_buffer: [40]u8 = undefined;
                const from = self.valueType(&from_buffer, value);
                var word_buffer: [40]u8 = undefined;
                const narrow = floating.shapedType(&word_buffer, "i32", self.shape(role));
                // The MIR verifier pairs each float with its exact unsigned
                // word. Widening the result is separate from reinterpreting it.
                if (value.ty == .f32) {
                    const bits = self.fresh(result.ty, role);
                    try self.w.print("    {s} = arith.bitcast {s} : {s} to {s}\n", .{ bits.text(), value.text(), from, narrow });
                    try self.w.print("    {s} = arith.extui {s} : {s} to {s}\n", .{ result.text(), bits.text(), narrow, ty });
                } else if (result.ty == .f32) {
                    const bits = self.fresh(value.ty, role);
                    try self.w.print("    {s} = arith.trunci {s} : {s} to {s}\n", .{ bits.text(), value.text(), from, narrow });
                    try self.w.print("    {s} = arith.bitcast {s} : {s} to {s}\n", .{ result.text(), bits.text(), narrow, ty });
                } else {
                    try self.w.print("    {s} = arith.bitcast {s} : {s} to {s}\n", .{ result.text(), value.text(), from, ty });
                }
            },
            .shift_left, .shift_right => {
                const a = try self.promote(operands[0].?, role);
                const b = try self.promote(operands[1].?, role);
                try writeShift(self.w, tag, result.ty, self.shape(role), ty, result.text(), a.text(), b.text());
            },
            .bit_and, .bit_xor, .bit_or, .add, .sub, .mul, .div => {
                const a = try self.promote(operands[0].?, role);
                const b = try self.promote(operands[1].?, role);
                if (!result.ty.isFloat()) {
                    // The region proves affine arithmetic or checks the
                    // widened result before committing the packet.
                    std.debug.assert(result.ty.integerInfo() != null);
                    const operation = switch (tag) {
                        .bit_and => "andi",
                        .bit_or => "ori",
                        .bit_xor => "xori",
                        .add => "addi",
                        .sub => "subi",
                        .mul => "muli",
                        else => unreachable,
                    };
                    try self.w.print("    {s} = arith.{s} {s}, {s} : {s}\n", .{ result.text(), operation, a.text(), b.text(), ty });
                    return;
                }
                const raw = if (self.observe_float_bits) self.fresh(result.ty, role) else result;
                const operation = switch (tag) {
                    .add => "addf",
                    .sub => "subf",
                    .mul => "mulf",
                    .div => "divf",
                    else => unreachable,
                };
                try self.w.print("    {s} = arith.{s} {s}, {s} : {s}\n", .{ raw.text(), operation, a.text(), b.text(), ty });
                if (self.observe_float_bits) try self.canonical(result, raw);
            },
            .neg => try self.w.print("    {s} = arith.negf {s} : {s}\n", .{ result.text(), operands[0].?.text(), ty }),
            .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                const a = try self.promote(operands[0].?, role);
                const b = try self.promote(operands[1].?, role);
                const predicate = if (a.ty.isFloat()) switch (tag) {
                    .cmp_eq => "oeq",
                    .cmp_ne => "une",
                    .cmp_lt => "olt",
                    .cmp_le => "ole",
                    .cmp_gt => "ogt",
                    .cmp_ge => "oge",
                    else => unreachable,
                } else integerPredicate(tag, a.ty);
                var operand_buffer: [40]u8 = undefined;
                try self.w.print("    {s} = arith.cmp{s} {s}, {s}, {s} : {s}\n", .{ result.text(), if (a.ty.isFloat()) "f" else "i", predicate, a.text(), b.text(), self.valueType(&operand_buffer, a) });
            },
            else => unreachable, // Admission supplies a primitive numerical instruction.
        }
    }
};

/// Use a bounded shift count even in lanes whose result will be zero.
pub fn writeShift(w: *std.Io.Writer, tag: mir.Inst.Tag, ty: TypeId, shape: floating.Shape, value_type: []const u8, result: []const u8, left: []const u8, right: []const u8) std.Io.Writer.Error!void {
    const bits = ty.integerInfo().?.bits;
    const prefix = if (shape == .scalar) "" else "dense<";
    const suffix = if (shape == .scalar) "" else ">";
    try w.print("    {0s}_width = arith.constant {1s}{2d}{3s} : {4s}\n", .{ result, prefix, bits, suffix, value_type });
    try w.print("    {0s}_zero = arith.constant {1s}0{2s} : {3s}\n", .{ result, prefix, suffix, value_type });
    try w.print("    {0s}_fits = arith.cmpi ult, {1s}, {0s}_width : {2s}\n", .{ result, right, value_type });
    var predicate_buffer: [40]u8 = undefined;
    const predicate = floating.shapedType(&predicate_buffer, "i1", shape);
    const select_prefix = if (shape == .scalar) "" else predicate;
    const select_separator = if (shape == .scalar) "" else ", ";
    try w.print("    {0s}_count = arith.select {0s}_fits, {1s}, {0s}_zero : {2s}{3s}{4s}\n", .{ result, right, select_prefix, select_separator, value_type });
    try w.print("    {0s}_shifted = arith.{1s} {2s}, {0s}_count : {3s}\n", .{ result, if (tag == .shift_left) "shli" else "shrui", left, value_type });
    const shifted = if (tag == .shift_left and bits < 64) masked: {
        try w.print("    {0s}_mask = arith.constant {1s}{2d}{3s} : {4s}\n", .{ result, prefix, ty.bounds().?.max, suffix, value_type });
        try w.print("    {0s}_masked = arith.andi {0s}_shifted, {0s}_mask : {1s}\n", .{ result, value_type });
        break :masked "_masked";
    } else "_shifted";
    try w.print("    {0s} = arith.select {0s}_fits, {0s}{1s}, {0s}_zero : {2s}{3s}{4s}\n", .{ result, shifted, select_prefix, select_separator, value_type });
}

pub fn combineMask(operations: *Operations, op: []const u8, lhs: Value, rhs: Value) std.Io.Writer.Error!Value {
    const result = operations.fresh(.bool_, .varying);
    var buffer: [40]u8 = undefined;
    try operations.w.print("    {s} = arith.{s} {s}, {s} : {s}\n", .{ result.text(), op, lhs.text(), rhs.text(), operations.valueType(&buffer, result) });
    return result;
}

/// Read only lanes whose checked index and control predicates both hold.
pub fn checkedGather(operations: *Operations, base: []const u8, index_value: Value, predicate_value: Value, control: ?Value, result: Value, bytes: u64, offset_bits: u8, storage_type: []const u8) ComputationError!void {
    var index = try operations.promote(index_value, .varying);
    if (index.integer_bits != offset_bits) {
        var converted = operations.fresh(.u64, .varying);
        converted.integer_bits = offset_bits;
        var from_buffer: [40]u8 = undefined;
        var to_buffer: [40]u8 = undefined;
        try operations.w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{
            converted.text(),                            if (offset_bits == 32) "trunci" else "extui",
            index.text(),                                operations.valueType(&from_buffer, index),
            operations.valueType(&to_buffer, converted),
        });
        index = converted;
    }
    const predicate = try operations.maskAs(try operations.promote(predicate_value, .varying), 1);
    const active = if (control) |guard|
        try combineMask(operations, "andi", predicate, try operations.maskAs(guard, 1))
    else
        predicate;
    const stride = operations.fresh(.u64, .varying);
    const offsets = operations.fresh(.u64, .varying);
    const pointers = operations.fresh(.u64, .varying);
    const zeros = operations.fresh(result.ty, .varying);
    var index_buffer: [40]u8 = undefined;
    var mask_buffer: [40]u8 = undefined;
    const index_type = operations.valueType(&index_buffer, index);
    const mask_type = operations.valueType(&mask_buffer, active);
    const w = operations.w;
    try w.print("    {s} = arith.constant dense<{d}> : {s}\n", .{ stride.text(), bytes, index_type });
    try w.print("    {s} = arith.muli {s}, {s} : {s}\n", .{ offsets.text(), index.text(), stride.text(), index_type });
    try w.print("    {s} = llvm.getelementptr {s}[{s}] : (!llvm.ptr, {s}) -> vector<{d}x!llvm.ptr>, i8\n", .{ pointers.text(), base, offsets.text(), index_type, operations.width });
    try w.print("    {s} = arith.constant dense<0x0> : {s}\n", .{ zeros.text(), storage_type });
    // Pointer formation makes no inbounds claim. Only the masked intrinsic
    // accesses memory, so an inactive lane never dereferences its address.
    try w.print("    {s} = llvm.intr.masked.gather {s}, {s}, {s} {{alignment = {d} : i32}} : (vector<{d}x!llvm.ptr>, {s}, {s}) -> {s}\n", .{
        result.text(), pointers.text(), active.text(), zeros.text(), bytes, operations.width, mask_type, storage_type, storage_type,
    });
}

pub fn addIncomingMask(operations: *Operations, destination: *?Value, mask: Value) std.Io.Writer.Error!void {
    destination.* = if (destination.*) |prior| try combineMask(operations, "ori", prior, mask) else mask;
}

pub fn recordFailure(operations: *Operations, failed: *?Value, active: ?Value, bad: Value) ComputationError!void {
    const lanes_bad = try operations.promote(bad, .varying);
    const failure = if (active) |mask| try combineMask(operations, "andi", try operations.maskAs(mask, 1), lanes_bad) else lanes_bad;
    try addIncomingMask(operations, failed, failure);
}

fn rangeFailure(operations: *Operations, raw: Value, target: TypeId, kind: mir.TrapKind) ComputationError!Value {
    const signed = raw.ty.integerInfo().?.signed;
    const bounds = target.bounds().?;
    // Overflow checks inspect the widened arithmetic result. Conversion
    // checks inspect an already valid value of its declared source type.
    const source_bounds = if (kind == .conversion_out_of_range) raw.ty.bounds().? else TypeId.boundsOf(signed, 64);
    const low = if (source_bounds.min < bounds.min)
        try integerCompare(operations, "slt", raw, try integerConstant(operations, raw, @intCast(bounds.min)))
    else
        null;
    const high = if (source_bounds.max > bounds.max)
        try integerCompare(operations, if (signed) "sgt" else "ugt", raw, try integerConstant(operations, raw, @intCast(bounds.max)))
    else
        null;
    if (low == null) return high orelse operations.constantZero(.bool_, raw.role);
    if (high == null) return low.?;
    const failure = operations.fresh(.bool_, raw.role);
    var buffer: [40]u8 = undefined;
    try operations.w.print("    {s} = arith.ori {s}, {s} : {s}\n", .{ failure.text(), high.?.text(), low.?.text(), operations.valueType(&buffer, failure) });
    return failure;
}

fn fullWidthFailure(operations: *Operations, tag: mir.Inst.Tag, value: Value, operands: [2]?Value) ComputationError!Value {
    const lhs = try operations.promote(operands[0].?, value.role);
    const rhs = try operations.promote(operands[1].?, value.role);
    const signed = value.ty.integerInfo().?.signed;
    var value_buffer: [40]u8 = undefined;
    const ty = operations.valueType(&value_buffer, value);
    // LLVM 21 AArch64 can disagree between packet commit and scalar replay
    // when reducing overflow flags extracted from a vector intrinsic. Form
    // the exact lane predicates from ordinary integer operations instead.
    if (value.role == .varying) {
        if (tag == .mul) return fullWidthProductFailure(operations, value, lhs, rhs, signed, ty);
        std.debug.assert(tag == .add or tag == .sub);
        const addition = tag == .add;
        const w = operations.w;
        try w.print("    {s} = arith.{s} {s}, {s} : {s}\n", .{ value.text(), if (addition) "addi" else "subi", lhs.text(), rhs.text(), ty });
        if (!signed) return integerCompare(operations, "ult", if (addition) value else lhs, if (addition) lhs else rhs);

        // Signed overflow always changes the result's sign from the left
        // operand. Addition also needs equal input signs, subtraction
        // needs different input signs.
        const changed = operations.fresh(value.ty, .varying);
        const signs = operations.fresh(value.ty, .varying);
        const overflow = operations.fresh(value.ty, .varying);
        try w.print("    {s} = arith.xori {s}, {s} : {s}\n", .{ changed.text(), value.text(), lhs.text(), ty });
        try w.print("    {s} = arith.xori {s}, {s} : {s}\n", .{ signs.text(), if (addition) value.text() else lhs.text(), rhs.text(), ty });
        try w.print("    {s} = arith.andi {s}, {s} : {s}\n", .{ overflow.text(), changed.text(), signs.text(), ty });
        return integerCompare(operations, "slt", overflow, try integerConstant(operations, value, 0));
    }
    const flag = operations.fresh(.bool_, value.role);
    const aggregate = operations.fresh(value.ty, value.role);
    var mask_buffer: [40]u8 = undefined;
    const mask = operations.valueType(&mask_buffer, flag);
    try operations.w.print("    {s} = \"llvm.intr.{s}{s}.with.overflow\"({s}, {s}) : ({s}, {s}) -> !llvm.struct<({s}, {s})>\n", .{
        aggregate.text(), if (signed) "s" else "u", @tagName(tag), lhs.text(), rhs.text(), ty, ty, ty, mask,
    });
    try operations.w.print("    {s} = llvm.extractvalue {s}[0] : !llvm.struct<({s}, {s})>\n", .{ value.text(), aggregate.text(), ty, mask });
    try operations.w.print("    {s} = llvm.extractvalue {s}[1] : !llvm.struct<({s}, {s})>\n", .{ flag.text(), aggregate.text(), ty, mask });
    return flag;
}

fn fullWidthProductFailure(operations: *Operations, value: Value, lhs: Value, rhs: Value, signed: bool, narrow: []const u8) std.Io.Writer.Error!Value {
    // Any two 64-bit operands have an exact product in a 128-bit lane.
    // A truncation that cannot round-trip was outside the source range.
    var product = operations.fresh(value.ty, .varying);
    product.integer_bits = 128;
    const wide_lhs = operations.fresh(value.ty, .varying);
    const wide_rhs = operations.fresh(value.ty, .varying);
    var round_trip = operations.fresh(value.ty, .varying);
    round_trip.integer_bits = product.integer_bits;
    var buffer: [40]u8 = undefined;
    const wide = operations.valueType(&buffer, product);
    const extend = if (signed) "extsi" else "extui";
    const w = operations.w;
    try w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{ wide_lhs.text(), extend, lhs.text(), narrow, wide });
    try w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{ wide_rhs.text(), extend, rhs.text(), narrow, wide });
    try w.print("    {s} = arith.muli {s}, {s} : {s}\n", .{ product.text(), wide_lhs.text(), wide_rhs.text(), wide });
    try w.print("    {s} = arith.trunci {s} : {s} to {s}\n", .{ value.text(), product.text(), wide, narrow });
    try w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{ round_trip.text(), extend, value.text(), narrow, wide });
    return integerCompare(operations, "ne", product, round_trip);
}

fn integerConstant(operations: *Operations, like: Value, number: i64) std.Io.Writer.Error!Value {
    const result = operations.fresh(like.ty, like.role);
    var buffer: [40]u8 = undefined;
    const ty = operations.valueType(&buffer, result);
    if (result.role == .varying)
        try operations.w.print("    {s} = arith.constant dense<{d}> : {s}\n", .{ result.text(), number, ty })
    else
        try operations.w.print("    {s} = arith.constant {d} : {s}\n", .{ result.text(), number, ty });
    return result;
}

fn integerCompare(operations: *Operations, predicate: []const u8, lhs: Value, rhs: Value) std.Io.Writer.Error!Value {
    const result = operations.fresh(.bool_, lhs.role);
    var buffer: [40]u8 = undefined;
    try operations.w.print("    {s} = arith.cmpi {s}, {s}, {s} : {s}\n", .{ result.text(), predicate, lhs.text(), rhs.text(), operations.valueType(&buffer, lhs) });
    return result;
}

fn floatBound(operations: *Operations, value: Value, ty: []const u8, bound: f64) std.Io.Writer.Error!Value {
    const result = operations.fresh(value.ty, value.role);
    const bits = floating.constantBits(bound, value.ty.floatBits().?);
    if (value.role == .varying)
        try operations.w.print("    {s} = arith.constant dense<0x{X}> : {s}\n", .{ result.text(), bits, ty })
    else
        try operations.w.print("    {s} = arith.constant 0x{X} : {s}\n", .{ result.text(), bits, ty });
    return result;
}

pub fn floatToInteger(operations: *Operations, result: Value, raw: Value, narrow: bool) ComputationError!Value {
    const integer = result.ty.integerInfo().?;
    const bits = if (narrow) @min(integer.bits, 32) else integer.bits;
    const input = try operations.promote(raw, result.role);
    const width = input.ty.floatBits().?;
    const bounds = floating.FloatToIntBounds.of(integer.signed, bits, width);
    var float_buffer: [40]u8 = undefined;
    const float_ty = operations.valueType(&float_buffer, input);
    const upper = try floatBound(operations, input, float_ty, bounds.upper);
    const lower = try floatBound(operations, input, float_ty, bounds.lower);
    const high_or_nan = operations.fresh(.bool_, input.role);
    const low = operations.fresh(.bool_, input.role);
    const failure = operations.fresh(.bool_, input.role);
    const zero = try operations.constantZero(input.ty, input.role);
    const safe = operations.fresh(input.ty, input.role);
    var mask_buffer: [40]u8 = undefined;
    var conversion_buffer: [40]u8 = undefined;
    var result_buffer: [40]u8 = undefined;
    const mask_ty = operations.valueType(&mask_buffer, failure);
    const w = operations.w;
    try w.print("    {s} = arith.cmpf uge, {s}, {s} : {s}\n", .{ high_or_nan.text(), input.text(), upper.text(), float_ty });
    try w.print("    {s} = arith.cmpf {s}, {s}, {s} : {s}\n", .{ low.text(), if (bounds.lower_inclusive) "olt" else "ole", input.text(), lower.text(), float_ty });
    try w.print("    {s} = arith.ori {s}, {s} : {s}\n", .{ failure.text(), high_or_nan.text(), low.text(), mask_ty });
    // LLVM's conversions require a representable truncation, even when the
    // result cannot be committed. Scalar replay reports the precise trap.
    if (input.role == .varying)
        try w.print("    {s} = arith.select {s}, {s}, {s} : {s}, {s}\n", .{ safe.text(), failure.text(), zero.text(), input.text(), mask_ty, float_ty })
    else
        try w.print("    {s} = arith.select {s}, {s}, {s} : {s}\n", .{ safe.text(), failure.text(), zero.text(), input.text(), float_ty });
    var converted = result;
    if (bits <= 32) {
        converted = operations.fresh(result.ty, result.role);
        converted.integer_bits = 32;
    }
    const conversion_ty = operations.valueType(&conversion_buffer, converted);
    try w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{
        converted.text(), if (integer.signed) "fptosi" else "fptoui", safe.text(), float_ty, conversion_ty,
    });
    if (bits <= 32) try w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{
        result.text(), if (integer.signed) "extsi" else "extui", converted.text(), conversion_ty, operations.valueType(&result_buffer, result),
    });
    return failure;
}

fn safeDivisor(operations: *Operations, divisor: Value, bad: Value) std.Io.Writer.Error!Value {
    const result = operations.fresh(divisor.ty, divisor.role);
    const one = try integerConstant(operations, divisor, 1);
    var buffer: [40]u8 = undefined;
    const ty = operations.valueType(&buffer, divisor);
    var predicate_buffer: [40]u8 = undefined;
    if (bad.role == .varying)
        try operations.w.print("    {s} = arith.select {s}, {s}, {s} : {s}, {s}\n", .{ result.text(), bad.text(), one.text(), divisor.text(), operations.valueType(&predicate_buffer, bad), ty })
    else
        try operations.w.print("    {s} = arith.select {s}, {s}, {s} : {s}\n", .{ result.text(), bad.text(), one.text(), divisor.text(), ty });
    return result;
}

fn integerDivision(operations: *Operations, tag: mir.Inst.Tag, result: Value, operands: [2]?Value) ComputationError!?Value {
    const integer = result.ty.integerInfo().?;
    const lhs = try operations.promote(operands[0].?, result.role);
    var divisor = try operations.promote(operands[1].?, result.role);
    var failure: ?Value = null;
    if (integer.signed) {
        const minimum: i64 = @intCast(@import("../sema/types.zig").TypeId.boundsOf(true, integer.bits).min);
        // The widened minimum can reach this instruction after an earlier
        // overflow in the same lane. The lower bound covers it as well.
        const min_value = try integerConstant(operations, lhs, minimum);
        const minus_one = try integerConstant(operations, divisor, -1);
        const low = try integerCompare(operations, "sle", lhs, min_value);
        const negative_unit = try integerCompare(operations, "eq", divisor, minus_one);
        const overflow = operations.fresh(.bool_, result.role);
        var mask_buffer: [40]u8 = undefined;
        try operations.w.print("    {s} = arith.andi {s}, {s} : {s}\n", .{ overflow.text(), low.text(), negative_unit.text(), operations.valueType(&mask_buffer, overflow) });
        failure = overflow;
        divisor = try safeDivisor(operations, divisor, overflow);
    }
    const op = if (tag == .div) (if (integer.signed) "divsi" else "divui") else (if (integer.signed) "remsi" else "remui");
    var buffer: [40]u8 = undefined;
    try operations.w.print("    {s} = arith.{s} {s}, {s} : {s}\n", .{ result.text(), op, lhs.text(), divisor.text(), operations.valueType(&buffer, result) });
    return failure;
}

pub fn checkedValue(operations: *Operations, kind: mir.TrapKind, raw: Value, ty: TypeId, overflow: ?Value) ComputationError!struct { value: Value, failure: Value } {
    var value = raw;
    value.ty = ty;
    if (kind == .index_out_of_bounds) {
        const predicate = try operations.maskAs(raw, 1);
        return .{ .value = value, .failure = try integerCompare(operations, "eq", predicate, try integerConstant(operations, predicate, 0)) };
    }
    if (kind == .division_by_zero) {
        const failure = try integerCompare(operations, "eq", raw, try integerConstant(operations, raw, 0));
        return .{ .value = try safeDivisor(operations, raw, failure), .failure = failure };
    }
    return .{ .value = value, .failure = overflow orelse try rangeFailure(operations, raw, ty, kind) };
}

/// Primitive arithmetic shared by both the loop packet and lifted callees.
/// The failure bit is consumed at the corresponding MIR check, except for
/// signed division where the overflowing quotient itself must be avoided.
pub fn computation(operations: *Operations, f: *const mir.Mir, id: mir.InstId, result: Value, operands: [2]?Value, overflow: ?*?Value) ComputationError!?Value {
    const tag = f.tagOf(id);
    if (result.ty.integerInfo() != null) {
        if (tag == .float_to_int) return try floatToInteger(operations, result, operands[0].?, false);
        if (tag == .div or tag == .rem) return integerDivision(operations, tag, result, operands);
        if (tag == .neg) {
            const zero = try integerConstant(operations, result, 0);
            if (overflow) |flag| {
                flag.* = try fullWidthFailure(operations, .sub, result, .{ zero, operands[0] });
            } else {
                var buffer: [40]u8 = undefined;
                try operations.w.print("    {s} = arith.subi {s}, {s} : {s}\n", .{ result.text(), zero.text(), operands[0].?.text(), operations.valueType(&buffer, result) });
            }
            return null;
        }
    }
    if (overflow) |flag| {
        flag.* = try fullWidthFailure(operations, tag, result, operands);
    } else {
        try operations.write(f, id, result, operands);
    }
    return null;
}

/// A canonicalized result and its raw NaN have the same behavior in ordinary
/// arithmetic and partial-order comparisons. Loads, joins and negation can
/// carry a difference to an observer. Walk those backwards from all other
/// uses. Local stores are already represented by exact reaching snapshots.
fn observeFloatBits(gpa: std.mem.Allocator, f: *const mir.Mir, plan: *const lanes.FunctionPlan) ![]bool {
    const observed = try gpa.alloc(bool, f.insts.len);
    errdefer gpa.free(observed);
    @memset(observed, false);
    const joins = try gpa.alloc(bool, plan.joins.len);
    defer gpa.free(joins);
    @memset(joins, false);
    var pending: std.ArrayList(lanes.SourceValue) = .empty;
    defer pending.deinit(gpa);
    for (plan.blocks) |block| {
        const terminal = f.terminatorOf(block);
        if (f.tagOf(terminal) == .ret) {
            const returned = f.unaryOf(terminal);
            if (returned != .none and f.typeOf(returned).isFloat())
                try pending.append(gpa, .{ .instruction = returned });
        }
        for (f.instsOf(block)) |id| {
            if (plan.omits(id)) continue;
            if (floating.representationUse(f.tagOf(id)) != .observe_bits) continue;
            var scratch: [6]mir.InstId = undefined;
            const refs = f.operandRefs(id, &scratch);
            for ([2][]const mir.InstId{ refs.fixed, refs.args }) |run|
                for (run) |operand| if (operand != .none and f.typeOf(operand).isFloat()) {
                    try pending.append(gpa, .{ .instruction = operand });
                };
        }
    }
    while (pending.pop()) |source| switch (source) {
        .parameter => {},
        .instruction => |id| {
            if (plan.omits(id) or observed[id.index()]) continue;
            observed[id.index()] = true;
            switch (f.tagOf(id)) {
                .load => try pending.append(gpa, plan.loads[id.index()].?),
                .neg => try pending.append(gpa, .{ .instruction = f.unaryOf(id) }),
                else => {},
            }
        },
        .join => |id| {
            if (joins[id.index()]) continue;
            joins[id.index()] = true;
            const join = plan.joins[id.index()];
            for (plan.incoming[join.start..join.end]) |input| try pending.append(gpa, input.value);
        },
    };
    return observed;
}

const Function = struct {
    gpa: std.mem.Allocator,
    w: *std.Io.Writer,
    module: *const mir.Module,
    report: *const lanes.Report,
    recipe: *const lanes.Recipe,
    plan: *const lanes.FunctionPlan,
    f: *const mir.Mir,
    width: u32,
    namespace: ?Namespace,
    packet: ?u8 = null,
    second_step: bool = false,
    observed_float_bits: []const bool,
    values: []?Value,
    joins: []?Value,
    masks: []?Value,
    true_edges: []?Value,
    false_edges: []?Value,
    temporary: u64 = 0,
    result: ?Value = null,
    active: ?Value = null,
    failed: ?Value = null,
    budget: ?Value = null,
    arithmetic_failures: std.AutoHashMapUnmanaged(mir.InstId, ?Value) = .empty,

    fn init(gpa: std.mem.Allocator, w: *std.Io.Writer, module: *const mir.Module, report: *const lanes.Report, recipe: *const lanes.Recipe, width: u32, namespace: ?Namespace, bounded: bool) !Function {
        const f = module.functionOf(recipe.function);
        const plan = &report.plans[recipe.plan.index()];
        const observed_float_bits = try observeFloatBits(gpa, f, plan);
        var result: Function = .{ .gpa = gpa, .w = w, .module = module, .report = report, .recipe = recipe, .plan = plan, .f = f, .width = width, .namespace = namespace, .observed_float_bits = observed_float_bits, .values = &.{}, .joins = &.{}, .masks = &.{}, .true_edges = &.{}, .false_edges = &.{} };
        errdefer result.deinit();
        if (bounded and plan.may_iterate) result.budget = Value.named("%lane_budget", .{}, .u64, .uniform);
        result.values = try gpa.alloc(?Value, f.insts.len);
        @memset(result.values, null);
        result.joins = try gpa.alloc(?Value, plan.joins.len);
        @memset(result.joins, null);
        inline for (.{ "masks", "true_edges", "false_edges" }) |field| {
            @field(result, field) = try gpa.alloc(?Value, f.blockCount());
            @memset(@field(result, field), null);
        }
        if (plan.may_fail) for (plan.blocks) |block| for (f.instsOf(block)) |id| {
            if (plan.omits(id) or f.tagOf(id) != .check or lanes.redundantDivisionCheck(f, id)) continue;
            const check = f.checkOf(id);
            if (check.kind == .overflow and f.typeOf(id).integerInfo().?.bits == 64)
                try result.arithmetic_failures.put(gpa, check.value, null);
        };
        return result;
    }
    fn deinit(self: *Function) void {
        self.gpa.free(self.observed_float_bits);
        self.arithmetic_failures.deinit(self.gpa);
        inline for (.{ "values", "joins", "masks", "true_edges", "false_edges" }) |field| self.gpa.free(@field(self, field));
    }
    fn mayReplay(self: *const Function) bool {
        return self.plan.may_fail or self.budget != null;
    }

    fn primitiveEmitter(self: *Function) Operations {
        return .{ .w = self.w, .width = self.width, .temporary = &self.temporary, .packet = self.packet };
    }
    fn fresh(self: *Function, ty: TypeId, role: lanes.Role) Value {
        var operations = self.primitiveEmitter();
        return operations.fresh(ty, role);
    }
    fn valueType(self: *const Function, buffer: *[40]u8, value: Value) []const u8 {
        return Operations.typeName(buffer, value, self.width);
    }
    fn parameter(self: *const Function, id: mir.LocalId) Value {
        if (self.packet) |packet|
            return Value.named("%p{d}_a{d}", .{ packet, id.index() }, self.f.locals[id.index()], self.recipe.parameters[id.index()]);
        return Value.named("%a{d}", .{id.index()}, self.f.locals[id.index()], self.recipe.parameters[id.index()]);
    }
    fn source(self: *const Function, value: lanes.SourceValue) Value {
        return switch (value) {
            .parameter => |id| self.parameter(id),
            .instruction => |id| self.values[id.index()].?,
            .join => |id| self.joins[id.index()].?,
        };
    }
    fn promote(self: *Function, value: Value, role: lanes.Role) Error!Value {
        var operations = self.primitiveEmitter();
        return operations.promote(value, role);
    }
    fn boolean(self: *Function, operation: []const u8, a: Value, b: Value) Error!Value {
        std.debug.assert(a.predicate_bits == b.predicate_bits and a.role == b.role);
        var result = self.fresh(.bool_, a.role);
        result.predicate_bits = a.predicate_bits;
        var buffer: [40]u8 = undefined;
        try self.w.print("    {s} = arith.{s} {s}, {s} : {s}\n", .{ result.text(), operation, a.text(), b.text(), self.valueType(&buffer, result) });
        return result;
    }
    fn scalarMask(self: *Function, mask: Value, role: lanes.Role) Error!Value {
        if (role == .varying or mask.role == .uniform) return mask;
        // Uniform candidates agree for all participating lanes. An edge can
        // carry the selected value even when lane zero is inactive.
        var operations = self.primitiveEmitter();
        return operations.anyLane(mask);
    }
    fn select(self: *Function, mask: Value, yes: Value, no: Value, role: lanes.Role) Error!Value {
        const predicate = try self.scalarMask(mask, role);
        const a = try self.promote(yes, role);
        const b = try self.promote(no, role);
        const result = self.fresh(a.ty, role);
        if (predicate.predicate_bits > 1 and a.ty.floatBits() == predicate.predicate_bits) {
            var a_bits = self.fresh(.bool_, role);
            a_bits.predicate_bits = predicate.predicate_bits;
            var b_bits = self.fresh(.bool_, role);
            b_bits.predicate_bits = predicate.predicate_bits;
            var mask_buffer: [40]u8 = undefined;
            var float_buffer: [40]u8 = undefined;
            const bits_type = self.valueType(&mask_buffer, predicate);
            const float_type = self.valueType(&float_buffer, a);
            try self.w.print("    {s} = arith.bitcast {s} : {s} to {s}\n", .{ a_bits.text(), a.text(), float_type, bits_type });
            try self.w.print("    {s} = arith.bitcast {s} : {s} to {s}\n", .{ b_bits.text(), b.text(), float_type, bits_type });
            // False is zero and true is all ones, so blending preserves every
            // chosen float bit, including a NaN payload and sign.
            const delta = try self.boolean("xori", a_bits, b_bits);
            const selected = try self.boolean("andi", delta, predicate);
            const merged = try self.boolean("xori", b_bits, selected);
            try self.w.print("    {s} = arith.bitcast {s} : {s} to {s}\n", .{ result.text(), merged.text(), bits_type, float_type });
            return result;
        }
        var operations = self.primitiveEmitter();
        const narrow = try operations.maskAs(predicate, 1);
        var predicate_buffer: [40]u8 = undefined;
        var buffer: [40]u8 = undefined;
        try self.w.print("    {s} = arith.select {s}, {s}, {s} : {s}, {s}\n", .{ result.text(), narrow.text(), a.text(), b.text(), self.valueType(&predicate_buffer, narrow), self.valueType(&buffer, result) });
        return result;
    }
    fn edge(self: *const Function, from: mir.BlockId, to: mir.BlockId) Value {
        const terminal = self.f.terminatorOf(from);
        if (self.f.tagOf(terminal) != .branch) return self.masks[from.index()].?;
        const branch = self.f.branchOf(terminal);
        // Parallel edges to the same block jointly carry the entire mask.
        if (branch.then_block == branch.else_block) return self.masks[from.index()].?;
        return if (branch.then_block == to) self.true_edges[from.index()].? else self.false_edges[from.index()].?;
    }
    fn beginBlock(self: *Function, block: mir.BlockId) Error!void {
        if (block == self.f.entry) {
            var operations = self.primitiveEmitter();
            self.masks[block.index()] = if (self.mayReplay()) self.active.? else try operations.allLanes();
        } else {
            var predecessors = self.plan.flow.predecessors(block);
            var mask: ?Value = null;
            while (predecessors.next()) |predecessor| {
                const incoming = self.edge(predecessor, block);
                mask = if (mask) |prior| try self.boolean("ori", prior, incoming) else incoming;
            }
            self.masks[block.index()] = mask.?;
        }
        self.active = if (block != self.f.entry or self.mayReplay()) self.masks[block.index()] else null;
        for (self.plan.block_joins[self.plan.join_offsets[block.index()]..self.plan.join_offsets[block.index() + 1]]) |id| {
            const join = self.plan.joins[id.index()];
            const inputs = self.plan.incoming[join.start..join.end];
            const role = self.recipe.join_roles[id.index()];
            var value = try self.promote(self.source(inputs[0].value), role);
            for (inputs[1..]) |input| value = try self.select(self.edge(input.predecessor, block), self.source(input.value), value, role);
            self.joins[id.index()] = value;
        }
    }
    fn endBlock(self: *Function, block: mir.BlockId) Error!void {
        const terminal = self.f.terminatorOf(block);
        switch (self.f.tagOf(terminal)) {
            .jump => {},
            .branch => {
                var operations = self.primitiveEmitter();
                const condition = try self.promote(self.values[self.f.branchOf(terminal).cond.index()].?, .varying);
                const mask = self.masks[block.index()].?;
                const ones = try operations.allLanes();
                const inverse = try self.boolean("xori", condition, ones);
                self.true_edges[block.index()] = try self.boolean("andi", mask, try operations.maskAs(condition, mask.predicate_bits));
                self.false_edges[block.index()] = try self.boolean("andi", mask, try operations.maskAs(inverse, mask.predicate_bits));
            },
            .ret => try self.mergeReturn(block, self.values[self.f.unaryOf(terminal).index()].?),
            else => unreachable, // The immutable lane proof excludes these.
        }
    }
    fn mergeReturn(self: *Function, block: mir.BlockId, raw: Value) Error!void {
        const value = try self.promote(raw, self.recipe.result);
        self.result = if (self.result) |prior| try self.select(self.masks[block.index()].?, value, prior, self.recipe.result) else value;
    }
    fn instruction(self: *Function, id: mir.InstId) Error!void {
        if (self.plan.omits(id)) return;
        const tag = self.f.tagOf(id);
        // Statement bookkeeping can leave a Unit constant after a scalar
        // assignment. The lane proof forbids Unit loads, arguments and returns;
        // these constants carry no numerical snapshot or executable operation.
        if (tag == .constant and self.f.typeOf(id) == .unit) return;
        const role = self.recipe.instructions[id.index()];
        const result = if (self.packet) |packet|
            Value.named("%p{d}_v{d}{s}", .{ packet, id.index(), stepSuffix(self.second_step) }, self.f.typeOf(id), role)
        else
            Value.named("%v{d}", .{id.index()}, self.f.typeOf(id), role);
        switch (tag) {
            .load => {
                self.values[id.index()] = self.source(self.plan.loads[id.index()].?);
                return;
            },
            .store => return,
            .load_indirect => {
                const access = self.plan.staticRead(id).?;
                var operations = self.primitiveEmitter();
                const base = operations.fresh(.u64, .uniform);
                try self.w.print("    {s} = llvm.mlir.addressof @linea_static{d} : !llvm.ptr\n", .{ base.text(), access.table });
                var narrowed = result;
                if (result.ty.integerInfo() != null and access.bytes < 8) {
                    narrowed = operations.fresh(result.ty, .varying);
                    narrowed.integer_bits = @intCast(access.bytes * 8);
                }
                var storage_buffer: [40]u8 = undefined;
                const storage_type = self.valueType(&storage_buffer, narrowed);
                try checkedGather(&operations, base.text(), self.values[access.checked.index.index()].?, self.values[access.checked.check.index()].?, self.active, narrowed, access.bytes, access.offset_bits, storage_type);
                if (narrowed.integer_bits != result.integer_bits) {
                    var value_buffer: [40]u8 = undefined;
                    const conversion = if (result.ty.integerInfo().?.signed) "extsi" else "extui";
                    try self.w.print("    {s} = arith.{s} {s} : {s} to {s}\n", .{ result.text(), conversion, narrowed.text(), storage_type, self.valueType(&value_buffer, result) });
                }
                self.values[id.index()] = result;
                return;
            },
            .check => {
                const check = self.f.checkOf(id);
                const raw = self.values[check.value.index()].?;
                if (lanes.boundsCheck(self.f, id)) {
                    var operations = self.primitiveEmitter();
                    const accepted = try operations.promote(raw, .varying);
                    const failed = try combineMask(&operations, "xori", accepted, try operations.allLanes());
                    self.values[id.index()] = raw;
                    try recordFailure(&operations, &self.failed, self.active, failed);
                    return;
                }
                if (lanes.redundantDivisionCheck(self.f, id) or lanes.redundantConversionCheck(self.f, id)) {
                    self.values[id.index()] = raw;
                    self.values[id.index()].?.ty = result.ty;
                    return;
                }
                var operations = self.primitiveEmitter();
                const tested = try checkedValue(&operations, check.kind, raw, result.ty, if (self.arithmetic_failures.get(check.value)) |flag| flag.? else null);
                self.values[id.index()] = tested.value;
                try recordFailure(&operations, &self.failed, self.active, tested.failure);
                return;
            },
            .float_math => {
                const math = self.f.floatMathOf(id);
                std.debug.assert(math.operation == .sqrt);
                const operand = self.values[math.lhs.index()].?;
                try self.w.print("    {s} = func.call ", .{result.text()});
                if (role == .varying) {
                    try writeSqrtSymbol(self.w, self.width, self.namespace);
                    try self.w.print("({s}) : (vector<{d}xf64>) -> vector<{d}xf64>\n", .{ operand.text(), self.width, self.width });
                } else {
                    try self.w.print("@{s}({s}) : (f64) -> f64\n", .{ runtime_symbols.math_functions[@intFromEnum(math.operation)].symbol, operand.text() });
                }
            },
            .call, .call_indirect => {
                const call = self.report.calls[self.recipe.call_ids[id.index()].?.index()];
                const callee = &self.report.recipes[call.callee.index()];
                const arguments = if (tag == .call) self.f.callOf(id).args else self.f.indirectCallOf(id).args;
                const values = try self.gpa.alloc(Value, arguments.len);
                defer self.gpa.free(values);
                for (arguments, values, callee.parameters) |arg, *value, desired| value.* = try self.promote(self.values[arg.index()].?, desired);
                var operations = self.primitiveEmitter();
                const answer = try operations.call(call.callee, self.namespace, result, values, &self.report.plans[callee.plan.index()], self.active, self.failed, self.budget);
                if (answer.budget) |remaining| self.budget = remaining;
                self.values[id.index()] = answer.value;
                if (answer.failure) |failure| try recordFailure(&operations, &self.failed, self.active, failure);
                return;
            },
            else => {
                const operands: [2]?Value = switch (tag) {
                    .constant => .{ null, null },
                    .neg, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast => .{ self.values[self.f.unaryOf(id).index()].?, null },
                    else => blk: {
                        const pair = self.f.binaryOf(id);
                        break :blk .{ self.values[pair.lhs.index()].?, self.values[pair.rhs.index()].? };
                    },
                };
                var operations = self.primitiveEmitter();
                operations.observe_float_bits = self.observed_float_bits[id.index()];
                if (try computation(&operations, self.f, id, result, operands, self.arithmetic_failures.getPtr(id))) |failure|
                    try recordFailure(&operations, &self.failed, self.active, failure);
            },
        }
        self.values[id.index()] = result;
    }

    fn failureMask(self: *Function) Error!Value {
        if (self.failed) |failure| return failure;
        var operations = self.primitiveEmitter();
        return operations.constantZero(.bool_, .varying);
    }
    fn writeCarries(self: *Function, values: []const Value, types_only: bool) Error!void {
        for (values, 0..) |value, i| {
            if (i != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.writeAll(if (types_only) self.valueType(&buffer, value) else value.text());
        }
    }

    fn beginCounted(self: *Function, upper: Value, carried: []const lanes.JoinId, state: []const Value) Error!void {
        try self.w.print("    %loop_result:{d} = scf.while (%loop_cursor = %loop_first", .{state.len + 1});
        for (state, 0..) |initial, i| try self.w.print(", %loop_probe{d} = {s}", .{ i, initial.text() });
        try self.w.writeAll(") : (i64");
        if (state.len != 0) {
            try self.w.writeAll(", ");
            try self.writeCarries(state, true);
        }
        try self.w.writeAll(") -> (i64");
        if (state.len != 0) {
            try self.w.writeAll(", ");
            try self.writeCarries(state, true);
        }
        try self.w.writeAll(") {\n");
        try self.w.print("      %loop_more = arith.cmpi ult, %loop_cursor, {s} : i64\n", .{upper.text()});
        var buffer: [40]u8 = undefined;
        if (self.mayReplay()) {
            try self.w.print("      %loop_any_failure = vector.reduction <or>, %loop_probe{d} : {s} into i1\n", .{ carried.len, self.valueType(&buffer, state[carried.len]) });
            try self.w.writeAll("      %loop_false = arith.constant false\n      %loop_no_failure = arith.cmpi eq, %loop_any_failure, %loop_false : i1\n      %loop_keep = arith.andi %loop_more, %loop_no_failure : i1\n");
        }
        try self.w.print("      scf.condition({s}) %loop_cursor", .{if (self.mayReplay()) "%loop_keep" else "%loop_more"});
        for (0..state.len) |i| try self.w.print(", %loop_probe{d}", .{i});
        try self.w.writeAll(" : i64");
        if (state.len != 0) {
            try self.w.writeAll(", ");
            try self.writeCarries(state, true);
        }
        try self.w.writeAll("\n    } do {\n    ^bb0(%loop_index: i64");
        for (carried, state[0..carried.len]) |id, value| {
            try self.w.print(", {s}: {s}", .{ self.joins[id.index()].?.text(), self.valueType(&buffer, value) });
        }
        if (self.mayReplay()) try self.w.print(", %loop_failed: {s}", .{self.valueType(&buffer, state[carried.len])});
        if (self.budget != null) try self.w.writeAll(", %loop_budget: i64");
        try self.w.writeAll("):\n");
    }

    /// Reserve this loop's unsigned trip count before running any iterations.
    /// A checked packet shares one remaining budget across every counted call.
    /// Reservations are conservative when a check or a nested call stops early.
    fn reserveCounted(self: *Function, upper: Value, remaining: Value) Error!void {
        try self.w.print("    %loop_nonempty = arith.cmpi ult, %loop_first, {s} : i64\n", .{upper.text()});
        try self.w.print("    %loop_masked_end = arith.select %loop_nonempty, {s}, %loop_first : i64\n", .{upper.text()});
        try self.w.writeAll("    %loop_cost = arith.subi %loop_masked_end, %loop_first : i64\n");
        try self.w.print("    %loop_over_budget = arith.cmpi ugt, %loop_cost, {s} : i64\n", .{remaining.text()});
        try self.w.print("    %loop_reserve = arith.select %loop_over_budget, {s}, %loop_cost : i64\n", .{remaining.text()});
        try self.w.print("    %loop_remainder = arith.subi {s}, %loop_reserve : i64\n", .{remaining.text()});
        self.budget = Value.named("%loop_remainder", .{}, .u64, .uniform);
        var operations = self.primitiveEmitter();
        try recordFailure(&operations, &self.failed, self.active, Value.named("%loop_over_budget", .{}, .bool_, .uniform));
    }

    fn runCounted(self: *Function, loop: lanes.CountedLoop) Error!void {
        for (self.f.instsOf(self.f.entry)) |id| try self.instruction(id);
        const carried = self.plan.block_joins[self.plan.join_offsets[loop.header.index()]..self.plan.join_offsets[loop.header.index() + 1]];
        const replay = self.mayReplay();
        const bounded = self.budget != null;
        const budget_index = carried.len + @as(usize, @intFromBool(replay));
        const state = try self.gpa.alloc(Value, budget_index + @intFromBool(bounded));
        defer self.gpa.free(state);
        const numerical = state[0..carried.len];
        for (carried, numerical) |id, *initial| {
            const join = self.plan.joins[id.index()];
            const inputs = self.plan.incoming[join.start..join.end];
            std.debug.assert(inputs.len == 2 and inputs[0].predecessor == self.f.entry and inputs[1].predecessor == loop.latch);
            initial.* = try self.promote(self.source(inputs[0].value), self.recipe.join_roles[id.index()]);
            self.joins[id.index()] = Value.named("%carry{d}", .{id.index()}, initial.ty, initial.role);
        }
        const cursor = Value.named("%loop_index", .{}, .u64, .uniform);
        for (loop.payloads) |id| self.values[id.index()] = cursor;
        const upper = switch (loop.limit) {
            .known => |value| known: {
                try self.w.print("    %loop_limit = arith.constant {d} : i64\n", .{@as(i64, @bitCast(value))});
                break :known Value.named("%loop_limit", .{}, .u64, .uniform);
            },
            .parameter => |id| self.parameter(id),
        };
        try self.w.print("    %loop_first = arith.constant {d} : i64\n    %loop_one = arith.constant 1 : i64\n", .{@as(i64, @bitCast(loop.first))});
        if (self.budget) |remaining| {
            try self.reserveCounted(upper, remaining);
            state[budget_index] = self.budget.?;
        }
        if (replay) {
            state[carried.len] = try self.failureMask();
            self.failed = Value.named("%loop_failed", .{}, .bool_, .varying);
        }
        if (bounded) self.budget = Value.named("%loop_budget", .{}, .u64, .uniform);
        try self.beginCounted(upper, carried, state);
        for (self.f.instsOf(loop.latch)) |id| try self.instruction(id);
        for (carried, numerical) |id, *value| {
            const join = self.plan.joins[id.index()];
            value.* = try self.promote(self.source(self.plan.incoming[join.end - 1].value), value.role);
        }
        if (replay) state[carried.len] = self.failed.?;
        if (bounded) state[budget_index] = self.budget.?;
        try self.w.writeAll("      %loop_next = arith.addi %loop_index, %loop_one : i64\n      scf.yield %loop_next");
        if (state.len != 0) {
            try self.w.writeAll(", ");
            try self.writeCarries(state, false);
        }
        try self.w.writeAll(" : i64");
        if (state.len != 0) {
            try self.w.writeAll(", ");
            try self.writeCarries(state, true);
        }
        try self.w.writeAll("\n    }\n");
        for (carried, numerical, 1..) |id, value, i|
            self.joins[id.index()] = Value.named("%loop_result#{d}", .{i}, value.ty, value.role);
        if (replay) self.failed = Value.named("%loop_result#{d}", .{1 + carried.len}, .bool_, .varying);
        if (bounded) self.budget = Value.named("%loop_result#{d}", .{1 + budget_index}, .u64, .uniform);
        for (self.plan.blocks[3..]) |block| {
            for (self.f.instsOf(block)) |id| try self.instruction(id);
            const terminal = self.f.terminatorOf(block);
            if (self.f.tagOf(terminal) == .ret)
                self.result = try self.promote(self.values[self.f.unaryOf(terminal).index()].?, self.recipe.result);
        }
    }

    fn divergentValue(prefix: []const u8, index: usize, value: Value) Value {
        var result = Value.named("%div_{s}{d}", .{ prefix, index }, value.ty, value.role);
        result.predicate_bits = value.predicate_bits;
        result.integer_bits = value.integer_bits;
        return result;
    }

    const DivergentState = enum(usize) {
        active,
        result,
        failed,
        budget,
        carries,

        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };

    /// Advance one packet using only its own incoming snapshots. Scheduling
    /// the step and passing state around the backedge belong to the loop
    /// emitter, so this step can be emitted for each packet in a schedule.
    fn stepDivergent(self: *Function, loop: @import("../mir/local_values.zig").Loop, carried: []const lanes.JoinId, state: []Value, remaining: Value, uniform: ?UniformDivergentStep) Error!void {
        const count = if (uniform) |step| step.proof.count_result else null;
        const entered = state[DivergentState.active.index()];
        self.active = entered;
        self.masks[loop.header.index()] = self.active;
        self.result = state[DivergentState.result.index()];
        self.failed = state[DivergentState.failed.index()];
        self.budget = remaining;
        const snapshots = state[DivergentState.carries.index()..];
        for (carried, snapshots) |id, value| self.joins[id.index()] = value;
        if (uniform) |known| self.joins[known.proof.counter.index()] = known.snapshot;
        for (self.plan.blocks[1..]) |block| {
            if (block != loop.header) try self.beginBlock(block);
            for (self.f.instsOf(block)) |id| {
                if (uniform) |known| {
                    if (id == known.proof.guard or id == known.proof.update) {
                        self.values[id.index()] = if (id == known.proof.guard) known.guard else known.update;
                        continue;
                    }
                }
                try self.instruction(id);
            }
            if (count != null and self.f.tagOf(self.f.terminatorOf(block)) == .ret) continue;
            try self.endBlock(block);
        }
        state[DivergentState.active.index()] = self.edge(loop.latch, loop.header);
        if (count) |result| {
            const prior = self.result.?;
            var operations = self.primitiveEmitter();
            const incremented = switch (result.increment_on) {
                .backedge => state[DivergentState.active.index()],
                .entry => entered,
            };
            const active = try operations.maskAs(incremented, prior.integer_bits);
            var next = Value.named("%p{d}_lane_rounds_next{s}", .{ self.packet.?, stepSuffix(self.second_step) }, prior.ty, prior.role);
            next.integer_bits = prior.integer_bits;
            var buffer: [40]u8 = undefined;
            // Each lane that incremented contributes minus one.
            try self.w.print("    {s} = arith.subi {s}, {s} : {s}\n", .{ next.text(), prior.text(), active.text(), self.valueType(&buffer, prior) });
            state[DivergentState.result.index()] = next;
        } else state[DivergentState.result.index()] = self.result.?;
        state[DivergentState.failed.index()] = self.failed.?;
        state[DivergentState.budget.index()] = self.budget.?;
        for (carried, snapshots) |id, *next| {
            if (uniform) |known| {
                if (id == known.proof.counter) {
                    next.* = known.next;
                    continue;
                }
            }
            const join = self.plan.joins[id.index()];
            const back = self.plan.incoming[join.end - 1];
            std.debug.assert(back.predecessor == loop.latch);
            next.* = try self.promote(self.source(back.value), .varying);
        }
    }

    fn initializeDivergent(self: *Function, carried: []const lanes.JoinId, state: []Value, induction: ?lanes.DivergentInduction) Error!void {
        try self.beginBlock(self.f.entry);
        for (self.f.instsOf(self.f.entry)) |id| try self.instruction(id);
        var operations = self.primitiveEmitter();
        // Status crossing a lifted ABI remains i1. Within this loop, use
        // masks of the floating result width for bit-exact result blending.
        state[0] = try operations.maskAs(self.active.?, self.f.return_type.floatBits() orelse 1);
        const count = if (induction) |proof| proof.count_result else null;
        state[1] = if (count) |result| try self.initialDivergentCount(result.initial, &operations) else try operations.constantZero(self.f.return_type, .varying);
        state[2] = try self.failureMask();
        state[3] = self.budget.?;
        const counter = if (induction) |proof| proof.counter else null;
        for (carried, state[DivergentState.carries.index()..]) |id, *initial| {
            const join = self.plan.joins[id.index()];
            std.debug.assert(join.end == join.start + 2 and self.plan.incoming[join.start].predecessor == self.f.entry);
            initial.* = try self.promote(self.source(self.plan.incoming[join.start].value), if (id == counter) .uniform else .varying);
        }
    }

    fn initialDivergentCount(self: *Function, initial: u32, operations: *Operations) Error!Value {
        const bits = self.f.return_type.floatBits().?;
        var count = operations.fresh(if (bits == 32) .u32 else .u64, .varying);
        count.integer_bits = bits;
        var count_buffer: [40]u8 = undefined;
        const ty = self.valueType(&count_buffer, count);
        try self.w.print("    {s} = arith.constant dense<{d}> : {s}\n", .{ count.text(), initial, ty });
        if (initial == 0) return count;
        var zero = operations.fresh(count.ty, .varying);
        zero.integer_bits = bits;
        var selected = operations.fresh(count.ty, .varying);
        selected.integer_bits = bits;
        const active = try operations.maskAs(self.active.?, 1);
        var mask_buffer: [40]u8 = undefined;
        try self.w.print("    {s} = arith.constant dense<0> : {s}\n", .{ zero.text(), ty });
        try self.w.print("    {s} = arith.select {s}, {s}, {s} : {s}, {s}\n", .{ selected.text(), active.text(), count.text(), zero.text(), self.valueType(&mask_buffer, active), ty });
        return selected;
    }

    fn runDivergent(self: *Function, loop: @import("../mir/local_values.zig").Loop) Error!void {
        const carried = self.plan.block_joins[self.plan.join_offsets[loop.header.index()]..self.plan.join_offsets[loop.header.index() + 1]];
        const state = try self.gpa.alloc(Value, DivergentState.carries.index() + carried.len);
        defer self.gpa.free(state);
        try self.initializeDivergent(carried, state, null);
        var operations = self.primitiveEmitter();
        const zero = try operations.constantZero(.u64, .uniform);
        try self.w.writeAll("    %div_one = arith.constant 1 : i64\n");
        try self.w.writeAll("    %div_true = arith.constant true\n");
        try self.w.print("    %div_result:{d} = scf.while (", .{state.len});
        for (state, 0..) |value, i| {
            if (i != 0) try self.w.writeAll(", ");
            try self.w.print("{s} = {s}", .{ divergentValue("test", i, value).text(), value.text() });
        }
        try self.w.writeAll(") : (");
        try self.writeCarries(state, true);
        try self.w.writeAll(") -> (");
        try self.writeCarries(state, true);
        try self.w.writeAll(") {\n");
        const active = try operations.anyLane(divergentValue("test", 0, state[0]));
        const failed = try operations.anyLane(divergentValue("test", 2, state[2]));
        const ok = try self.boolean("xori", failed, Value.named("%div_true", .{}, .bool_, .uniform));
        const remaining = self.fresh(.bool_, .uniform);
        try self.w.print("      {s} = arith.cmpi ne, %div_test3, {s} : i64\n", .{ remaining.text(), zero.text() });
        const entered = try self.boolean("andi", try self.boolean("andi", active, ok), remaining);
        try self.w.print("      scf.condition({s}) ", .{entered.text()});
        for (state, 0..) |value, i| {
            if (i != 0) try self.w.writeAll(", ");
            try self.w.writeAll(divergentValue("test", i, value).text());
        }
        try self.w.writeAll(" : ");
        try self.writeCarries(state, true);
        try self.w.writeAll("\n    } do {\n    ^bb0(");
        for (state, 0..) |value, i| {
            if (i != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.print("{s}: {s}", .{ divergentValue("body", i, value).text(), self.valueType(&buffer, value) });
        }
        try self.w.writeAll("):\n");
        for (state, 0..) |*value, i| value.* = divergentValue("body", i, value.*);
        try self.w.writeAll("    %div_remaining = arith.subi %div_body3, %div_one : i64\n");
        try self.stepDivergent(loop, carried, state, Value.named("%div_remaining", .{}, .u64, .uniform), null);
        try self.w.writeAll("      scf.yield ");
        try self.writeCarries(state, false);
        try self.w.writeAll(" : ");
        try self.writeCarries(state, true);
        try self.w.writeAll("\n    }\n");
        self.result = Value.named("%div_result#1", .{}, self.f.return_type, .varying);
        self.failed = Value.named("%div_result#2", .{}, .bool_, .varying);
        self.budget = Value.named("%div_result#3", .{}, .u64, .uniform);
        const exhausted = self.fresh(.bool_, .uniform);
        try self.w.print("    {s} = arith.cmpi eq, %div_result#3, {s} : i64\n", .{ exhausted.text(), zero.text() });
        try recordFailure(&operations, &self.failed, divergentValue("result#", 0, state[0]), exhausted);
    }

    fn run(self: *Function, id: lanes.RecipeId) Error!void {
        try self.w.writeAll("  func.func private ");
        try writeScopedSymbol(self.w, id, self.width, self.namespace);
        try self.w.writeByte('(');
        for (0..self.f.param_count) |i| {
            if (i != 0) try self.w.writeAll(", ");
            const value = self.parameter(.at(@intCast(i)));
            var buffer: [40]u8 = undefined;
            try self.w.print("{s}: {s}", .{ value.text(), self.valueType(&buffer, value) });
        }
        const result_type: Value = .{ .len = 0, .ty = self.f.return_type, .role = self.recipe.result };
        var operations = self.primitiveEmitter();
        if (self.mayReplay()) {
            const active = Value.named("%lane_active", .{}, .bool_, .varying);
            self.active = active;
            if (self.f.param_count != 0) try self.w.writeAll(", ");
            var buffer: [40]u8 = undefined;
            try self.w.print("{s}: {s}", .{ active.text(), self.valueType(&buffer, active) });
        }
        // These variants are compiler-owned and every call is in this module.
        // MLIR private visibility alone becomes external LLVM linkage.
        if (self.budget) |budget| try self.w.print(", {s}: i64", .{budget.text()});
        try self.w.writeAll(") -> ");
        try operations.answerType(result_type, self.mayReplay(), self.budget != null);
        try self.w.writeAll(" attributes {llvm.linkage = #llvm.linkage<internal>} {\n");
        if (self.plan.counted) |loop| {
            try self.runCounted(loop);
        } else if (self.plan.divergent) |loop| {
            try self.runDivergent(loop);
        } else {
            for (self.plan.blocks) |block| {
                try self.beginBlock(block);
                for (self.f.instsOf(block)) |inst| try self.instruction(inst);
                try self.endBlock(block);
            }
        }
        const answer = self.result.?;
        var returned: [3]Value = undefined;
        returned[0] = answer;
        if (self.mayReplay()) returned[1] = try self.failureMask();
        if (self.budget) |remaining| returned[2] = remaining;
        const values = returned[0 .. 1 + @as(usize, @intFromBool(self.mayReplay())) + @as(usize, @intFromBool(self.budget != null))];
        try self.w.writeAll("    func.return ");
        try self.writeCarries(values, false);
        try self.w.writeAll(" : ");
        try self.writeCarries(values, true);
        try self.w.writeAll("\n  }\n");
    }
};

fn newline(w: *std.Io.Writer, _: void) std.Io.Writer.Error!void {
    try w.writeByte('\n');
}
