//! Encode strict Float32 arithmetic through SPV_KHR_fma and float_controls2.
//! The MLIR SPIR-V serializer cannot represent these extensions yet. Transform
//! only the already-validated native images. The driver validates the result
//! before embedding it.
const std = @import("std");
const arithmetic_helpers = @import("arithmetic.zig");

const header_bytes = 5 * 4;
const Op = enum(u16) {
    name = 5,
    extension = 10,
    execution_mode = 16,
    capability = 17,
    type_int = 21,
    type_float = 22,
    constant = 43,
    function = 54,
    function_call = 57,
    decorate = 71,
    fadd = 129,
    fsub = 131,
    fmul = 133,
    execution_mode_id = 331,
    fma_khr = 4427,
    _,
};

const preserve_special_mode = 4461;
const preserve_special_capability = 4466;
const no_contraction = 42;

const Instruction = struct {
    bytes: []const u8,

    fn word(self: Instruction, index: usize) u32 {
        return std.mem.readInt(u32, self.bytes[index * 4 ..][0..4], .little);
    }

    fn op(self: Instruction) Op {
        return @enumFromInt(@as(u16, @truncate(self.word(0))));
    }
};

const Instructions = struct {
    remaining: []const u8,

    fn next(self: *Instructions) !?Instruction {
        if (self.remaining.len == 0) return null;
        if (self.remaining.len < 4) return error.InvalidSpirv;
        const size = @as(usize, std.mem.readInt(u32, self.remaining[0..4], .little) >> 16) * 4;
        if (size < 4 or size > self.remaining.len) return error.InvalidSpirv;
        const instruction: Instruction = .{ .bytes = self.remaining[0..size] };
        self.remaining = self.remaining[size..];
        return instruction;
    }
};

const Output = struct {
    bytes: std.ArrayList(u8) = .empty,
    allocator: std.mem.Allocator,

    fn word(self: *Output, value: u32) !void {
        var bytes: [4]u8 = undefined;
        std.mem.writeInt(u32, &bytes, value, .little);
        try self.bytes.appendSlice(self.allocator, &bytes);
    }

    fn instruction(self: *Output, op: Op, operands: []const u32) !void {
        try self.word((@as(u32, @intCast(operands.len + 1)) << 16) | @intFromEnum(op));
        for (operands) |operand| try self.word(operand);
    }

    fn extension(self: *Output, comptime name: [:0]const u8) !void {
        const words = (name.len + 4) / 4;
        var bytes: [words * 4]u8 = @splat(0);
        @memcpy(bytes[0..name.len], name);
        try self.word(((words + 1) << 16) | @intFromEnum(Op.extension));
        try self.bytes.appendSlice(self.allocator, &bytes);
    }
};

