//! Shared scalar storage, push layout and launch templates for device kernels.
const std = @import("std");

pub const Word = enum {
    narrow,
    wide,
    float64,

    pub fn ty(self: Word) []const u8 {
        return switch (self) {
            .narrow => "i32",
            .wide => "i64",
            .float64 => "f64",
        };
    }

    fn push(self: Word) []const u8 {
        return switch (self) {
            .narrow => "i32 [0], i32 [4]",
            .wide => "i32 [0], i32 [4], i32 [8], i32 [12]",
            .float64 => "i32 [0], i32 [4], f64 [8]",
        };
    }

    pub fn bytes(self: Word) u8 {
        return if (self == .narrow) 4 else 8;
    }

    pub fn write(self: Word, w: *std.Io.Writer, source: []const u8) std.Io.Writer.Error!void {
        return Bindings.homogeneous(self).write(w, source);
    }

    fn writeOperand(self: Word, w: *std.Io.Writer, name: []const u8, indent: []const u8) std.Io.Writer.Error!void {
        if (self == .float64) {
            try w.print("{s}%seed_index = spirv.Constant 2 : i32\n", .{indent});
            try w.print("{s}%{s}p = spirv.AccessChain %pc[%seed_index] : !spirv.ptr<!spirv.struct<({s})>, PushConstant>, i32 -> !spirv.ptr<f64, PushConstant>\n", .{ indent, name, self.push() });
            try w.print("{s}%{s} = spirv.Load \"PushConstant\" %{s}p : f64", .{ indent, name, name });
            return;
        }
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

pub const Bindings = struct {
    input: Word,
    right: Word,
    output: Word,
    zip: enum { ordinary, uniform, uniform_pair, uniform_triple, rows, columns } = .ordinary,

    fn pushLayout(self: Bindings) []const u8 {
        return switch (self.zip) {
            .uniform, .uniform_pair => "i32 [0], i32 [4], i32 [8]",
            .uniform_triple => "i32 [0], i32 [4], i32 [8], i32 [12]",
            else => self.input.push(),
        };
    }

    fn zipUniformCount(self: Bindings) usize {
        return switch (self.zip) {
            .uniform => 1,
            .uniform_pair => 2,
            .uniform_triple => 3,
            else => 0,
        };
    }

    const uniform_names = [_][]const u8{ "scalar", "scalar_second", "scalar_third" };

    fn writeUniform(self: Bindings, w: *std.Io.Writer, name: []const u8, index: u8) !void {
        try w.print("      %{s}_index = spirv.Constant {d} : i32\n", .{ name, index });
        try w.print("      %{s}p = spirv.AccessChain %pc[%{s}_index] : !spirv.ptr<!spirv.struct<({s})>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>\n", .{ name, name, self.pushLayout() });
        try w.print("      %{s} = spirv.Load \"PushConstant\" %{s}p : i32\n", .{ name, name });
    }

    pub fn homogeneous(word: Word) Bindings {
        return .{ .input = word, .right = word, .output = word };
    }

    pub fn writeEntry(self: Bindings, gpa: std.mem.Allocator, w: *std.Io.Writer, source: []const u8, symbol: []const u8, width: []const u8) !void {
        const named = try std.mem.replaceOwned(u8, gpa, source, "@ENTRY", symbol);
        defer gpa.free(named);
        const sized = try std.mem.replaceOwned(u8, gpa, named, "@LOCAL_WIDTH", width);
        defer gpa.free(sized);
        try self.write(w, sized);
    }

    pub fn write(self: Bindings, w: *std.Io.Writer, source: []const u8) std.Io.Writer.Error!void {
        const Field = enum { word, stride, input_word, input_stride, right_word, right_stride, output_word, output_stride, binary_push, initial_load, uniform_load, zip_index, zip_left, zip_load, zip_argument, zip_type, zero_definition, zero_word, result_push, result_initial, result_zero_definition, result_zero_word };
        var rest = source;
        while (std.mem.indexOf(u8, rest, "[[")) |start| {
            try w.writeAll(rest[0..start]);
            const after_start = rest[start + 2 ..];
            const end = std.mem.indexOf(u8, after_start, "]]").?;
            switch (std.meta.stringToEnum(Field, after_start[0..end]).?) {
                .word, .input_word => try w.writeAll(self.input.ty()),
                .stride, .input_stride => try w.print("{d}", .{self.input.bytes()}),
                .right_word => try w.writeAll(self.right.ty()),
                .right_stride => try w.print("{d}", .{self.right.bytes()}),
                .output_word => try w.writeAll(self.output.ty()),
                .output_stride => try w.print("{d}", .{self.output.bytes()}),
                .binary_push => try w.writeAll(self.pushLayout()),
                .result_push => try w.writeAll(self.output.push()),
                .result_initial => try self.output.writeOperand(w, "initial", "    "),
                .result_zero_definition => switch (self.output) {
                    .narrow => {},
                    .wide => try w.writeAll("    %z_word = spirv.Constant 0 : i64\n"),
                    .float64 => try w.writeAll("    %z_word = spirv.Constant 0.0 : f64\n"),
                },
                .result_zero_word => try w.writeAll(if (self.output == .narrow) "z" else "z_word"),
                .initial_load => try self.input.writeOperand(w, "initial", "    "),
                .uniform_load => if (self.zip == .uniform) {
                    try self.writeUniform(w, "argument", 1);
                    try self.writeUniform(w, "scalar", 2);
                } else try self.input.writeOperand(w, "argument", "      "),
                .zip_index => if (self.zip == .rows or self.zip == .columns) {
                    try w.writeAll("      %one = spirv.Constant 1 : i32\n");
                    try w.print("      %wp = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<({s})>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>\n", .{self.input.push()});
                    try w.writeAll("      %width = spirv.Load \"PushConstant\" %wp : i32\n");
                    try w.writeAll(if (self.zip == .rows) "      %row = spirv.UDiv %i, %width : i32\n" else "      %column = spirv.UMod %i, %width : i32\n");
                },
                .zip_left => try w.writeAll(switch (self.zip) {
                    .rows => "%row",
                    .columns => "%column",
                    else => "%i",
                }),
                .zip_load => for (uniform_names[0..self.zipUniformCount()], 1..) |name, index| try self.writeUniform(w, name, @intCast(index)),
                .zip_argument => for (uniform_names[0..self.zipUniformCount()]) |name| try w.print(", %{s}", .{name}),
                .zip_type => for (0..self.zipUniformCount()) |_| try w.writeAll(", i32"),
                .zero_definition => if (self.input == .wide) try w.writeAll("    %z_word = spirv.Constant 0 : i64\n"),
                .zero_word => try w.writeAll(if (self.input == .wide) "z_word" else "z"),
            }
            rest = after_start[end + 2 ..];
        }
        try w.writeAll(rest);
    }
};
