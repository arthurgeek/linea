//! Generate the strict matrix product shared by production and the hardware oracle.
const std = @import("std");
const arithmetic = @import("arithmetic.zig");
const Word = @import("templates.zig").Word;
const Bindings = @import("templates.zig").Bindings;

pub fn write(w: *std.Io.Writer, profile: arithmetic.Profile) !void {
    return writeFor(w, profile, .narrow);
}

pub fn writeFor(w: *std.Io.Writer, profile: arithmetic.Profile, word: Word) !void {
    return writeProduct(w, profile, Bindings.homogeneous(word), null, false, .ordinary, false);
}

pub fn writeEpilogue(w: *std.Io.Writer, profile: arithmetic.Profile, bindings: Bindings, entry: []const u8) !void {
    return writeProduct(w, profile, bindings, entry, false, .ordinary, false);
}

pub fn writeBatched(w: *std.Io.Writer, profile: arithmetic.Profile, word: Word) !void {
    return writeProduct(w, profile, Bindings.homogeneous(word), null, true, .ordinary, false);
}

/// The left storage is followed by one seed word per output cell.
pub fn writeSeededBatched(w: *std.Io.Writer, profile: arithmetic.Profile) !void {
    try writeProduct(w, profile, Bindings.homogeneous(.narrow), null, true, .ordinary, true);
    try arithmetic.writeModes(w, profile, "linea_batched_matmul_seeded");
}

const Layout = enum {
    ordinary,
    right,
    left,
    both,

    fn leftTransposed(self: Layout) bool {
        return self == .left or self == .both;
    }

    fn rightTransposed(self: Layout) bool {
        return self == .right or self == .both;
    }

    fn suffix(self: Layout) []const u8 {
        return switch (self) {
            .ordinary => "",
            .right => "_rhs_transposed",
            .left => "_lhs_transposed",
            .both => "_both_transposed",
        };
    }

    fn entry(self: Layout) []const u8 {
        return switch (self) {
            .ordinary => "linea_batched_matmul",
            .right => "linea_batched_matmul_rhs_transposed",
            .left => "linea_batched_matmul_lhs_transposed",
            .both => "linea_batched_matmul_both_transposed",
        };
    }
};

