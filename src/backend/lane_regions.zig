//! Lane execution regions bound to original scalar MIR, independent of library
//! identities and target widths. A request is not an independence certificate.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const types_mod = @import("../sema/types.zig");
const flow = @import("../mir/control_flow.zig");
const lanes = @import("lane_functions.zig");
const local_values = @import("../mir/local_values.zig");
const affine = @import("../support/affine_accesses.zig");
const induction = @import("lane_induction.zig");
const address_bounds = @import("address_bounds.zig");
const Allocator = std.mem.Allocator;
pub const Reason = enum { unsupported_induction, unsupported_access, unsupported_control, unsupported_operation, opaque_call, dependency, numerical, observation_effect };
pub const Refusal = struct { reason: Reason, instruction: mir.InstId };
pub const Sequential = union(enum) {
    observation,
    recurrence: struct { read: mir.InstId, write: mir.InstId },
};
pub const Access = struct {
    pub const Origin = enum { fresh_local, readonly_parameter, mutable_parameter };
    pub const Cell = struct { storage: mir.LocalId, offset: i128, column: ?u32 };
    pub const Borrowed = struct {
        base_offset: u64,
        length_offset: u64,
        descriptor_bytes: u64,
        backing_extent_offset: ?u64 = null,
        shift: ?mir.LocalId = null,
    };
    pub const Indexed = struct {
        index: mir.InstId,
        check: mir.InstId,
        checked_ordinal: u32,
        block: mir.BlockId,
        position: u32,
    };
    borrowed: ?Borrowed = null,
    borrowed_field_offset: ?u32 = null,
    indexed: ?Indexed = null,
    record_field: bool = false,
    record_column: ?u32 = null,
    instruction: mir.InstId,
    address: mir.InstId,
    storage: mir.LocalId,
    origin: Origin,
    offset: i128,
    stride: i128,
    bytes: u64,
    extent: u64,
    writes: bool,
    guarded: bool,

    /// A fixed read-only array admits a gather when its element index is
    /// checked against the same nonempty extent used by the address.
    pub fn checkedIndex(self: Access, f: *const mir.Mir) ?Indexed {
        const indexed = self.indexed orelse return null;
        if (self.writes or self.borrowed != null or self.origin != .readonly_parameter or
            indexed.block.index() >= f.blocks.len) return null;
        const instructions = f.instsOf(indexed.block);
        if (indexed.position >= instructions.len or instructions[indexed.position] != self.instruction) return null;
        const checked = lanes.checkedArrayIndex(f, instructions, indexed.position, self.address, self.bytes, self.extent) orelse return null;
        if (checked.index != indexed.index or checked.check != indexed.check) return null;
        return indexed;
    }

    /// The gather mask suppresses addresses for invalid lanes. Every valid
    /// byte displacement must fit the GEP's signed index width.
    pub fn indexedOffsetBits(self: Access) u8 {
        std.debug.assert(self.indexed != null);
        return if (self.extent - self.bytes <= std.math.maxInt(i32)) 32 else 64;
    }

    /// An unconditional constant-element read of an immutable array may
    /// supply the same scalar to every lane. Its complete input range still
    /// participates in the disjointness check for borrowed writes.
    pub fn uniformRead(self: Access, f: *const mir.Mir) bool {
        if (self.stride != 0 or self.writes or self.guarded or self.borrowed != null or self.indexed != null or self.origin != .readonly_parameter or
            self.bytes == 0 or self.bytes > self.extent or self.offset < 0 or self.offset > self.extent - self.bytes or
            f.tagOf(self.address) != .field_addr) return false;
        const offset = f.fieldAddrOf(self.address).offset;
        return f.tagOf(offset) == .constant and f.typeOf(offset) == .u64 and f.constantOf(offset) == self.offset;
    }

    /// Recover the row interval from the displacement relative to the first
    /// row, removing any constant displacement within each row.
    pub fn firstBorrowedIndex(self: Access, first: u64, count: u64) ?u64 {
        if (self.bytes == 0 or self.stride < self.bytes) return null;
        const row_offset, const overflow = @subWithOverflow(self.offset, @as(i128, self.borrowed_field_offset orelse 0));
        if (overflow != 0 or @rem(row_offset, self.stride) != 0) return null;
        const shifted = @addWithOverflow(@as(i128, first), @divExact(row_offset, self.stride));
        if (shifted[1] != 0) return null;
        const start = std.math.cast(u64, shifted[0]) orelse return null;
        if (count > std.math.maxInt(u64) - start) return null;
        return start;
    }

    pub fn cell(self: Access) Cell {
        return .{ .storage = self.storage, .offset = self.offset, .column = self.record_column };
    }
};
pub const OrReduction = struct {
    local: mir.LocalId,
    load: mir.InstId,
    update: mir.InstId,
    store: mir.InstId,
    contribution: mir.InstId,
};

/// Geometry of a scalar field reached through a fixed record-array argument.
/// AoS uses an indexed row then a named field. SoA uses a named column then
/// an indexed element. The per-lane offset is separate from the field base.
pub const FixedRecordField = struct {
    storage: mir.LocalId,
    offset: mir.InstId,
    start: u32,
    stride: u32,
    count: u32,
    column: ?u32,

    fn affineOffset(self: FixedRecordField, expression: Linear, first: u64, limit: u64) ?i128 {
        if (self.count == 0 or expression.stride != self.stride or
            @rem(expression.offset, self.stride) != 0 or
            !expression.bounded(first, limit, @as(u64, self.count - 1) * self.stride)) return null;
        const offset, const overflow = @addWithOverflow(expression.offset, @as(i128, self.start));
        return if (overflow == 0) offset else null;
    }
};

/// Fixed array parameter addresses keep their declared passing convention.
/// A mutable incoming array needs the same disjointness check as a view.
pub fn fixedArrayOrigin(module: *const mir.Module, f: *const mir.Mir, base: mir.InstId, writes: bool) ?Access.Origin {
    if (address_bounds.privateValueSlot(f, base) != null) return .fresh_local;
    if (f.tagOf(base) != .load) return null;
    const storage = f.localOf(base);
    if (storage.index() >= f.param_count or f.slotRoleOf(storage) != .managed_address) return null;
    const parameters = module.types.callableParams(module.types.get(f.signature).callable);
    if (!writes) return .readonly_parameter;
    return if (parameters[storage.index()].convention == .inout) .mutable_parameter else null;
}

