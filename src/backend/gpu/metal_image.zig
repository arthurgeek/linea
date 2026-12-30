//! Native shader records share the portable SPIR-V binding identities.
//! Each record carries its translated source and the verified native indices
//! for logical storage bindings 0, 1, 2 and push constants, respectively.
const std = @import("std");
const spirv = @import("spirv_binary.zig");

/// Base-width entries used by the shared runtime. Width tuning variants are
/// a separate provider-specific decision; these entries use 64 lanes.
pub const matrix_classifier = "linea_matmul_classify_accelerated";

pub const names = [_][]const u8{
    "linea_map",                   "linea_map_split",                     "linea_uniform",                        "linea_zip",              "linea_zip_rows",
    "linea_zip_columns",           "linea_outer_words",                   "linea_outer_words_flat",               "linea_reduce",           "linea_axis_reduce",
    "linea_axis_reduce_regular",   "linea_axis_scan",                     "linea_matmul",                         "linea_batched_matmul",   "linea_batched_matmul_rhs_transposed",
    "linea_batched_matmul_seeded", "linea_batched_matmul_lhs_transposed", "linea_batched_matmul_both_transposed", "linea_broadcast",        "linea_store_words",
    "linea_concat",                "linea_pad",                           "linea_axis_sort",                      "linea_top_k",            "linea_random_uniform",
    "linea_random_dropout_mask",   "linea_gather_rows",                   "linea_indexed_columns",                "linea_scatter_add_rows", "linea_argmax",
    "linea_window_pool",           "linea_reversed_windows",              "linea_compact_words",                  "linea_compact_count",    "linea_scan_words",
    "linea_scan_cooperative",      "linea_classify_rows",
};

pub const selectEntry = spirv.selectComputeEntry;
pub const converter = "MoltenVKShaderConverter";

pub fn converterArgs(input: []const u8, output: []const u8) [9][]const u8 {
    return .{ converter, "-si", input, "-mo", output, "-mv", "2.4", "-mp", "macos" };
}

pub fn directoryArgs(directory: []const u8) [9][]const u8 {
    return .{ converter, "-d", directory, "-si", "-mo", "-mv", "2.4", "-mp", "macos" };
}

pub const Entry = struct {
    name: []const u8,
    source: []const u8,
    bindings: u32,

    pub fn append(self: Entry, gpa: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
        var header: [12]u8 = undefined;
        std.mem.writeInt(u32, header[0..4], std.math.cast(u32, self.name.len) orelse return error.ImageTooLarge, .little);
        std.mem.writeInt(u32, header[4..8], std.math.cast(u32, self.source.len) orelse return error.ImageTooLarge, .little);
        std.mem.writeInt(u32, header[8..12], self.bindings, .little);
        try out.appendSlice(gpa, &header);
        try out.appendSlice(gpa, self.name);
        try out.appendSlice(gpa, self.source);
    }
};

/// The checked portable strided copy also admits native, word-preserving
/// layout algorithms. Their bindings follow the portable entry's identities;
/// the runtime validates the additional geometry and alignment requirements.
pub const strided_copy_entries = [_]Entry{
    .{ .name = "linea_copy_four", .source = @embedFile("strided_copy.metal"), .bindings = 0x04030201 },
    .{ .name = "linea_transpose_tile", .source = @embedFile("strided_copy.metal"), .bindings = 0x04000201 },
};

pub const Entries = struct {
    remaining: []const u8,

    pub fn next(self: *Entries) !?Entry {
        if (self.remaining.len == 0) return null;
        if (self.remaining.len < 12) return error.InvalidMetalImage;
        const name_bytes: usize = std.mem.readInt(u32, self.remaining[0..4], .little);
        const source_bytes: usize = std.mem.readInt(u32, self.remaining[4..8], .little);
        const bindings = std.mem.readInt(u32, self.remaining[8..12], .little);
        const body = self.remaining[12..];
        if (name_bytes == 0 or name_bytes > body.len or source_bytes == 0 or source_bytes > body.len - name_bytes)
            return error.InvalidMetalImage;
        const entry: Entry = .{
            .name = body[0..name_bytes],
            .source = body[name_bytes..][0..source_bytes],
            .bindings = bindings,
        };
        self.remaining = body[name_bytes + source_bytes ..];
        return entry;
    }
};

