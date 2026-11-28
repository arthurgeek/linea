//! Test-only concrete MIR fixtures, shared by independent verifier/emitter tests.
const std = @import("std");
const mir = @import("mir.zig");
const types = @import("../sema/types.zig");
const Span = @import("../support/span.zig").Span;

pub const Fixture = struct {
    module: mir.Module,
    operation: mir.InstId,
    left: mir.InstId,
    right: mir.InstId,
    mask: mir.InstId,
    destination: mir.InstId,
    offset: mir.InstId,
    shifted: mir.InstId,
    uninitialized_mask: mir.InstId,
    uninitialized_input: mir.InstId,
    initialized: mir.InstId,
};

pub const Options = struct {
    mask_element: types.TypeId = .bool_,
    mask_lanes: ?u32 = null,
    impostor: bool = false,
};

pub fn make(gpa: std.mem.Allocator, operation: mir.Inst.Mask.Operation, element: types.TypeId, lanes: u32) !Fixture {
    return configured(gpa, operation, element, lanes, .{});
}

pub fn configured(gpa: std.mem.Allocator, operation: mir.Inst.Mask.Operation, element: types.TypeId, lanes: u32, options: Options) !Fixture {
    var pool = try types.Typing.Builder.init(gpa);
    defer pool.deinit();
    const length = try pool.lengthOf(lanes);
    const vector = try pool.arrayOfLength(element, length);
    const numeric = if (!options.impostor) vector else try pool.addStruct("LooksLikeNumericLanes", .copyable, &.{.{ .name = "data", .ty = vector }});
    const mask_type = try pool.arrayOfLength(options.mask_element, try pool.lengthOf(options.mask_lanes orelse lanes));
    const result_type = if (operation == .select) numeric else mask_type;
    const signature = try pool.internCallable(&.{
        .{ .spelling = "left", .ty = numeric, .convention = .read, .default = .absent },
        .{ .spelling = "right", .ty = numeric, .convention = .read, .default = .absent },
        .{ .spelling = "mask", .ty = mask_type, .convention = .read, .default = .absent },
    }, result_type, &.{}, .read);
    try pool.setExprCount(0);
    const typing = try pool.finish(.empty);
    const layouts = try gpa.alloc(types.Layout, typing.pool.len);
    for (layouts, 0..) |*layout, i| layout.* = typing.layoutOf(types.TypeId.at(@intCast(i)));
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    b.signature = signature;
    b.return_type = result_type;
    b.param_count = 3;
    const block = try b.addBlock();
    const left_slot = try b.addLocal(numeric, .managed_address);
    const right_slot = try b.addLocal(numeric, .managed_address);
    const mask_slot = try b.addLocal(mask_type, .managed_address);
    const result_slot = try b.addLocal(result_type, .value);
    const left = try b.addInst(block, .{ .tag = .load, .result_role = .managed_address, .ty = numeric, .span = Span.empty, .data = .{ .local = left_slot } });
    const right = try b.addInst(block, .{ .tag = .load, .result_role = .managed_address, .ty = numeric, .span = Span.empty, .data = .{ .local = right_slot } });
    const mask = try b.addInst(block, .{ .tag = .load, .result_role = .managed_address, .ty = mask_type, .span = Span.empty, .data = .{ .local = mask_slot } });
    const destination = try b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = result_type, .span = Span.empty, .data = .{ .local = result_slot } });
    const empty_mask_slot = try b.addLocal(mask_type, .value);
    const empty_input_slot = try b.addLocal(numeric, .value);
    const initialized_slot = try b.addLocal(numeric, .value);
    const uninitialized_mask = try b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = mask_type, .span = Span.empty, .data = .{ .local = empty_mask_slot } });
    const uninitialized_input = try b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = numeric, .span = Span.empty, .data = .{ .local = empty_input_slot } });
    const initialized = try b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = numeric, .span = Span.empty, .data = .{ .local = initialized_slot } });
    _ = try b.addInst(block, .{ .tag = .copy_value, .ty = numeric, .span = Span.empty, .data = .{ .binary = .{ .lhs = initialized, .rhs = left } } });
    const offset = try b.addInst(block, .{ .tag = .constant, .ty = .u64, .span = Span.empty, .data = .{ .constant = 0 } });
    const shifted = try b.addInst(block, .{ .tag = .field_addr, .result_role = .managed_address, .ty = numeric, .span = Span.empty, .data = .{ .field = .{ .base = left, .offset = offset } } });
    const inst = try b.addMask(block, result_type, Span.empty, .{ .operation = operation, .destination = destination, .lhs = left, .rhs = right, .mask = if (operation == .select) mask else .none, .element = element, .lanes = lanes });
    _ = try b.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = destination } });
    return .{ .module = .{
        .functions = try gpa.dupe(mir.Mir, &.{try b.finish(block, .from(0))}),
        .external = &.{false},
        .bytes = &.{},
        .names = try gpa.dupe([]const u8, &.{"mask_kernel"}),
        .origins = &.{},
        .types = typing,
        .layouts = layouts,
        .representations = try mir.deriveRepresentations(gpa, &typing, layouts),
        .entry = .none,
    }, .operation = inst, .left = left, .right = right, .mask = mask, .destination = destination, .offset = offset, .shifted = shifted, .uninitialized_mask = uninitialized_mask, .uninitialized_input = uninitialized_input, .initialized = initialized };
}

