//! Generate the strict matrix product shared by production and the hardware oracle.
const std = @import("std");
const arithmetic = @import("arithmetic.zig");
const Word = @import("templates.zig").Word;
const Bindings = @import("templates.zig").Bindings;

pub fn write(w: *std.Io.Writer, profile: arithmetic.Profile) !void {
    return writeFor(w, profile, .narrow);
}

pub fn writeFor(w: *std.Io.Writer, profile: arithmetic.Profile, word: Word) !void {
    return writeProduct(w, profile, Bindings.homogeneous(word), null, false);
}

pub fn writeEpilogue(w: *std.Io.Writer, profile: arithmetic.Profile, bindings: Bindings, entry: []const u8) !void {
    return writeProduct(w, profile, bindings, entry, false);
}

pub fn writeBatched(w: *std.Io.Writer, profile: arithmetic.Profile, word: Word) !void {
    return writeProduct(w, profile, Bindings.homogeneous(word), null, true);
}

fn writeProduct(w: *std.Io.Writer, profile: arithmetic.Profile, bindings: Bindings, epilogue: ?[]const u8, batched: bool) !void {
    const Field = enum { entry, value_type, initialize, right_base, right_index, step, store };
    const wide = bindings.input != .narrow;
    const native = profile != .software or wide;
    const float_type = if (wide) "f64" else "f32";
    var parts = std.mem.splitScalar(u8, @embedFile("matmul.mlir"), '$');
    try bindings.write(w, parts.first());
    while (parts.next()) |field| {
        switch (std.meta.stringToEnum(Field, field).?) {
            .entry => try w.writeAll(if (batched) "linea_batched_matmul" else "linea_matmul"),
            .right_base => if (batched) try w.writeAll(
                \\      %rows_pointer = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
                \\      %rows = spirv.Load "PushConstant" %rows_pointer : i32
                \\      %batch = spirv.UDiv %row, %rows : i32
                \\      %right_size = spirv.IMul %inner, %columns : i32
                \\      %right_base = spirv.IMul %batch, %right_size : i32
                \\
            ),
            .right_index => if (batched) try w.writeAll(
                \\        %relative = spirv.IAdd %bbase, %column : i32
                \\        %bi = spirv.IAdd %right_base, %relative : i32
                \\
            ) else try w.writeAll("        %bi = spirv.IAdd %bbase, %column : i32\n"),
            .value_type => try w.writeAll(if (native) float_type else "i32"),
            .initialize => if (native) try w.print(
                \\      %initial = spirv.Constant 0.0 : {0s}
                \\      spirv.Store "Function" %acc, %initial : {0s}
            , .{float_type}) else try w.writeAll(
                \\      spirv.Store "Function" %acc, %z : i32
            ),
            .step => if (wide) {
                const bits = bindings.input == .wide;
                if (bits) try w.writeAll(
                    \\        %x = spirv.Bitcast %a : i64 to f64
                    \\        %y = spirv.Bitcast %b : i64 to f64
                    \\
                );
                try w.print(
                    \\        %product = spirv.FMul %{s}, %{s} {{no_contraction}} : f64
                    \\        %sum = spirv.FAdd %old, %product {{no_contraction}} : f64
                , .{ if (bits) "x" else "a", if (bits) "y" else "b" });
            } else if (native) {
                // The accumulator starts at +0. Under nearest-even,
                // binary32 addition can produce -0 only from two -0s.
                // Any nonzero exact sum is at least one subnormal unit.
                // The product's zero sign therefore cannot affect the sum.
                const variant = if (profile == .guarded) "guarded" else "native";
                try w.print(
                    \\        %x = spirv.Bitcast %a : i32 to f32
                    \\        %y = spirv.Bitcast %b : i32 to f32
                    \\        %product = spirv.FunctionCall @linea_{s}_f32_mul{s}(%x, %y) : (f32, f32) -> f32
                    \\        %sum = spirv.FunctionCall @linea_{s}_f32_add{s}(%old, %product) : (f32, f32) -> f32
                , .{ variant, arithmetic.observationSuffix(.none), variant, arithmetic.observationSuffix(.none) });
            } else try w.writeAll(
                \\        %product = spirv.FunctionCall @linea_f32_mul(%a, %b) : (i32, i32) -> i32
                \\        %sum = spirv.FunctionCall @linea_f32_add(%old, %product) : (i32, i32) -> i32
            ),
            .store => {
                if (native) {
                    const bit_word = if (wide) "i64" else "i32";
                    try w.print("      %nan = spirv.IsNan %answer : {s}\n", .{float_type});
                    if (bindings.input == .float64) {
                        try w.writeAll(
                            \\      %canonical = spirv.Constant 0x7FF8000000000000 : f64
                            \\      %word = spirv.Select %nan, %canonical, %answer : i1, f64
                            \\
                        );
                    } else try w.print(
                        \\      %canonical = spirv.Constant {1d} : {2s}
                        \\      %bits = spirv.Bitcast %answer : {0s} to {2s}
                        \\      %word = spirv.Select %nan, %canonical, %bits : i1, {2s}
                        \\
                    , .{ float_type, if (wide) @as(u64, 0x7ff8000000000000) else 0x7fc00000, bit_word });
                }
                const value = if (native) "%word" else "%answer";
                if (epilogue) |entry| {
                    try w.print("      %mapped = func.call {s}({s}) : ({s}) -> {s}\n", .{ entry, value, bindings.input.ty(), bindings.output.ty() });
                }
                try w.print("      spirv.Store \"StorageBuffer\" %cp, {s} : {s}", .{ if (epilogue != null) "%mapped" else value, bindings.output.ty() });
            },
        }
        try bindings.write(w, parts.next().?);
    }
}

