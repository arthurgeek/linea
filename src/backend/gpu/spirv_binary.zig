//! Word-level transformations of validated little-endian SPIR-V images.
const std = @import("std");

pub const header_bytes = 5 * 4;
pub const Op = enum(u16) {
    name = 5,
    extension = 10,
    entry_point = 15,
    execution_mode = 16,
    capability = 17,
    type_int = 21,
    type_float = 22,
    constant = 43,
    function = 54,
    function_call = 57,
    variable = 59,
    decorate = 71,
    fadd = 129,
    fsub = 131,
    fmul = 133,
    execution_mode_id = 331,
    fma_khr = 4427,
    _,
};

pub const Instruction = struct {
    bytes: []const u8,

    pub fn word(self: Instruction, index: usize) u32 {
        return std.mem.readInt(u32, self.bytes[index * 4 ..][0..4], .little);
    }

    pub fn op(self: Instruction) Op {
        return @enumFromInt(@as(u16, @truncate(self.word(0))));
    }
};

pub const Instructions = struct {
    remaining: []const u8,

    pub fn next(self: *Instructions) !?Instruction {
        if (self.remaining.len == 0) return null;
        if (self.remaining.len < 4) return error.InvalidSpirv;
        const size = @as(usize, std.mem.readInt(u32, self.remaining[0..4], .little) >> 16) * 4;
        if (size < 4 or size > self.remaining.len) return error.InvalidSpirv;
        const instruction: Instruction = .{ .bytes = self.remaining[0..size] };
        self.remaining = self.remaining[size..];
        return instruction;
    }
};

/// Select a single compute entry for native shader translation. Preserve all
/// definitions and IDs, including private helpers shared by multiple entries.
/// Only the other entry declarations and their execution modes are removed.
/// The caller validates the resulting module before passing it to a translator.
pub fn selectComputeEntry(gpa: std.mem.Allocator, image: []const u8, name: []const u8) ![]u8 {
    if (image.len < header_bytes or image.len % 4 != 0 or
        std.mem.readInt(u32, image[0..4], .little) != 0x07230203)
        return error.InvalidSpirv;
    var selected: ?Instruction = null;
    var instructions: Instructions = .{ .remaining = image[header_bytes..] };
    while (try instructions.next()) |inst| {
        if (inst.op() != .entry_point) continue;
        if (inst.bytes.len < 16) return error.InvalidSpirv;
        const literal = inst.bytes[12..];
        const end = std.mem.indexOfScalar(u8, literal, 0) orelse return error.InvalidSpirv;
        if (!std.mem.eql(u8, literal[0..end], name)) continue;
        if (inst.word(1) != 5 or selected != null) return error.InvalidSpirv;
        selected = inst;
    }
    const entry = selected orelse return error.EntryNotFound;
    var output: std.ArrayList(u8) = .empty;
    errdefer output.deinit(gpa);
    try output.appendSlice(gpa, image[0..header_bytes]);
    instructions = .{ .remaining = image[header_bytes..] };
    while (try instructions.next()) |inst| {
        switch (inst.op()) {
            .entry_point => if (inst.bytes.ptr != entry.bytes.ptr) continue,
            .execution_mode, .execution_mode_id => {
                if (inst.bytes.len < 12) return error.InvalidSpirv;
                if (inst.word(1) != entry.word(2)) continue;
            },
            else => {},
        }
        try output.appendSlice(gpa, inst.bytes);
    }
    return output.toOwnedSlice(gpa);
}

test "SPIR-V native shader selection preserves shared definitions and only selected execution modes" {
    const t = std.testing;
    // Literal names are one word with an embedded NUL. Include the two
    // execution-mode opcodes and a shared type to exercise preservation.
    const words = [_]u32{
        0x07230203,     0x00010300,      0,   20,             0,
        (4 << 16) | 15, 5,               7,   'a',            (4 << 16) | 15,
        5,              8,               'b', (3 << 16) | 16, 7,
        17,             (3 << 16) | 331, 8,   38,             (4 << 16) | 21,
        9,              32,              0,
    };
    var image: [words.len * 4]u8 = undefined;
    for (words, 0..) |word, i| std.mem.writeInt(u32, image[i * 4 ..][0..4], word, .little);
    const selected = try selectComputeEntry(t.allocator, &image, "b");
    defer t.allocator.free(selected);
    try t.expectEqualSlices(u8, image[0..20], selected[0..20]);
    try t.expectEqualSlices(u8, image[36..52], selected[20..36]);
    try t.expectEqualSlices(u8, image[64..], selected[36..]);
    try t.expectError(error.EntryNotFound, selectComputeEntry(t.allocator, &image, "c"));
    // Two declarations may name the same function. Only the requested
    // declaration survives, together with that function's execution modes.
    std.mem.writeInt(u32, image[28..32], 8, .little);
    const alias = try selectComputeEntry(t.allocator, &image, "b");
    defer t.allocator.free(alias);
    try t.expectEqualSlices(u8, selected, alias);
    try t.expectError(error.InvalidSpirv, selectComputeEntry(t.allocator, image[0 .. image.len - 1], "b"));
}