/// Determine the logical resource associated with a translated variable.
/// SPIRV-Cross retains resource names, prefixing reserved MSL names with an
/// underscore. Check original SPIR-V decorations rather than interpreting
/// the order of arguments in the translated signature.
fn logicalBinding(image: []const u8, variable: []const u8) !?u2 {
    var instructions: spirv.Instructions = .{ .remaining = image[spirv.header_bytes..] };
    var id: ?u32 = null;
    while (try instructions.next()) |inst| {
        if (inst.op() != .name or inst.bytes.len < 12) continue;
        const original = std.mem.sliceTo(inst.bytes[8..], 0);
        if (std.mem.eql(u8, original, variable) or
            (std.mem.startsWith(u8, variable, "_") and std.mem.eql(u8, original, variable[1..])))
        {
            if (id != null) return null;
            id = inst.word(1);
        }
    }
    const named = id orelse return null;
    var binding: ?u2 = null;
    var set: ?u32 = null;
    instructions = .{ .remaining = image[spirv.header_bytes..] };
    while (try instructions.next()) |inst| switch (inst.op()) {
        .decorate => {
            if (inst.bytes.len < 16 or inst.word(1) != named) continue;
            switch (inst.word(2)) {
                33 => binding = if (inst.word(3) <= 2) @intCast(inst.word(3)) else return null,
                34 => set = inst.word(3),
                else => {},
            }
        },
        .variable => if (inst.bytes.len >= 16 and inst.word(2) == named and inst.word(3) == 9) return 3,
        else => {},
    };
    return if (set == @as(?u32, 0)) binding else null;
}

/// Only the requested entry's complete parameter list can describe its ABI.
/// The generated interface contains no comments, strings or nested functions.
fn parameters(source: []const u8, name: []const u8) ?[]const u8 {
    const prefix = "kernel void ";
    const begin = std.mem.indexOf(u8, source, prefix) orelse return null;
    const rest = source[begin + prefix.len ..];
    if (!std.mem.startsWith(u8, rest, name)) return null;
    const args = std.mem.trimStart(u8, rest[name.len..], " \t\r\n");
    if (args.len == 0 or args[0] != '(') return null;
    var depth: usize = 1;
    for (args[1..], 1..) |byte, i| switch (byte) {
        '(' => depth += 1,
        ')' => {
            depth -= 1;
            if (depth == 0) return args[1..i];
        },
        '{', '}', ';', '/', '"', '\'' => return null,
        else => {},
    };
    return null;
}

/// These fixed interfaces use both storage inputs. Ordinary translated
/// callbacks can legitimately omit an unused input (e.g. a constant map).
fn needsBothInputs(name: []const u8) bool {
    const fixed = [_][]const u8{
        matrix_classifier,   "linea_map_split",       "linea_gelu_pair",                     "linea_matmul_rows",
        "linea_row_softmax", "linea_softmax_adjoint", "linea_batched_matmul_rhs_transposed",
    };
    for (fixed) |entry| if (std.mem.eql(u8, entry, name)) return true;
    return std.mem.startsWith(u8, name, "linea_layer_norm_");
}

