//! Test-only concrete MIR fixtures for the checked arithmetic operation.
const std = @import("std");
const mir = @import("mir.zig");
const types = @import("../sema/types.zig");
const Span = @import("../support/span.zig").Span;

pub const Fixture = struct {
    module: mir.Module,
    operation: mir.InstId,
};

pub fn make(gpa: std.mem.Allocator, operation: mir.Inst.Simd.Operation, element: types.TypeId, lanes: u32) !Fixture {
    var pool = try types.Typing.Builder.init(gpa);
    defer pool.deinit();
    const array = try pool.arrayOfLength(element, try pool.lengthOf(lanes));
    const signature = try pool.internCallable(&.{
        .{ .spelling = "left", .ty = array, .convention = .read, .default = .absent },
        .{ .spelling = "right", .ty = array, .convention = .read, .default = .absent },
    }, array, &.{}, .read);
    try pool.setExprCount(0);
    const typing = try pool.finish(.empty);
    const layouts = try gpa.alloc(types.Layout, typing.pool.len);
    for (layouts, 0..) |*layout, i| layout.* = typing.layoutOf(types.TypeId.at(@intCast(i)));

    var builder = mir.Mir.Builder.init(gpa);
    defer builder.deinit();
    builder.signature = signature;
    builder.return_type = array;
    builder.param_count = 2;
    const block = try builder.addBlock();
    const left_slot = try builder.addLocal(array, .managed_address);
    const right_slot = try builder.addLocal(array, .managed_address);
    const result_slot = try builder.addLocal(array, .value);
    const left = try builder.addInst(block, .{ .tag = .load, .result_role = .managed_address, .ty = array, .span = Span.empty, .data = .{ .local = left_slot } });
    const right = try builder.addInst(block, .{ .tag = .load, .result_role = .managed_address, .ty = array, .span = Span.empty, .data = .{ .local = right_slot } });
    const result = try builder.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = Span.empty, .data = .{ .local = result_slot } });
    const inst = try builder.addSimd(block, array, Span.empty, .{
        .operation = operation,
        .destination = result,
        .lhs = left,
        .rhs = if (operation == .neg) .none else right,
        .element = element,
        .lanes = lanes,
    });
    _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = result } });
    return .{ .module = .{
        .functions = try gpa.dupe(mir.Mir, &.{try builder.finish(block, .from(0))}),
        .external = &.{false},
        .bytes = &.{},
        .names = try gpa.dupe([]const u8, &.{"arithmetic"}),
        .origins = &.{},
        .types = typing,
        .layouts = layouts,
        .representations = try mir.deriveRepresentations(gpa, &typing, layouts),
        .entry = .none,
    }, .operation = inst };
}