/// A real MIR program: source memory is initialized explicitly, then opaque;
/// scalar comparisons and ordinary branch returns supply independent oracles.
pub fn nativeProgram(gpa: std.mem.Allocator) !mir.Module {
    const elements = [_]types.TypeId{ .i8, .i16, .i32, .i64, .u8, .u16, .u32, .u64, .f32, .f64, .f32, .f64 };
    const Shape = struct { element: types.TypeId, vector: types.TypeId, mask: types.TypeId, signature: types.TypeId, lanes: u32 };
    var pool = try types.Typing.Builder.init(gpa);
    defer pool.deinit();
    var shapes: [elements.len]Shape = undefined;
    for (elements, 0..) |element, ordinal| {
        const bits = element.floatBits() orelse element.integerInfo().?.bits;
        const lanes: u32 = if (ordinal >= 10) 3 else if (element == .f64) 9 else 2 * (128 / @as(u32, bits)) + 1;
        const length = try pool.lengthOf(lanes);
        shapes[ordinal] = .{
            .element = element,
            .vector = try pool.arrayOfLength(element, length),
            .mask = try pool.arrayOfLength(.bool_, length),
            .signature = try pool.internCallable(&.{
                .{ .spelling = "condition", .ty = .bool_, .convention = .read, .default = .absent },
                .{ .spelling = "yes", .ty = element, .convention = .read, .default = .absent },
                .{ .spelling = "no", .ty = element, .convention = .read, .default = .absent },
            }, element, &.{}, .read),
            .lanes = lanes,
        };
    }
    const signature = try pool.internCallable(&.{}, .u8, &.{}, .read);
    try pool.setExprCount(0);
    const typing = try pool.finish(.empty);
    const layouts = try gpa.alloc(types.Layout, typing.pool.len);
    for (layouts, 0..) |*layout, i| layout.* = typing.layoutOf(types.TypeId.at(@intCast(i)));
    const functions = try gpa.alloc(mir.Mir, shapes.len + 1);
    const names = try gpa.alloc([]const u8, functions.len);
    names[0] = try gpa.dupe(u8, "mask_native");
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    b.signature = signature;
    b.return_type = .u8;
    const entry = try b.addBlock();
    var current = entry;
    for (shapes, 0..) |shape, ordinal| {
        functions[ordinal + 1] = try scalarSelect(gpa, shape.signature, shape.element);
        names[ordinal + 1] = try std.fmt.allocPrint(gpa, "mask_scalar_{d}", .{ordinal});
        const left = try localAddress(&b, current, shape.vector);
        const right = try localAddress(&b, current, shape.vector);
        const mixed = try localAddress(&b, current, shape.mask);
        const bytes = (shape.element.floatBits() orelse shape.element.integerInfo().?.bits) / 8;
        for (0..shape.lanes) |lane| {
            try scalarStore(&b, current, left, shape.element, lane * bytes, try scalarValue(&b, current, shape.element, lane, false));
            try scalarStore(&b, current, right, shape.element, lane * bytes, try scalarValue(&b, current, shape.element, lane, true));
            try scalarStore(&b, current, mixed, .bool_, lane, try constant(&b, current, .bool_, @intFromBool(lane % 2 == 0)));
        }
        for ([_]mir.InstId{ left, right, mixed }) |address| {
            _ = try b.addInst(current, .{ .tag = .benchmark_barrier, .ty = .unit, .span = Span.empty, .data = .{ .unary = address } });
        }
        const lhs = try gpa.alloc(mir.InstId, shape.lanes);
        const rhs = try gpa.alloc(mir.InstId, shape.lanes);
        for (0..shape.lanes) |lane| {
            lhs[lane] = try scalarLoad(&b, current, left, shape.element, lane * bytes);
            rhs[lane] = try scalarLoad(&b, current, right, shape.element, lane * bytes);
        }
        for (std.enums.values(mir.Inst.Mask.Operation), 0..) |operation, operation_index| {
            const failed = try b.addBlock();
            const status = try constant(&b, failed, .u8, ordinal * 4 + operation_index + 1);
            _ = try b.setTerminator(failed, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = status } });
            const mask = if (operation == .select) mixed else generated: {
                const destination = try localAddress(&b, current, shape.mask);
                _ = try b.addMask(current, shape.mask, Span.empty, .{ .operation = operation, .destination = destination, .lhs = left, .rhs = right, .element = shape.element, .lanes = shape.lanes });
                break :generated destination;
            };
            const selected = try localAddress(&b, current, shape.vector);
            _ = try b.addMask(current, shape.vector, Span.empty, .{ .operation = .select, .destination = selected, .lhs = left, .rhs = right, .mask = mask, .element = shape.element, .lanes = shape.lanes });
            for (0..shape.lanes) |lane| {
                const reference = if (operation == .select)
                    try constant(&b, current, .bool_, @intFromBool(lane % 2 == 0))
                else
                    try b.addInst(current, .{ .tag = switch (operation) {
                        .eq => .cmp_eq,
                        .lt => .cmp_lt,
                        .le => .cmp_le,
                        .select => unreachable,
                    }, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = lhs[lane], .rhs = rhs[lane] } } });
                const condition = try scalarLoad(&b, current, mask, .bool_, lane);
                try requireEqual(&b, &current, failed, condition, reference);
                const expected = try b.addCall(current, .value, shape.element, Span.empty, .at(@intCast(ordinal + 1)), &.{ reference, lhs[lane], rhs[lane] });
                const actual = try scalarLoad(&b, current, selected, shape.element, lane * bytes);
                try requireEqual(&b, &current, failed, try rawBits(&b, current, shape.element, actual), try rawBits(&b, current, shape.element, expected));
            }
            // Every operation also preserves both observed input buffers.
            for (0..shape.lanes) |lane| {
                for ([_]bool{ false, true }, [_]mir.InstId{ left, right }) |other, address| {
                    const actual = try scalarLoad(&b, current, address, shape.element, lane * bytes);
                    const original = try scalarValue(&b, current, shape.element, lane, other);
                    try requireEqual(&b, &current, failed, try rawBits(&b, current, shape.element, actual), try rawBits(&b, current, shape.element, original));
                }
            }
        }
    }
    const success = try constant(&b, current, .u8, 0);
    _ = try b.setTerminator(current, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = success } });
    functions[0] = try b.finish(entry, .from(0));
    const external = try gpa.alloc(bool, functions.len);
    @memset(external, false);
    return .{ .functions = functions, .external = external, .bytes = &.{}, .names = names, .origins = &.{}, .types = typing, .layouts = layouts, .representations = try mir.deriveRepresentations(gpa, &typing, layouts), .entry = .at(0) };
}