/// Use a fused operation only to implement a single source operation. The
/// exact product with 1 or -1 makes add/sub round once. The negative zero
/// addend leaves multiplication's result alone even for a negative zero
/// product under nearest-even rounding. All existing guards, canonical NaN
/// handling, sign repair and denormal modes are retained.
pub fn variant(gpa: std.mem.Allocator, image: []const u8) !?[]u8 {
    if (image.len < header_bytes or std.mem.readInt(u32, image[0..4], .little) != 0x07230203)
        return error.InvalidSpirv;
    var float: u32 = 0;
    var uint: u32 = 0;
    var arithmetic = false;
    var positive_product: u32 = 0;
    var preserve = false;
    var instructions: Instructions = .{ .remaining = image[header_bytes..] };
    while (try instructions.next()) |inst| switch (inst.op()) {
        .name => if (std.mem.eql(u8, std.mem.sliceTo(inst.bytes[8..], 0), arithmetic_helpers.positive_product)) {
            positive_product = inst.word(1);
        },
        .type_float => if (inst.word(2) == 32) {
            float = inst.word(1);
        },
        .type_int => if (inst.word(2) == 32 and inst.word(3) == 0) {
            uint = inst.word(1);
        },
        .execution_mode => {
            if (inst.word(2) == preserve_special_mode) {
                if (inst.word(3) != 32) return null;
                preserve = true;
            }
        },
        .fadd, .fsub, .fmul => arithmetic = true,
        else => {},
    };
    if (!arithmetic or !preserve or float == 0 or uint == 0) return null;

    const bound = std.mem.readInt(u32, image[12..16], .little);
    const next_bound = std.math.add(u32, bound, if (positive_product != 0) 5 else 4) catch return error.InvalidSpirv;
    const one = bound;
    const minus_one = bound + 1;
    const minus_zero = bound + 2;
    const flags = bound + 3;
    const positive_zero = next_bound - 1;
    var out: Output = .{ .allocator = gpa };
    errdefer out.bytes.deinit(gpa);
    try out.bytes.appendSlice(gpa, image[0..header_bytes]);
    const version = std.mem.readInt(u32, image[4..8], .little);
    std.mem.writeInt(u32, out.bytes.items[4..8], @max(version, 0x00010300), .little);
    std.mem.writeInt(u32, out.bytes.items[12..16], next_bound, .little);

    var capability_written = false;
    var extension_written = false;
    var constants_written = false;
    instructions = .{ .remaining = image[header_bytes..] };
    while (try instructions.next()) |inst| {
        const op = inst.op();
        if (!capability_written and op != .capability) {
            try out.instruction(.capability, &.{6029}); // FloatControls2
            try out.instruction(.capability, &.{6030}); // FMAKHR
            capability_written = true;
        }
        if (!extension_written and op != .capability and op != .extension) {
            try out.extension("SPV_KHR_float_controls2");
            try out.extension("SPV_KHR_fma");
            extension_written = true;
        }
        if (!constants_written and op == .function) {
            try out.instruction(.constant, &.{ float, one, 0x3f800000 });
            try out.instruction(.constant, &.{ float, minus_one, 0xbf800000 });
            try out.instruction(.constant, &.{ float, minus_zero, 0x80000000 });
            try out.instruction(.constant, &.{ uint, flags, 0 });
            if (positive_product != 0) try out.instruction(.constant, &.{ float, positive_zero, 0 });
            constants_written = true;
        }
        switch (op) {
            .capability => if (inst.word(1) == preserve_special_capability) continue,
            .execution_mode => if (inst.word(2) == preserve_special_mode) {
                // FPFastMathDefault with no flags also preserves special
                // values and forbids contraction and reassociation.
                try out.instruction(.execution_mode_id, &.{ inst.word(1), 6028, float, flags });
                continue;
            },
            .decorate => if (inst.word(2) == no_contraction) continue,
            .function_call => if (positive_product != 0 and
                inst.bytes.len == 6 * 4 and inst.word(1) == float and inst.word(3) == positive_product)
            {
                // The product has a proven positive sign even when it
                // rounds to zero. Adding positive zero preserves its
                // exact value and its sign, without subsequent repair.
                try out.instruction(.fma_khr, &.{ float, inst.word(2), inst.word(4), inst.word(5), positive_zero });
                continue;
            },
            .fadd, .fsub, .fmul => {
                if (inst.word(1) != float) {
                    out.bytes.deinit(gpa);
                    return null;
                }
                const a = inst.word(3);
                const b = inst.word(4);
                const operands: [3]u32 = switch (op) {
                    .fadd => .{ one, a, b },
                    .fsub => .{ minus_one, b, a },
                    .fmul => .{ a, b, minus_zero },
                    else => unreachable,
                };
                try out.instruction(.fma_khr, &.{ float, inst.word(2), operands[0], operands[1], operands[2] });
                continue;
            },
            else => {},
        }
        try out.bytes.appendSlice(gpa, inst.bytes);
    }
    return try out.bytes.toOwnedSlice(gpa);
}
