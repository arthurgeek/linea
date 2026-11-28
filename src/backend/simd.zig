const std = @import("std");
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
        .span = context.mir.spanOf(id),
    };
    try emitter.run();
}

fn laneBits(element: TypeId) u8 {
    return element.floatBits() orelse element.integerInfo().?.bits;
}

fn laneType(buffer: *[16]u8, element: TypeId) []const u8 {
    return std.fmt.bufPrint(buffer, "{c}{d}", .{ @as(u8, if (element.isFloat()) 'f' else 'i'), laneBits(element) }) catch @panic("SIMD formatting exceeded its bounded buffer");
}

const Schedule = struct {
    chunk_lanes: u32,
    complete: u32,
    tail: u32,
    packets: u32,
    groups: u32,
    remainder: u32,

    fn of(lanes: u32, bits: u8, interleave: bool) Schedule {
        const chunk_lanes = 128 / @as(u32, bits);
        const complete = lanes / chunk_lanes;
        const packets: u32 = if (interleave and complete >= 4) 4 else 1;
        return .{ .chunk_lanes = chunk_lanes, .complete = complete, .tail = lanes % chunk_lanes, .packets = packets, .groups = complete / packets, .remainder = complete % packets };
    }
};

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
                var operation: Emitter(Context) = .{ .context = self.context, .number = id.index(), .operation = self.context.mir.simdOf(id), .span = self.context.mir.spanOf(id), .offset_number = self.number, .recipe = self.recipe };
                try operation.chunk(lanes, part);
            }
        }

        fn run(self: *Self) std.Io.Writer.Error!void {
            const schedule = Schedule.of(self.recipe.lanes, laneBits(self.recipe.element), true);
            const w = self.context.w;
            const n = self.number;
            if (schedule.groups != 0) {
                const loop: @import("loops.zig").Counted = .{ .id = self.recipe.operations[0], .count = schedule.groups };
                try loop.begin(w);
                try w.print("      %s{d}_iteration = arith.index_cast ", .{n});
                try loop.index(w);
                try w.print(" : index to i64\n      %s{d}_stride = arith.constant {d} : i64\n      %s{d}_0_offset = arith.muli %s{d}_iteration, %s{d}_stride : i64\n", .{ n, schedule.packets * 16, n, n, n });
                for (0..schedule.packets) |packet| {
                    const part: u32 = @intCast(packet);
                    if (part != 0) try w.print("      %s{d}_{d}_delta = arith.constant {d} : i64\n      %s{d}_{d}_offset = arith.addi %s{d}_0_offset, %s{d}_{d}_delta : i64\n", .{ n, part, part * 16, n, part, n, n, part });
                    try self.body(schedule.chunk_lanes, part);
                }
                try loop.end(w);
            }
            for (0..schedule.remainder) |remaining| {
                const part = schedule.packets + @as(u32, @intCast(remaining));
                const offset = (@as(u64, schedule.groups) * schedule.packets + remaining) * 16;
                try w.print("    %s{d}_{d}_offset = arith.constant {d} : i64\n", .{ n, part, offset });
                try self.body(schedule.chunk_lanes, part);
            }
            if (schedule.tail != 0) {
                const part = schedule.packets + schedule.remainder;
                try w.print("    %s{d}_{d}_offset = arith.constant {d} : i64\n", .{ n, part, @as(u64, schedule.complete) * 16 });
                try self.body(schedule.tail, part);
            }
        }
    };
}