fn constant(b: *mir.Mir.Builder, block: mir.BlockId, ty: types.TypeId, value: i128) !mir.InstId {
    return b.addInst(block, .{ .tag = .constant, .ty = ty, .span = Span.empty, .data = .{ .constant = value } });
}

fn localAddress(b: *mir.Mir.Builder, block: mir.BlockId, ty: types.TypeId) !mir.InstId {
    const slot = try b.addLocal(ty, .value);
    return b.addInst(block, .{ .tag = .addr_of, .result_role = .managed_address, .ty = ty, .span = Span.empty, .data = .{ .local = slot } });
}

fn elementAddress(b: *mir.Mir.Builder, block: mir.BlockId, base: mir.InstId, ty: types.TypeId, offset: usize) !mir.InstId {
    const at = try constant(b, block, .u64, offset);
    return b.addInst(block, .{ .tag = .field_addr, .result_role = .managed_address, .ty = ty, .span = Span.empty, .data = .{ .field = .{ .base = base, .offset = at } } });
}

fn scalarStore(b: *mir.Mir.Builder, block: mir.BlockId, base: mir.InstId, ty: types.TypeId, offset: usize, value: mir.InstId) !void {
    const at = try elementAddress(b, block, base, ty, offset);
    _ = try b.addInst(block, .{ .tag = .store_indirect, .ty = ty, .span = Span.empty, .data = .{ .binary = .{ .lhs = at, .rhs = value } } });
}