pub fn fixedRecordField(module: *const mir.Module, f: *const mir.Mir, address: mir.InstId) ?FixedRecordField {
    if (f.tagOf(address) != .field_addr) return null;
    const outer = f.fieldAddrOf(address);
    if (outer.variant != .none or f.tagOf(outer.base) != .field_addr) return null;
    const inner = f.fieldAddrOf(outer.base);
    if (inner.variant != .none or f.tagOf(inner.base) != .load) return null;
    const storage = f.localOf(inner.base);
    if (storage.index() >= f.param_count or f.slotRoleOf(storage) != .managed_address) return null;
    const parameters = module.types.callableParams(module.types.get(f.signature).callable);
    if (parameters[storage.index()].convention != .inout) return null;
    const root = f.slotStorageOf(storage);
    const array = switch (module.types.get(root.ty)) {
        .array => |shape| shape,
        else => return null,
    };
    if (module.types.get(array.element) != .struct_) return null;
    const named, const indexed = if (root.array == .columnar) .{ inner, outer } else .{ outer, inner };
    const ordinal = @intFromEnum(named.part);
    if (ordinal >= module.types.fieldCount(array.element)) return null;
    const field = module.types.fieldStorage(array.element, ordinal);
    if (field.array != .ordinary or field.ty != f.typeOf(address) or !lanes.scalarValue(field.ty)) return null;
    const start, const stride = if (root.array == .columnar) geometry: {
        const columns = module.column_layouts.entries.get(root.ty) orelse return null;
        const column = module.types.get(f.typeOf(outer.base));
        if (column != .array or column.array.element != field.ty or column.array.length != array.length) return null;
        break :geometry .{ columns.columns[ordinal].offset, columns.columns[ordinal].stride };
    } else geometry: {
        if (f.typeOf(outer.base) != array.element) return null;
        break :geometry .{ module.types.fieldOffset(array.element, ordinal), module.types.strideOf(array.element) };
    };
    const bytes = module.layoutOf(field.ty).size;
    if (bytes == 0 or start % bytes != 0 or stride < bytes or stride % bytes != 0 or
        f.tagOf(named.offset) != .constant or f.typeOf(named.offset) != .u64 or f.constantOf(named.offset) != start)
        return null;
    return .{
        .storage = storage,
        .offset = indexed.offset,
        .start = start,
        .stride = std.math.cast(u32, stride) orelse return null,
        .count = module.types.concreteCount(array.length),
        .column = if (root.array == .columnar) ordinal else null,
    };
}
pub const Region = struct {
    entry: ?mir.BlockId = null,
    first: u64,
    /// Exact count for a fixed loop, upper bound for a runtime loop.
    count: u64,
    runtime_bound: ?induction.RuntimeBound = null,
    header: mir.BlockId,
    exit: mir.BlockId,
    counter: ?mir.LocalId,
    position: mir.InstId,
    state_counter: ?induction.State = null,
    payloads: []const mir.InstId = &.{},
    blocks: []const mir.BlockId,
    accesses: []const Access,
    conditional: bool,
    reduction: ?OrReduction = null,
    /// Ordered operations which can fail. The whole packet is checked before
    /// the first array store so the original loop can replay an invalid packet.
    checked: []const mir.InstId = &.{},
    checked_calls: bool = false,

    /// Roots in functions refer to these exact numerical call instructions.
    calls: []const mir.InstId,
    /// Exact named snapshots used by the vector consumer.
    loads: []const ?mir.InstId,
    /// Roles are retained for the numerical values required by stores.
    roles: []const ?lanes.Role,

    pub fn requiresReplay(self: Region) bool {
        return self.checked.len != 0 or self.checked_calls;
    }
};
pub const Report = struct {
    function: mir.FunctionId,
    outcome: union(enum) { accepted: Region, sequential: Sequential, refused: Refusal },
    functions: ?lanes.Report = null,
    observation_failure: ?lanes.ObservationFailure = null,
    induction: ?induction.Report = null,
    record_affine: ?RecordAffine = null,
    arena: std.heap.ArenaAllocator,

    /// Bind the retained address description to the induction facts already
    /// established for its MIR offset. Profitability supplies no address facts.
    pub fn matchesRecordOffset(self: *const Report, region: Region, field: FixedRecordField, access: Access) bool {
        const proof = self.record_affine orelse return false;
        const limit, const overflow = @addWithOverflow(region.first, region.count);
        if (overflow != 0 or region.first != proof.first or limit != proof.limit or !std.meta.eql(region.runtime_bound, proof.runtime_bound))
            return false;
        const expression = proof.offsets.get(field.offset) orelse return false;
        return (field.affineOffset(expression, proof.first, proof.limit) orelse return false) == access.offset;
    }

    pub fn matchesBorrowedRecord(self: *const Report, region: Region, module: *const mir.Module, f: *const mir.Mir, access: Access) bool {
        if (f.tagOf(access.address) == .columnar_field_addr) {
            const column = borrowedColumn(module, f, access.address, access.writes) orelse return false;
            return access.record_field and access.borrowed_field_offset == null and access.indexed == null and access.extent == 0 and
                access.storage == column.storage and access.record_column == column.column and access.stride == column.stride and
                std.meta.eql(access.borrowed, @as(?Access.Borrowed, column.fields)) and
                self.matchesBorrowedDisplacement(region, column.index, column.stride, 0, access.offset);
        }
        const record = borrowedRecord(module, f, access.address, access.storage) orelse return false;
        const fields = access.borrowed orelse return false;
        const raw = f.rawAddressOf(f.rawAccessOf(record.row_address)) orelse return false;
        if (!access.record_field or access.record_column != null or access.indexed != null or access.extent != 0 or
            access.borrowed_field_offset != record.field_offset or access.stride != record.stride or
            !std.meta.eql(fields, record.descriptor) or f.tagOf(raw.byte_offset) != .mul) return false;
        const row = f.binaryOf(raw.byte_offset);
        const base = descriptorField(f, raw.base) orelse return false;
        const extent = if (fields.backing_extent_offset != null) raw.byte_extent else scaledInput(f, raw.byte_extent, record.stride) orelse return false;
        const length = descriptorField(f, extent) orelse return false;
        if (base.local != access.storage or length.local != base.local or base.offset != fields.base_offset or
            length.offset != (fields.backing_extent_offset orelse fields.length_offset) or
            f.tagOf(row.rhs) != .constant or f.constantOf(row.rhs) != record.stride) return false;
        return self.matchesBorrowedDisplacement(region, row.lhs, record.stride, record.field_offset, access.offset);
    }

    fn matchesBorrowedDisplacement(self: *const Report, region: Region, index: mir.InstId, stride: u64, field_offset: u32, offset: i128) bool {
        const proof = self.record_affine orelse return false;
        const limit, const overflow = @addWithOverflow(region.first, region.count);
        if (overflow != 0 or proof.first != region.first or proof.limit != limit or !std.meta.eql(proof.runtime_bound, region.runtime_bound)) return false;
        const expression = proof.offsets.get(index) orelse return false;
        const displacement = borrowedDisplacement(expression, stride, field_offset) orelse return false;
        return expression.stride == 1 and offset == displacement;
    }

    pub fn deinit(self: *Report) void {
        if (self.functions) |*functions| functions.deinit();
        if (self.induction) |*proof| proof.deinit();
        self.arena.deinit();
        self.* = undefined;
    }
};
const RecordAffine = struct {
    first: u64,
    limit: u64,
    runtime_bound: ?induction.RuntimeBound,
    offsets: std.AutoHashMapUnmanaged(mir.InstId, Linear) = .empty,
};
const Linear = struct {
    offset: i128,
    stride: i128,

    fn bounded(self: Linear, first: u64, limit: u64, maximum: u64) bool {
        if (first >= limit) return true;
        const a = @mulWithOverflow(self.stride, @as(i128, first));
        const b = @mulWithOverflow(self.stride, @as(i128, limit - 1));
        if (a[1] != 0 or b[1] != 0) return false;
        const low = @addWithOverflow(@min(a[0], b[0]), self.offset);
        const high = @addWithOverflow(@max(a[0], b[0]), self.offset);
        return low[1] == 0 and high[1] == 0 and low[0] >= 0 and high[0] <= maximum;
    }
};
const LoopStore = union(enum) { none, one: mir.InstId, multiple };
const Prepared = struct {
    f: *const mir.Mir,
    cfg: *const flow.Facts,
    block_of: []const mir.BlockId,
    inside: []const bool,
    counter: ?mir.LocalId,
    first: u64,
    limit: u64,
    expressions: []?Linear,
    visited: []bool,
    aliases: []const ?mir.InstId,
    positions: []const bool,

    fn constant(self: Prepared, id: mir.InstId) ?u64 {
        if (self.f.tagOf(id) != .constant or self.f.typeOf(id) != .u64) return null;
        return std.math.cast(u64, self.f.constantOf(id));
    }
    /// Affine expressions preserve original operand order. Overflow declines
    /// this proof, rather than attaching an assumption to the source operation.
    fn linear(self: *Prepared, id: mir.InstId) ?Linear {
        if (self.visited[id.index()]) return self.expressions[id.index()];
        self.visited[id.index()] = true;
        const result = self.computeLinear(id);
        self.expressions[id.index()] = result;
        return result;
    }
    fn computeLinear(self: *Prepared, id: mir.InstId) ?Linear {
        const f = self.f;
        if (self.positions[id.index()]) return .{ .offset = 0, .stride = 1 };
        return switch (f.tagOf(id)) {
            .constant => if (self.constant(id)) |c| .{ .offset = c, .stride = 0 } else null,
            .load => if (f.localOf(id) == self.counter and self.inside[self.block_of[id.index()].index()]) .{ .offset = 0, .stride = 1 } else if (self.aliases[id.index()]) |definition| self.linear(definition) else null,
            .check => if (self.safeCheck(id)) self.linear(f.checkOf(id).value) else null,
            .add, .sub, .mul => blk: {
                if (f.typeOf(id) != .u64) break :blk null;
                const pair = f.binaryOf(id);
                const a = self.linear(pair.lhs) orelse break :blk null;
                const b = self.linear(pair.rhs) orelse break :blk null;
                if (f.tagOf(id) == .add or f.tagOf(id) == .sub) {
                    const subtract = f.tagOf(id) == .sub;
                    const offset = if (subtract) @subWithOverflow(a.offset, b.offset) else @addWithOverflow(a.offset, b.offset);
                    const stride = if (subtract) @subWithOverflow(a.stride, b.stride) else @addWithOverflow(a.stride, b.stride);
                    if (offset[1] != 0 or stride[1] != 0) break :blk null;
                    break :blk .{ .offset = offset[0], .stride = stride[0] };
                }
                if (a.stride != 0 and b.stride != 0) break :blk null;
                const offset = @mulWithOverflow(a.offset, b.offset);
                const stride = @mulWithOverflow(if (a.stride != 0) a.stride else b.stride, if (a.stride != 0) b.offset else a.offset);
                if (offset[1] != 0 or stride[1] != 0) break :blk null;
                break :blk .{ .offset = offset[0], .stride = stride[0] };
            },
            else => null,
        };
    }
    fn bounded(self: Prepared, expression: Linear, maximum: u64) bool {
        return expression.bounded(self.first, self.limit, maximum);
    }
    /// A check may disappear only after its original predicate or range has
    /// been established for every source iteration, independent of packet width.
    fn safeCheck(self: *Prepared, id: mir.InstId) bool {
        const check = self.f.checkOf(id);
        if (lanes.redundantConversionCheck(self.f, id)) return true;
        return switch (check.kind) {
            .overflow, .conversion_out_of_range => self.f.typeOf(id) == .u64 and self.bounded(self.linear(check.value) orelse return false, std.math.maxInt(u64)),
            .index_out_of_bounds => self.f.typeOf(id) == .bool_ and self.truePredicate(check.value),
            else => false,
        };
    }
    fn truePredicate(self: *Prepared, id: mir.InstId) bool {
        const f = self.f;
        if (f.tagOf(id) == .constant) return f.typeOf(id) == .bool_ and f.constantOf(id) == 1;
        if (self.first >= self.limit) return true;
        const tag = f.tagOf(id);
        if (tag != .cmp_lt and tag != .cmp_le) return false;
        const pair = f.binaryOf(id);
        const bound = self.constant(pair.rhs) orelse return false;
        if (tag == .cmp_lt and bound == 0) return false;
        const expression = self.linear(pair.lhs) orelse return false;
        return self.bounded(expression, if (tag == .cmp_lt) bound - 1 else bound);
    }
};
/// Dominance proves the first initialization. Every later visit to the
/// insertion block must either execute that reset again or be unreachable
/// from the selected loop's only exit. A dominator alone proves no reset.
fn resetsBeforeEntry(gpa: Allocator, f: *const mir.Mir, initialize: mir.BlockId, entry: mir.BlockId, exit: mir.BlockId) Allocator.Error!bool {
    if (initialize == entry) return true;
    const seen = try gpa.alloc(bool, f.blocks.len);
    defer gpa.free(seen);
    @memset(seen, false);
    var pending: std.ArrayList(mir.BlockId) = .empty;
    defer pending.deinit(gpa);
    seen[exit.index()] = true;
    try pending.append(gpa, exit);
    while (pending.pop()) |block| {
        if (block == initialize) continue;
        if (block == entry) return false;
        for (f.successorsOf(f.terminatorOf(block))) |successor| if (successor) |next| {
            if (seen[next.index()]) continue;
            seen[next.index()] = true;
            try pending.append(gpa, next);
        };
    }
    return true;
}

