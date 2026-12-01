//! Test-only verified-MIR cases. The source module owns types, signatures,
//! origins and every untouched body; this fixture owns its function-row array
//! and one newly built body. Never call Module.deinit on the borrowed view.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const Span = @import("../support/span.zig").Span;
const Allocator = std.mem.Allocator;

pub const Kind = enum { frozen_counter, reentered_preheader, dominating_reset, header_constant, live_integer, checked_index, failing_check, parameter_input, bitcast_roundtrip };
pub const Fixture = struct {
    module: mir.Module,
    owner: mir.FunctionId,
    request: mir.LoopRequest,
    evidence: mir.InstId,

    pub fn deinit(self: *Fixture, gpa: Allocator) void {
        self.module.functions[self.owner.index()].deinit(gpa);
        gpa.free(self.module.functions);
        self.* = undefined;
    }
};
const Instructions = struct {
    b: *mir.Mir.Builder,
    span: Span,
    fn scalar(self: Instructions, block: mir.BlockId, tag: mir.Inst.Tag, ty: @import("../sema/types.zig").TypeId, data: mir.Inst.Data) !mir.InstId {
        return self.b.addInst(block, .{ .tag = tag, .ty = ty, .span = self.span, .data = data });
    }
    fn word(self: Instructions, block: mir.BlockId, value: u64) !mir.InstId {
        return self.scalar(block, .constant, .u64, .{ .constant = value });
    }
    fn load(self: Instructions, block: mir.BlockId, local: mir.LocalId) !mir.InstId {
        return self.scalar(block, .load, .u64, .{ .local = local });
    }
    fn store(self: Instructions, block: mir.BlockId, local: mir.LocalId, value: mir.InstId) !void {
        _ = try self.scalar(block, .store, .unit, .{ .store = .{ .local = local, .value = value } });
    }
    fn pair(self: Instructions, block: mir.BlockId, tag: mir.Inst.Tag, ty: @import("../sema/types.zig").TypeId, a: mir.InstId, b: mir.InstId) !mir.InstId {
        return self.scalar(block, tag, ty, .{ .binary = .{ .lhs = a, .rhs = b } });
    }
    fn jump(self: Instructions, block: mir.BlockId, target: mir.BlockId) !void {
        _ = try self.b.setTerminator(block, .{ .tag = .jump, .ty = .unit, .span = self.span, .data = .{ .target = target } });
    }
    fn branch(self: Instructions, block: mir.BlockId, condition: mir.InstId, yes: mir.BlockId, no: mir.BlockId) !void {
        _ = try self.b.setTerminator(block, .{ .tag = .branch, .ty = .unit, .span = self.span, .data = .{ .branch = .{ .cond = condition, .then_block = yes, .else_block = no } } });
    }
};