fn scalarLoad(b: *mir.Mir.Builder, block: mir.BlockId, base: mir.InstId, ty: types.TypeId, offset: usize) !mir.InstId {
    const at = try elementAddress(b, block, base, ty, offset);
    return b.addInst(block, .{ .tag = .load_indirect, .ty = ty, .span = Span.empty, .data = .{ .unary = at } });
}

fn scalarValue(b: *mir.Mir.Builder, block: mir.BlockId, ty: types.TypeId, lane: usize, other: bool) !mir.InstId {
    if (ty.isFloat()) {
        const f32a = [_]u64{ 0x7f812345, 0x80000000, 0x7fc54321, 0, 0xff812345, 1, 0x7f800000, 0xff800000, 0xbf800000 };
        const f32b = [_]u64{ 0xff812346, 0, 0x80000000, 0x7f812347, 0xffc54322, 0x80000001, 0xff800000, 0x7f800000, 0x3f800000 };
        const f64a = [_]u64{ 0x7ff0000000001234, 0x8000000000000000, 0x7ff8000000004321, 0, 0xfff0000000001234, 1, 0x7ff0000000000000, 0xfff0000000000000, 0xbff0000000000000 };
        const f64b = [_]u64{ 0xfff0000000001235, 0, 0x8000000000000000, 0x7ff0000000001236, 0xfff8000000004322, 0x8000000000000001, 0xfff0000000000000, 0x7ff0000000000000, 0x3ff0000000000000 };
        const raw = if (ty == .f32) (if (other) f32b[lane % 9] else f32a[lane % 9]) else (if (other) f64b[lane % 9] else f64a[lane % 9]);
        const value = try constant(b, block, if (ty == .f32) .u32 else .u64, raw);
        return b.addInst(block, .{ .tag = .bit_cast, .ty = ty, .span = Span.empty, .data = .{ .unary = value } });
    }
    const info = ty.integerInfo().?;
    const maximum = (@as(i128, 1) << @intCast(info.bits - @as(u8, @intFromBool(info.signed)))) - 1;
    const a: [4]i128 = if (info.signed) .{ -maximum - 1, 0, maximum, -1 } else .{ maximum, 0, 1, maximum };
    const z: [4]i128 = if (info.signed) .{ 0, 0, -maximum - 1, maximum } else .{ 0, 0, maximum, 1 };
    return constant(b, block, ty, if (other) z[lane % 4] else a[lane % 4]);
}