fn refused(report: *Report, reason: Reason, instruction: mir.InstId) Report {
    report.outcome = .{ .refused = .{ .reason = reason, .instruction = instruction } };
    return report.*;
}

/// Mark lane predicates and value dependencies of the proved stores. The region proof
/// independently accounts for checks and effects before this slice is used.
fn storedValues(gpa: Allocator, f: *const mir.Mir, accesses: []const Access, conditions: []const mir.InstId, checked: []const mir.InstId, checked_calls: []const mir.InstId, reduction: ?OrReduction, loads: []const ?mir.InstId, live: []bool) Allocator.Error!void {
    @memset(live, false);
    var work: std.ArrayList(mir.InstId) = .empty;
    defer work.deinit(gpa);
    try work.appendSlice(gpa, conditions);
    try work.appendSlice(gpa, checked);
    try work.appendSlice(gpa, checked_calls);
    if (reduction) |fold| try work.append(gpa, fold.contribution);
    for (accesses) |access| if (access.writes) try work.append(gpa, f.binaryOf(access.instruction).rhs);
    while (work.pop()) |id| {
        if (live[id.index()]) continue;
        live[id.index()] = true;
        switch (f.tagOf(id)) {
            .constant, .load_indirect => {},
            .load => if (loads[id.index()]) |definition| try work.append(gpa, definition),
            .neg, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast => try work.append(gpa, f.unaryOf(id)),
            .check => try work.append(gpa, f.checkOf(id).value),
            .call => try work.appendSlice(gpa, f.callOf(id).args),
            .call_indirect => try work.appendSlice(gpa, f.indirectCallOf(id).args),
            else => {
                const pair = f.binaryOf(id);
                try work.appendSlice(gpa, &.{ pair.lhs, pair.rhs });
            },
        }
    }
}

/// The carried value and its update have no observer inside the loop except
/// the OR and the store. The other operand therefore has no dependence on the
/// incoming accumulator, even through an intervening temporary.
fn hasOtherReductionUse(f: *const mir.Mir, order: []const mir.BlockId, inside: []const bool, fold: OrReduction) bool {
    for (order) |block| {
        for (f.instsOf(block)) |id| {
            if (inside[block.index()] and id != fold.load and f.tagOf(id) == .load and f.localOf(id) == fold.local) return true;
            var scratch: [6]mir.InstId = undefined;
            const operands = f.operandRefs(id, &scratch);
            for (operands.fixed) |operand| {
                if ((operand == fold.load and id != fold.update) or (operand == fold.update and id != fold.store)) return true;
            }
            for (operands.args) |operand| {
                if (operand == fold.load or operand == fold.update) return true;
            }
        }
        var scratch: [6]mir.InstId = undefined;
        const operands = f.operandRefs(f.terminatorOf(block), &scratch);
        for (operands.fixed) |operand| if (operand == fold.load or operand == fold.update) return true;
        for (operands.args) |operand| if (operand == fold.load or operand == fold.update) return true;
    }
    return false;
}

fn recurrence(a: Access, b: Access, overlap: affine.Witness) ?Sequential {
    if (a.writes == b.writes) return null;
    const read, const write = if (a.writes) .{ b, a } else .{ a, b };
    const reading_iteration, const writing_iteration = if (a.writes) .{ overlap.second, overlap.first } else .{ overlap.first, overlap.second };
    if (reading_iteration == 0 or reading_iteration - 1 != writing_iteration) return null;
    // Equal contiguous cells that overlap are identical, so the single
    // store supplies the next iteration's read for the whole steady state.
    if (write.bytes != read.bytes or write.stride != write.bytes or read.stride != read.bytes) return null;
    if (@rem(write.offset, write.bytes) != 0 or @rem(read.offset, read.bytes) != 0) return null;
    return .{ .recurrence = .{ .read = read.instruction, .write = write.instruction } };
}

const ObservationSlot = struct { block: mir.BlockId, local: mir.LocalId };

/// Trace the named stores that can reach an entry within this iteration.
/// A header entry belongs to the previous iteration, so it ends this proof.
/// Memoization covers the actual (block, slot) queries across all predicates.
const ObservationDefinitions = struct {
    stores: std.AutoHashMapUnmanaged(ObservationSlot, mir.InstId) = .empty,
    seen: std.AutoHashMapUnmanaged(ObservationSlot, void) = .empty,
    pending: std.ArrayList(ObservationSlot) = .empty,

    fn reaching(self: *ObservationDefinitions, gpa: Allocator, f: *const mir.Mir, cfg: *const flow.Facts, header: mir.BlockId, inside: []const bool, point: ObservationSlot, work: *std.ArrayList(mir.InstId)) Allocator.Error!void {
        try self.pending.append(gpa, point);
        while (self.pending.pop()) |entry| {
            if (entry.block == header or (try self.seen.getOrPut(gpa, entry)).found_existing) continue;
            const dominator = cfg.immediateDominator(entry.block).?;
            const term = f.terminatorOf(dominator);
            const selects = if (inside[dominator.index()] and dominator != header and f.tagOf(term) == .branch) f.branchOf(term) else null;
            var arms: [2]?mir.InstId = .{ null, null };
            var predecessors = cfg.predecessors(entry.block);
            while (predecessors.next()) |predecessor| {
                if (!inside[predecessor.index()]) continue;
                const source: ObservationSlot = .{ .block = predecessor, .local = entry.local };
                if (self.stores.get(source)) |value| {
                    try work.append(gpa, value);
                    if (selects) |branch| {
                        if (cfg.dominates(branch.then_block, predecessor)) arms[0] = value;
                        if (cfg.dominates(branch.else_block, predecessor)) arms[1] = value;
                    }
                } else {
                    try self.pending.append(gpa, source);
                }
            }
            // A dominating fork can select distinct reaching stores even
            // if one arm supplies only a constant, as in short-circuit OR.
            if (arms[0]) |left| if (arms[1]) |right| {
                const equal_constants = f.tagOf(left) == .constant and f.tagOf(right) == .constant and f.constantOf(left) == f.constantOf(right);
                if (left != right and !equal_constants) try work.append(gpa, selects.?.cond);
            };
        }
    }
};

const ObservationCalls = struct { scalar: []const mir.InstId, aggregate: []const mir.InstId };

/// An array read feeds the choice of which iteration returns. Keep the
/// observation in order only when the loop publishes no element results and
/// its calls serve the exit decisions or certified iterator bookkeeping.
/// Return the predicate calls whose bodies still need a proof.
fn orderedObservation(gpa: Allocator, module: *const mir.Module, f: *const mir.Mir, cfg: *const flow.Facts, header: mir.BlockId, exit: mir.BlockId, inside: []const bool, block_of: []const mir.BlockId, iterator_control: []const mir.InstId) Allocator.Error!?ObservationCalls {
    var work: std.ArrayList(mir.InstId) = .empty;
    defer work.deinit(gpa);
    for (cfg.reversePostorder()) |block| {
        if (!inside[block.index()]) continue;
        const term = f.terminatorOf(block);
        for (f.successorsOf(term)) |successor| if (successor) |next| {
            if (inside[next.index()] or (block == header and next == exit)) continue;
            if (f.tagOf(term) != .branch or f.tagOf(f.terminatorOf(next)) != .ret) return null;
            try work.append(gpa, f.branchOf(term).cond);
        };
    }
    if (work.items.len == 0) return null;

    const snapshots = try gpa.alloc(?mir.InstId, f.insts.len);
    @memset(snapshots, null);
    const exposed = try gpa.alloc(bool, f.locals.len);
    @memset(exposed, false);
    for (cfg.reversePostorder()) |block| for (f.instsOf(block)) |id| {
        if (f.tagOf(id) == .addr_of) exposed[f.localOf(id).index()] = true;
    };
    var definitions = try local_values.BlockDefinitions.init(gpa, f.locals.len);
    defer definitions.deinit(gpa);
    var entries: ObservationDefinitions = .{};
    for (cfg.reversePostorder()) |block| {
        if (!inside[block.index()]) continue;
        for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
            .load => snapshots[id.index()] = definitions.get(block, f.localOf(id)),
            .store => {
                const store = f.storeOf(id);
                if (exposed[store.local.index()]) continue;
                definitions.put(block, store.local, store.value);
                try entries.stores.put(gpa, .{ .block = block, .local = store.local }, store.value);
            },
            else => {},
        };
    }
    const observed = try gpa.alloc(bool, f.insts.len);
    @memset(observed, false);
    var element_observed = false;
    while (work.pop()) |id| {
        if (id == .none or observed[id.index()] or !inside[block_of[id.index()].index()]) continue;
        observed[id.index()] = true;
        const tag = f.tagOf(id);
        if (tag == .load_indirect) {
            const address = f.unaryOf(id);
            if (f.tagOf(address) == .field_addr) {
                const base_type = f.typeOf(f.fieldAddrOf(address).base);
                const shape = module.types.get(base_type);
                if (shape == .array and lanes.scalarValue(shape.array.element)) element_observed = true;
            }
        }
        switch (tag.payload()) {
            .unary => try work.append(gpa, f.unaryOf(id)),
            .binary => {
                const operands = f.binaryOf(id);
                try work.appendSlice(gpa, &.{ operands.lhs, operands.rhs });
            },
            .field => try work.append(gpa, f.fieldAddrOf(id).base),
            .call => try work.appendSlice(gpa, f.callOf(id).args),
            .indirect_call => try work.appendSlice(gpa, f.indirectCallOf(id).args),
            .check => try work.append(gpa, f.checkOf(id).value),
            .local => if (tag == .load and !exposed[f.localOf(id).index()]) {
                if (snapshots[id.index()]) |value|
                    try work.append(gpa, value)
                else
                    try entries.reaching(gpa, f, cfg, header, inside, .{ .block = block_of[id.index()], .local = f.localOf(id) }, &work);
            },
            else => {},
        }
    }
    if (!element_observed) return null;

    var scalar: std.ArrayList(mir.InstId) = .empty;
    var aggregate: std.ArrayList(mir.InstId) = .empty;
    const control = try gpa.alloc(bool, f.insts.len);
    @memset(control, false);
    for (iterator_control) |id| control[id.index()] = true;
    for (cfg.reversePostorder()) |block| {
        if (!inside[block.index()]) continue;
        for (f.instsOf(block)) |id| {
            if (control[id.index()]) continue;
            switch (f.tagOf(id)) {
                .call, .call_indirect => {
                    if (!observed[id.index()]) return null;
                    const calls = if (lanes.scalarValue(f.typeOf(id))) &scalar else &aggregate;
                    try calls.append(gpa, id);
                },
                .store_indirect => {
                    // For example, a string argument constructed for a
                    // checked observation. Array elements and unknown
                    // addresses are never private predicate temporaries.
                    var address = f.binaryOf(id).lhs;
                    while (f.tagOf(address) == .field_addr) {
                        if (module.types.get(f.typeOf(address)) == .array) return null;
                        address = f.fieldAddrOf(address).base;
                    }
                    if (f.tagOf(address) != .addr_of or !observed[address.index()] or module.types.get(f.typeOf(address)) == .array or
                        f.slotRoleOf(f.localOf(address)) != .value) return null;
                },
                .load_raw, .store_raw, .copy_value, .move_value, .benchmark_barrier, .columnar_vec_range, .columnar_subspan, .columnar_split, .columnar_slice, .columnar_view, .columnar_read, .columnar_write, .columnar_field_addr => return null,
                else => {},
            }
        }
    }
    return .{ .scalar = try scalar.toOwnedSlice(gpa), .aggregate = try aggregate.toOwnedSlice(gpa) };
}