/// owner and helper are selected from retained source origins by the loader
/// test. Their structural signatures remain the checker-produced signatures.
pub fn build(gpa: Allocator, source: *const mir.Module, owner: mir.FunctionId, helper: mir.FunctionId, kind: Kind) !Fixture {
    const original = source.functionOf(owner);
    const array = original.return_type;
    const span = original.spanOf(original.instsOf(original.entry)[0]);
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    b.param_count = original.param_count;
    b.return_type = array;
    b.signature = original.signature;
    const input = try b.addLocal(original.locals[0], original.slotRoleOf(.at(0)));
    const output = try b.addLocal(array, .value);
    const counter = try b.addLocal(.u64, .value);
    const round = if (kind == .reentered_preheader) try b.addLocal(.u64, .value) else null;
    const entry = try b.addBlock();
    const outer = if (kind == .reentered_preheader) try b.addBlock() else null;
    const preheader = try b.addBlock();
    const header = try b.addBlock();
    const body = try b.addBlock();
    const latch = try b.addBlock();
    const loop_exit = try b.addBlock();
    const returned = if (kind == .reentered_preheader) try b.addBlock() else loop_exit;
    const i: Instructions = .{ .b = &b, .span = span };
    const destination = try b.addInst(entry, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = span, .data = .{ .local = output } });
    const source_value = try b.addInst(entry, .{ .tag = .load, .result_role = .managed_address, .ty = array, .span = span, .data = .{ .local = input } });
    _ = try i.pair(entry, .copy_value, array, destination, source_value);
    const zero = try i.word(entry, 0);
    if (kind == .reentered_preheader or kind == .dominating_reset) try i.store(entry, counter, zero);
    if (outer) |outer_header| {
        try i.store(entry, round.?, zero);
        try i.jump(entry, outer_header);
        const current_round = try i.load(outer_header, round.?);
        const two = try i.word(outer_header, 2);
        const again = try i.pair(outer_header, .cmp_lt, .bool_, current_round, two);
        try i.branch(outer_header, again, preheader, returned);
    } else try i.jump(entry, preheader);
    const base = try b.addInst(preheader, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = span, .data = .{ .local = output } });
    if (kind != .reentered_preheader and kind != .dominating_reset) try i.store(preheader, counter, zero);
    const frozen = if (kind == .frozen_counter) try i.load(preheader, counter) else null;
    const frozen_offset = if (frozen) |value| try i.pair(preheader, .mul, .u64, value, try i.word(preheader, 4)) else null;
    try i.jump(preheader, header);
    const position = try i.load(header, counter);
    const five = try i.word(header, 5);
    const more = try i.pair(header, .cmp_lt, .bool_, position, five);
    const header_value = if (kind == .header_constant) try i.scalar(header, .constant, .f32, .{ .constant = @as(u64, @bitCast(@as(f64, 0.25))) }) else null;
    try i.branch(header, more, body, loop_exit);
    const stride = try i.word(body, 4);
    const offset = if (frozen_offset) |value| value else try i.pair(body, .mul, .u64, position, stride);
    const bounded_offset = if (kind == .checked_index or kind == .failing_check) try i.scalar(body, .check, .u64, .{ .check = .{ .value = offset, .kind = .overflow } }) else offset;
    const read_base = if (kind == .parameter_input) try b.addInst(body, .{ .tag = .load, .result_role = .managed_address, .ty = array, .span = span, .data = .{ .local = input } }) else base;
    const address = try b.addInst(body, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .f32, .span = span, .data = .{ .field = .{ .base = read_base, .offset = bounded_offset } } });
    const old = try i.scalar(body, .load_indirect, .f32, .{ .unary = address });
    const transformed = if (kind == .bitcast_roundtrip) roundtrip: {
        const word = try i.scalar(body, .bit_cast, .u32, .{ .unary = old });
        break :roundtrip try i.scalar(body, .bit_cast, .f32, .{ .unary = word });
    } else old;
    const checked_condition = if (kind == .failing_check) try i.pair(body, .cmp_lt, .bool_, position, try i.word(body, 2)) else more;
    const flag = if (kind == .live_integer) flag: {
        const eight = try i.word(body, 8);
        break :flag try i.pair(body, .cmp_lt, .bool_, offset, eight);
    } else if (kind == .checked_index or kind == .failing_check) try i.scalar(body, .check, .bool_, .{ .check = .{ .value = checked_condition, .kind = .index_out_of_bounds } }) else try i.scalar(body, .constant, .bool_, .{ .constant = 1 });
    const answer = try b.addCall(body, .value, .f32, span, helper, &.{ flag, header_value orelse transformed });
    const write_base = if (kind == .parameter_input) try b.addInst(body, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = span, .data = .{ .local = output } }) else base;
    const write_address = if (kind == .parameter_input) try b.addInst(body, .{ .tag = .field_addr, .result_role = .managed_address, .ty = .f32, .span = span, .data = .{ .field = .{ .base = write_base, .offset = bounded_offset } } }) else address;
    _ = try i.pair(body, .store_indirect, .f32, write_address, answer);
    try i.jump(body, latch);
    const last = try i.load(latch, counter);
    const one = try i.word(latch, 1);
    const next = try i.pair(latch, .add, .u64, last, one);
    try i.store(latch, counter, next);
    try i.jump(latch, header);
    if (outer) |outer_header| {
        const current_round = try i.load(loop_exit, round.?);
        const next_round = try i.pair(loop_exit, .add, .u64, current_round, try i.word(loop_exit, 1));
        try i.store(loop_exit, round.?, next_round);
        try i.jump(loop_exit, outer_header);
    }
    const result = try b.addInst(returned, .{ .tag = .addr_of, .result_role = .managed_address, .ty = array, .span = span, .data = .{ .local = output } });
    _ = try b.setTerminator(returned, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = result } });
    const request: mir.LoopRequest = .{ .header = header, .latch = latch };
    try b.loop_requests.append(gpa, request);
    var replacement = try b.finish(entry, original.file);
    errdefer replacement.deinit(gpa);
    const functions = try gpa.dupe(mir.Mir, source.functions);
    functions[owner.index()] = replacement;
    var view = source.*;
    view.functions = functions;
    return .{ .module = view, .owner = owner, .request = request, .evidence = switch (kind) {
        .frozen_counter => frozen.?,
        .reentered_preheader, .dominating_reset => position,
        .header_constant => header_value.?,
        .live_integer, .checked_index => offset,
        .failing_check => flag,
        .parameter_input => address,
        .bitcast_roundtrip => transformed,
    } };
}
