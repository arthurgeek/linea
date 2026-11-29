const std = @import("std");
const floating_writer = @import("floating.zig");
const mir = @import("../mir/mir.zig");
const Span = @import("../support/span.zig").Span;
const TypeId = @import("../sema/types.zig").TypeId;

/// Checked SIMD memory operations retain ordinary aggregate ABI. Only the
/// arithmetic uses vector registers; every memory chunk fits the exact lanes.
pub fn emit(context: anytype, id: mir.InstId) std.Io.Writer.Error!void {
    var emitter: Emitter(@TypeOf(context.*)) = .{
        .context = context,
        .number = id.index(),
        .operation = context.mir.simdOf(id),
        .span = sourceSpan(context, id),
    };
    try emitter.run();
}

/// Production contexts retain authored file provenance; text-only test
/// contexts need only the span and print no source-file information.
fn sourceSpan(context: anytype, id: mir.InstId) Span {
    return if (@hasDecl(@TypeOf(context.*), "sourceAt")) context.sourceAt(id) else context.mir.instructionLocation(id).span;
}

fn laneBits(element: TypeId) u8 {
    return element.floatBits() orelse element.integerInfo().?.bits;
}

fn laneType(buffer: *[16]u8, element: TypeId) []const u8 {
    if (element.floatBits()) |bits| return floating_writer.floatType(bits);
    return std.fmt.bufPrint(buffer, "i{d}", .{laneBits(element)}) catch @panic("SIMD formatting exceeded its bounded buffer");
}

fn valueType(buffer: *[40]u8, lanes: u32, element: []const u8, scalar: bool) []const u8 {
    return floating_writer.shapedType(buffer, element, if (scalar) .scalar else .{ .vector = lanes });
}

/// A closed, function-sized optimization proof over already verified MIR.
/// Every intermediate address is used only by later recipe operations; no
/// address observation, call, store, copy, branch or integer trap can disappear.
/// The final array retains its private storage and the ordinary return copy.
pub const Recipe = struct {
    operations: []mir.InstId,
    producers: []mir.InstId,
    final_local: mir.LocalId,
    element: TypeId,
    lanes: u32,

    pub fn of(gpa: std.mem.Allocator, module: *const mir.Module, f: *const mir.Mir) std.mem.Allocator.Error!?Recipe {
        if (f.blockCount() != 1 or f.tagOf(f.terminatorOf(f.entry)) != .ret) return null;
        const shape = module.types.numericArrayInfo(f.return_type) orelse return null;
        if (!shape.element.isFloat()) return null;
        const returned = f.unaryOf(f.terminatorOf(f.entry));
        if (returned == .none or f.tagOf(returned) != .addr_of) return null;
        const final_local = f.localOf(returned);
        if (final_local.index() < f.param_count) return null;
        const producers = try gpa.alloc(mir.InstId, f.locals.len);
        var retained = false;
        defer if (!retained) gpa.free(producers);
        @memset(producers, .none);
        const used = try gpa.alloc(bool, f.insts.len);
        defer gpa.free(used);
        @memset(used, false);
        var operations: std.ArrayList(mir.InstId) = .empty;
        defer operations.deinit(gpa);
        for (f.instsOf(f.entry)) |id| {
            switch (f.tagOf(id)) {
                .constant => if (f.typeOf(id) != shape.element) return null,
                .load => {
                    const local = f.localOf(id);
                    if (local.index() >= f.param_count) return null;
                    if (f.typeOf(id) == f.return_type) {
                        if (f.slotRoleOf(local) != .managed_address) return null;
                    } else if (f.typeOf(id) != shape.element or f.slotRoleOf(local) != .value) return null;
                },
                .addr_of => {
                    const local = f.localOf(id);
                    if (local.index() < f.param_count or f.typeOf(id) != f.return_type or f.slotRoleOf(local) != .value) return null;
                },
                .simd_arithmetic => {
                    const op = f.simdOf(id);
                    if (op.element != shape.element or op.lanes != shape.lanes or f.typeOf(id) != f.return_type) return null;
                    const destination = f.localOf(op.destination);
                    if (producers[destination.index()] != .none) return null;
                    for ([_]mir.InstId{ op.lhs, op.rhs }, [_]bool{ op.lhs_scalar, op.rhs_scalar }) |value, scalar| {
                        if (value == .none or scalar) continue;
                        switch (f.tagOf(value)) {
                            .load => {}, // Only immutable incoming storage loads were admitted above.
                            .addr_of => {
                                const producer = producers[f.localOf(value).index()];
                                if (producer == .none) return null;
                                used[producer.index()] = true;
                            },
                            else => return null,
                        }
                    }
                    producers[destination.index()] = id;
                    try operations.append(gpa, id);
                },
                else => return null,
            }
        }
        if (operations.items.len < 2 or producers[final_local.index()] != operations.items[operations.items.len - 1]) return null;
        for (operations.items[0 .. operations.items.len - 1]) |id| if (!used[id.index()]) return null;
        const owned = try operations.toOwnedSlice(gpa);
        retained = true;
        return .{ .operations = owned, .producers = producers, .final_local = final_local, .element = shape.element, .lanes = shape.lanes };
    }

    pub fn deinit(self: Recipe, gpa: std.mem.Allocator) void {
        gpa.free(self.operations);
        gpa.free(self.producers);
    }

    pub fn elides(self: Recipe, local: mir.LocalId) bool {
        return local != self.final_local and self.producers[local.index()] != .none;
    }

    fn source(self: Recipe, f: *const mir.Mir, value: mir.InstId) mir.InstId {
        return if (f.tagOf(value) == .addr_of) self.producers[f.localOf(value).index()] else .none;
    }
};