fn writeProduct(w: *std.Io.Writer, profile: arithmetic.Profile, bindings: Bindings, epilogue: ?[]const u8, batched: bool, layout: Layout, seeded: bool) !void {
    const Field = enum { entry, value_type, initialize, right_base, left_index, right_index, step, store };
    const wide = bindings.input != .narrow;
    // Seeded narrow kernels use exact word adapters, including inspected
    // modules where only those helpers are imported.
    const native = !seeded and (profile != .software or wide);
    const float_type = if (wide) "f64" else "f32";
    var parts = std.mem.splitScalar(u8, @embedFile("matmul.mlir"), '$');
    try bindings.write(w, parts.first());
    while (parts.next()) |field| {
        switch (std.meta.stringToEnum(Field, field).?) {
            .entry => try w.writeAll(if (seeded) "linea_batched_matmul_seeded" else if (batched) layout.entry() else "linea_matmul"),
            .right_base => if (batched) try w.writeAll(
                \\      %rows_pointer = spirv.AccessChain %pc[%one] : !spirv.ptr<!spirv.struct<(i32 [0], i32 [4], i32 [8], i32 [12])>, PushConstant>, i32 -> !spirv.ptr<i32, PushConstant>
                \\      %rows = spirv.Load "PushConstant" %rows_pointer : i32
                \\      %batch = spirv.UDiv %row, %rows : i32
                \\      %right_size = spirv.IMul %inner, %columns : i32
                \\      %right_base = spirv.IMul %batch, %right_size : i32
                \\
            ),
            .left_index => {
                if (layout.leftTransposed()) {
                    try w.writeAll("        %left_size = spirv.IMul %rows, %inner : i32\n        %left_base = spirv.IMul %batch, %left_size : i32\n        %local_row = spirv.UMod %row, %rows : i32\n        %left_relative = spirv.IMul %k, %rows : i32\n        %left_word = spirv.IAdd %left_relative, %local_row : i32\n        %ai = spirv.IAdd %left_base, %left_word : i32\n");
                } else try w.writeAll("        %ai = spirv.IAdd %base, %k : i32\n");
            },
            .right_index => {
                if (layout.rightTransposed()) {
                    try w.writeAll("        %bbase = spirv.IMul %column, %inner : i32\n        %relative = spirv.IAdd %bbase, %k : i32\n        %bi = spirv.IAdd %right_base, %relative : i32\n");
                } else {
                    try w.writeAll("        %bbase = spirv.IMul %k, %columns : i32\n");
                    if (batched) {
                        try w.writeAll("        %relative = spirv.IAdd %bbase, %column : i32\n        %bi = spirv.IAdd %right_base, %relative : i32\n");
                    } else try w.writeAll("        %bi = spirv.IAdd %bbase, %column : i32\n");
                }
            },
            .value_type => try w.writeAll(if (native) float_type else "i32"),
            .initialize => if (seeded) {
                // The runtime has proved n/columns*inner + n fits i32.
                // Every invocation reads its own immutable seed word.
                try w.writeAll(
                    \\      %left_rows = spirv.UDiv %n, %columns : i32
                    \\      %left_count = spirv.IMul %left_rows, %inner : i32
                    \\      %seed_at = spirv.IAdd %left_count, %i : i32
                    \\      %seed_pointer = spirv.AccessChain %in[%z, %seed_at] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
                    \\      %seed_word = spirv.Load "StorageBuffer" %seed_pointer : i32
                    \\
                );
                try w.writeAll(
                    \\      spirv.Store "Function" %acc, %seed_word : i32
                );
            } else if (native) try w.print(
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
                // Ordinary products start at +0, so a zero product's sign
                // cannot affect a zero sum.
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

/// ADR 0364's sufficient finite Float32 admission envelope. Keep the
/// ordinary classifier's exact path separate, so strict products pay no
/// additional tests when accelerated execution is available.
pub const accelerated_minimum: u32 = 0x00800000;
pub const accelerated_maximum: u32 = 0x53800000;

pub const native_packed_classifier = std.fmt.comptimePrint(
    "#define LINEA_ADMISSION_MIN {d}u\n#define LINEA_ADMISSION_MAX {d}u\n",
    .{ accelerated_minimum, accelerated_maximum },
) ++ @embedFile("matmul_classify_packed.metal");

pub const native_rows_entry = "linea_matmul_rows";
pub const native_rows_source = std.fmt.comptimePrint(
    "#define LINEA_ADMISSION_MIN {d}u\n#define LINEA_ADMISSION_MAX {d}u\n",
    .{ accelerated_minimum, accelerated_maximum },
) ++ @embedFile("matmul_rows.metal");

/// Use the checked software translation for the ordered fallback, including
/// exceptional values. No variant is emitted for an unrecognized prefix.
pub fn nativeRows(gpa: std.mem.Allocator, software: []const u8) !?[]u8 {
    const begin = std.mem.indexOf(u8, software, "kernel void linea_batched_matmul_rhs_transposed(") orelse return null;
    const prefix = software[0..begin];
    if (std.mem.indexOf(u8, prefix, "linea_f32_add(") == null or
        std.mem.indexOf(u8, prefix, "linea_f32_mul(") == null) return null;
    return try std.mem.concat(gpa, u8, &.{ prefix, native_rows_source });
}

test "native row products require both ordered software helpers" {
    const t = std.testing;
    const launch = "kernel void linea_batched_matmul_rhs_transposed() {}";
    const add = "uint linea_f32_add(uint x, uint y) { return x + y; }\n";
    const mul = "uint linea_f32_mul(uint x, uint y) { return x * y; }\n";
    try t.expectEqual(null, try nativeRows(t.allocator, add ++ launch));
    try t.expectEqual(null, try nativeRows(t.allocator, mul ++ launch));
    const rows = (try nativeRows(t.allocator, add ++ mul ++ launch)).?;
    defer t.allocator.free(rows);
    try t.expect(std.mem.startsWith(u8, rows, add ++ mul));
    try t.expect(std.mem.indexOf(u8, rows, "kernel void " ++ native_rows_entry ++ "(") != null);
}

fn writeClassifier(w: *std.Io.Writer, accelerated: bool) !void {
    const Field = enum { suffix, admission };
    var parts = std.mem.splitScalar(u8, @embedFile("matmul_classify.mlir"), '$');
    try w.writeAll(parts.first());
    while (parts.next()) |field| {
        switch (std.meta.stringToEnum(Field, field).?) {
            .suffix => if (accelerated) try w.writeAll("_accelerated"),
            .admission => if (accelerated) try w.print(
                \\  %zero = spirv.Constant 0 : i32
                \\  %low = spirv.Constant {d} : i32
                \\  %high = spirv.Constant {d} : i32
                \\  %enough = spirv.UGreaterThanEqual %magnitude, %low : i32
                \\  %bounded = spirv.ULessThanEqual %magnitude, %high : i32
                \\  %admissible = spirv.LogicalAnd %enough, %bounded : i1
                \\  %empty = spirv.IEqual %magnitude, %zero : i32
                \\  %ok = spirv.LogicalOr %admissible, %empty : i1
                \\
            , .{ accelerated_minimum, accelerated_maximum }) else try w.print(
                \\  %one = spirv.Constant 1 : i32
                \\  %threshold = spirv.Constant {d} : i32
                \\  %below = spirv.ISub %magnitude, %one : i32
                \\  %ok = spirv.UGreaterThanEqual %below, %threshold : i32
                \\
            , .{classification_minimum - 1}),
        }
        try w.writeAll(parts.next().?);
    }
}

test "accelerated classifier guards the finite matrix envelope independently" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeClassifier(&output.writer, false);
    try writeClassifier(&output.writer, true);
    const shader = output.written();
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_matmul_classify_accelerated") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "%low = spirv.Constant 8388608 : i32") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "%bounded = spirv.ULessThanEqual") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "%below = spirv.ISub") != null);
    try std.testing.expect(std.mem.startsWith(u8, native_packed_classifier, "#define LINEA_ADMISSION_MIN 8388608u\n#define LINEA_ADMISSION_MAX 1400897536u\n"));
}

pub fn writeClassified(w: *std.Io.Writer, epilogue: ?[]const u8) !void {
    try writeClassifier(w, false);
    if (epilogue == null) try writeClassifier(w, true);
    try writeTiled(w, epilogue, @embedFile("matmul_tiled.mlir"), .{ .rows = 2, .columns = 2, .lane_rows = 8, .lane_columns = 8 }, .ordinary);
    try writeTiled(w, epilogue, @embedFile("matmul_cooperative.mlir"), .{ .rows = 4, .columns = 4, .lane_rows = 8, .lane_columns = 8 }, .ordinary);
    try writeTiled(w, epilogue, @embedFile("matmul_cooperative.mlir"), .{ .rows = 4, .columns = 8, .lane_rows = 16, .lane_columns = 8 }, .ordinary);
    try arithmetic.writeModes(w, .guarded, "linea_matmul_classify");
    if (epilogue == null) try arithmetic.writeModes(w, .guarded, "linea_matmul_classify_accelerated");
    try arithmetic.writeModes(w, .guarded, "linea_matmul_tiled");
    try arithmetic.writeModes(w, .guarded, "linea_matmul_tiled32");
    try arithmetic.writeModes(w, .guarded, "linea_matmul_tiled64");
}

fn tiledEntry(extent: usize, layout: Layout) []const u8 {
    return switch (extent) {
        16 => switch (layout) {
            .ordinary => "linea_matmul_tiled",
            .right => "linea_matmul_tiled_rhs_transposed",
            .left => "linea_matmul_tiled_lhs_transposed",
            .both => "linea_matmul_tiled_both_transposed",
        },
        32 => switch (layout) {
            .ordinary => "linea_matmul_tiled32",
            .right => "linea_matmul_tiled32_rhs_transposed",
            .left => "linea_matmul_tiled32_lhs_transposed",
            .both => "linea_matmul_tiled32_both_transposed",
        },
        64 => switch (layout) {
            .ordinary => "linea_matmul_tiled64",
            .right => "linea_matmul_tiled64_rhs_transposed",
            .left => "linea_matmul_tiled64_lhs_transposed",
            .both => "linea_matmul_tiled64_both_transposed",
        },
        else => unreachable,
    };
}

test "matrix layouts select both transposed operand indices" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeTransposed(&output.writer, .guarded);
    const shader = output.written();
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_batched_matmul_lhs_transposed") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_batched_matmul_both_transposed") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "%left_relative = spirv.IMul %k, %rows : i32") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_matmul_tiled32_lhs_transposed") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_matmul_tiled64_both_transposed") != null);
}

