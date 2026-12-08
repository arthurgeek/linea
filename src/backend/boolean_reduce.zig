//! Packed reductions over the standard library's read-only Boolean scans.
const std = @import("std");
const mir = @import("../mir/mir.zig");

pub const Kind = mir.BooleanReduction;

pub const Reduction = struct {
    kind: Kind,
    count: u32,
};

pub fn kind(module: *const mir.Module, target: mir.FunctionId) ?Kind {
    return (analyze(module, target) orelse return null).kind;
}

pub fn analyze(module: *const mir.Module, target: mir.FunctionId) ?Reduction {
    const function = module.functionOf(target);
    const mode = function.boolean_reduction orelse return null;
    if (module.isExternal(target) or function.param_count != 1 or function.return_type != .bool_) return null;
    const signature = module.types.get(function.signature).callable;
    const params = module.types.callableParams(signature);
    if (params.len != 1 or params[0].convention != .read or params[0].stable_address) return null;
    const array_type = function.locals[0];
    const array = switch (module.types.get(array_type)) {
        .array => |array| array,
        else => return null,
    };
    if (array.element != .bool_ or !module.arrivesByAddress(function, 0)) return null;
    const count = module.types.arrayCount(array.length) orelse return null;
    if (module.layoutOf(array_type).size != count) return null;
    return .{ .kind = mode, .count = count };
}

/// Emit complete chunks of the fixed-size array. Chunking bounds the
/// vector type independently of the source's maximum array extent; LLVM
/// legalizes each chunk for the compilation target.
pub fn emit(w: *std.Io.Writer, reduction: Reduction) std.Io.Writer.Error!void {
    const identity = reduction.kind == .all;
    const operator = if (identity) "and" else "or";
    if (reduction.count == 0) {
        try w.print("    %reduced = arith.constant {s}\n    func.return %reduced : i1\n", .{if (identity) "true" else "false"});
        return;
    }
    const chunk = 64;
    if (reduction.count <= chunk) {
        try emitChunk(w, "%a0", "%whole", reduction.count, operator);
        try w.writeAll("    func.return %whole_reduced : i1\n");
        return;
    }
    const tail = reduction.count % chunk;
    try w.print(
        \\    %start = arith.constant 0 : i64
        \\    %chunk = arith.constant {d} : i64
        \\    %end = arith.constant {d} : i64
        \\    %decisive = arith.constant {s}
        \\    cf.br ^packets(%start : i64)
        \\  ^packets(%offset: i64):
        \\    %address = llvm.getelementptr %a0[%offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8
        \\
    , .{ chunk, reduction.count - tail, if (identity) "false" else "true" });
    try emitChunk(w, "%address", "%packet", chunk, operator);
    try w.print(
        \\    %next = arith.addi %offset, %chunk : i64
        \\    %more = arith.cmpi ult, %next, %end : i64
        \\    %stop = arith.cmpi eq, %packet_reduced, %decisive : i1
        \\    cf.cond_br %stop, ^return_decisive, ^advance
        \\  ^return_decisive:
        \\    func.return %decisive : i1
        \\  ^advance:
        \\    cf.cond_br %more, ^packets(%next : i64), ^finish
        \\  ^finish:
        \\
    , .{});
    if (tail == 0) {
        try w.writeAll("    func.return %packet_reduced : i1\n");
        return;
    }
    try w.writeAll("    %tail_address = llvm.getelementptr %a0[%end] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n");
    try emitChunk(w, "%tail_address", "%tail", tail, operator);
    try w.writeAll("    func.return %tail_reduced : i1\n");
}

fn emitChunk(w: *std.Io.Writer, address: []const u8, name: []const u8, count: u32, operator: []const u8) std.Io.Writer.Error!void {
    // Bool in storage is a byte whose truth agrees with a scalar nonzero
    // comparison. Truncating directly to i1 would give even bytes the
    // wrong meaning.
    if (count == 1) {
        try w.print("    {s}_bytes = llvm.load {s} {{alignment = 1 : i64}} : !llvm.ptr -> i8\n", .{ name, address });
        try w.print("    {s}_zero = arith.constant 0 : i8\n", .{name});
        try w.print("    {s}_reduced = arith.cmpi ne, {s}_bytes, {s}_zero : i8\n", .{ name, name, name });
        return;
    }
    try w.print("    {s}_bytes = llvm.load {s} {{alignment = 1 : i64}} : !llvm.ptr -> vector<{d}xi8>\n", .{ name, address, count });
    try w.print("    {s}_zero = arith.constant dense<0> : vector<{d}xi8>\n", .{ name, count });
    try w.print("    {s}_truth = arith.cmpi ne, {s}_bytes, {s}_zero : vector<{d}xi8>\n", .{ name, name, name, count });
    try w.print("    {s}_reduced = vector.reduction <{s}>, {s}_truth : vector<{d}xi1> into i1\n", .{ name, operator, name, count });
}
