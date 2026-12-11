//! Collect concrete callable pairs at direct calls through the GPU wrappers.
const std = @import("std");
const mir = @import("../mir/mir.zig");

const Kind = @import("../sema/types.zig").GpuSelectorKind;

pub const Pair = struct {
    kind: Kind,
    first: mir.FunctionId,
    second: mir.FunctionId,
};

const Operand = union(enum) {
    parameter: u32,
    fixed: mir.FunctionId,
};

const Projection = struct {
    kind: Kind,
    operands: [2]Operand = .{ .{ .parameter = 0 }, .{ .parameter = 1 } },
};
const Map = std.AutoHashMapUnmanaged(mir.FunctionId, []const Projection);

fn projections(module: *const mir.Module, forwards: Map, target: mir.FunctionId, direct: *[1]Projection) []const Projection {
    if (module.typedGpuSelector(target)) |kind| {
        if (kind.isPair()) {
            direct[0] = .{ .kind = kind };
            return direct;
        }
    }
    return forwards.get(target) orelse &.{};
}

fn callable(operand: Operand, f: *const mir.Mir, call_args: []const mir.InstId) ?mir.FunctionId {
    return switch (operand) {
        .fixed => |function| function,
        .parameter => |position| blk: {
            const id = call_args[position];
            if (f.tagOf(id) != .function_addr) break :blk null;
            break :blk f.functionOf(id);
        },
    };
}

/// A tracked load reads an unchanged parameter. Any definition or address
/// of that local disqualifies it independently of the CFG's execution.
fn project(operand: Operand, f: *const mir.Mir, call_args: []const mir.InstId, changed: []const bool) ?Operand {
    if (operand == .fixed) return operand;
    const id = call_args[operand.parameter];
    if (f.tagOf(id) == .function_addr) return .{ .fixed = f.functionOf(id) };
    if (f.tagOf(id) != .load) return null;
    const position = f.localOf(id).index();
    if (position >= changed.len or changed[position]) return null;
    return .{ .parameter = position };
}

fn forward(gpa: std.mem.Allocator, module: *const mir.Module, forwards: Map, f: *const mir.Mir) ![]const Projection {
    const changed = try gpa.alloc(bool, f.param_count);
    defer gpa.free(changed);
    @memset(changed, false);
    for (f.insts.items(.tag), 0..) |tag, i| {
        const id = mir.InstId.at(@intCast(i));
        const local = switch (tag) {
            .addr_of => f.localOf(id).index(),
            .store => f.storeOf(id).local.index(),
            else => continue,
        };
        if (local < changed.len) changed[local] = true;
    }

    var result: std.ArrayList(Projection) = .empty;
    errdefer result.deinit(gpa);
    for (f.insts.items(.tag), 0..) |tag, i| {
        if (tag != .call) continue;
        const call = f.callOf(.at(@intCast(i)));
        var direct: [1]Projection = undefined;
        for (projections(module, forwards, call.func, &direct)) |projection| {
            const first = project(projection.operands[0], f, call.args, changed) orelse continue;
            const second = project(projection.operands[1], f, call.args, changed) orelse continue;
            // Pairs with two concrete callables are already found at this call.
            if (first == .fixed and second == .fixed) continue;
            try result.append(gpa, .{ .kind = projection.kind, .operands = .{ first, second } });
        }
    }
    return result.toOwnedSlice(gpa);
}

/// Inspect each direct call to a sealed wrapper or selector. Each projection
/// comes from one call, so multiple candidates never introduce a Cartesian
/// product of unrelated mappers and combiners.
pub fn collect(gpa: std.mem.Allocator, module: *const mir.Module) ![]Pair {
    if (module.gpu_pair_wrappers.len == 0 and module.gpu_map_reduce_typed_decl == .none and
        module.gpu_map_chain_typed_decl == .none) return &.{};
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const scratch = arena.allocator();
    var forwards: Map = .empty;
    for (module.gpu_pair_wrappers) |declaration| {
        for (module.functions, 0..) |*f, i| {
            const id = mir.FunctionId.at(@intCast(i));
            if (id.index() >= module.origins.len or module.origins[i].decl != declaration) continue;
            const projected = try forward(scratch, module, forwards, f);
            if (projected.len != 0) try forwards.put(scratch, id, projected);
        }
    }
    var unique: std.AutoArrayHashMapUnmanaged(Pair, void) = .empty;
    for (module.functions) |*f| {
        for (f.insts.items(.tag), 0..) |tag, i| {
            if (tag != .call) continue;
            const call = f.callOf(.at(@intCast(i)));
            var direct: [1]Projection = undefined;
            for (projections(module, forwards, call.func, &direct)) |projection| {
                const first = callable(projection.operands[0], f, call.args) orelse continue;
                const second = callable(projection.operands[1], f, call.args) orelse continue;
                try unique.put(scratch, .{ .kind = projection.kind, .first = first, .second = second }, {});
            }
        }
    }
    return gpa.dupe(Pair, unique.keys());
}