pub fn bindingLayout(image: []const u8, source: []const u8, name: []const u8) !?u32 {
    if (image.len < spirv.header_bytes) return error.InvalidSpirv;
    const signature = parameters(source, name) orelse return null;
    var bindings: u32 = 0;
    var occupied: u32 = 0;
    var args = std.mem.splitScalar(u8, signature, ',');
    while (args.next()) |arg| {
        const parameter = std.mem.trim(u8, arg, " \t\r\n");
        const start = std.mem.indexOf(u8, parameter, "[[") orelse return null;
        if (!std.mem.endsWith(u8, parameter, "]]")) return null;
        const attribute = std.mem.trim(u8, parameter[start + 2 .. parameter.len - 2], " \t\r\n");
        if (attribute.len == 0 or std.mem.indexOfAny(u8, attribute, "[]") != null) return null;
        if (!std.mem.startsWith(u8, attribute, "buffer")) {
            if (std.mem.indexOfAny(u8, attribute, "()") != null or
                std.mem.indexOf(u8, parameter[0..start], "device") != null or
                std.mem.indexOf(u8, parameter[0..start], "constant") != null) return null;
            continue;
        }
        const index = std.mem.trim(u8, attribute["buffer".len..], " \t\r\n");
        if (index.len < 3 or index[0] != '(' or index[index.len - 1] != ')') return null;
        const digits = std.mem.trim(u8, index[1 .. index.len - 1], " \t\r\n");
        if (digits.len == 0 or digits.len > 2) return null;
        var index_value: u8 = 0;
        for (digits) |digit| {
            if (!std.ascii.isDigit(digit)) return null;
            index_value = index_value * 10 + (digit - '0');
        }
        if (index_value >= 31) return null;
        const native: u5 = @intCast(index_value);
        if (occupied & (@as(u32, 1) << native) != 0) return null;
        var last = start;
        while (last > 0 and std.ascii.isWhitespace(parameter[last - 1])) last -= 1;
        var first = last;
        while (first > 0 and (std.ascii.isAlphanumeric(parameter[first - 1]) or parameter[first - 1] == '_')) first -= 1;
        if (first == last) return null;
        const logical = (try logicalBinding(image, parameter[first..last])) orelse return null;
        const shift: u5 = @as(u5, logical) * 8;
        if ((bindings >> shift) & 255 != 0) return null;
        bindings |= (@as(u32, native) + 1) << shift;
        occupied |= @as(u32, 1) << native;
    }
    if (bindings & 0xff00 == 0 or bindings & 0xff000000 == 0) return null;
    if (needsBothInputs(name) and (bindings & 0xff == 0 or bindings & 0xff0000 == 0)) return null;
    return bindings;
}

test "native image records round trip with bounds checking" {
    const t = std.testing;
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(t.allocator);
    const first: Entry = .{ .name = "linea_map", .source = "source", .bindings = 0x03000201 };
    const second: Entry = .{ .name = "linea_zip", .source = "other", .bindings = 0x04030201 };
    try first.append(t.allocator, &bytes);
    try second.append(t.allocator, &bytes);
    var entries: Entries = .{ .remaining = bytes.items };
    const a = (try entries.next()).?;
    const b = (try entries.next()).?;
    try t.expectEqualStrings(first.source, a.source);
    try t.expectEqual(first.bindings, a.bindings);
    try t.expectEqualStrings(second.name, b.name);
    try t.expectEqual(null, try entries.next());
    entries.remaining = bytes.items[0..10];
    try t.expectError(error.InvalidMetalImage, entries.next());
}