fn rawBits(b: *mir.Mir.Builder, block: mir.BlockId, ty: types.TypeId, value: mir.InstId) !mir.InstId {
    if (!ty.isFloat()) return value;
    return b.addInst(block, .{ .tag = .bit_cast, .ty = if (ty == .f32) .u32 else .u64, .span = Span.empty, .data = .{ .unary = value } });
}

fn requireEqual(b: *mir.Mir.Builder, block: *mir.BlockId, failed: mir.BlockId, actual: mir.InstId, expected: mir.InstId) !void {
    const condition = try b.addInst(block.*, .{ .tag = .cmp_ne, .ty = .bool_, .span = Span.empty, .data = .{ .binary = .{ .lhs = actual, .rhs = expected } } });
    const next = try b.addBlock();
    _ = try b.setTerminator(block.*, .{ .tag = .branch, .ty = .unit, .span = Span.empty, .data = .{ .branch = .{ .cond = condition, .then_block = failed, .else_block = next } } });
    block.* = next;
}

fn scalarSelect(gpa: std.mem.Allocator, signature: types.TypeId, element: types.TypeId) !mir.Mir {
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    b.signature = signature;
    b.return_type = element;
    b.param_count = 3;
    _ = try b.addLocal(.bool_, .value);
    _ = try b.addLocal(element, .value);
    _ = try b.addLocal(element, .value);
    const entry = try b.addBlock();
    const yes = try b.addBlock();
    const no = try b.addBlock();
    const condition = try b.addInst(entry, .{ .tag = .load, .ty = .bool_, .span = Span.empty, .data = .{ .local = .at(0) } });
    _ = try b.setTerminator(entry, .{ .tag = .branch, .ty = .unit, .span = Span.empty, .data = .{ .branch = .{ .cond = condition, .then_block = yes, .else_block = no } } });
    for ([_]mir.BlockId{ yes, no }, [_]u32{ 1, 2 }) |block, slot| {
        const value = try b.addInst(block, .{ .tag = .load, .ty = element, .span = Span.empty, .data = .{ .local = .at(slot) } });
        _ = try b.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });
    }
    return b.finish(entry, .from(0));
}

/// Four ordinary internal-ABI kernels share one concrete type pool. Native
/// guard tests add pointer-only wrappers outside source/public language APIs.
pub fn guardProgram(gpa: std.mem.Allocator, element: types.TypeId, lanes: u32) !mir.Module {
    const first = try make(gpa, .eq, element, lanes);
    var pool = try types.Typing.Builder.reopen(gpa, &first.module.types);
    defer pool.deinit();
    const numeric = first.module.functions[0].locals[0];
    const initial = first.module.functions[0].signature;
    const parameters = try gpa.dupe(types.CallableParam, pool.callableParams(pool.get(initial).callable));
    const select_signature = try pool.internCallable(parameters, numeric, &.{}, .read);
    const typing = try pool.finish(.empty);
    const layouts = try gpa.alloc(types.Layout, typing.pool.len);
    for (layouts, 0..) |*layout, i| layout.* = typing.layoutOf(types.TypeId.at(@intCast(i)));
    const functions = try gpa.alloc(mir.Mir, 4);
    const names = try gpa.alloc([]const u8, 4);
    for (std.enums.values(mir.Inst.Mask.Operation), 0..) |operation, ordinal| {
        const fixture = if (ordinal == 0) first else try make(gpa, operation, element, lanes);
        functions[ordinal] = fixture.module.functions[0];
        functions[ordinal].signature = if (operation == .select) select_signature else initial;
        names[ordinal] = try std.fmt.allocPrint(gpa, "guard_{s}", .{@tagName(operation)});
    }
    return .{ .functions = functions, .external = &.{ false, false, false, false }, .bytes = &.{}, .names = names, .origins = &.{}, .types = typing, .layouts = layouts, .representations = try mir.deriveRepresentations(gpa, &typing, layouts), .entry = .none };
}
