//! Recover the two scalar inputs of a row kernel from checked MIR.
const std = @import("std");
const mir_mod = @import("mir.zig");
const types_mod = @import("../sema/types.zig");

const Mir = mir_mod.Mir;
const InstId = mir_mod.InstId;
const FieldOrdinal = types_mod.FieldOrdinal;

pub const Input = struct {
    field: FieldOrdinal,
    ty: types_mod.TypeId,
};

const Inputs = [2]Input;

pub const Plan = struct {
    inputs: Inputs,
    origins: []Origin,

    pub fn deinit(self: *Plan, gpa: std.mem.Allocator) void {
        gpa.free(self.origins);
        self.* = undefined;
    }
};

const Origin = union(enum) {
    ordinary,
    row,
    column: Input,
};

/// The binary device path can supply scalar fields in declaration order.
/// A complete row or the address of one of its fields cannot cross that ABI.
/// The caller supplies verified MIR and still checks the resulting computation
/// with ordinary device admission.
pub fn select(gpa: std.mem.Allocator, types: *const types_mod.Typing, body: *const Mir) std.mem.Allocator.Error!?Plan {
    if (body.param_count != 1 or !types_mod.Typing.gpuElementType(body.return_type)) return null;
    const row = body.slotStorageOf(.at(0));
    if (row.array != .ordinary or types.get(row.ty) != .struct_ or body.slotRoleOf(.at(0)) != .managed_address) return null;
    const signature = switch (types.get(body.signature)) {
        .callable => |signature| signature,
        else => return null,
    };
    const params = types.callableParams(signature);
    if (params.len != 1 or params[0].convention != .read or params[0].stable_address) return null;

    const origins = try gpa.alloc(Origin, body.insts.len);
    var keep_origins = false;
    defer if (!keep_origins) gpa.free(origins);
    @memset(origins, .ordinary);
    for (body.insts.items(.tag), 0..) |tag, i| {
        const id: InstId = .at(@intCast(i));
        switch (tag) {
            .addr_of => if (body.localOf(id).index() == 0) return null,
            .store => if (body.storeOf(id).local.index() == 0) return null,
            .load => if (body.localOf(id).index() == 0) {
                if (body.resultRoleOf(id) != .managed_address or !body.storageOf(id).compatible(row)) return null;
                origins[i] = .row;
            },
            else => {},
        }
    }
    for (body.insts.items(.tag), 0..) |tag, i| {
        if (tag != .field_addr) continue;
        const id: InstId = .at(@intCast(i));
        const field = body.fieldAddrOf(id);
        if (origins[field.base.index()] != .row) continue;
        if (field.part == .none or field.variant != .none) return null;
        const ordinal: u32 = @intFromEnum(field.part);
        if (ordinal >= types.fieldCount(row.ty)) return null;
        const storage = types.fieldStorage(row.ty, ordinal);
        if (storage.array != .ordinary or !types_mod.Typing.gpuElementType(storage.ty) or
            !body.storageOf(id).compatible(storage) or body.resultRoleOf(id) != .managed_address or
            body.tagOf(field.offset) != .constant or body.constantOf(field.offset) != types.fieldOffset(row.ty, ordinal)) return null;
        origins[i] = .{ .column = .{ .field = @enumFromInt(ordinal), .ty = storage.ty } };
    }

    var inputs: Inputs = undefined;
    var count: usize = 0;
    for (body.insts.items(.tag), 0..) |tag, i| {
        const id: InstId = .at(@intCast(i));
        var scratch: [6]InstId = undefined;
        const refs = body.operandRefs(id, &scratch);
        for ([_][]const InstId{ refs.fixed, refs.args }) |operands| {
            for (operands) |operand| {
                if (operand == .none) continue;
                switch (origins[operand.index()]) {
                    .ordinary => {},
                    .row => {
                        if (tag != .field_addr or body.fieldAddrOf(id).base != operand or origins[i] != .column) return null;
                    },
                    .column => |input| {
                        if (tag != .load_indirect or body.resultRoleOf(id) != .value or
                            body.typeOf(id) != input.ty or body.storageOf(id).array != .ordinary) return null;
                        for (inputs[0..count]) |present| {
                            if (present.field == input.field) break;
                        } else {
                            if (count == inputs.len) return null;
                            inputs[count] = input;
                            count += 1;
                        }
                    },
                }
            }
        }
    }
    if (count != inputs.len) return null;
    if (@intFromEnum(inputs[0].field) > @intFromEnum(inputs[1].field)) std.mem.swap(Input, &inputs[0], &inputs[1]);
    keep_origins = true;
    return .{ .inputs = inputs, .origins = origins };
}