/// One bounded chunk schedule serves arithmetic, masks and selection.
fn chunks(self: anytype) std.Io.Writer.Error!void {
    const schedule = Schedule.of(self.operation.lanes, self.bits(), self.interleave());
    const chunk_lanes = schedule.chunk_lanes;
    const complete = schedule.complete;
    const tail = schedule.tail;
    const packets = schedule.packets;
    const groups = schedule.groups;
    const remainder = schedule.remainder;
    const n = self.number;
    if (groups > 1) {
        try self.writer().print(
            "    %s{d}_zero = arith.constant 0 : i64\n" ++
                "    %s{d}_limit = arith.constant {d} : i64\n" ++
                "    %s{d}_one = arith.constant 1 : i64\n" ++
                "    %s{d}_stride = arith.constant {d} : i64\n" ++
                "    cf.br ^s{d}_loop(%s{d}_zero : i64)\n" ++
                "  ^s{d}_loop(%s{d}_index: i64):\n" ++
                "    %s{d}_more = arith.cmpi ult, %s{d}_index, %s{d}_limit : i64\n" ++
                "    cf.cond_br %s{d}_more, ^s{d}_body, ^s{d}_done\n" ++
                "  ^s{d}_body:\n" ++
                "    %s{d}_0_offset = arith.muli %s{d}_index, %s{d}_stride : i64\n",
            .{ n, n, groups, n, n, packets * 16, n, n, n, n, n, n, n, n, n, n, n, n, n, n },
        );
    } else if (groups == 1) {
        try self.writer().print("    %s{d}_0_offset = arith.constant 0 : i64\n", .{n});
    }
    if (groups != 0) {
        for (0..packets) |packet| {
            const part: u32 = @intCast(packet);
            if (part != 0) try self.writer().print(
                "    %s{d}_{d}_delta = arith.constant {d} : i64\n" ++
                    "    %s{d}_{d}_offset = arith.addi %s{d}_0_offset, %s{d}_{d}_delta : i64\n",
                .{ n, part, part * 16, n, part, n, n, part },
            );
            try self.chunk(chunk_lanes, part);
        }
    }
    if (groups > 1) {
        try self.writer().print(
            "    %s{d}_next = arith.addi %s{d}_index, %s{d}_one : i64\n" ++
                "    cf.br ^s{d}_loop(%s{d}_next : i64)\n" ++
                "  ^s{d}_done:\n",
            .{ n, n, n, n, n, n },
        );
    }
    for (0..remainder) |remaining| {
        const part: u32 = packets + @as(u32, @intCast(remaining));
        const offset = (@as(u64, groups) * packets + remaining) * 16;
        try self.writer().print("    %s{d}_{d}_offset = arith.constant {d} : i64\n", .{ n, part, offset });
        try self.chunk(chunk_lanes, part);
    }
    if (tail != 0) {
        const part = packets + remainder;
        try self.writer().print("    %s{d}_{d}_offset = arith.constant {d} : i64\n", .{ n, part, @as(u64, complete) * 16 });
        try self.chunk(tail, part);
    }
}

pub fn emitMask(context: anytype, id: mir.InstId) std.Io.Writer.Error!void {
    var emitter: MaskEmitter(@TypeOf(context.*)) = .{ .context = context, .number = id.index(), .operation = context.mir.maskOf(id) };
    try chunks(&emitter);
}