pub fn writeTransposed(w: *std.Io.Writer, profile: arithmetic.Profile) !void {
    for ([_]Layout{ .right, .left, .both }) |layout| {
        try writeProduct(w, profile, Bindings.homogeneous(.narrow), null, true, layout, false);
        if (profile != .software) try arithmetic.writeModes(w, profile, layout.entry());
        if (profile != .guarded) continue;
        try writeTiled(w, null, @embedFile("matmul_tiled.mlir"), .{ .rows = 2, .columns = 2, .lane_rows = 8, .lane_columns = 8 }, layout);
        try writeTiled(w, null, @embedFile("matmul_cooperative.mlir"), .{ .rows = 4, .columns = 4, .lane_rows = 8, .lane_columns = 8 }, layout);
        try writeTiled(w, null, @embedFile("matmul_cooperative.mlir"), .{ .rows = 4, .columns = 8, .lane_rows = 16, .lane_columns = 8 }, layout);
        for ([_]usize{ 16, 32, 64 }) |extent| try arithmetic.writeModes(w, .guarded, tiledEntry(extent, layout));
    }
}

fn writeLeftIndices(w: *std.Io.Writer, cooperative: bool, transposed: bool) !void {
    if (cooperative) {
        if (transposed) {
            try w.writeAll("          %left_size = spirv.IMul %rows, %inner : i32\n          %left_base = spirv.IMul %batch, %left_size : i32\n          %local_base = spirv.UMod %row_base, %rows : i32\n          %arow = spirv.IAdd %local_base, %ar : i32\n          %ak = spirv.IAdd %base, %ac : i32\n          %aoffset = spirv.IMul %ak, %rows : i32\n          %arelative = spirv.IAdd %aoffset, %arow : i32\n          %ai = spirv.IAdd %left_base, %arelative : i32\n");
        } else try w.writeAll("          %arow = spirv.IAdd %row_base, %ar : i32\n          %aoffset = spirv.IMul %arow, %inner : i32\n          %ak = spirv.IAdd %base, %ac : i32\n          %ai = spirv.IAdd %aoffset, %ak : i32\n");
    } else if (transposed) {
        try w.writeAll("      %left_size = spirv.IMul %rows, %inner : i32\n      %left_base = spirv.IMul %batch, %left_size : i32\n      %local_row0 = spirv.UMod %row0, %rows : i32\n      %local_row1 = spirv.UMod %row1, %rows : i32\n      %left_offset = spirv.IMul %k, %rows : i32\n      %left_k = spirv.IAdd %left_base, %left_offset : i32\n      %ak0 = spirv.IAdd %left_k, %local_row0 : i32\n      %ak1 = spirv.IAdd %left_k, %local_row1 : i32\n");
    } else try w.writeAll("      %ak0 = spirv.IAdd %left0, %k : i32\n      %ak1 = spirv.IAdd %left1, %k : i32\n");
}

