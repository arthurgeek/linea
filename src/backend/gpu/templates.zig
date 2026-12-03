//! Shared scalar storage, push layout and launch templates for device kernels.
const std = @import("std");

pub const Word = enum {
    narrow,
    wide,

    pub fn ty(self: Word) []const u8 {
        return if (self == .wide) "i64" else "i32";
    }

    fn push(self: Word) []const u8 {
        return if (self == .wide) "i32 [0], i32 [4], i32 [8], i32 [12]" else "i32 [0], i32 [4]";
    }

    pub fn write(self: Word, w: *std.Io.Writer, source: []const u8) std.Io.Writer.Error!void {
        const Field = enum { word, stride, binary_push, initial_load, uniform_load, zero_definition, zero_word };
        var rest = source;
        while (std.mem.indexOf(u8, rest, "[[")) |start| {
            try w.writeAll(rest[0..start]);
            const after_start = rest[start + 2 ..];
            const end = std.mem.indexOf(u8, after_start, "]]").?;
            switch (std.meta.stringToEnum(Field, after_start[0..end]).?) {
                .word => try w.writeAll(self.ty()),
                .stride => try w.writeAll(if (self == .wide) "8" else "4"),
                .binary_push => try w.writeAll(self.push()),
                .initial_load => try self.writeOperand(w, "initial", "    "),
                .uniform_load => try self.writeOperand(w, "argument", "      "),
                .zero_definition => if (self == .wide) try w.writeAll("    %z_word = spirv.Constant 0 : i64\n"),
                .zero_word => try w.writeAll(if (self == .wide) "z_word" else "z"),
            }
            rest = after_start[end + 2 ..];
        }
        try w.writeAll(rest);
    }

    fn writeOperand(self: Word, w: *std.Io.Writer, name: []const u8, indent: []const u8) std.Io.Writer.Error!void {
        const pointer = "!spirv.ptr<!spirv.struct<({s})>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>";
        if (self == .narrow) {
            try w.print("{s}%{s}p = spirv.AccessChain %pc[%one] : " ++ pointer ++ "\n", .{ indent, name, self.push() });
            try w.print("{s}%{s} = spirv.Load \"PushConstant\" %{s}p : i32", .{ indent, name, name });
            return;
        }

        // The runtime passes low and high UInt32 fields. Reconstruct the
        // bits numerically so push layout is independent of host byte order.
        try w.print("{s}%seed_shift = spirv.Constant 32 : i32\n", .{indent});
        for ([_][]const u8{ "lo", "hi" }, 2..) |part, index| {
            try w.print("{s}%seed_{s}_index = spirv.Constant {d} : i32\n", .{ indent, part, index });
            try w.print("{s}%seed_{s}_ptr = spirv.AccessChain %pc[%seed_{s}_index] : " ++ pointer ++ "\n", .{ indent, part, part, self.push() });
            try w.print("{s}%seed_{s}_word = spirv.Load \"PushConstant\" %seed_{s}_ptr : i32\n", .{ indent, part, part });
            try w.print("{s}%seed_{s} = spirv.UConvert %seed_{s}_word : i32 to i64\n", .{ indent, part, part });
        }
        try w.print("{s}%seed_high = spirv.ShiftLeftLogical %seed_hi, %seed_shift : i64, i32\n", .{indent});
        try w.print("{s}%{s} = spirv.BitwiseOr %seed_lo, %seed_high : i64", .{ indent, name });
    }
};
