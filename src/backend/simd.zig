const std = @import("std");
const mir = @import("../mir/mir.zig");
const Span = @import("../support/span.zig").Span;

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

fn Emitter(comptime Context: type) type {
    return struct {
        context: *Context,
        number: u32,
        operation: mir.Inst.Simd,
        span: Span,

        const Self = @This();

        fn writer(self: *Self) *std.Io.Writer {
            return self.context.w;
        }

        fn bits(self: *const Self) u8 {
            return if (self.operation.element.floatBits()) |width| width else self.operation.element.integerInfo().?.bits;
        }

        fn run(self: *Self) std.Io.Writer.Error!void {
            const lanes = self.operation.lanes;
            const chunk_lanes = 128 / @as(u32, self.bits());
            const complete = lanes / chunk_lanes;
            const tail = lanes % chunk_lanes;
            const n = self.number;
            if (complete > 1) {
                try self.writer().print(
                    "    %s{d}_zero = arith.constant 0 : i64\n" ++
                        "    %s{d}_limit = arith.constant {d} : i64\n" ++
                        "    %s{d}_one = arith.constant 1 : i64\n" ++
                        "    %s{d}_stride = arith.constant 16 : i64\n" ++
                        "    cf.br ^s{d}_loop(%s{d}_zero : i64)\n" ++
                        "  ^s{d}_loop(%s{d}_index: i64):\n" ++
                        "    %s{d}_more = arith.cmpi ult, %s{d}_index, %s{d}_limit : i64\n" ++
                        "    cf.cond_br %s{d}_more, ^s{d}_body, ^s{d}_done\n" ++
                        "  ^s{d}_body:\n" ++
                        "    %s{d}_0_offset = arith.muli %s{d}_index, %s{d}_stride : i64\n",
                    .{ n, n, complete, n, n, n, n, n, n, n, n, n, n, n, n, n, n, n, n },
                );
                try self.chunk(chunk_lanes, 0);
                try self.writer().print(
                    "    %s{d}_next = arith.addi %s{d}_index, %s{d}_one : i64\n" ++
                        "    cf.br ^s{d}_loop(%s{d}_next : i64)\n" ++
                        "  ^s{d}_done:\n",
                    .{ n, n, n, n, n, n },
                );
            } else if (complete == 1) {
                try self.writer().print("    %s{d}_0_offset = arith.constant 0 : i64\n", .{n});
                try self.chunk(chunk_lanes, 0);
            }
            if (tail != 0) {
                try self.writer().print("    %s{d}_1_offset = arith.constant {d} : i64\n", .{ n, @as(u64, complete) * 16 });
                try self.chunk(tail, 1);
            }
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
                try self.writer().print("    %s{d}_{d}_{c}ptr = llvm.getelementptr ", .{ n, part, letter });
                try self.context.writeValue(value);
                try self.writer().print("[%s{d}_{d}_offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ n, part });
                try self.writer().print("    %s{d}_{d}_{c} = llvm.load %s{d}_{d}_{c}ptr {{alignment = {d} : i64}} : !llvm.ptr -> vector<{d}x{s}>\n", .{ n, part, letter, n, part, letter, width / 8, lanes, element });
            }
        }

        fn trap(self: *Self, part: u32, suffix: []const u8, kind: mir.TrapKind) std.Io.Writer.Error!void {
            var buffer: [64]u8 = undefined;
            const name = std.fmt.bufPrint(&buffer, "s{d}_{d}_{s}", .{ self.number, part, suffix }) catch @panic("SIMD formatting exceeded its bounded buffer");
            try self.context.simdTrap(name, kind, self.span);
        }

        fn chunk(self: *Self, lanes: u32, part: u32) std.Io.Writer.Error!void {
            const n = self.number;
            var buffer: [16]u8 = undefined;
            const element = std.fmt.bufPrint(&buffer, "{c}{d}", .{ @as(u8, if (self.operation.element.isFloat()) 'f' else 'i'), self.bits() }) catch @panic("SIMD formatting exceeded its bounded buffer");
            try self.operand(lanes, part, 'a', self.operation.lhs, self.operation.lhs_scalar, element);
            if (self.operation.rhs != .none) try self.operand(lanes, part, 'b', self.operation.rhs, self.operation.rhs_scalar, element);
            if (self.operation.element.isFloat()) {
                try self.floating(lanes, part, element);
            } else {
                try self.integer(lanes, part, element);
            }
            try self.writer().print("    %s{d}_{d}_destination = llvm.getelementptr ", .{ n, part });
            try self.context.writeValue(self.operation.destination);
            try self.writer().print("[%s{d}_{d}_offset] : (!llvm.ptr, i64) -> !llvm.ptr, i8\n", .{ n, part });
            try self.writer().print("    llvm.store %s{d}_{d}_result, %s{d}_{d}_destination {{alignment = {d} : i64}} : vector<{d}x{s}>, !llvm.ptr\n", .{ n, part, n, part, self.bits() / 8, lanes, element });
        }

        fn floating(self: *Self, lanes: u32, part: u32, element: []const u8) std.Io.Writer.Error!void {
            const n = self.number;
            if (self.operation.operation == .neg) {
                try self.writer().print("    %s{d}_{d}_result = arith.negf %s{d}_{d}_a : vector<{d}x{s}>\n", .{ n, part, n, part, lanes, element });
                return;
            }
            const op = switch (self.operation.operation) {
                .add => "addf",
                .sub => "subf",
                .mul => "mulf",
                .div => "divf",
                else => unreachable,
            };
            try self.writer().print("    %s{d}_{d}_raw = arith.{s} %s{d}_{d}_a, %s{d}_{d}_b : vector<{d}x{s}>\n", .{ n, part, op, n, part, n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_nan = arith.cmpf uno, %s{d}_{d}_raw, %s{d}_{d}_raw : vector<{d}x{s}>\n", .{ n, part, n, part, n, part, lanes, element });
            try self.writer().print("    %s{d}_{d}_quiet = arith.constant dense<{s}> : vector<{d}x{s}>\n", .{ n, part, if (self.bits() == 32) "0x7FC00000" else "0x7FF8000000000000", lanes, element });
            try self.writer().print("    %s{d}_{d}_result = arith.select %s{d}_{d}_nan, %s{d}_{d}_quiet, %s{d}_{d}_raw : vector<{d}xi1>, vector<{d}x{s}>\n", .{ n, part, n, part, n, part, n, part, lanes, lanes, element });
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