fn writeRightIndices(w: *std.Io.Writer, cooperative: bool, right_transposed: bool) !void {
    if (cooperative) {
        try w.writeAll("          %bcol = spirv.IAdd %col_base, %bc : i32\n");
        if (right_transposed) {
            try w.writeAll("          %boffset_relative = spirv.IMul %bcol, %inner : i32\n          %brelative = spirv.IAdd %boffset_relative, %bk : i32\n");
        } else {
            try w.writeAll("          %boffset_relative = spirv.IMul %bk, %columns : i32\n          %brelative = spirv.IAdd %boffset_relative, %bcol : i32\n");
        }
        try w.writeAll("          %bi = spirv.IAdd %right_base, %brelative : i32\n");
    } else if (right_transposed) {
        try w.writeAll("      %bcol0 = spirv.IMul %col0, %inner : i32\n      %bcol1 = spirv.IMul %col1, %inner : i32\n      %bk = spirv.IAdd %right_base, %k : i32\n      %bk0 = spirv.IAdd %bk, %bcol0 : i32\n      %bk1 = spirv.IAdd %bk, %bcol1 : i32\n");
    } else {
        try w.writeAll("      %bk_relative = spirv.IMul %k, %columns : i32\n      %bk = spirv.IAdd %right_base, %bk_relative : i32\n      %bk0 = spirv.IAdd %bk, %col0 : i32\n      %bk1 = spirv.IAdd %bk, %col1 : i32\n");
    }
}