const IndexBound = struct { index: mir.InstId, length: mir.InstId };
const AddressChecks = struct {
    indices: std.AutoHashMapUnmanaged(IndexBound, mir.InstId) = .empty,
    live_indices: std.AutoHashMapUnmanaged(mir.InstId, mir.InstId) = .empty,
    overflow: std.AutoHashMapUnmanaged(mir.InstId, mir.InstId) = .empty,
};

const BorrowedAccess = struct {
    storage: mir.LocalId,
    fields: Access.Borrowed,
    stride: u64,
    field_offset: ?u32 = null,
    column: ?u32 = null,
    index: mir.InstId,
    control: [31]mir.InstId,
};

fn storageAddress(f: *const mir.Mir, address: mir.InstId) ?mir.InstId {
    const base = if (f.tagOf(address) == .field_addr) f.fieldAddrOf(address).base else address;
    return if (f.tagOf(base) == .storage_addr) base else null;
}

const BorrowedRecord = struct {
    row_address: mir.InstId,
    stride: u64,
    field_offset: u32,
    descriptor: Access.Borrowed,
};

fn ordinaryVectorWords(module: *const mir.Module, ty: types_mod.TypeId, collection: types_mod.Typing.Collection) ?Access.Borrowed {
    const types = &module.types;
    const slots = types.lookupField(ty, "storage") orelse return null;
    const count = types.lookupField(ty, "len") orelse return null;
    if (types.declOfType(slots.ty) != types.raw_accesses.storage or count.ty != .u64 or
        !std.mem.eql(types_mod.TypeId, types.appliedTo(slots.ty), &.{ collection.row, collection.allocator orelse return null })) return null;
    const at = types.lookupField(slots.ty, "at") orelse return null;
    const bytes = types.lookupField(slots.ty, "len") orelse return null;
    if (types.raw_accesses.addressElement(types, at.ty) != collection.row or
        types.layoutOf(at.ty).size != types.layoutOf(.u64).size or bytes.ty != .u64) return null;
    return .{
        .base_offset = @as(u64, slots.offset) + at.offset,
        .length_offset = count.offset,
        .descriptor_bytes = module.layoutOf(ty).size,
        .backing_extent_offset = @as(u64, slots.offset) + bytes.offset,
    };
}

fn borrowedRecord(module: *const mir.Module, f: *const mir.Mir, address: mir.InstId, local: mir.LocalId) ?BorrowedRecord {
    if (f.tagOf(address) != .field_addr) return null;
    const field = f.fieldAddrOf(address);
    if (field.variant != .none or f.tagOf(field.base) != .storage_addr or f.tagOf(field.offset) != .constant) return null;
    const types = &module.types;
    const storage = f.slotStorageOf(local);
    if (storage.array != .ordinary) return null;
    const collection = types.collectionOf(storage.ty) orelse return null;
    if (types.get(collection.row) != .struct_ or f.typeOf(field.base) != collection.row) return null;
    const descriptor = if (collection.kind == .vec)
        ordinaryVectorWords(module, storage.ty, collection) orelse return null
    else descriptor: {
        const fields = (if (collection.kind == .slice) types.sliceFields(storage.ty) else types.viewFields(storage.ty)) orelse return null;
        break :descriptor Access.Borrowed{
            .base_offset = fields.at.offset,
            .length_offset = fields.len.offset,
            .descriptor_bytes = module.layoutOf(storage.ty).size,
        };
    };
    const ordinal = @intFromEnum(field.part);
    if (ordinal >= types.fieldCount(collection.row)) return null;
    const member = types.fieldStorage(collection.row, ordinal);
    if (member.array != .ordinary or member.ty != f.typeOf(address) or !lanes.scalarValue(member.ty)) return null;
    const offset = types.fieldOffset(collection.row, ordinal);
    const stride = types.strideOf(collection.row);
    const bytes = module.layoutOf(member.ty).size;
    if (f.constantOf(field.offset) != offset or bytes == 0 or @as(u64, offset) + bytes > stride) return null;
    return .{ .row_address = field.base, .stride = stride, .field_offset = offset, .descriptor = descriptor };
}

fn borrowedDisplacement(expression: Linear, stride: u64, field: u32) ?i128 {
    const displacement, const overflow = @mulWithOverflow(expression.offset, @as(i128, stride));
    if (overflow != 0) return null;
    const offset, const field_overflow = @addWithOverflow(displacement, field);
    return if (field_overflow == 0) offset else null;
}

fn descriptorField(f: *const mir.Mir, id: mir.InstId) ?struct { local: mir.LocalId, offset: u64, address: mir.InstId, base: mir.InstId, parent: mir.InstId } {
    if (f.tagOf(id) != .load_indirect or f.typeOf(id) != .u64) return null;
    const address = f.unaryOf(id);
    if (f.tagOf(address) != .field_addr) return null;
    const field = f.fieldAddrOf(address);
    if (field.variant != .none or f.tagOf(field.offset) != .constant) return null;
    var offset = std.math.cast(u32, f.constantOf(field.offset)) orelse return null;
    var base = field.base;
    var parent: mir.InstId = .none;
    if (f.tagOf(base) == .field_addr) {
        parent = base;
        const outer = f.fieldAddrOf(base);
        if (outer.variant != .none or f.tagOf(outer.offset) != .constant) return null;
        const outer_offset = std.math.cast(u32, f.constantOf(outer.offset)) orelse return null;
        const combined, const overflow = @addWithOverflow(offset, outer_offset);
        if (overflow != 0) return null;
        offset = combined;
        base = outer.base;
    }
    if (f.tagOf(base) != .load) return null;
    const local = f.localOf(base);
    if (local.index() >= f.param_count or f.slotRoleOf(local) != .managed_address) return null;
    return .{ .local = local, .offset = offset, .address = address, .base = base, .parent = parent };
}

fn borrowedColumn(module: *const mir.Module, f: *const mir.Mir, address: mir.InstId, writes: bool) ?BorrowedAccess {
    const part = f.columnTransferOf(address);
    const ordinal = part.ordinal orelse return null;
    if (f.tagOf(part.collection) != .load or f.tagOf(part.bounds) != .check) return null;
    const local = f.localOf(part.collection);
    if (local.index() >= f.param_count or f.slotRoleOf(local) != .managed_address) return null;
    const storage = f.slotStorageOf(local);
    if (!storage.array.isGrowableColumnar() or !storage.compatible(f.storageOf(part.collection))) return null;
    const types = &module.types;
    const collection = types.collectionOf(storage.ty) orelse return null;
    if ((writes and collection.kind == .slice) or ordinal >= types.fieldCount(collection.row)) return null;
    const convention = types.callableParams(types.get(f.signature).callable)[local.index()].convention;
    if (convention != .inout and (writes or convention != .read)) return null;
    const member = types.fieldStorage(collection.row, ordinal);
    if (member.array != .ordinary or !member.compatible(f.storageOf(address)) or !lanes.scalarValue(member.ty)) return null;
    const stride = types.strideOf(member.ty);
    if (stride == 0) return null;
    const layout = types.columnarRangeLayout();
    const descriptor: Access.Borrowed = if (collection.kind == .vec) descriptor: {
        const header = types.columnarVectorHeader(storage) orelse return null;
        break :descriptor .{
            .base_offset = header.buffer_base,
            .length_offset = header.length,
            .descriptor_bytes = module.layoutOfStorage(storage).size,
        };
    } else .{
        .base_offset = layout.offset(.base),
        .length_offset = layout.offset(.count),
        .descriptor_bytes = layout.storage.size,
    };
    const check = f.checkOf(part.bounds);
    if (check.kind != .index_out_of_bounds or f.tagOf(check.value) != .cmp_lt) return null;
    const indices = f.binaryOf(check.value);
    if (indices.lhs != part.row) return null;
    const count = descriptorField(f, indices.rhs) orelse return null;
    if (count.base != part.collection or count.parent != .none or count.offset != descriptor.length_offset) return null;
    var result: BorrowedAccess = .{
        .storage = local,
        .fields = descriptor,
        .stride = stride,
        .column = ordinal,
        .index = part.row,
        .control = @splat(.none),
    };
    result.control[0..6].* = .{ address, part.collection, part.bounds, check.value, indices.rhs, count.address };
    return result;
}

