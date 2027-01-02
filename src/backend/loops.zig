//! Structured counted-loop text shared by numerical lowering strategies.
//! Counts are already proved by the MIR consumer; this module chooses no
//! source qualification, arithmetic semantics or hardware vector width.
const std = @import("std");
const InstId = @import("../mir/mir.zig").InstId;

/// A backend-generated loop region sharing one real source instruction.
pub const RegionId = enum(u32) {
    _,
    pub fn at(value: u32) RegionId {
        return @enumFromInt(value);
    }
    pub fn index(self: RegionId) u32 {
        return @intFromEnum(self);
    }
};

pub const Counted = struct {
    id: InstId,
    region: ?RegionId = null,
    count: u64,
    /// Already guarded nonnegative, portable index-sized runtime extent.
    /// Supplied SSA is i64; a count never denotes bytes or a target width.
    runtime_count: ?[]const u8 = null,

    fn name(self: Counted, buffer: *[48]u8) std.Io.Writer.Error![]const u8 {
        var writer = std.Io.Writer.fixed(buffer);
        if (self.region) |region|
            try writer.print("loop{d}_r{d}", .{ self.id.index(), region.index() })
        else
            try writer.print("loop{d}", .{self.id.index()});
        return writer.buffered();
    }

    pub fn begin(self: Counted, w: *std.Io.Writer) std.Io.Writer.Error!void {
        var buffer: [48]u8 = undefined;
        const n = try self.name(&buffer);
        try w.print("    %{s}_zero = arith.constant 0 : index\n", .{n});
        if (self.runtime_count) |value|
            try w.print("    %{s}_limit = arith.index_cast {s} : i64 to index\n", .{ n, value })
        else
            try w.print("    %{s}_limit = arith.constant {d} : index\n", .{ n, self.count });
        try w.print("    %{s}_step = arith.constant 1 : index\n    scf.for %{s}_index = %{s}_zero to %{s}_limit step %{s}_step {{\n", .{ n, n, n, n, n });
    }

    pub fn index(self: Counted, w: *std.Io.Writer) std.Io.Writer.Error!void {
        var buffer: [48]u8 = undefined;
        try w.print("%{s}_index", .{try self.name(&buffer)});
    }

    pub fn end(_: Counted, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.writeAll("      scf.yield\n    }\n");
    }
};

/// Small contiguous output tiles can amortize an extra copy of the
/// contraction loop body. This hint supplies no arithmetic or alias facts.
pub fn matrixContractionUnroll(mir: *const @import("../mir/mir.zig").Mir, block: @import("../mir/mir.zig").BlockId) bool {
    if (mir.block_index_loops.len == 0) return false;
    const id = mir.block_index_loops[block.index()];
    if (id == .none) return false;
    const loop = mir.index_loops[id.index()];
    if (!loop.floating_matrix_contraction or loop.past_last != id.index() + 2) return false;
    const child = mir.index_loops[id.index() + 1];
    if (child.parent != id or child.exit != block) return false;
    const jump = mir.terminatorOf(block);
    if (mir.tagOf(jump) != .jump or mir.targetOf(jump) != loop.header) return false;
    const inner = mir.constantOf(loop.limit);
    const across = mir.constantOf(child.limit);
    return inner >= 8 and @rem(inner, 2) == 0 and across >= 8 and across <= 32;
}

/// Serialized compiler pipeline selection, independent of the physical vector
/// shape. The runner consumes the same emitted module as the native driver.
pub const Preparation = enum {
    recipe_only,
    source_loops,

    pub const source_header = "module attributes {linea.cpu_pipeline = \"source-loops-v1\"} {";

    pub fn of(module: *const @import("../mir/mir.zig").Module) Preparation {
        for (module.functions, 0..) |function, index| {
            if (module.isExternal(.at(@intCast(index)))) continue;
            if (function.loop_requests.len != 0 or function.loop_calls.len != 0) return .source_loops;
        }
        return .recipe_only;
    }

    pub fn writeHeader(self: Preparation, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.writeAll(if (self == .source_loops) source_header ++ "\n" else "module {\n");
    }

    pub fn fromHeader(header: []const u8) error{InvalidPreparationMetadata}!Preparation {
        if (std.mem.eql(u8, header, source_header)) return .source_loops;
        if (std.mem.indexOf(u8, header, "linea.cpu_pipeline") != null) return error.InvalidPreparationMetadata;
        return .recipe_only;
    }
};