const Tile = struct {
    rows: usize,
    columns: usize,
    lane_rows: usize,
    lane_columns: usize,

    fn extent(self: Tile) usize {
        std.debug.assert(self.rows * self.lane_rows == self.columns * self.lane_columns);
        return self.rows * self.lane_rows;
    }
};

fn writeTiled(w: *std.Io.Writer, epilogue: ?[]const u8, template: []const u8, tile: Tile, layout: Layout) !void {
    const Field = enum { entry, layout_suffix, left_indices, right_indices, left_load_coordinates, right_load_coordinates, extent, words, lanes, cells, lane_columns, variables, initialize, coordinates, operands, step, output_rows, store };
    const words = tile.extent() * 16;
    var parts = std.mem.splitScalar(u8, template, '$');
    try w.writeAll(parts.first());
    while (parts.next()) |field| {
        const section = std.meta.stringToEnum(Field, field).?;
        switch (section) {
            .entry => try w.writeAll(tiledEntry(tile.extent(), layout)),
            .layout_suffix => try w.writeAll(layout.suffix()),
            .left_indices => try writeLeftIndices(w, tile.extent() != 16, layout.leftTransposed()),
            .right_indices => try writeRightIndices(w, tile.extent() != 16, layout.rightTransposed()),
            .left_load_coordinates => {
                if (layout.leftTransposed()) {
                    try w.writeAll("        %ar = spirv.UMod %item, %tile_extent : i32\n        %ac = spirv.UDiv %item, %tile_extent : i32\n        %left_row = spirv.IMul %ar, %sixteen : i32\n        %left_index = spirv.IAdd %left_row, %ac : i32\n");
                } else try w.writeAll("        %ar = spirv.UDiv %item, %sixteen : i32\n        %ac = spirv.UMod %item, %sixteen : i32\n");
                try w.print("        %left_slot = spirv.AccessChain %shared_left[%{s}] : !spirv.ptr<!spirv.array<{d} x f32>, Workgroup>, i32 -> !spirv.ptr<f32, Workgroup>\n", .{ if (layout.leftTransposed()) "left_index" else "item", words });
            },
            .right_load_coordinates => {
                if (layout.rightTransposed()) {
                    // The physical RHS stores complete contraction rows.
                    // Read k contiguously and transpose into shared memory.
                    try w.writeAll("        %br = spirv.UMod %item, %sixteen : i32\n        %bc = spirv.UDiv %item, %sixteen : i32\n        %right_row = spirv.IMul %br, %tile_extent : i32\n        %right_index = spirv.IAdd %right_row, %bc : i32\n");
                } else {
                    try w.writeAll("        %br = spirv.UDiv %item, %tile_extent : i32\n        %bc = spirv.UMod %item, %tile_extent : i32\n");
                }
                try w.print("        %right_slot = spirv.AccessChain %shared_right[%{s}] : !spirv.ptr<!spirv.array<{d} x f32>, Workgroup>, i32 -> !spirv.ptr<f32, Workgroup>\n", .{ if (layout.rightTransposed()) "right_index" else "item", words });
            },
            .extent => try w.print("{d}", .{tile.extent()}),
            .words => try w.print("{d}", .{words}),
            .lanes => try w.print("{d}", .{tile.lane_rows * tile.lane_columns}),
            .cells => try w.print("{d}", .{tile.rows * tile.columns}),
            .lane_columns => try w.print("{d}", .{tile.lane_columns}),
            .coordinates => {
                for (0..tile.rows) |i| try w.print(
                    \\    %row_offset{0d} = spirv.Constant {1d} : i32
                    \\    %local_row{0d} = spirv.IAdd %lane_row, %row_offset{0d} : i32
                    \\    %row{0d} = spirv.IAdd %row_base, %local_row{0d} : i32
                    \\
                , .{ i, i * tile.lane_rows });
                for (0..tile.columns) |i| try w.print(
                    \\    %col_offset{0d} = spirv.Constant {1d} : i32
                    \\    %local_col{0d} = spirv.IAdd %lane_col, %col_offset{0d} : i32
                    \\    %col{0d} = spirv.IAdd %col_base, %local_col{0d} : i32
                    \\
                , .{ i, i * tile.lane_columns });
            },
            .operands => {
                try w.writeAll("        %right_row = spirv.IMul %k, %tile_extent : i32\n");
                for (0..tile.rows) |i| try w.print(
                    \\        %left_row{0d} = spirv.IMul %local_row{0d}, %sixteen : i32
                    \\        %left_index{0d} = spirv.IAdd %left_row{0d}, %k : i32
                    \\        %left_operand{0d} = spirv.AccessChain %shared_left[%left_index{0d}] : !spirv.ptr<!spirv.array<{1d} x f32>, Workgroup>, i32 -> !spirv.ptr<f32, Workgroup>
                    \\        %a{0d} = spirv.Load "Workgroup" %left_operand{0d} : f32
                    \\
                , .{ i, words });
                for (0..tile.columns) |i| try w.print(
                    \\        %right_index{0d} = spirv.IAdd %right_row, %local_col{0d} : i32
                    \\        %right_operand{0d} = spirv.AccessChain %shared_right[%right_index{0d}] : !spirv.ptr<!spirv.array<{1d} x f32>, Workgroup>, i32 -> !spirv.ptr<f32, Workgroup>
                    \\        %b{0d} = spirv.Load "Workgroup" %right_operand{0d} : f32
                    \\
                , .{ i, words });
            },
            else => {},
        }
        const count = switch (section) {
            .variables, .initialize, .step, .store => tile.rows * tile.columns,
            .output_rows => tile.rows,
            else => 0,
        };
        for (0..count) |i| {
            const row = i / tile.columns;
            const col = i % tile.columns;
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
                .output_rows => try w.print("    %out_row{0d} = spirv.IMul %row{0d}, %columns : i32\n", .{i}),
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
                else => unreachable,
            }
        }
        try w.writeAll(parts.next().?);
    }
}

test "seeded batched matrix loads the live initial word and observes zero sign" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try writeSeededBatched(&output.writer, .guarded);
    const shader = output.written();
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_batched_matmul_seeded") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "%seed_at = spirv.IAdd %left_count, %i") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_f32_mul(") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "@linea_f32_add(") != null);
    try std.testing.expect(std.mem.indexOf(u8, shader, "spirv.Store \"StorageBuffer\" %cp, %answer : i32") != null);
}