fn scaledInput(f: *const mir.Mir, product: mir.InstId, bytes: u64) ?mir.InstId {
    if (f.tagOf(product) != .mul) return null;
    const pair = f.binaryOf(product);
    if (f.tagOf(pair.rhs) != .constant or f.constantOf(pair.rhs) != bytes) return null;
    return pair.lhs;
}

const CheckedScale = struct { check: mir.InstId, input: mir.InstId };

fn checkedScale(f: *const mir.Mir, product: mir.InstId, bytes: u64, checks: *const AddressChecks) ?CheckedScale {
    return .{ .check = checks.overflow.get(product) orelse return null, .input = scaledInput(f, product, bytes) orelse return null };
}

const ShiftedIndex = struct {
    local: mir.LocalId,
    load: mir.InstId,
    sum: mir.InstId,
    index: mir.InstId,
};

fn shiftedIndex(f: *const mir.Mir, id: mir.InstId, checks: *const AddressChecks) ?ShiftedIndex {
    if (f.tagOf(id) != .check or f.typeOf(id) != .u64) return null;
    const check = f.checkOf(id);
    if (check.kind != .overflow or f.tagOf(check.value) != .add or
        checks.overflow.get(check.value) != id) return null;
    const sum = f.binaryOf(check.value);
    const operands = [_]mir.InstId{ sum.lhs, sum.rhs };
    for (operands, 0..) |load, ordinal| {
        if (f.tagOf(load) != .load or f.typeOf(load) != .u64) continue;
        const local = f.localOf(load);
        if (local.index() >= f.param_count or f.slotRoleOf(local) != .value) continue;
        return .{ .local = local, .load = load, .sum = check.value, .index = operands[1 - ordinal] };
    }
    return null;
}

/// The typed address has already been checked by the MIR verifier. Tie its
/// length and base to fields of the same incoming descriptor.
fn borrowedAccess(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId, checks: *const AddressChecks) ?BorrowedAccess {
    const writes = f.tagOf(id) == .store_indirect;
    const address = if (writes) f.binaryOf(id).lhs else f.unaryOf(id);
    if (f.tagOf(address) == .columnar_field_addr) return borrowedColumn(module, f, address, writes);
    const row_address = storageAddress(f, address) orelse return null;
    const raw = f.rawAccessOf(row_address);
    const parts = f.rawAddressOf(raw) orelse return null;
    const element = f.typeOf(id);
    if (element != f.typeOf(address) or !lanes.scalarValue(element)) return null;
    const base = descriptorField(f, parts.base) orelse return null;
    const record = if (row_address != address) borrowedRecord(module, f, address, base.local) orelse return null else null;
    const layout = module.layoutOf(f.typeOf(row_address));
    const stride = if (record) |field| field.stride else layout.size;
    // The verified scalar alignment check tests the byte offset. A scaled
    // index is aligned to the element layout once its multiplication fits.
    if (stride == 0 or stride % layout.alignment != 0) return null;
    const backing_extent = if (record) |field| field.descriptor.backing_extent_offset else null;
    const extent: CheckedScale = if (backing_extent == null)
        checkedScale(f, parts.byte_extent, stride, checks) orelse return null
    else
        .{ .check = mir.InstId.none, .input = parts.byte_extent };
    const offset = checkedScale(f, parts.byte_offset, stride, checks) orelse return null;
    const length = descriptorField(f, extent.input) orelse return null;
    if (base.local != length.local or base.offset == length.offset) return null;
    if (backing_extent == null and (base.parent != .none or length.parent != .none)) return null;
    const index_check = if (backing_extent != null)
        checks.live_indices.get(offset.input) orelse return null
    else
        checks.indices.get(.{ .index = offset.input, .length = extent.input }) orelse return null;
    const live_count = f.binaryOf(f.checkOf(index_check).value).rhs;
    const live = descriptorField(f, live_count) orelse return null;
    if (live.local != base.local or live.parent != .none) return null;
    if (record) |field| {
        if (base.offset != field.descriptor.base_offset or live.offset != field.descriptor.length_offset or
            length.offset != (backing_extent orelse field.descriptor.length_offset)) return null;
    }
    const signature = module.types.get(f.signature).callable;
    const convention = module.types.callableParams(signature)[base.local.index()].convention;
    if (writes and convention != .inout) return null;
    if (!writes and convention != .read and convention != .inout) return null;
    const descriptor_size = module.layoutOf(f.locals[base.local.index()]).size;
    if (descriptor_size < 8 or base.offset > descriptor_size - 8 or length.offset > descriptor_size - 8 or live.offset > descriptor_size - 8) return null;
    const alignment = if (raw.alignment_check != .none) f.checkOf(raw.alignment_check).value else .none;
    const shift = shiftedIndex(f, offset.input, checks);
    if (record != null and shift != null) return null;
    return .{
        .storage = base.local,
        .fields = .{
            .base_offset = base.offset,
            .length_offset = live.offset,
            .descriptor_bytes = descriptor_size,
            .backing_extent_offset = backing_extent,
            .shift = if (shift) |shifted| shifted.local else null,
        },
        .stride = stride,
        .field_offset = if (record) |field| field.field_offset else null,
        .index = if (shift) |shifted| shifted.index else offset.input,
        .control = .{
            address,
            row_address,
            if (record != null) f.fieldAddrOf(address).offset else .none,
            raw.address,
            raw.overflow_check,
            f.checkOf(raw.overflow_check).value,
            raw.bounds_check,
            f.checkOf(raw.bounds_check).value,
            raw.alignment_check,
            alignment,
            if (alignment != .none) f.binaryOf(alignment).lhs else .none,
            parts.base,
            base.address,
            base.base,
            extent.input,
            length.address,
            length.base,
            parts.byte_extent,
            extent.check,
            parts.byte_offset,
            offset.check,
            index_check,
            f.checkOf(index_check).value,
            if (shift) |shifted| shifted.load else .none,
            if (shift) |shifted| shifted.sum else .none,
            if (shift != null) offset.input else .none,
            base.parent,
            length.parent,
            live_count,
            live.address,
            live.base,
        },
    };
}