/// Structured control is an emission strategy over a proved recipe, not a
/// source-qualifier boundary. The same counted-loop writer is usable by
/// ordinary numerical loops after their existing MIR witness is consumed.
pub fn emitRecipe(context: anytype, recipe: *const Recipe) std.Io.Writer.Error!void {
    var emitter: RecipeEmitter(@TypeOf(context.*)) = .{ .context = context, .recipe = recipe, .number = recipe.operations[0].index() };
    try emitter.run();
}

fn RecipeEmitter(comptime Context: type) type {
    return struct {
        context: *Context,
        recipe: *const Recipe,
        number: u32,
        const Self = @This();

        fn body(self: *Self, lanes: u32, part: u32) std.Io.Writer.Error!void {
            for (self.recipe.operations) |id| {
                var operation: Emitter(Context) = .{ .context = self.context, .number = id.index(), .operation = self.context.mir.simdOf(id), .span = sourceSpan(self.context, id), .offset_number = self.number, .recipe = self.recipe, .scalar_chunk = true };
                try operation.chunk(lanes, part);
            }
        }

        fn run(self: *Self) std.Io.Writer.Error!void {
            const w = self.context.w;
            const n = self.number;
            const loop: @import("loops.zig").Counted = .{ .id = self.recipe.operations[0], .count = self.recipe.lanes, .vectorize = true };
            try loop.begin(w);
            try w.print("      %s{d}_iteration = arith.index_cast ", .{n});
            try loop.index(w);
            try w.print(" : index to i64\n      %s{d}_stride = arith.constant {d} : i64\n      %s{d}_0_offset = arith.muli %s{d}_iteration, %s{d}_stride : i64\n", .{ n, laneBits(self.recipe.element) / 8, n, n, n });
            try self.body(1, 0);
            try loop.end(w);
        }
    };
}

pub fn emitMask(context: anytype, id: mir.InstId) std.Io.Writer.Error!void {
    _ = sourceSpan(context, id);
    var emitter: MaskEmitter(@TypeOf(context.*)) = .{ .context = context, .number = id.index(), .operation = context.mir.maskOf(id) };
    try emitter.run();
}