/// The native compiler's canonical speed levels; size and debug modes do not
/// force ordinary callbacks. Requested SIMD calls are independent of this.
pub fn optimizeOrdinaryCalls(level: []const u8) bool {
    return std.mem.eql(u8, level, "2") or std.mem.eql(u8, level, "3");
}

pub fn writeOrdinaryInlining(w: *std.Io.Writer) std.Io.Writer.Error!void {
    try w.writeAll(" {linea.inline_optimized}");
}

/// Stock MLIR Transform consumes the exact producer marker. This library is
/// passed separately, so no executable transform schedule enters emitted IR.
pub const ordinary_call_policy =
    \\module attributes {transform.with_named_sequence} {
    \\  transform.named_sequence @__transform_main(%root: !transform.any_op {transform.readonly}) {
    \\    %calls = transform.structured.match attributes {linea.inline_optimized} in %root : (!transform.any_op) -> !transform.any_op
    \\    transform.annotate %calls "always_inline" : !transform.any_op
    \\    transform.yield
    \\  }
    \\}
;

test "counted loop regions sharing one source instruction have disjoint SSA names" {
    const gpa = std.testing.allocator;
    var first: std.Io.Writer.Allocating = .init(gpa);
    defer first.deinit();
    var second: std.Io.Writer.Allocating = .init(gpa);
    defer second.deinit();
    const a: Counted = .{ .id = .at(7), .region = .at(0), .count = 5 };
    const b: Counted = .{ .id = .at(7), .region = .at(1), .count = 5 };
    try a.index(&first.writer);
    try b.index(&second.writer);
    try std.testing.expect(!std.mem.eql(u8, first.written(), second.written()));
    first.clearRetainingCapacity();
    second.clearRetainingCapacity();
    try a.begin(&first.writer);
    try a.end(&first.writer);
    try b.begin(&second.writer);
    try b.end(&second.writer);
    var definitions: std.StringHashMapUnmanaged(void) = .empty;
    defer definitions.deinit(gpa);
    var left = std.mem.tokenizeAny(u8, first.written(), " \n\t,[]{}():");
    while (left.next()) |token| if (token.len > 0 and token[0] == '%') {
        try definitions.put(gpa, token, {});
    };
    var right = std.mem.tokenizeAny(u8, second.written(), " \n\t,[]{}():");
    while (right.next()) |token| if (token.len > 0 and token[0] == '%') {
        try std.testing.expect(!definitions.contains(token));
    };
    first.clearRetainingCapacity();
    try (Counted{ .id = .at(7), .count = 5 }).index(&first.writer);
    try std.testing.expectEqualStrings("%loop7_index", first.written());
}

test "counted loop regions use the supplied runtime extent" {
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    const loop: Counted = .{ .id = .at(7), .region = .at(2), .count = 0, .runtime_count = "%extent" };
    try loop.begin(&output.writer);
    try loop.end(&output.writer);
    try std.testing.expect(std.mem.indexOf(u8, output.written(), "%loop7_r2_limit = arith.index_cast %extent : i64 to index") != null);
    try std.testing.expect(std.mem.endsWith(u8, output.written(), "      scf.yield\n    }\n"));
    var short_buffer: [8]u8 = undefined;
    var failing = std.Io.Writer.fixed(&short_buffer);
    try std.testing.expectError(error.WriteFailed, loop.begin(&failing));
}