// Keep instruction and block identities. The proof allows field reads to
// become scalar parameter loads and leaves all numerical operations, checks
// and calls in their original order.
pub fn adapt(
    gpa: std.mem.Allocator,
    types: *const types_mod.Typing,
    body: *const Mir,
    scalar_signature: types_mod.TypeId,
    fields: [2]FieldOrdinal,
) !?Mir {
    var plan = (try select(gpa, types, body)) orelse return null;
    defer plan.deinit(gpa);
    for (fields, plan.inputs) |field, input| if (field != input.field) return null;
    const signature = switch (types.get(scalar_signature)) {
        .callable => |signature| signature,
        else => return null,
    };
    if (signature.result != body.return_type or signature.result_storage != .ordinary or
        signature.invocation != .read or signature.contracts.len != 0) return null;
    const params = types.callableParams(signature);
    if (params.len != plan.inputs.len) return null;
    for (params, plan.inputs) |param, input| {
        if (param.ty != input.ty or param.convention != .read or param.stable_address or
            param.storage != .ordinary or param.default != .absent) return null;
    }

    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    builder.signature = scalar_signature;
    builder.param_count = plan.inputs.len;
    builder.return_type = body.return_type;
    for (plan.inputs) |input| _ = try builder.addLocal(input.ty, .value);
    for (1..body.locals.len) |i| {
        const local: mir_mod.LocalId = .at(@intCast(i));
        _ = try builder.addStorageLocal(body.slotStorageOf(local), body.slotRoleOf(local));
    }

    const blocks = try gpa.alloc(?mir_mod.BlockId, body.insts.len);
    defer gpa.free(blocks);
    @memset(blocks, null);
    for (body.blocks) |block| {
        const id = try builder.addBlock();
        blocks[block.terminator.index()] = id;
        for (body.block_insts[block.start..block.end]) |inst| blocks[inst.index()] = id;
    }
    try builder.extra.appendSlice(gpa, body.extra);
    try builder.call_sites.appendSlice(gpa, body.call_sites);
    try builder.instruction_sources.appendSlice(gpa, body.instruction_sources);
    try builder.index_loops.appendSlice(gpa, body.index_loops);
    try builder.block_index_loops.appendSlice(gpa, body.block_index_loops);
    try builder.loop_requests.appendSlice(gpa, body.loop_requests);
    try builder.loop_calls.appendSlice(gpa, body.loop_calls);
    for (blocks, 0..) |located, i| {
        const block = located orelse return null;
        const id: InstId = .at(@intCast(i));
        const inst = projectInstruction(plan, body, id);
        if (inst.tag.isTerminator()) {
            _ = try builder.setTerminator(block, inst);
        } else {
            _ = try builder.addInst(block, inst);
        }
    }
    return try builder.finish(body.entry, body.file);
}

fn projectInstruction(plan: Plan, body: *const Mir, id: InstId) mir_mod.Inst {
    var inst = body.insts.get(id.index());
    switch (plan.origins[id.index()]) {
        .ordinary => {},
        .row, .column => return .{
            .tag = .constant,
            .ty = .unit,
            .span = inst.span,
            .data = .{ .constant = 0 },
        },
    }
    switch (inst.tag) {
        .load, .addr_of => inst.data.local = .at(@intCast(inst.data.local.index() + 1)),
        .store => inst.data.store.local = .at(@intCast(inst.data.store.local.index() + 1)),
        .load_indirect => {
            if (plan.origins[inst.data.unary.index()] == .column) {
                const input = plan.origins[inst.data.unary.index()].column;
                inst.tag = .load;
                inst.data = .{ .local = .at(if (input.field == plan.inputs[0].field) 0 else 1) };
            }
        },
        else => {},
    }
    return inst;
}
