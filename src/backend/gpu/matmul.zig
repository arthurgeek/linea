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
