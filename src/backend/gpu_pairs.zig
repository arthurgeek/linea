//! Collect concrete callable pairs at direct calls through the GPU wrappers.
const std = @import("std");
const mir = @import("../mir/mir.zig");

pub const Pair = struct {
    map: mir.FunctionId,
    combine: mir.FunctionId,
};

const Projection = [2]u32;
const Map = std.AutoHashMapUnmanaged(mir.FunctionId, Projection);

fn projection(module: *const mir.Module, forwards: Map, target: mir.FunctionId) ?Projection {
    if (module.typedGpuSelector(target) == .map_reduce_typed) return .{ 0, 1 };
    return forwards.get(target);
}

fn arguments(call_args: []const mir.InstId, positions: Projection) [2]mir.InstId {
    return .{ call_args[positions[0]], call_args[positions[1]] };
}

/// A tracked load reads an unchanged parameter. Any definition or address
/// of that local disqualifies it independently of the CFG's execution.
fn passthrough(f: *const mir.Mir, operands: [2]mir.InstId) ?Projection {
    var positions: Projection = undefined;
    for (operands, &positions) |id, *position| {
        if (f.tagOf(id) != .load) return null;
        position.* = f.localOf(id).index();
        if (position.* >= f.param_count) return null;
    }
    if (positions[0] == positions[1]) return null;
    for (f.insts.items(.tag), 0..) |tag, i| {
        const id = mir.InstId.at(@intCast(i));
        const changed = switch (tag) {
            .addr_of => f.localOf(id).index(),
            .store => f.storeOf(id).local.index(),
            else => continue,
        };
        if (changed == positions[0] or changed == positions[1]) return null;
    }
    return positions;
}

fn forward(module: *const mir.Module, forwards: Map, f: *const mir.Mir) ?Projection {
    var forwarded: ?[2]mir.InstId = null;
    for (f.insts.items(.tag), 0..) |tag, i| {
        if (tag != .call) continue;
        const call = f.callOf(.at(@intCast(i)));
        const callee = projection(module, forwards, call.func) orelse continue;
        if (forwarded != null) return null;
        forwarded = arguments(call.args, callee);
    }
    return passthrough(f, forwarded orelse return null);
}

/// Each sealed wrapper level is visited once and every reached call is
/// inspected once. Callable identities are paired by their common call,
/// so separate calls do not introduce a product of candidate functions.
pub fn collect(gpa: std.mem.Allocator, module: *const mir.Module) ![]Pair {
    if (module.gpu_map_reduce_typed_decl == .none) return &.{};
    var forwards: Map = .empty;
    defer forwards.deinit(gpa);
    for (module.gpu_map_reduce_wrappers) |declaration| {
        if (declaration == .none) continue;
        for (module.functions, 0..) |*f, i| {
            const id = mir.FunctionId.at(@intCast(i));
            if (id.index() >= module.origins.len or module.origins[i].decl != declaration) continue;
            if (forward(module, forwards, f)) |positions| try forwards.put(gpa, id, positions);
        }
    }
    var unique: std.AutoArrayHashMapUnmanaged(Pair, void) = .empty;
    defer unique.deinit(gpa);
    for (module.functions) |*f| {
        for (f.insts.items(.tag), 0..) |tag, i| {
            if (tag != .call) continue;
            const call = f.callOf(.at(@intCast(i)));
            const positions = projection(module, forwards, call.func) orelse continue;
            const map, const combine = arguments(call.args, positions);
            if (f.tagOf(map) != .function_addr or f.tagOf(combine) != .function_addr) continue;
            try unique.put(gpa, .{ .map = f.functionOf(map), .combine = f.functionOf(combine) }, {});
        }
    }
    return gpa.dupe(Pair, unique.keys());
}