test "native binding reflection handles compact reordered and omitted resources" {
    const t = std.testing;
    const words = [_]u32{
        0x07230203, 0x00010300, 0, 30, 0,
        (4 << 16) | 5, 1, 0x75706e69, 0x74, // input
        (4 << 16) | 5, 2, 0x7074756f, 0x7475, // output
        (4 << 16) | 5, 3, 0x68676972, 0x74, // right
        (4 << 16) | 5,  4,  0x6e756f63, 0x74, // count
        (4 << 16) | 71, 1,  33,         0,
        (4 << 16) | 71, 1,  34,         0,
        (4 << 16) | 71, 2,  33,         1,
        (4 << 16) | 71, 2,  34,         0,
        (4 << 16) | 71, 3,  33,         2,
        (4 << 16) | 71, 3,  34,         0,
        (4 << 16) | 59, 20, 4,          9,
    };
    var blob: [words.len * 4]u8 = undefined;
    for (words, 0..) |word, i| std.mem.writeInt(u32, blob[i * 4 ..][0..4], word, .little);
    // The translated input may be optimized away, and its native index may
    // vary independently of the output and push constant indices.
    const source = "kernel void linea_map(device T& _output [[buffer(0)]], constant C& count [[buffer(1)]], device T& _input [[buffer(2)]])";
    const compact = "kernel void linea_map(device T& _output [[buffer(0)]], constant C& count [[buffer(1)]])";
    try t.expectEqual(@as(?u32, 0x02000103), try bindingLayout(&blob, source, "linea_map"));
    try t.expectEqual(@as(?u32, 0x02000100), try bindingLayout(&blob, compact, "linea_map"));
    const multiline = "kernel void linea_map(device T& _output [[buffer(0)]], constant C& count [[buffer(1)]],\n  device T& _input [[buffer(2)]])";
    try t.expectEqual(@as(?u32, 0x02000103), try bindingLayout(&blob, multiline, "linea_map"));
    try t.expectEqual(null, try bindingLayout(&blob, multiline[0 .. multiline.len - 1], "linea_map"));
    try t.expectEqual(null, try bindingLayout(&blob, "kernel void linea_map_split(device T& _output [[buffer(0)]], constant C& count [[buffer(1)]])", "linea_map_split"));
    for ([_][]const u8{ "buffer(32)", "buffer(1)", "buffer(x)", "buffer(2", "buffer(2)]] [[buffer(3)", "thread_position_in_grid" }) |attr| {
        const bad = try std.fmt.allocPrint(t.allocator, "kernel void linea_map(device T& _output [[buffer(0)]], constant C& count [[buffer(1)]],\n device T& _input [[{s}]])", .{attr});
        defer t.allocator.free(bad);
        try t.expectEqual(null, try bindingLayout(&blob, bad, "linea_map"));
    }
    const classifier_source = @embedFile("matmul_classify_packed.metal");
    try t.expectEqual(@as(?u32, 0x04030201), try bindingLayout(&blob, classifier_source, matrix_classifier));
    try t.expectEqual(null, try bindingLayout(&blob, "kernel void linea_map(device T& _output [[buffer(0)]], device T& unknown [[buffer(1)]], constant C& count [[buffer(2)]])", "linea_map"));
    try t.expectEqual(null, try bindingLayout(&blob, "kernel void linea_map(device T& _output [[buffer(0)]], constant C& count [[buffer(0)]])", "linea_map"));
}

// These two entry points implement the checked Philox integer recurrence
// directly. The portable SPIR-V entry still supplies the validated binding
// identities, and no translated source spelling is part of admission.
pub fn philoxSource(gpa: std.mem.Allocator, name: []const u8) !?[]const u8 {
    const entry = if (std.mem.eql(u8, name, "linea_random_uniform"))
        @embedFile("philox_uniform.metal")
    else if (std.mem.eql(u8, name, "linea_random_dropout_mask"))
        @embedFile("philox_dropout.metal")
    else
        return null;
    return try std.mem.concat(gpa, u8, &.{ @embedFile("philox.metal"), entry });
}

test "native Philox source selects only checked random entry points" {
    const gpa = std.testing.allocator;
    for ([_][]const u8{ "linea_random_uniform", "linea_random_dropout_mask" }) |name| {
        const source = (try philoxSource(gpa, name)).?;
        defer gpa.free(source);
        const signature = try std.fmt.allocPrint(gpa, "kernel void {s}(", .{name});
        defer gpa.free(signature);
        try std.testing.expect(std.mem.indexOf(u8, source, signature) != null);
        try std.testing.expect(std.mem.indexOf(u8, source, "#pragma clang loop unroll(full)") != null);
        try std.testing.expect(std.mem.count(u8, source, "kernel void ") == 1);
    }
    try std.testing.expectEqual(@as(?[]const u8, null), try philoxSource(gpa, "linea_other"));
}