/// One query owns function-sized temporary indexes and region-sized retained
/// output. Natural-loop predecessor closure is O(blocks+edges); instruction
/// indexing/validation is O(instructions). Dependence checks are O(accesses²),
/// and lane-function analysis owns its separate selected-call graph work.
pub fn analyze(gpa: Allocator, module: *const mir.Module, owner: mir.FunctionId, cfg: *const flow.Facts, request: mir.LoopRequest, known: lanes.KnownCalls) Allocator.Error!Report {
    var report: Report = .{ .function = owner, .arena = std.heap.ArenaAllocator.init(gpa), .outcome = .{ .refused = .{ .reason = .unsupported_induction, .instruction = .none } } };
    errdefer report.deinit();
    const retained = report.arena.allocator();
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const temporary = scratch.allocator();
    const f = module.functionOf(owner);
    const header = request.header;
    const latch = request.latch;
    if (!cfg.dominates(header, latch)) return refused(&report, .unsupported_control, f.terminatorOf(header));
    const back = f.terminatorOf(latch);
    if (f.tagOf(back) != .jump or f.targetOf(back) != header) return refused(&report, .unsupported_control, back);
    const branch_id = f.terminatorOf(header);
    if (f.tagOf(branch_id) != .branch) return refused(&report, .unsupported_induction, branch_id);
    const branch = f.branchOf(branch_id);
    var limit: u64 = undefined;
    var runtime_bound: ?induction.RuntimeBound = null;
    var counter: ?mir.LocalId = null;
    var position: mir.InstId = .none;
    var exit = branch.else_block;
    if (f.tagOf(branch.cond) == .cmp_lt and f.tagOf(f.binaryOf(branch.cond).lhs) == .load and
        f.typeOf(f.binaryOf(branch.cond).lhs) == .u64 and f.tagOf(f.binaryOf(branch.cond).rhs) == .constant)
    {
        const condition = f.binaryOf(branch.cond);
        limit = std.math.cast(u64, f.constantOf(condition.rhs)) orelse return refused(&report, .unsupported_induction, condition.rhs);
        counter = f.localOf(condition.lhs);
        position = condition.lhs;
    } else {
        report.induction = try induction.analyze(gpa, module, owner, cfg, request);
        if (report.induction.?.outcome == .refused) return refused(&report, .unsupported_induction, branch.cond);
        const proof = report.induction.?.outcome.accepted;
        limit = switch (proof.limit) {
            .known => |known_limit| known_limit,
            .runtime => |runtime| bounded: {
                const upper = proof.runtime_max orelse
                    return refused(&report, .unsupported_induction, branch.cond);
                runtime_bound = runtime;
                break :bounded upper;
            },
        };
        position = proof.payload;
        exit = proof.exit;
    }
    const inside = try temporary.alloc(bool, f.blocks.len);
    if (try cfg.markNaturalLoop(temporary, header, inside)) |previous|
        return refused(&report, .unsupported_control, f.terminatorOf(previous));
    if (inside[exit.index()] or (!inside[branch.then_block.index()] and !inside[branch.else_block.index()])) return refused(&report, .unsupported_control, branch_id);
    var incoming = cfg.predecessors(header);
    var entry: ?mir.BlockId = null;
    const Backedge = enum { none, pending, stepped };
    const backedges = try temporary.alloc(Backedge, f.blocks.len);
    @memset(backedges, .none);
    const dominated_latches = try temporary.alloc(u32, f.blocks.len);
    @memset(dominated_latches, 0);
    var latch_count: u32 = 0;
    while (incoming.next()) |predecessor| {
        if (inside[predecessor.index()]) {
            if (backedges[predecessor.index()] == .none) {
                const terminal = f.terminatorOf(predecessor);
                if (counter != null and f.tagOf(terminal) != .jump)
                    return refused(&report, .unsupported_induction, terminal);
                backedges[predecessor.index()] = .pending;
                dominated_latches[predecessor.index()] = 1;
                latch_count += 1;
            }
            continue;
        }
        if (entry != null and entry.? != predecessor) return refused(&report, .unsupported_control, f.terminatorOf(predecessor));
        entry = predecessor;
    }
    const preheader = entry orelse return refused(&report, .unsupported_control, branch_id);
    const entry_jump = f.terminatorOf(preheader);
    if (f.tagOf(entry_jump) != .jump or f.targetOf(entry_jump) != header) return refused(&report, .unsupported_control, entry_jump);
    // Accumulate all backedges through the dominator tree in one reverse
    // walk. A block executes on every iteration only if it dominates all
    // latches, including paths that continue before the ordinary latch.
    var reverse_order = std.mem.reverseIterator(cfg.reversePostorder());
    while (reverse_order.next()) |block| {
        if (!inside[block.index()] or block == header) continue;
        const parent = cfg.immediateDominator(block).?;
        dominated_latches[parent.index()] += dominated_latches[block.index()];
    }
    const block_of = try temporary.alloc(mir.BlockId, f.insts.len);
    for (cfg.reversePostorder()) |block| {
        for (f.instsOf(block)) |id| block_of[id.index()] = block;
        block_of[f.terminatorOf(block).index()] = block;
    }
    var initialize: mir.InstId = .none;
    var stepped: u32 = 0;
    var first: u64 = 0;
    var blocks: std.ArrayList(mir.BlockId) = .empty;
    for (cfg.reversePostorder()) |block| {
        if (inside[block.index()]) {
            try blocks.append(retained, block);
            for (f.successorsOf(f.terminatorOf(block))) |successor| if (successor) |next| {
                if (!inside[next.index()] and !(block == header and next == exit)) {
                    const iterator_control = if (report.induction) |proof| proof.outcome.accepted.control else &.{};
                    if (try orderedObservation(temporary, module, f, cfg, header, exit, inside, block_of, iterator_control)) |predicates| {
                        if (try lanes.proveObservationEffects(retained, temporary, module, owner, predicates.aggregate, known)) |failure| {
                            report.observation_failure = failure;
                            return refused(&report, .observation_effect, failure.root);
                        }
                        if (predicates.scalar.len != 0) {
                            const requests = try temporary.alloc(lanes.Request, predicates.scalar.len);
                            for (requests, predicates.scalar) |*predicate, id| {
                                const target = lanes.knownTarget(module, owner, id, known) orelse return refused(&report, .opaque_call, id);
                                // This observation executes in scalar order. Prove its helpers
                                // have supported bodies without requiring cross-lane control.
                                const parameters = try temporary.alloc(lanes.Role, module.functionOf(target).param_count);
                                @memset(parameters, .uniform);
                                predicate.* = .{ .function = target, .parameters = parameters };
                            }
                            report.functions = try lanes.analyzeMany(gpa, module, requests, known);
                            if (report.functions.?.outcome == .refused)
                                return refused(&report, .numerical, predicates.scalar[report.functions.?.failed_request.?.index()]);
                            report.functions.?.deinit();
                            report.functions = null;
                        }
                        report.outcome = .{ .sequential = .observation };
                        return report;
                    }
                    return refused(&report, .unsupported_control, f.terminatorOf(block));
                }
                if (next != header and inside[next.index()] and cfg.isBackwardEdge(block, next)) return refused(&report, .unsupported_control, f.terminatorOf(block));
            };
        }
        for (f.instsOf(block)) |id| {
            if (counter == null) continue;
            if (f.tagOf(id) == .addr_of and f.localOf(id) == counter) return refused(&report, .unsupported_induction, id);
            if (f.tagOf(id) != .store or f.storeOf(id).local != counter) continue;
            const value = f.storeOf(id).value;
            if (inside[block.index()]) {
                const addition = if (f.tagOf(value) == .check and f.checkOf(value).kind == .overflow and f.typeOf(value) == .u64)
                    f.checkOf(value).value
                else
                    value;
                if (backedges[block.index()] != .pending or f.tagOf(addition) != .add or f.typeOf(addition) != .u64)
                    return refused(&report, .unsupported_induction, id);
                const pair = f.binaryOf(addition);
                if (f.tagOf(pair.lhs) != .load or f.localOf(pair.lhs) != counter or f.tagOf(pair.rhs) != .constant or f.constantOf(pair.rhs) != 1) return refused(&report, .unsupported_induction, value);
                backedges[block.index()] = .stepped;
                stepped += 1;
            } else {
                if (initialize != .none or !cfg.dominates(block, header) or f.tagOf(value) != .constant) return refused(&report, .unsupported_induction, id);
                first = std.math.cast(u64, f.constantOf(value)) orelse return refused(&report, .unsupported_induction, value);
                initialize = id;
            }
        }
    }
    if (report.induction) |proof| {
        if (proof.outcome.accepted.preheader != preheader) return refused(&report, .unsupported_induction, entry_jump);
        first = proof.outcome.accepted.first;
    } else {
        if (initialize == .none or stepped != latch_count or first > limit) return refused(&report, .unsupported_induction, branch_id);
        if (!try resetsBeforeEntry(temporary, f, block_of[initialize.index()], preheader, exit)) return refused(&report, .unsupported_induction, initialize);
    }
    const positions = try temporary.alloc(bool, f.insts.len);
    const control = try temporary.alloc(bool, f.insts.len);
    @memset(positions, false);
    @memset(control, false);
    if (report.induction) |proof| {
        for (proof.outcome.accepted.payloads) |payload| positions[payload.index()] = true;
        for (proof.outcome.accepted.control) |instruction| control[instruction.index()] = true;
    }
    var address_checks: AddressChecks = .{};
    var borrowed: std.AutoHashMapUnmanaged(mir.InstId, BorrowedAccess) = .empty;
    var borrowed_control: std.AutoHashMapUnmanaged(mir.InstId, void) = .empty;
    // Only checks earlier in this block can witness a borrowed access.
    for (blocks.items) |block| {
        address_checks.indices.clearRetainingCapacity();
        address_checks.live_indices.clearRetainingCapacity();
        address_checks.overflow.clearRetainingCapacity();
        for (f.instsOf(block)) |id| {
            const address = switch (f.tagOf(id)) {
                .check => {
                    const check = f.checkOf(id);
                    if (check.kind == .overflow)
                        try address_checks.overflow.put(temporary, check.value, id);
                    if (check.kind == .index_out_of_bounds and f.tagOf(check.value) == .cmp_lt) {
                        const pair = f.binaryOf(check.value);
                        try address_checks.indices.put(temporary, .{ .index = pair.lhs, .length = pair.rhs }, id);
                        try address_checks.live_indices.put(temporary, pair.lhs, id);
                    }
                    continue;
                },
                .load_indirect => f.unaryOf(id),
                .store_indirect => f.binaryOf(id).lhs,
                else => continue,
            };
            if (f.tagOf(address) != .columnar_field_addr and storageAddress(f, address) == null) continue;
            if (dominated_latches[block.index()] != latch_count)
                return refused(&report, .unsupported_access, id);
            const proof = borrowedAccess(module, f, id, &address_checks) orelse return refused(&report, .unsupported_access, id);
            for (proof.control) |accounted| {
                if (accounted == .none) continue;
                if (block_of[accounted.index()] != block or positions[accounted.index()]) return refused(&report, .unsupported_access, id);
                try borrowed_control.put(temporary, accounted, {});
                control[accounted.index()] = true;
            }
            try borrowed.put(temporary, id, proof);
        }
    }
    if (borrowed_control.count() != 0) {
        // The guard replaces only these bookkeeping operations. The rebuilt
        // accesses consume their addresses; all other uses need scalar values
        // or effects that the packet emitter would no longer provide.
        for (0..f.insts.len) |ordinal| {
            const id: mir.InstId = .at(@intCast(ordinal));
            if (borrowed_control.contains(id)) continue;
            var scratch_operands: [6]mir.InstId = undefined;
            const operands = f.operandRefs(id, &scratch_operands);
            const fixed = if (borrowed.contains(id)) operands.fixed[1..] else operands.fixed;
            for (fixed) |operand| if (borrowed_control.contains(operand))
                return refused(&report, .unsupported_access, id);
            for (operands.args) |operand| if (borrowed_control.contains(operand))
                return refused(&report, .unsupported_access, id);
        }
    }

    const expressions = try temporary.alloc(?Linear, f.insts.len);
    @memset(expressions, null);
    const visited = try temporary.alloc(bool, f.insts.len);
    @memset(visited, false);
    var accesses: std.ArrayList(Access) = .empty;
    var calls: std.ArrayList(mir.InstId) = .empty;
    var requests: std.ArrayList(lanes.Request) = .empty;
    var conditions: std.ArrayList(mir.InstId) = .empty;
    var checked: std.ArrayList(mir.InstId) = .empty;
    const roles = try temporary.alloc(?lanes.Role, f.insts.len);
    @memset(roles, null);
    const loads = try retained.alloc(?mir.InstId, f.insts.len);
    @memset(loads, null);
    var prepared: Prepared = .{ .f = f, .cfg = cfg, .inside = inside, .block_of = block_of, .counter = counter, .first = first, .limit = limit, .expressions = expressions, .visited = visited, .aliases = loads, .positions = positions };
    const loop_stores = try temporary.alloc(LoopStore, f.locals.len);
    @memset(loop_stores, .none);
    var definitions = try local_values.BlockDefinitions.init(temporary, f.locals.len);
    defer definitions.deinit(temporary);
    var reduction: ?OrReduction = null;
    const exposed = try temporary.alloc(bool, f.locals.len);
    @memset(exposed, false);
    for (cfg.reversePostorder()) |block| for (f.instsOf(block)) |id| switch (f.tagOf(id)) {
        .addr_of => exposed[f.localOf(id).index()] = true,
        .store => if (inside[block.index()]) {
            const store = &loop_stores[f.storeOf(id).local.index()];
            store.* = if (store.* == .none) .{ .one = id } else .multiple;
        },
        else => {},
    };
    for (cfg.reversePostorder()) |block| {
        const instructions = f.instsOf(block);
        var pending_gather_check: mir.InstId = .none;
        for (instructions, 0..) |id, at| {
            if (!inside[block.index()]) {
                if (f.tagOf(id) == .constant) roles[id.index()] = .uniform;
                continue;
            }
            if (positions[id.index()]) {
                roles[id.index()] = .varying;
                continue;
            }
            if (control[id.index()]) continue;
            if (block == header and report.induction == null) switch (f.tagOf(id)) {
                .constant, .cmp_lt => {},
                .load => if (f.localOf(id) != counter) return refused(&report, .unsupported_control, id),
                else => return refused(&report, .unsupported_control, id),
            };
            switch (f.tagOf(id)) {
                .constant => roles[id.index()] = .uniform,
                .load => {
                    const local = f.localOf(id);
                    if (module.types.get(f.locals[local.index()]) == .callable and !exposed[local.index()]) {
                        roles[id.index()] = .uniform;
                        continue;
                    }
                    if (local.index() < f.param_count and f.slotRoleOf(local) == .managed_address and module.types.get(f.locals[local.index()]) == .array) {
                        roles[id.index()] = .uniform;
                        continue;
                    }
                    if (local == counter) {
                        if (definitions.get(block, local) != null) return refused(&report, .unsupported_induction, id);
                        roles[id.index()] = .varying;
                    } else {
                        if (exposed[local.index()]) return refused(&report, .unsupported_access, id);
                        const store = loop_stores[local.index()];
                        const dominating = if (store == .one and block_of[store.one.index()] != block and cfg.dominates(block_of[store.one.index()], block))
                            f.storeOf(store.one).value
                        else
                            null;
                        if (definitions.get(block, local) orelse dominating) |definition| {
                            roles[id.index()] = roles[definition.index()] orelse return refused(&report, .unsupported_operation, id);
                            loads[id.index()] = definition;
                        } else if ((local.index() < f.param_count or dominated_latches[block.index()] == latch_count) and
                            store == .none and f.slotRoleOf(local) == .value and lanes.scalarValue(f.typeOf(id)))
                        {
                            // Verified MIR guarantees initialization at the
                            // source load. The loop cannot write this slot
                            // through a named store or an exposed address.
                            roles[id.index()] = .uniform;
                        } else if (reduction == null and store == .one and f.slotRoleOf(local) == .value and f.typeOf(id).isUnsignedInteger()) {
                            const update = f.storeOf(store.one).value;
                            if (f.tagOf(update) != .bit_or or dominated_latches[block_of[store.one.index()].index()] != latch_count)
                                return refused(&report, .unsupported_operation, id);
                            const pair = f.binaryOf(update);
                            const contribution = if (pair.lhs == id and pair.rhs != id) pair.rhs else if (pair.rhs == id and pair.lhs != id) pair.lhs else return refused(&report, .unsupported_operation, id);
                            reduction = .{ .local = local, .load = id, .update = update, .store = store.one, .contribution = contribution };
                            roles[id.index()] = .varying;
                        } else return refused(&report, .unsupported_operation, id);
                    }
                },
                .store => {
                    const store = f.storeOf(id);
                    if (store.local.index() < f.param_count and f.slotRoleOf(store.local) == .managed_address) return refused(&report, .unsupported_access, id);
                    if (store.local != counter and (exposed[store.local.index()] or roles[store.value.index()] == null)) return refused(&report, .unsupported_operation, id);
                    definitions.put(block, store.local, store.value);
                },
                .check => {
                    const check = f.checkOf(id);
                    // The division itself checks the signed minimum pair.
                    // All other quotients and remainders fit their input type.
                    const division_result = lanes.redundantDivisionCheck(f, id);
                    if (!prepared.safeCheck(id) and !division_result) {
                        const indexed_predicate = check.kind == .index_out_of_bounds and f.typeOf(id) == .bool_ and f.typeOf(check.value) == .bool_;
                        if (indexed_predicate) {
                            if (pending_gather_check != .none) return refused(&report, .unsupported_operation, pending_gather_check);
                            pending_gather_check = id;
                        } else if (!lanes.packetCheck(f, id)) return refused(&report, .unsupported_operation, id);
                        try checked.append(retained, id);
                    }
                    roles[id.index()] = roles[check.value.index()] orelse return refused(&report, .unsupported_operation, id);
                },
                .addr_of => {
                    const local = f.localOf(id);
                    if (local.index() < f.param_count or f.slotRoleOf(local) != .value or module.types.get(f.locals[local.index()]) != .array) return refused(&report, .unsupported_access, id);
                },
                .field_addr => {},
                .load_indirect, .store_indirect => {
                    const writes = f.tagOf(id) == .store_indirect;
                    const address = if (writes) f.binaryOf(id).lhs else f.unaryOf(id);
                    if (borrowed.get(id)) |proof| {
                        const expression = prepared.linear(proof.index) orelse return refused(&report, .unsupported_access, id);
                        if (expression.stride != 1 or exposed[proof.storage.index()] or
                            loop_stores[proof.storage.index()] != .none) return refused(&report, .unsupported_access, id);
                        if (proof.fields.shift) |shift| {
                            if (exposed[shift.index()] or loop_stores[shift.index()] != .none)
                                return refused(&report, .unsupported_access, id);
                        }
                        const bytes = module.layoutOf(f.typeOf(id)).size;
                        const displacement = borrowedDisplacement(expression, proof.stride, proof.field_offset orelse 0) orelse return refused(&report, .unsupported_access, id);
                        const access: Access = .{
                            .instruction = id,
                            .address = address,
                            .storage = proof.storage,
                            .origin = if (writes) .mutable_parameter else .readonly_parameter,
                            .borrowed = proof.fields,
                            .borrowed_field_offset = proof.field_offset,
                            .record_field = proof.field_offset != null or proof.column != null,
                            .record_column = proof.column,
                            .offset = displacement,
                            .stride = proof.stride,
                            .bytes = bytes,
                            .extent = 0,
                            .writes = writes,
                            .guarded = false,
                        };
                        if (access.firstBorrowedIndex(first, limit - first) == null) return refused(&report, .unsupported_access, id);
                        if (access.record_field) {
                            if (report.record_affine == null)
                                report.record_affine = .{ .first = first, .limit = limit, .runtime_bound = runtime_bound };
                            try report.record_affine.?.offsets.put(retained, proof.index, expression);
                        }
                        try accesses.append(retained, access);
                        if (!writes) roles[id.index()] = .varying else if (roles[f.binaryOf(id).rhs.index()] == null) return refused(&report, .unsupported_operation, id);
                        continue;
                    }
                    if (fixedRecordField(module, f, address)) |field| {
                        const expression = prepared.linear(field.offset) orelse return refused(&report, .unsupported_access, id);
                        const offset = field.affineOffset(expression, first, limit) orelse return refused(&report, .unsupported_access, id);
                        if (report.record_affine == null)
                            report.record_affine = .{ .first = first, .limit = limit, .runtime_bound = runtime_bound };
                        try report.record_affine.?.offsets.put(retained, field.offset, expression);
                        try accesses.append(retained, .{
                            .instruction = id,
                            .address = address,
                            .storage = field.storage,
                            .origin = .mutable_parameter,
                            .offset = offset,
                            .stride = field.stride,
                            .bytes = module.layoutOf(f.typeOf(id)).size,
                            .extent = module.layoutOfStorage(f.slotStorageOf(field.storage)).size,
                            .writes = writes,
                            .guarded = dominated_latches[block.index()] != latch_count,
                            .record_field = true,
                            .record_column = field.column,
                        });
                        if (!writes) roles[id.index()] = .varying else if (roles[f.binaryOf(id).rhs.index()] == null) return refused(&report, .unsupported_operation, id);
                        continue;
                    }
                    if (f.tagOf(address) != .field_addr) return refused(&report, .unsupported_access, id);
                    const projection = f.fieldAddrOf(address);
                    const base_tag = f.tagOf(projection.base);
                    if (base_tag != .addr_of and base_tag != .load) return refused(&report, .unsupported_access, address);
                    const storage = f.localOf(projection.base);
                    const ty = f.locals[storage.index()];
                    const origin = fixedArrayOrigin(module, f, projection.base, writes) orelse return refused(&report, .unsupported_access, id);
                    if (module.types.get(ty) != .array or module.types.get(ty).array.element != f.typeOf(id) or !lanes.scalarValue(f.typeOf(id))) return refused(&report, .unsupported_access, id);
                    const extent = module.layoutOf(ty).size;
                    const bytes = module.layoutOf(f.typeOf(id)).size;
                    var access: Access = .{ .instruction = id, .address = address, .storage = storage, .origin = origin, .offset = 0, .stride = 0, .bytes = bytes, .extent = extent, .writes = writes, .guarded = dominated_latches[block.index()] != latch_count };
                    if (prepared.linear(projection.offset)) |expression| {
                        if (bytes > extent or !prepared.bounded(expression, extent - bytes)) return refused(&report, .unsupported_access, id);
                        access.offset = expression.offset;
                        access.stride = expression.stride;
                    } else {
                        // Lowering checks the element index immediately before
                        // scaling it and forming the address in this block.
                        if (at < 4 or f.tagOf(projection.offset) != .mul or checked.items.len == 0 or
                            checked.items[checked.items.len - 1] != instructions[at - 4]) return refused(&report, .unsupported_access, projection.offset);
                        access.indexed = .{
                            .index = f.binaryOf(projection.offset).lhs,
                            .check = instructions[at - 4],
                            .checked_ordinal = @intCast(checked.items.len - 1),
                            .block = block,
                            .position = @intCast(at),
                        };
                        if (access.checkedIndex(f) == null) return refused(&report, .unsupported_access, id);
                        if (pending_gather_check != access.indexed.?.check) return refused(&report, .unsupported_operation, access.indexed.?.check);
                        pending_gather_check = .none;
                    }
                    const uniform = access.uniformRead(f);
                    try accesses.append(retained, access);
                    if (!writes) roles[id.index()] = if (uniform) .uniform else .varying else if (roles[f.binaryOf(id).rhs.index()] == null) return refused(&report, .unsupported_operation, id);
                },
                .call, .call_indirect => {
                    const target = lanes.knownTarget(module, owner, id, known) orelse return refused(&report, .opaque_call, id);
                    const arguments = if (f.tagOf(id) == .call) f.callOf(id).args else f.indirectCallOf(id).args;
                    const parameters = try temporary.alloc(lanes.Role, arguments.len);
                    for (arguments, parameters) |argument, *role| role.* = roles[argument.index()] orelse return refused(&report, .unsupported_operation, argument);
                    try requests.append(temporary, .{ .function = target, .parameters = parameters });
                    try calls.append(retained, id);
                    // Conservatively varying remains correct for a uniform
                    // callback result. The callback's actual proof follows.
                    roles[id.index()] = .varying;
                },
                .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
                    const pair = f.binaryOf(id);
                    const lhs = roles[pair.lhs.index()] orelse return refused(&report, .unsupported_operation, id);
                    const rhs = roles[pair.rhs.index()] orelse return refused(&report, .unsupported_operation, id);
                    if (f.tagOf(id) == .rem and f.typeOf(id).isFloat())
                        return refused(&report, .unsupported_operation, id);
                    if (!f.typeOf(id).isFloat() and f.typeOf(id) != .bool_ and !lanes.integerArithmetic(f, id))
                        return refused(&report, .unsupported_operation, id);
                    if (lanes.checkedDivision(f, id)) try checked.append(retained, id);
                    roles[id.index()] = if (lhs == .varying or rhs == .varying) .varying else .uniform;
                },
                .neg, .float_extend, .float_truncate, .int_to_float => {
                    if (!f.typeOf(id).isFloat() and !(f.tagOf(id) == .neg and lanes.integerArithmetic(f, id)))
                        return refused(&report, .unsupported_operation, id);
                    roles[id.index()] = roles[f.unaryOf(id).index()] orelse return refused(&report, .unsupported_operation, id);
                },
                .bit_cast => {
                    roles[id.index()] = roles[f.unaryOf(id).index()] orelse return refused(&report, .unsupported_operation, id);
                },
                .float_to_int => {
                    if (f.typeOf(id).integerInfo() == null) return refused(&report, .unsupported_operation, id);
                    roles[id.index()] = roles[f.unaryOf(id).index()] orelse return refused(&report, .unsupported_operation, id);
                    try checked.append(retained, id);
                },
                else => return refused(&report, .unsupported_operation, id),
            }
        }
        if (pending_gather_check != .none) return refused(&report, .unsupported_operation, pending_gather_check);
        if (inside[block.index()] and block != header) {
            const terminal = f.terminatorOf(block);
            switch (f.tagOf(terminal)) {
                .jump => {},
                .branch => {
                    const condition = f.branchOf(terminal).cond;
                    if (f.typeOf(condition) != .bool_ or roles[condition.index()] == null)
                        return refused(&report, .unsupported_control, terminal);
                    try conditions.append(temporary, condition);
                },
                else => return refused(&report, .unsupported_control, terminal),
            }
        }
    }
    // A scalar temporary used after the loop needs an explicit live-out plan;
    // a per-iteration value cannot silently disappear during packet lowering.
    for (cfg.reversePostorder()) |block| if (!inside[block.index()]) {
        for (f.instsOf(block)) |id| if (f.tagOf(id) == .load) {
            const local = f.localOf(id);
            if (local != counter and (reduction == null or local != reduction.?.local) and loop_stores[local.index()] != .none) return refused(&report, .unsupported_control, id);
        };
    };
    var writes: usize = 0;
    for (accesses.items) |access| writes += @intFromBool(access.writes);
    if (reduction) |fold| {
        if (writes != 0 or calls.items.len != 0 or checked.items.len != 0 or conditions.items.len != 0 or
            hasOtherReductionUse(f, cfg.reversePostorder(), inside, fold))
            return refused(&report, .dependency, fold.update);
    }
    var sequential: ?Sequential = null;
    var store_dependencies: ?[]bool = null;
    for (accesses.items, 0..) |a, i| for (accesses.items[i..]) |b| {
        // This path proves independence for fields within one verified
        // fixed inout argument. Other incoming pointers can alias it and
        // need a separate disjointness witness.
        if (a.storage != b.storage and
            ((a.record_field and a.borrowed == null and b.origin != .fresh_local) or
                (b.record_field and b.borrowed == null and a.origin != .fresh_local)))
            return refused(&report, .dependency, b.instruction);
        // Distinct private slots cannot overlap. Incoming ranges with a
        // writer have a runtime disjointness guard before packet execution.
        if (a.storage != b.storage) continue;
        // Each affine displacement was proved inside its own column.
        if (a.record_column != null and b.record_column != null and a.record_column != b.record_column) continue;
        if ((a.writes or b.writes) and !std.meta.eql(a.borrowed, b.borrowed))
            return refused(&report, .dependency, b.instruction);
        const dependency = affine.analyze(limit - first, .{ .offset = a.offset, .stride = a.stride, .bytes = a.bytes, .writes = a.writes }, .{ .offset = b.offset, .stride = b.stride, .bytes = b.bytes, .writes = b.writes });
        if (dependency == .independent) continue;
        if (dependency != .conflict or writes != 1 or calls.items.len != 0 or conditions.items.len != 0) return refused(&report, .dependency, b.instruction);
        const proved = recurrence(a, b, dependency.conflict) orelse return refused(&report, .dependency, b.instruction);
        if (store_dependencies == null) {
            // The sole store must consume the read. A separate check or
            // predicate can make the read live without proving a recurrence.
            store_dependencies = try temporary.alloc(bool, f.insts.len);
            try storedValues(temporary, f, accesses.items, &.{}, &.{}, &.{}, null, loads, store_dependencies.?);
        }
        if (!store_dependencies.?[proved.recurrence.read.index()]) return refused(&report, .dependency, b.instruction);
        sequential = proved;
    };
    if (sequential) |proved| {
        report.outcome = .{ .sequential = proved };
        return report;
    }
    for (accesses.items) |access| {
        if (access.stride != access.bytes and !access.uniformRead(f) and access.indexed == null and !access.record_field)
            return refused(&report, .unsupported_access, access.address);
    }
    var checked_calls: std.ArrayList(mir.InstId) = .empty;
    if (requests.items.len != 0) {
        report.functions = try lanes.analyzeMany(gpa, module, requests.items, known);
        const functions = &report.functions.?;
        if (functions.outcome == .refused) return refused(&report, .numerical, calls.items[functions.failed_request.?.index()]);
        for (calls.items, functions.roots) |call, root| {
            const plan = functions.recipes[root.index()].plan;
            if (functions.plans[plan.index()].may_fail) try checked_calls.append(temporary, call);
        }
    }
    const live = try temporary.alloc(bool, f.insts.len);
    try storedValues(temporary, f, accesses.items, conditions.items, checked.items, checked_calls.items, reduction, loads, live);
    for (roles, live) |*role, needed| {
        if (!needed) role.* = null;
    }
    report.outcome = .{ .accepted = .{ .entry = preheader, .first = first, .count = limit - first, .runtime_bound = runtime_bound, .header = header, .exit = exit, .counter = counter, .position = position, .state_counter = if (report.induction) |proof| proof.outcome.accepted.state else null, .payloads = if (report.induction) |proof| proof.outcome.accepted.payloads else &.{}, .blocks = try blocks.toOwnedSlice(retained), .accesses = try accesses.toOwnedSlice(retained), .conditional = conditions.items.len != 0, .reduction = reduction, .checked = try checked.toOwnedSlice(retained), .checked_calls = checked_calls.items.len != 0, .calls = try calls.toOwnedSlice(retained), .loads = loads, .roles = try retained.dupe(?lanes.Role, roles) } };
    return report;
}