fn laneLoad(self: anytype, lanes: u32, part: u32, letter: u8, value: mir.InstId, width: u8, element: []const u8, offset: []const u8, scalar: bool) std.Io.Writer.Error!void {
    const n = self.number;
    const offset_number = self.offset_number orelse n;
    try self.writer().print("    %s{d}_{d}_{c}ptr = llvm.getelementptr ", .{ n, part, letter });
    try self.context.writeValue(value);
    try self.writer().print("[%s{d}_{d}_{s}offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ offset_number, part, offset });
    var type_buffer: [40]u8 = undefined;
    const ty = valueType(&type_buffer, lanes, element, scalar);
    try self.writer().print("    %s{d}_{d}_{c} = llvm.load %s{d}_{d}_{c}ptr {{alignment = {d} : i64}} : !llvm.ptr -> {s}\n", .{ n, part, letter, n, part, letter, width / 8, ty });
}

fn laneStore(self: anytype, lanes: u32, part: u32, element: []const u8, width: u8, result: []const u8, offset: []const u8, scalar: bool) std.Io.Writer.Error!void {
    const n = self.number;
    const offset_number = self.offset_number orelse n;
    try self.writer().print("    %s{d}_{d}_destination = llvm.getelementptr ", .{ n, part });
    try self.context.writeValue(self.operation.destination);
    try self.writer().print("[%s{d}_{d}_{s}offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ offset_number, part, offset });
    var type_buffer: [40]u8 = undefined;
    const ty = valueType(&type_buffer, lanes, element, scalar);
    try self.writer().print("    llvm.store %s{d}_{d}_{s}, %s{d}_{d}_destination {{alignment = {d} : i64}} : {s}, !llvm.ptr\n", .{ n, part, result, n, part, width / 8, ty });
}

fn MaskEmitter(comptime Context: type) type {
    return struct {
        context: *Context,
        number: u32,
        operation: mir.Inst.Mask,
        offset_number: ?u32 = null,
        const Self = @This();
        fn writer(self: *Self) *std.Io.Writer {
            return self.context.w;
        }
        fn bits(self: *const Self) u8 {
            return laneBits(self.operation.element);
        }
        fn run(self: *Self) std.Io.Writer.Error!void {
            const n = self.number;
            const loop: @import("loops.zig").Counted = .{ .id = .at(n), .count = self.operation.lanes, .vectorize = true };
            try loop.begin(self.writer());
            // The shared scalar index addresses one Bool byte and one numeric
            // element. No hardware width or widened access is chosen here.
            try self.writer().print("    %s{d}_0_mask_offset = arith.index_cast ", .{n});
            try loop.index(self.writer());
            try self.writer().print(" : index to i64\n    %s{d}_0_bytes = arith.constant {d} : i64\n    %s{d}_0_offset = arith.muli %s{d}_0_mask_offset, %s{d}_0_bytes : i64\n", .{ n, self.bits() / 8, n, n, n });
            try self.lane();
            try loop.end(self.writer());
        }
        fn lane(self: *Self) std.Io.Writer.Error!void {
            const n = self.number;
            const width = self.bits();
            var buffer: [16]u8 = undefined;
            const element = laneType(&buffer, self.operation.element);
            try laneLoad(self, 1, 0, 'a', self.operation.lhs, width, element, "", true);
            try laneLoad(self, 1, 0, 'b', self.operation.rhs, width, element, "", true);
            if (self.operation.operation == .select) {
                try laneLoad(self, 1, 0, 'm', self.operation.mask, 8, "i8", "mask_", true);
                try self.writer().print("    %s{d}_0_zero = arith.constant 0 : i8\n    %s{d}_0_condition = arith.cmpi ne, %s{d}_0_m, %s{d}_0_zero : i8\n", .{ n, n, n, n });
                try self.writer().print("    %s{d}_0_result = arith.select %s{d}_0_condition, %s{d}_0_a, %s{d}_0_b : {s}\n", .{ n, n, n, n, element });
                try laneStore(self, 1, 0, element, width, "result", "", true);
            } else {
                const float = self.operation.element.isFloat();
                const signed = if (float) false else self.operation.element.integerInfo().?.signed;
                const pred = switch (self.operation.operation) {
                    .eq => if (float) "oeq" else "eq",
                    .lt => if (float) "olt" else if (signed) "slt" else "ult",
                    .le => if (float) "ole" else if (signed) "sle" else "ule",
                    .select => unreachable,
                };
                try self.writer().print("    %s{d}_0_condition = arith.cmp{s} {s}, %s{d}_0_a, %s{d}_0_b : {s}\n", .{ n, if (float) @as([]const u8, "f") else "i", pred, n, n, element });
                // The public scalar Bool ABI remains a normalized byte.
                try self.writer().print("    %s{d}_0_maskbytes = arith.extui %s{d}_0_condition : i1 to i8\n", .{ n, n });
                try laneStore(self, 1, 0, "i8", 8, "maskbytes", "mask_", true);
            }
        }
    };
}

fn Emitter(comptime Context: type) type {
    return struct {
        context: *Context,
        number: u32,
        operation: mir.Inst.Simd,
        span: Span,
        offset_number: ?u32 = null,
        recipe: ?*const Recipe = null,
        scalar_chunk: bool = false,

        const Self = @This();

        fn writer(self: *Self) *std.Io.Writer {
            return self.context.w;
        }

        fn bits(self: *const Self) u8 {
            return laneBits(self.operation.element);
        }

        fn interleave(self: *const Self) bool {
            return self.operation.element.isFloat();
        }

        fn run(self: *Self) std.Io.Writer.Error!void {
            self.scalar_chunk = true;
            if (self.operation.element.isFloat()) {
                const loop = try self.beginLanes(0);
                try self.chunk(1, 0);
                try loop.end(self.writer());
            } else try self.checkedInteger();
        }

        fn laneLoop(self: *Self, part: u32) @import("loops.zig").Counted {
            return .{ .id = .at(self.number), .region = .at(part), .count = self.operation.lanes, .vectorize = true };
        }

        fn beginLanes(self: *Self, part: u32) std.Io.Writer.Error!@import("loops.zig").Counted {
            return self.beginLanesCarried(part, &.{});
        }

        fn beginLanesCarried(self: *Self, part: u32, carries: []const @import("loops.zig").Carry) std.Io.Writer.Error!@import("loops.zig").Counted {
            const loop = self.laneLoop(part);
            try loop.beginCarried(self.writer(), carries);
            try self.writer().print("    %s{0d}_{1d}_index = arith.index_cast ", .{ self.number, part });
            try loop.index(self.writer());
            try self.writer().print(" : index to i64\n    %s{0d}_{1d}_stride = arith.constant {2d} : i64\n    %s{0d}_{1d}_offset = arith.muli %s{0d}_{1d}_index, %s{0d}_{1d}_stride : i64\n", .{ self.number, part, self.bits() / 8 });
            return loop;
        }

        fn operand(self: *Self, lanes: u32, part: u32, letter: u8, value: mir.InstId, scalar: bool, element: []const u8) std.Io.Writer.Error!void {
            const n = self.number;
            const width = self.bits();
            if (scalar) {
                if (self.scalar_chunk) return;
                if (!self.operation.element.isFloat() and width != 64) {
                    try self.writer().print("    %s{d}_{d}_{c}scalar = arith.trunci ", .{ n, part, letter });
                    try self.context.writeValue(value);
                    try self.writer().print(" : i64 to {s}\n", .{element});
                    try self.writer().print("    %s{d}_{d}_{c} = vector.broadcast %s{d}_{d}_{c}scalar : {s} to vector<{d}x{s}>\n", .{ n, part, letter, n, part, letter, element, lanes, element });
                } else {
                    try self.writer().print("    %s{d}_{d}_{c} = vector.broadcast ", .{ n, part, letter });
                    try self.context.writeValue(value);
                    try self.writer().print(" : {s} to vector<{d}x{s}>\n", .{ element, lanes, element });
                }
            } else {
                if (self.recipe) |recipe| if (recipe.source(self.context.mir, value) != .none) return;
                try laneLoad(self, lanes, part, letter, value, width, element, "", self.scalar_chunk);
            }
        }

        fn trap(self: *Self, part: u32, suffix: []const u8, kind: mir.TrapKind) std.Io.Writer.Error!void {
            var buffer: [64]u8 = undefined;
            const name = std.fmt.bufPrint(&buffer, "s{d}_{d}_{s}", .{ self.number, part, suffix }) catch @panic("SIMD formatting exceeded its bounded buffer");
            try self.context.simdTrap(name, kind, self.span);
        }

        fn chunk(self: *Self, lanes: u32, part: u32) std.Io.Writer.Error!void {
            var buffer: [16]u8 = undefined;
            const element = laneType(&buffer, self.operation.element);
            try self.operand(lanes, part, 'a', self.operation.lhs, self.operation.lhs_scalar, element);
            if (self.operation.rhs != .none) try self.operand(lanes, part, 'b', self.operation.rhs, self.operation.rhs_scalar, element);
            try self.floating(lanes, part, element);
            if (self.recipe) |recipe| {
                if (self.context.mir.localOf(self.operation.destination) != recipe.final_local) return;
            }
            try laneStore(self, lanes, part, element, self.bits(), "result", "", self.scalar_chunk);
        }

        fn writeFloatOperand(self: *Self, part: u32, value: mir.InstId, letter: u8, scalar: bool) std.Io.Writer.Error!void {
            if (self.scalar_chunk and scalar) return self.context.writeValue(value);
            if (self.recipe) |recipe| {
                const source = recipe.source(self.context.mir, value);
                if (source != .none) return self.writer().print("%s{d}_{d}_result", .{ source.index(), part });
            }
            try self.writer().print("%s{d}_{d}_{c}", .{ self.number, part, letter });
        }

        fn floating(self: *Self, lanes: u32, part: u32, element: []const u8) std.Io.Writer.Error!void {
            const n = self.number;
            var type_buffer: [40]u8 = undefined;
            const ty = valueType(&type_buffer, lanes, element, self.scalar_chunk);
            if (self.operation.operation == .neg) {
                try self.writer().print("    %s{d}_{d}_result = arith.negf ", .{ n, part });
                try self.writeFloatOperand(part, self.operation.lhs, 'a', self.operation.lhs_scalar);
                try self.writer().print(" : {s}\n", .{ty});
                return;
            }
            const op = switch (self.operation.operation) {
                .add => "addf",
                .sub => "subf",
                .mul => "mulf",
                .div => "divf",
                else => unreachable,
            };
            try self.writer().print("    %s{d}_{d}_raw = arith.{s} ", .{ n, part, op });
            try self.writeFloatOperand(part, self.operation.lhs, 'a', self.operation.lhs_scalar);
            try self.writer().writeAll(", ");
            try self.writeFloatOperand(part, self.operation.rhs, 'b', self.operation.rhs_scalar);
            try self.writer().print(" : {s}\n", .{ty});
            var buffers: [4][64]u8 = undefined;
            const names: floating_writer.Names = .{
                .raw = std.fmt.bufPrint(&buffers[0], "s{d}_{d}_raw", .{ n, part }) catch @panic("bounded SIMD SSA name exceeded its buffer"),
                .unordered = std.fmt.bufPrint(&buffers[1], "s{d}_{d}_nan", .{ n, part }) catch @panic("bounded SIMD SSA name exceeded its buffer"),
                .quiet = std.fmt.bufPrint(&buffers[2], "s{d}_{d}_quiet", .{ n, part }) catch @panic("bounded SIMD SSA name exceeded its buffer"),
                .result = std.fmt.bufPrint(&buffers[3], "s{d}_{d}_result", .{ n, part }) catch @panic("bounded SIMD SSA name exceeded its buffer"),
            };
            try floating_writer.writeCanonicalNan(self.writer(), names, self.bits(), .{
                .shape = if (self.scalar_chunk) .scalar else .{ .vector = lanes },
                .select_types = .predicate_and_value,
            }, {}, floating_writer.newline);
        }

        fn integerOperand(self: *Self, part: u32, letter: u8, value: mir.InstId, scalar: bool, element: []const u8) std.Io.Writer.Error!void {
            if (!scalar) return laneLoad(self, 1, part, letter, value, self.bits(), element, "", true);
            if (self.bits() != 64) {
                try self.writer().print("    %s{d}_{d}_{c} = arith.trunci ", .{ self.number, part, letter });
                try self.context.writeValue(value);
                try self.writer().print(" : i64 to {s}\n", .{element});
            } else {
                try self.writer().print("    %s{0d}_{1d}_{2c}zero = arith.constant 0 : i64\n    %s{0d}_{1d}_{2c} = arith.addi ", .{ self.number, part, letter });
                try self.context.writeValue(value);
                try self.writer().print(", %s{d}_{d}_{c}zero : i64\n", .{ self.number, part, letter });
            }
        }

        fn integerArguments(self: *Self, part: u32, element: []const u8) std.Io.Writer.Error!void {
            try self.integerOperand(part, 'a', self.operation.lhs, self.operation.lhs_scalar, element);
            if (self.operation.rhs != .none) try self.integerOperand(part, 'b', self.operation.rhs, self.operation.rhs_scalar, element);
        }

        fn temporaryName(self: *Self, buffer: *[64]u8, suffix: []const u8) std.Io.Writer.Error![]const u8 {
            var out = std.Io.Writer.fixed(buffer);
            try out.print("%s{d}_{s}", .{ self.number, suffix });
            return out.buffered();
        }

        fn firstIndex(self: *Self, name: []const u8, condition: []const u8, carry: @import("loops.zig").CarryId) std.Io.Writer.Error!void {
            try self.writer().print("    %s{0d}_{1s}_candidate = arith.select %s{0d}_0_{2s}, %s{0d}_0_index, %s{0d}_limit : i64\n    %s{0d}_{1s}_next = arith.minui ", .{ self.number, name, condition });
            try self.laneLoop(0).carried(self.writer(), carry);
            try self.writer().print(", %s{d}_{s}_candidate : i64\n", .{ self.number, name });
        }

        fn invalidDivision(self: *Self, part: u32, element: []const u8) std.Io.Writer.Error!void {
            const info = self.operation.element.integerInfo().?;
            try self.writer().print("    %s{0d}_{1d}_zero = arith.constant 0 : {2s}\n    %s{0d}_{1d}_iszero = arith.cmpi eq, %s{0d}_{1d}_b, %s{0d}_{1d}_zero : {2s}\n", .{ self.number, part, element });
            if (info.signed) {
                const minimum = -(@as(i128, 1) << @intCast(info.bits - 1));
                try self.writer().print("    %s{0d}_{1d}_minimum = arith.constant {2d} : {3s}\n    %s{0d}_{1d}_minus = arith.constant -1 : {3s}\n    %s{0d}_{1d}_ismin = arith.cmpi eq, %s{0d}_{1d}_a, %s{0d}_{1d}_minimum : {3s}\n    %s{0d}_{1d}_isminus = arith.cmpi eq, %s{0d}_{1d}_b, %s{0d}_{1d}_minus : {3s}\n    %s{0d}_{1d}_overflow = arith.andi %s{0d}_{1d}_ismin, %s{0d}_{1d}_isminus : i1\n", .{ self.number, part, minimum, element });
            }
        }

        fn checkedInteger(self: *Self) std.Io.Writer.Error!void {
            const n = self.number;
            const info = self.operation.element.integerInfo().?;
            const divide = self.operation.operation == .div or self.operation.operation == .rem;
            var buffer: [16]u8 = undefined;
            const element = laneType(&buffer, self.operation.element);
            const loops = @import("loops.zig");
            var initial_buffer: [64]u8 = undefined;
            const initial = try self.temporaryName(&initial_buffer, if (divide) "limit" else "false");
            const carry_storage = [_]loops.Carry{ .{ .ty = if (divide) .i64 else .i1, .initial = initial }, .{ .ty = .i64, .initial = initial } };
            const carries = carry_storage[0..if (divide and info.signed) @as(usize, 2) else 1];
            if (divide) {
                try self.writer().print("    %s{0d}_limit = arith.constant {1d} : i64\n    %s{0d}_zero = arith.constant 0 : i64\n", .{ n, self.operation.lanes });
            } else try self.writer().print("    %s{d}_false = arith.constant false\n", .{n});
            const validation = try self.beginLanesCarried(0, carries);
            try self.integerArguments(0, element);
            if (divide) {
                try self.invalidDivision(0, element);
                try self.firstIndex("zero_index", "iszero", .at(0));
                if (info.signed) try self.firstIndex("overflow_index", "overflow", .at(1));
            } else {
                const wide: u16 = @as(u16, info.bits) * 2;
                const extend = if (info.signed) "extsi" else "extui";
                try self.writer().print("    %s{0d}_0_wa = arith.{1s} %s{0d}_0_a : {2s} to i{3d}\n", .{ n, extend, element, wide });
                if (self.operation.operation == .neg) {
                    try self.writer().print("    %s{0d}_0_wzero = arith.constant 0 : i{1d}\n    %s{0d}_0_raw = arith.subi %s{0d}_0_wzero, %s{0d}_0_wa : i{1d}\n", .{ n, wide });
                } else {
                    const op = switch (self.operation.operation) {
                        .add => "addi",
                        .sub => "subi",
                        .mul => "muli",
                        else => unreachable,
                    };
                    try self.writer().print("    %s{0d}_0_wb = arith.{1s} %s{0d}_0_b : {2s} to i{3d}\n    %s{0d}_0_raw = arith.{4s} %s{0d}_0_wa, %s{0d}_0_wb : i{3d}\n", .{ n, extend, element, wide, op });
                }
                const maximum: i128 = if (info.signed) (@as(i128, 1) << @intCast(info.bits - 1)) - 1 else (@as(i128, 1) << @intCast(info.bits)) - 1;
                try self.writer().print("    %s{0d}_0_max = arith.constant {1d} : i{2d}\n    %s{0d}_0_high = arith.cmpi {3s}, %s{0d}_0_raw, %s{0d}_0_max : i{2d}\n", .{ n, maximum, wide, if (info.signed) "sgt" else "ugt" });
                if (info.signed) {
                    const minimum = -(@as(i128, 1) << @intCast(info.bits - 1));
                    try self.writer().print("    %s{0d}_0_min = arith.constant {1d} : i{2d}\n    %s{0d}_0_low = arith.cmpi slt, %s{0d}_0_raw, %s{0d}_0_min : i{2d}\n    %s{0d}_0_bad = arith.ori %s{0d}_0_low, %s{0d}_0_high : i1\n", .{ n, minimum, wide });
                } else try self.writer().print("    %s{0d}_0_bad = arith.ori %s{0d}_0_high, %s{0d}_0_high : i1\n", .{n});
                try self.writer().print("    %s{d}_0_next = arith.ori ", .{n});
                try validation.carried(self.writer(), .at(0));
                try self.writer().print(", %s{d}_0_bad : i1\n", .{n});
            }
            var first_yield_buffer: [64]u8 = undefined;
            var second_yield_buffer: [64]u8 = undefined;
            const yields = [_][]const u8{ try self.temporaryName(&first_yield_buffer, if (divide) "zero_index_next" else "0_next"), try self.temporaryName(&second_yield_buffer, "overflow_index_next") };
            try validation.endCarried(self.writer(), carries, yields[0..carries.len]);
            if (divide) {
                try self.writer().print("    %s{d}_zero_first = arith.addi ", .{n});
                try validation.result(self.writer(), .at(0));
                try self.writer().print(", %s{0d}_zero : i64\n    %s{0d}_zero_exists = arith.cmpi ult, %s{0d}_zero_first, %s{0d}_limit : i64\n", .{n});
                if (info.signed) {
                    try self.writer().print("    %s{d}_overflow_first = arith.addi ", .{n});
                    try validation.result(self.writer(), .at(1));
                    try self.writer().print(", %s{0d}_zero : i64\n    %s{0d}_overflow_exists = arith.cmpi ult, %s{0d}_overflow_first, %s{0d}_limit : i64\n    %s{0d}_zero_before = arith.cmpi ule, %s{0d}_zero_first, %s{0d}_overflow_first : i64\n    %s{0d}_0_zero_first_bad = arith.andi %s{0d}_zero_exists, %s{0d}_zero_before : i1\n", .{n});
                    try self.trap(0, "zero_first_bad", .division_by_zero);
                    try self.writer().print("    %s{0d}_0_overflow_bad = arith.andi %s{0d}_overflow_exists, %s{0d}_overflow_exists : i1\n", .{n});
                    try self.trap(0, "overflow_bad", .overflow);
                } else {
                    try self.writer().print("    %s{0d}_0_zero_bad = arith.andi %s{0d}_zero_exists, %s{0d}_zero_exists : i1\n", .{n});
                    try self.trap(0, "zero_bad", .division_by_zero);
                }
            } else {
                try self.writer().print("    %s{d}_0_any = arith.ori ", .{n});
                try validation.result(self.writer(), .at(0));
                try self.writer().writeAll(", ");
                try validation.result(self.writer(), .at(0));
                try self.writer().writeAll(" : i1\n");
                try self.trap(0, "any", .overflow);
            }
            const computation = try self.beginLanes(1);
            try self.integerArguments(1, element);
            if (divide) {
                try self.invalidDivision(1, element);
                if (info.signed) try self.writer().print("    %s{0d}_1_invalid = arith.ori %s{0d}_1_iszero, %s{0d}_1_overflow : i1\n", .{n}) else try self.writer().print("    %s{0d}_1_invalid = arith.andi %s{0d}_1_iszero, %s{0d}_1_iszero : i1\n", .{n});
                try self.writer().print("    %s{0d}_1_safeone = arith.constant 1 : {1s}\n    %s{0d}_1_safe = arith.select %s{0d}_1_invalid, %s{0d}_1_safeone, %s{0d}_1_b : {1s}\n", .{ n, element });
                const op = if (self.operation.operation == .div) (if (info.signed) "divsi" else "divui") else (if (info.signed) "remsi" else "remui");
                try self.writer().print("    %s{0d}_1_result = arith.{1s} %s{0d}_1_a, %s{0d}_1_safe : {2s}\n", .{ n, op, element });
            } else if (self.operation.operation == .neg) {
                try self.writer().print("    %s{0d}_1_zero = arith.constant 0 : {1s}\n    %s{0d}_1_result = arith.subi %s{0d}_1_zero, %s{0d}_1_a : {1s}\n", .{ n, element });
            } else {
                const op = switch (self.operation.operation) {
                    .add => "addi",
                    .sub => "subi",
                    .mul => "muli",
                    else => unreachable,
                };
                try self.writer().print("    %s{0d}_1_result = arith.{1s} %s{0d}_1_a, %s{0d}_1_b : {2s}\n", .{ n, op, element });
            }
            try laneStore(self, 1, 1, element, self.bits(), "result", "", true);
            try computation.end(self.writer());
        }
    };
}