fn laneLoad(self: anytype, lanes: u32, part: u32, letter: u8, value: mir.InstId, width: u8, element: []const u8, offset: []const u8) std.Io.Writer.Error!void {
    const n = self.number;
    const offset_number = self.offset_number orelse n;
    try self.writer().print("    %s{d}_{d}_{c}ptr = llvm.getelementptr ", .{ n, part, letter });
    try self.context.writeValue(value);
    try self.writer().print("[%s{d}_{d}_{s}offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ offset_number, part, offset });
    try self.writer().print("    %s{d}_{d}_{c} = llvm.load %s{d}_{d}_{c}ptr {{alignment = {d} : i64}} : !llvm.ptr -> vector<{d}x{s}>\n", .{ n, part, letter, n, part, letter, width / 8, lanes, element });
}

fn laneStore(self: anytype, lanes: u32, part: u32, element: []const u8, width: u8, result: []const u8, offset: []const u8) std.Io.Writer.Error!void {
    const n = self.number;
    const offset_number = self.offset_number orelse n;
    try self.writer().print("    %s{d}_{d}_destination = llvm.getelementptr ", .{ n, part });
    try self.context.writeValue(self.operation.destination);
    try self.writer().print("[%s{d}_{d}_{s}offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ offset_number, part, offset });
    try self.writer().print("    llvm.store %s{d}_{d}_{s}, %s{d}_{d}_destination {{alignment = {d} : i64}} : vector<{d}x{s}>, !llvm.ptr\n", .{ n, part, result, n, part, width / 8, lanes, element });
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
        fn interleave(self: *const Self) bool {
            _ = self;
            return false;
        }
        fn chunk(self: *Self, lanes: u32, part: u32) std.Io.Writer.Error!void {
            const n = self.number;
            const width = self.bits();
            var buffer: [16]u8 = undefined;
            const element = laneType(&buffer, self.operation.element);
            try laneLoad(self, lanes, part, 'a', self.operation.lhs, width, element, "");
            try laneLoad(self, lanes, part, 'b', self.operation.rhs, width, element, "");
            // Bool lanes occupy one byte each, unlike the numeric offsets.
            try self.writer().print("    %s{d}_{d}_bytes = arith.constant {d} : i64\n    %s{d}_{d}_mask_offset = arith.divui %s{d}_{d}_offset, %s{d}_{d}_bytes : i64\n", .{ n, part, width / 8, n, part, n, part, n, part });
            if (self.operation.operation == .select) {
                try laneLoad(self, lanes, part, 'm', self.operation.mask, 8, "i8", "mask_");
                try self.writer().print("    %s{d}_{d}_zero = arith.constant dense<0> : vector<{d}xi8>\n    %s{d}_{d}_condition = arith.cmpi ne, %s{d}_{d}_m, %s{d}_{d}_zero : vector<{d}xi8>\n", .{ n, part, lanes, n, part, n, part, n, part, lanes });
                try self.writer().print("    %s{d}_{d}_result = arith.select %s{d}_{d}_condition, %s{d}_{d}_a, %s{d}_{d}_b : vector<{d}xi1>, vector<{d}x{s}>\n", .{ n, part, n, part, n, part, n, part, lanes, lanes, element });
                try laneStore(self, lanes, part, element, width, "result", "");
            } else {
                const float = self.operation.element.isFloat();
                const signed = if (float) false else self.operation.element.integerInfo().?.signed;
                const pred = switch (self.operation.operation) {
                    .eq => if (float) "oeq" else "eq",
                    .lt => if (float) "olt" else if (signed) "slt" else "ult",
                    .le => if (float) "ole" else if (signed) "sle" else "ule",
                    .select => unreachable,
                };
                try self.writer().print("    %s{d}_{d}_condition = arith.cmp{s} {s}, %s{d}_{d}_a, %s{d}_{d}_b : vector<{d}x{s}>\n", .{ n, part, if (float) @as([]const u8, "f") else "i", pred, n, part, n, part, lanes, element });
                try self.writer().print("    %s{d}_{d}_maskbytes = arith.extui %s{d}_{d}_condition : vector<{d}xi1> to vector<{d}xi8>\n", .{ n, part, n, part, lanes, lanes });
                try laneStore(self, lanes, part, "i8", 8, "maskbytes", "mask_");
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
            try chunks(self);
        }

        fn operand(self: *Self, lanes: u32, part: u32, letter: u8, value: mir.InstId, scalar: bool, element: []const u8) std.Io.Writer.Error!void {
            const n = self.number;
            const width = self.bits();
            if (scalar) {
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
                try laneLoad(self, lanes, part, letter, value, width, element, "");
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
            if (self.operation.element.isFloat()) {
                try self.floating(lanes, part, element);
            } else {
                try self.integer(lanes, part, element);
            }
            if (self.recipe) |recipe| {
                if (self.context.mir.localOf(self.operation.destination) != recipe.final_local) return;
            }
            try laneStore(self, lanes, part, element, self.bits(), "result", "");
        }

        fn floating(self: *Self, lanes: u32, part: u32, element: []const u8) std.Io.Writer.Error!void {
            const n = self.number;
            var a_buffer: [64]u8 = undefined;
            var b_buffer: [64]u8 = undefined;
            const a = self.operandName(&a_buffer, part, self.operation.lhs, 'a');
            const b = if (self.operation.rhs != .none) self.operandName(&b_buffer, part, self.operation.rhs, 'b') else "";
            if (self.operation.operation == .neg) {
                try self.writer().print("    %s{d}_{d}_result = arith.negf %{s} : vector<{d}x{s}>\n", .{ n, part, a, lanes, element });
                return;
            }
            const op = switch (self.operation.operation) {
                .add => "addf",
                .sub => "subf",
                .mul => "mulf",
                .div => "divf",
                else => unreachable,
            };
            try self.writer().print("    %s{d}_{d}_raw = arith.{s} %{s}, %{s} : vector<{d}x{s}>\n", .{ n, part, op, a, b, lanes, element });
            try self.writer().print("    %s{d}_{d}_nan = arith.cmpf uno, %s{d}_{d}_raw, %s{d}_{d}_raw : vector<{d}x{s}>\n", .{ n, part, n, part, n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_quiet = arith.constant dense<{s}> : vector<{d}x{s}>\n", .{ n, part, if (self.bits() == 32) "0x7FC00000" else "0x7FF8000000000000", lanes, element });
            try self.writer().print("    %s{d}_{d}_result = arith.select %s{d}_{d}_nan, %s{d}_{d}_quiet, %s{d}_{d}_raw : vector<{d}xi1>, vector<{d}x{s}>\n", .{ n, part, n, part, n, part, n, part, lanes, lanes, element });
        }

        fn operandName(self: *const Self, buffer: *[64]u8, part: u32, value: mir.InstId, letter: u8) []const u8 {
            if (self.recipe) |recipe| {
                const producer = recipe.source(self.context.mir, value);
                if (producer != .none) return std.fmt.bufPrint(buffer, "s{d}_{d}_result", .{ producer.index(), part }) catch @panic("bounded SIMD name exceeded its buffer");
            }
            return std.fmt.bufPrint(buffer, "s{d}_{d}_{c}", .{ self.number, part, letter }) catch @panic("bounded SIMD name exceeded its buffer");
        }

        fn integer(self: *Self, lanes: u32, part: u32, element: []const u8) std.Io.Writer.Error!void {
            const n = self.number;
            const info = self.operation.element.integerInfo().?;
            const wide = @as(u16, info.bits) * 2;
            const extend = if (info.signed) "extsi" else "extui";
            try self.writer().print("    %s{d}_{d}_wa = arith.{s} %s{d}_{d}_a : vector<{d}x{s}> to vector<{d}xi{d}>\n", .{ n, part, extend, n, part, lanes, element, lanes, wide });
            if (self.operation.rhs != .none) try self.writer().print("    %s{d}_{d}_wb = arith.{s} %s{d}_{d}_b : vector<{d}x{s}> to vector<{d}xi{d}>\n", .{ n, part, extend, n, part, lanes, element, lanes, wide });
            if (self.operation.operation == .div or self.operation.operation == .rem) try self.divisionGuards(lanes, part, element, info.signed, info.bits);
            if (self.operation.operation == .neg) {
                try self.writer().print("    %s{d}_{d}_widezero = arith.constant dense<0> : vector<{d}xi{d}>\n", .{ n, part, lanes, wide });
                try self.writer().print("    %s{d}_{d}_raw = arith.subi %s{d}_{d}_widezero, %s{d}_{d}_wa : vector<{d}xi{d}>\n", .{ n, part, n, part, n, part, lanes, wide });
            } else {
                const op = switch (self.operation.operation) {
                    .add => "addi",
                    .sub => "subi",
                    .mul => "muli",
                    .div => if (info.signed) "divsi" else "divui",
                    .rem => if (info.signed) "remsi" else "remui",
                    else => unreachable,
                };
                try self.writer().print("    %s{d}_{d}_raw = arith.{s} %s{d}_{d}_wa, %s{d}_{d}_wb : vector<{d}xi{d}>\n", .{ n, part, op, n, part, n, part, lanes, wide });
            }
            if (self.operation.operation != .div and self.operation.operation != .rem) {
                const maximum: i128 = if (info.signed) (@as(i128, 1) << @intCast(info.bits - 1)) - 1 else (@as(i128, 1) << @intCast(info.bits)) - 1;
                try self.writer().print("    %s{d}_{d}_max = arith.constant dense<{d}> : vector<{d}xi{d}>\n", .{ n, part, maximum, lanes, wide });
                try self.writer().print("    %s{d}_{d}_high = arith.cmpi {s}, %s{d}_{d}_raw, %s{d}_{d}_max : vector<{d}xi{d}>\n", .{ n, part, if (info.signed) "sgt" else "ugt", n, part, n, part, lanes, wide });
                if (info.signed) {
                    const minimum = -(@as(i128, 1) << @intCast(info.bits - 1));
                    try self.writer().print("    %s{d}_{d}_min = arith.constant dense<{d}> : vector<{d}xi{d}>\n", .{ n, part, minimum, lanes, wide });
                    try self.writer().print("    %s{d}_{d}_low = arith.cmpi slt, %s{d}_{d}_raw, %s{d}_{d}_min : vector<{d}xi{d}>\n", .{ n, part, n, part, n, part, lanes, wide });
                    try self.writer().print("    %s{d}_{d}_bad = arith.ori %s{d}_{d}_low, %s{d}_{d}_high : vector<{d}xi1>\n", .{ n, part, n, part, n, part, lanes });
                    try self.writer().print("    %s{d}_{d}_any = vector.reduction <or>, %s{d}_{d}_bad : vector<{d}xi1> into i1\n", .{ n, part, n, part, lanes });
                } else {
                    try self.writer().print("    %s{d}_{d}_any = vector.reduction <or>, %s{d}_{d}_high : vector<{d}xi1> into i1\n", .{ n, part, n, part, lanes });
                }
                try self.trap(part, "any", .overflow);
            }
            try self.writer().print("    %s{d}_{d}_result = arith.trunci %s{d}_{d}_raw : vector<{d}xi{d}> to vector<{d}x{s}>\n", .{ n, part, n, part, lanes, wide, lanes, element });
        }

        fn divisionGuards(self: *Self, lanes: u32, part: u32, element: []const u8, signed: bool, width: u8) std.Io.Writer.Error!void {
            const n = self.number;
            try self.writer().print("    %s{d}_{d}_zero = arith.constant dense<0> : vector<{d}x{s}>\n", .{ n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_zero_mask = arith.cmpi eq, %s{d}_{d}_b, %s{d}_{d}_zero : vector<{d}x{s}>\n", .{ n, part, n, part, n, part, lanes, element });
            if (!signed) {
                try self.writer().print("    %s{d}_{d}_zero_any = vector.reduction <or>, %s{d}_{d}_zero_mask : vector<{d}xi1> into i1\n", .{ n, part, n, part, lanes });
                return self.trap(part, "zero_any", .division_by_zero);
            }
            const minimum = -(@as(i128, 1) << @intCast(width - 1));
            try self.writer().print("    %s{d}_{d}_minimum = arith.constant dense<{d}> : vector<{d}x{s}>\n", .{ n, part, minimum, lanes, element });
            try self.writer().print("    %s{d}_{d}_minus = arith.constant dense<-1> : vector<{d}x{s}>\n", .{ n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_minimum_mask = arith.cmpi eq, %s{d}_{d}_a, %s{d}_{d}_minimum : vector<{d}x{s}>\n", .{ n, part, n, part, n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_minus_mask = arith.cmpi eq, %s{d}_{d}_b, %s{d}_{d}_minus : vector<{d}x{s}>\n", .{ n, part, n, part, n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_overflow_mask = arith.andi %s{d}_{d}_minimum_mask, %s{d}_{d}_minus_mask : vector<{d}xi1>\n", .{ n, part, n, part, n, part, lanes });
            // Pick the first invalid lane before executing any division. This
            // preserves its scalar failure kind when other lanes fail too.
            try self.writer().print("    %s{d}_{d}_indices = arith.constant dense<[", .{ n, part });
            for (0..lanes) |lane| {
                if (lane != 0) try self.writer().writeAll(", ");
                try self.writer().print("{d}", .{lane});
            }
            try self.writer().print("]> : vector<{d}xi32>\n", .{lanes});
            try self.writer().print("    %s{d}_{d}_sentinels = arith.constant dense<{d}> : vector<{d}xi32>\n", .{ n, part, lanes, lanes });
            try self.writer().print("    %s{d}_{d}_limit = arith.constant {d} : i32\n", .{ n, part, lanes });
            inline for (.{ "zero", "overflow" }) |kind| {
                try self.writer().print("    %s{d}_{d}_{s}_indices = arith.select %s{d}_{d}_{s}_mask, %s{d}_{d}_indices, %s{d}_{d}_sentinels : vector<{d}xi1>, vector<{d}xi32>\n", .{ n, part, kind, n, part, kind, n, part, n, part, lanes, lanes });
                try self.writer().print("    %s{d}_{d}_{s}_first = vector.reduction <minui>, %s{d}_{d}_{s}_indices : vector<{d}xi32> into i32\n", .{ n, part, kind, n, part, kind, lanes });
                try self.writer().print("    %s{d}_{d}_{s}_exists = arith.cmpi ult, %s{d}_{d}_{s}_first, %s{d}_{d}_limit : i32\n", .{ n, part, kind, n, part, kind, n, part });
            }
            try self.writer().print("    %s{d}_{d}_zero_earlier = arith.cmpi ule, %s{d}_{d}_zero_first, %s{d}_{d}_overflow_first : i32\n", .{ n, part, n, part, n, part });
            try self.writer().print("    %s{d}_{d}_zero_first_bad = arith.andi %s{d}_{d}_zero_exists, %s{d}_{d}_zero_earlier : i1\n", .{ n, part, n, part, n, part });
            try self.trap(part, "zero_first_bad", .division_by_zero);
            try self.trap(part, "overflow_exists", .overflow);
        }
    };
}