/// The binary32 encoding of the least nonzero magnitude admitted by the
/// matrix classifier. The runtime receives it as calibration metadata.
pub const classification_minimum: u32 = 0x26800000;

pub fn writeClassified(w: *std.Io.Writer, epilogue: ?[]const u8) !void {
    const classify = @embedFile("matmul_classify.mlir");
    const marker = "$minimum_minus_one";
    const split = comptime std.mem.indexOf(u8, classify, marker) orelse @compileError("matrix classifier has no magnitude placeholder");
    try w.writeAll(classify[0..split]);
    try w.print("{d}", .{classification_minimum - 1});
    try w.writeAll(classify[split + marker.len ..]);
    const Field = enum { variables, initialize, step, store };
    var parts = std.mem.splitScalar(u8, @embedFile("matmul_tiled.mlir"), '$');
    try w.writeAll(parts.first());
    while (parts.next()) |field| {
        const section = std.meta.stringToEnum(Field, field).?;
        for (0..4) |i| {
            const row = i / 2;
            const col = i % 2;
            switch (section) {
                .variables => try w.print("  %acc{d} = spirv.Variable : !spirv.ptr<f32, Function>\n", .{i}),
                .initialize => try w.print("    spirv.Store \"Function\" %acc{d}, %initial : f32\n", .{i}),
                .step => try w.print(
                    \\      %old{d} = spirv.Load "Function" %acc{d} : f32
                    \\      %product{d} = spirv.FunctionCall @linea_native_f32_mul_unobserved(%a{d}, %b{d}) : (f32, f32) -> f32
                    \\      %sum{d} = spirv.FunctionCall @linea_native_f32_add_unobserved(%old{d}, %product{d}) : (f32, f32) -> f32
                    \\      spirv.Store "Function" %acc{d}, %sum{d} : f32
                    \\
                , .{ i, i, i, row, col, i, i, i, i, i }),
                .store => {
                    try w.print(
                        \\    %index{d} = spirv.IAdd %out_row{d}, %col{d} : i32
                        \\    %output{d} = spirv.AccessChain %out[%zero, %index{d}] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
                        \\    %value{d} = spirv.Load "Function" %acc{d} : f32
                        \\    %nan{d} = spirv.IsNan %value{d} : f32
                        \\    %bits{d} = spirv.Bitcast %value{d} : f32 to i32
                        \\    %word{d} = spirv.Select %nan{d}, %canonical, %bits{d} : i1, i32
                        \\
                    , .{ i, row, col, i, i, i, i, i, i, i, i, i, i, i });
                    if (epilogue) |entry|
                        try w.print("    %mapped{d} = func.call {s}(%word{d}) : (i32) -> i32\n", .{ i, entry, i });
                    try w.print("    spirv.Store \"StorageBuffer\" %output{d}, %{s}{d} : i32\n", .{ i, if (epilogue == null) "word" else "mapped", i });
                },
            }
        }
        try w.writeAll(parts.next().?);
    }
    try arithmetic.writeModes(w, .guarded, "linea_matmul_classify");
    try arithmetic.writeModes(w, .guarded, "linea_matmul_tiled");
}
