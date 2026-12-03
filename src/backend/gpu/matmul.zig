//! Generate the strict matrix product shared by production and the hardware oracle.
const std = @import("std");
const arithmetic = @import("arithmetic.zig");

pub fn write(w: *std.Io.Writer, profile: arithmetic.Profile) !void {
    const Field = enum { value_type, initialize, step, store };
    const native = profile != .software;
    var parts = std.mem.splitScalar(u8, @embedFile("matmul.mlir"), '$');
    try w.writeAll(parts.first());
    while (parts.next()) |field| {
        switch (std.meta.stringToEnum(Field, field).?) {
            .value_type => try w.writeAll(if (native) "f32" else "i32"),
            .initialize => try w.writeAll(if (native)
                \\      %initial = spirv.Constant 0.0 : f32
                \\      spirv.Store "Function" %acc, %initial : f32
            else
                \\      spirv.Store "Function" %acc, %z : i32
            ),
            .step => if (native) {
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
                , .{ variant, arithmetic.Observation.none.suffix(), variant, arithmetic.Observation.none.suffix() });
            } else try w.writeAll(
                \\        %product = spirv.FunctionCall @linea_f32_mul(%a, %b) : (i32, i32) -> i32
                \\        %sum = spirv.FunctionCall @linea_f32_add(%old, %product) : (i32, i32) -> i32
            ),
            .store => try w.writeAll(if (native)
                \\      %nan = spirv.IsNan %answer : f32
                \\      %canonical = spirv.Constant 2143289344 : i32
                \\      %bits = spirv.Bitcast %answer : f32 to i32
                \\      %word = spirv.Select %nan, %canonical, %bits : i1, i32
                \\      spirv.Store "StorageBuffer" %cp, %word : i32
            else
                \\      spirv.Store "StorageBuffer" %cp, %answer : i32
            ),
        }
        try w.writeAll(parts.next().?);
    }
}

pub fn writeClassified(w: *std.Io.Writer) !void {
    try w.writeAll(@embedFile("matmul_classify.mlir"));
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
                .store => try w.print(
                    \\    %index{d} = spirv.IAdd %out_row{d}, %col{d} : i32
                    \\    %output{d} = spirv.AccessChain %out[%zero, %index{d}] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
                    \\    %value{d} = spirv.Load "Function" %acc{d} : f32
                    \\    %nan{d} = spirv.IsNan %value{d} : f32
                    \\    %bits{d} = spirv.Bitcast %value{d} : f32 to i32
                    \\    %word{d} = spirv.Select %nan{d}, %canonical, %bits{d} : i1, i32
                    \\    spirv.Store "StorageBuffer" %output{d}, %word{d} : i32
                    \\
                , .{ i, row, col, i, i, i, i, i, i, i, i, i, i, i, i, i }),
            }
        }
        try w.writeAll(parts.next().?);
    }
    try arithmetic.writeModes(w, .guarded, "linea_matmul_classify");
    try arithmetic.writeModes(w, .guarded, "linea_matmul_tiled");
}
