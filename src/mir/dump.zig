const std = @import("std");
const testing = std.testing;

const Source = @import("../support/source.zig").Source;
const Sink = @import("../diagnostics/sink.zig").Sink;
const Interner = @import("../support/interner.zig").Interner;
const tokenize = @import("../lexer/lexer.zig").tokenize;
const parse = @import("../parser/parser.zig").parse;
const resolveTree = @import("../sema/resolve.zig").resolveTree;
const typecheck = @import("../sema/typecheck.zig").typecheck;
const typecheckTree = @import("../sema/typecheck.zig").typecheckTree;
const mir_mod = @import("mir.zig");
const Mir = mir_mod.Mir;
const Module = mir_mod.Module;
const InstId = mir_mod.InstId;
const BlockId = mir_mod.BlockId;
const lower = @import("lower.zig").lower;
const lowerTree = @import("lower.zig").lowerTree;
const checkOwnershipTree = @import("../ownership/check.zig").checkTree;

/// Shows the code that will be generated, before the backend erases what it
/// knows.
///
/// Emitted IR says what was produced; this says what was meant. The two
/// separate a lowering failure from an emission one, which the IR alone cannot
/// do because it carries neither types nor source locations. Output has no
/// stability guarantee.
/// The name is asked for by handle rather than walked beside the functions.
/// Two tables iterated in parallel assert that they are the same length, and
/// that assertion is deleted from a build compiled with safety off -- where the
/// shorter table would then be read past its end, yielding a `[]const u8` whose
/// pointer and length both come from past the allocation.
pub fn dumpModule(w: *std.Io.Writer, module: *const Module) std.Io.Writer.Error!void {
    return dumpModuleSelected(w, module, null, null, false);
}

/// Presentation tables are keyed by the same FunctionId as the MIR module.
/// Null keeps the full dump used by compiler/conformance diagnostics.
pub fn dumpModuleSelected(w: *std.Io.Writer, module: *const Module, definitions: ?[]const bool, display_names: ?[]const ?[]const u8, explain_transfers: bool) std.Io.Writer.Error!void {
    for (module.statics, 0..) |entry, i| try dumpStatic(w, module, entry, i);
    for (module.functions, 0..) |*f, i| {
        if (definitions) |included| if (!included[i]) continue;
        const name = if (display_names) |names| names[i] orelse module.nameOf(.at(@intCast(i))) else module.nameOf(.at(@intCast(i)));
        try w.print("function {s}\n", .{name});
        try dumpMirWithTransfers(w, module, f, explain_transfers);
    }
}

/// A static's type, then each part: its offset, its type and what it holds.
/// A part holding a blob's address names the blob as `bytes_addr` does.
fn dumpStatic(w: *std.Io.Writer, module: *const Module, entry: mir_mod.Static, i: usize) std.Io.Writer.Error!void {
    try w.print("static s{d} {s}\n", .{ i, module.types.nameOf(entry.ty) });
    for (entry.parts) |part| {
        try w.print("  +{d} {s}", .{ part.offset, module.types.nameOf(part.ty) });
        switch (part.value) {
            .constant => |value| try w.print(" {d}\n", .{value}),
            .bytes => |blob| try w.print(" bytes{d}\n", .{blob}),
        }
    }
}

/// The module's own type table answers what a handle is. Without it every
/// declared type prints as `<compound>` -- `TypeId.nameOf` answers for the
/// builtins alone, which is what a diagnostic needs and not what a reader
/// asking which type a slot holds does.
pub fn dumpMir(
    w: *std.Io.Writer,
    module: *const Module,
    mir: *const Mir,
) std.Io.Writer.Error!void {
    try dumpMirWithTransfers(w, module, mir, false);
}

fn dumpMirWithTransfers(w: *std.Io.Writer, module: *const Module, mir: *const Mir, explain_transfers: bool) std.Io.Writer.Error!void {
    const result = mir.returnStorage();
    if (result.array != .ordinary) try w.print("result @soa {s}\n", .{module.types.nameOf(result.ty)});
    for (mir.locals, 0..) |_, i| {
        const local = mir_mod.LocalId.at(@intCast(i));
        const storage = mir.slotStorageOf(local);
        try w.print("local ${d} {s}{s}", .{ i, if (storage.array != .ordinary) "@soa " else "", module.types.nameOf(storage.ty) });
        try writeSlotRepresentation(w, module.slotRepresentationOf(mir, local));
        try w.writeByte('\n');
    }

    for (mir.loop_requests) |request| {
        try w.print("@simd loop @{d} latch @{d}\n", .{ request.header.index(), request.latch.index() });
    }
    if (mir.boolean_reduction) |reduction| try w.print("@simd boolean reduction {s}\n", .{@tagName(reduction)});

    for (0..mir.blockCount()) |i| {
        const b = BlockId.at(@intCast(i));
        try w.print("@{d}:\n", .{i});
        for (mir.instsOf(b)) |id| try writeInst(w, module, mir, id, explain_transfers);
        const t = mir.terminatorOf(b);
        if (t == InstId.none) {
            try w.writeAll("  <unterminated>\n");
        } else {
            try writeInst(w, module, mir, t, explain_transfers);
        }
    }
}

fn writeInst(
    w: *std.Io.Writer,
    module: *const Module,
    mir: *const Mir,
    id: InstId,
    explain_transfers: bool,
) std.Io.Writer.Error!void {
    const tag = mir.tagOf(id);
    const ty = mir.typeOf(id);

    if (tag == .function_addr or tag == .foreign_function_addr) {
        try w.print("  %{d} = {s} @f{d} : {s}\n", .{
            id.index(),
            @tagName(tag),
            mir.functionOf(id).index(),
            module.types.nameOf(ty),
        });
        return;
    }
    if (tag == .call_indirect or tag == .call_indirect_noreturn) {
        const call = mir.indirectCallOf(id);
        if (tag == .call_indirect) {
            try w.print("  %{d} = call_indirect %{d}(", .{ id.index(), call.callee.index() });
        } else {
            try w.print("  call_indirect_noreturn %{d}(", .{call.callee.index()});
        }
        for (call.args, 0..) |arg, i| {
            if (i > 0) try w.writeAll(", ");
            try w.print("%{d}", .{arg.index()});
        }
        if (tag == .call_indirect) {
            const qualification = if (mir.storageOf(id).array == .ordinary) "" else "@soa ";
            try w.print(") : {s}{s}\n", .{ qualification, module.types.nameOf(ty) });
        } else {
            try w.writeAll(")\n");
        }
        return;
    }

    // A terminator produces nothing and is typed by nothing, so it is written
    // bare. A store produces nothing either, but its type is what decides how
    // many bytes it moves -- so it is written where the name would be, rather
    // than left out along with the name.
    if (tag.isTerminator()) {
        try w.print("  {s}", .{@tagName(tag)});
    } else if (tag == .columnar_vec_range) {
        try w.print("  {s} @soa {s}", .{ @tagName(tag), module.types.nameOf(mir.typeOf(mir.binaryOf(id).lhs)) });
    } else if (tag == .columnar_subspan) {
        try w.print("  {s} @soa {s}", .{ @tagName(tag), module.types.nameOf(mir.typeOf(mir.subspanOf(id).destination)) });
    } else if (tag == .columnar_split) {
        try w.print("  {s} @soa {s}", .{ @tagName(tag), module.types.nameOf(mir.typeOf(mir.columnarSplitOf(id).left)) });
    } else if (tag == .columnar_slice or tag == .columnar_view) {
        try w.print("  {s} {s}", .{ @tagName(tag), module.types.nameOf(mir.typeOf(mir.columnProjectionOf(id).destination)) });
    } else if (tag == .columnar_read or tag == .columnar_write) {
        try w.print("  {s} {s}", .{ @tagName(tag), module.types.nameOf(mir.typeOf(mir.columnTransferOf(id).value)) });
    } else if (tag == .store or tag == .store_indirect or tag == .store_raw or tag == .copy_value or tag == .move_value) {
        const aggregate_transfer = tag == .copy_value or tag == .move_value;
        const qualifier = if (aggregate_transfer and mir.transferStorageOf(id).array.isGrowableColumnar()) "@soa " else "";
        try w.print("  {s} {s}{s}", .{ @tagName(tag), qualifier, module.types.nameOf(ty) });
    } else {
        const qualifier = if (mir.storageOf(id).array.isGrowableColumnar()) "@soa " else "";
        try w.print("  %{d} = {s} {s}{s}", .{ id.index(), @tagName(tag), qualifier, module.types.nameOf(ty) });
        try writeResultRepresentation(w, module.resultRepresentationOf(mir, id));
    }

    switch (tag) {
        .constant => try w.print(" {d}", .{mir.constantOf(id)}),
        .bytes_addr => try w.print(" bytes{d}", .{mir.bytesOf(id)}),
        .source_site => try w.print(" {s}", .{@tagName(mir.siteOf(id))}),
        .static_addr => try w.print(" s{d}", .{mir.staticOf(id)}),
        .load, .addr_of => try w.print(" ${d}", .{mir.localOf(id).index()}),
        .load_indirect, .borrow, .observe, .address_bits, .benchmark_barrier => try w.print(" %{d}", .{mir.unaryOf(id).index()}),
        .load_raw, .storage_addr => try w.print(" %{d}", .{mir.rawAccessOf(id).address.index()}),
        .store_raw => {
            const raw = mir.rawAccessOf(id);
            try w.print(" %{d}, %{d}", .{ raw.address.index(), raw.value.index() });
        },
        .store_indirect, .field_addr, .copy_value, .move_value, .columnar_vec_range => {
            const p2 = mir.binaryOf(id);
            try w.print(" %{d}, %{d}", .{ p2.lhs.index(), p2.rhs.index() });
        },
        .columnar_subspan => {
            const part = mir.subspanOf(id);
            try w.print(" %{d}, %{d}, %{d}, %{d}", .{ part.destination.index(), part.source.index(), part.start.index(), part.count.index() });
        },
        .columnar_split => {
            const split = mir.columnarSplitOf(id);
            try w.print(" %{d} at %{d} into %{d}, %{d}", .{ split.owner.index(), split.index.index(), split.left.index(), split.right.index() });
        },
        .columnar_slice, .columnar_view => {
            const column = mir.columnProjectionOf(id);
            try w.print(" %{d}, %{d}.{d}", .{ column.destination.index(), column.owner.index(), column.ordinal });
        },
        .columnar_read, .columnar_write, .columnar_field_addr => {
            const field = mir.columnTransferOf(id);
            if (tag != .columnar_field_addr) try w.print(" %{d},", .{field.value.index()});
            try w.print(" %{d}[%{d}]", .{ field.collection.index(), field.row.index() });
            if (field.ordinal) |ordinal| try w.print(".{d}", .{ordinal});
            try w.print(" checked by %{d}", .{field.bounds.index()});
            if (explain_transfers and tag == .columnar_read and field.ordinal == null) try w.writeAll(" // gather the explicitly copied row into ordinary storage");
        },
        .store => {
            const s = mir.storeOf(id);
            try w.print(" ${d} %{d}", .{ s.local.index(), s.value.index() });
        },
        .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => {
            const p = mir.binaryOf(id);
            try w.print(" %{d}, %{d}", .{ p.lhs.index(), p.rhs.index() });
        },
        .float_math => {
            const math = mir.floatMathOf(id);
            try w.print(" {s} %{d}", .{ @tagName(math.operation), math.lhs.index() });
            if (math.operation.arity() == 2) try w.print(", %{d}", .{math.rhs.index()});
        },
        .neg, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast => try w.print(" %{d}", .{mir.unaryOf(id).index()}),
        .check => {
            const c = mir.checkOf(id);
            try w.print(" %{d} ({s})", .{ c.value.index(), @tagName(c.kind) });
        },
        .ret => try w.print(" %{d}", .{mir.unaryOf(id).index()}),
        .jump => try w.print(" @{d}", .{mir.targetOf(id).index()}),
        .branch => {
            const br = mir.branchOf(id);
            try w.print(" %{d}, @{d}, @{d}", .{
                br.cond.index(), br.then_block.index(), br.else_block.index(),
            });
        },
        .trap => {
            const trap = mir.trapOf(id);
            try w.print(" {s}", .{@tagName(trap.kind)});
            if (trap.message != .none) try w.print(" %{d}", .{trap.message.index()});
            if (trap.location != .none) try w.print(" at %{d}", .{trap.location.index()});
        },
        .call, .call_noreturn => {
            const c = mir.callOf(id);
            try w.print(" @f{d}(", .{c.func.index()});
            for (c.args, 0..) |a, i| {
                if (i > 0) try w.writeAll(", ");
                try w.print("%{d}", .{a.index()});
            }
            try w.writeAll(")");
        },
        .function_addr, .foreign_function_addr, .call_indirect, .call_indirect_noreturn => unreachable,
    }

    if (explain_transfers) switch (mir.transferReasonOf(id)) {
        .unspecified => {},
        .explicit_copy => try w.writeAll(" // preserve the independent value requested by copy(...)"),
        .swizzle_snapshot => try w.writeAll(" // snapshot source lanes before the swizzle writes"),
        .assignment_snapshot => try w.writeAll(" // snapshot the source before evaluating the assignment destination"),
    };
    try w.writeByte('\n');
}

/// The integer type a tag is computed and stored in: as wide as its layout.
const tag_register = std.fmt.comptimePrint("i{d}", .{@import("../sema/types.zig").Layout.tag_width * 8});

fn writeResultRepresentation(w: *std.Io.Writer, representation: mir_mod.ResultRepresentation) std.Io.Writer.Error!void {
    switch (representation) {
        .none => {},
        .managed_address => try w.writeAll(" managed-address"),
        .computation => |computation| {
            try w.writeAll(" value computation=");
            try w.writeAll(switch (computation) {
                .integer, .unit => "i64",
                .enum_tag => tag_register,
                .boolean => "i1",
                .float => |bits| if (bits == 32) "f32" else "f64",
                .indirect => "indirect",
                .code_pointer, .data_pointer => "ptr",
                .no_value => "no-value",
                .invalid => "invalid",
            });
        },
    }
}

fn writeSlotRepresentation(w: *std.Io.Writer, representation: mir_mod.SlotRepresentation) std.Io.Writer.Error!void {
    switch (representation) {
        .managed_address => try w.writeAll(" managed-address"),
        .storage => |storage| {
            try w.writeAll(" value storage=");
            switch (storage) {
                .integer => |integer| try w.print("i{d}", .{integer.bits}),
                .boolean => try w.writeAll("i8(bool)"),
                .float => |bits| try w.print("f{d}", .{bits}),
                .enum_tag => try w.writeAll(tag_register),
                .unit => try w.writeAll("i64"),
                .bytes => try w.writeAll("bytes"),
                .code_pointer, .data_pointer => try w.writeAll("ptr"),
                .no_value => try w.writeAll("no-value"),
                .invalid => try w.writeAll("invalid"),
            }
        },
    }
}

fn dumpToString(gpa: std.mem.Allocator, text: []const u8) ![]u8 {
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    var res = try resolveTree(gpa, &ast, &sink);
    defer res.deinit(gpa);
    var typing = try typecheckTree(gpa, &res, &sink);
    var disposals = try checkOwnershipTree(gpa, &res, &typing, &sink);
    defer disposals.deinit(gpa);
    const mir = (try lowerTree(gpa, &res, &typing, &disposals, &sink, .program)) orelse {
        for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
        return error.SourceRejected;
    };

    var out: std.Io.Writer.Allocating = .init(gpa);
    try dumpModule(&out.writer, &mir);
    return out.written();
}

test "an operation is shown with its type and its check" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try dumpToString(arena.allocator(), "fn main() -> UInt8 { 1 + 2 }");
    try testing.expectEqualStrings(
        \\function ;main
        \\@0:
        \\  %0 = constant UInt8 value computation=i64 1
        \\  %1 = constant UInt8 value computation=i64 2
        \\  %2 = add UInt8 value computation=i64 %0, %1
        \\  %3 = check UInt8 value computation=i64 %2 (overflow)
        \\  ret %3
        \\
    , got);
}

test "a binding is shown as a local, a store and a load" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try dumpToString(arena.allocator(), "fn main() -> UInt8 { let x: UInt8 = 4; x }");
    try testing.expectEqualStrings(
        \\function ;main
        \\local $0 UInt8 value storage=i8
        \\@0:
        \\  %0 = constant UInt8 value computation=i64 4
        \\  store UInt8 $0 %0
        \\  %2 = load UInt8 value computation=i64 $0
        \\  ret %2
        \\
    , got);
}

test "MIR dump exposes independent inherited storage layouts and execution requests" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    for ([_]struct { qualifier: []const u8, columnar: bool, simd: bool }{
        .{ .qualifier = "", .columnar = false, .simd = false },
        .{ .qualifier = "@soa ", .columnar = true, .simd = false },
        .{ .qualifier = "@simd ", .columnar = false, .simd = true },
        .{ .qualifier = "@simd @soa ", .columnar = true, .simd = true },
    }) |case| {
        const text = try std.fmt.allocPrint(gpa,
            \\@(copyable)
            \\struct Sample {{ signal: Float32, id: UInt8 }}
            \\fn scale(inout rows: [Sample; 4]) {{
            \\    var i = UInt64(0)
            \\    while i < 4 {{
            \\        rows[i].signal *= 2.0
            \\        i += 1
            \\    }}
            \\}}
            \\fn result(sink rows: [Sample; 4]) -> [Sample; 4] {{ rows }}
            \\fn main() -> UInt8 {{
            \\    var rows: {s}[Sample; 4] = [
            \\        .{{ signal = 1.0, id = 0 }}, .{{ signal = 2.0, id = 0 }},
            \\        .{{ signal = 3.0, id = 0 }}, .{{ signal = 4.0, id = 0 }},
            \\    ]
            \\    scale(&rows)
            \\    let answer = result(rows)
            \\    answer[0].id
            \\}}
        , .{case.qualifier});
        const dump = try dumpToString(gpa, text);
        const scale_start = std.mem.indexOf(u8, dump, "function ;scale") orelse return error.MissingScale;
        const scale_end = std.mem.indexOfPos(u8, dump, scale_start + 1, "\nfunction ") orelse dump.len;
        const scale = dump[scale_start..scale_end];
        try testing.expectEqual(case.columnar, std.mem.indexOf(u8, scale, "local $0 @soa ") != null);
        try testing.expectEqual(case.simd, std.mem.indexOf(u8, scale, "@simd loop ") != null);
        try testing.expectEqual(case.columnar, std.mem.indexOf(u8, dump, "\nresult @soa ") != null);
    }
}

test "callable operations put their semantic type after their operands" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try dumpToString(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let increment: fn(read value: UInt8) -> UInt8 = |value| value + 1
        \\    increment(4)
        \\}
    );
    try testing.expect(std.mem.indexOf(
        u8,
        got,
        "%0 = function_addr @f1 : fn(read UInt8) -> UInt8",
    ) != null);
    try testing.expect(std.mem.indexOf(
        u8,
        got,
        "%4 = call_indirect %2(%3) : UInt8",
    ) != null);
}

test "every instruction appears exactly once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const source: Source = .{ .path = "t.lin", .text = "fn main() -> UInt8 { let x: UInt8 = 4; x * 2 + 1 }" };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    var res = try resolveTree(gpa, &ast, &sink);
    defer res.deinit(gpa);
    var typing = try typecheckTree(gpa, &res, &sink);
    var disposals = try checkOwnershipTree(gpa, &res, &typing, &sink);
    defer disposals.deinit(gpa);
    const mir = (try lowerTree(gpa, &res, &typing, &disposals, &sink, .program)) orelse return error.SourceRejected;

    var out: std.Io.Writer.Allocating = .init(gpa);
    try dumpModule(&out.writer, &mir);

    // One line per instruction, plus one per local and one per block header.
    const f = &mir.functions[0];
    // One line per instruction, per local and per block header, plus the
    // function's own header line.
    const lines = std.mem.count(u8, out.written(), "\n");
    try testing.expectEqual(f.insts.len + f.locals.len + f.blockCount() + 1, lines);
}

test "a while is a header that tests, a body that returns to it, and an exit" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // The back edge is the first edge that is not forward: @2 ends by jumping
    // to @1, which is the block that tested the condition.
    const got = try dumpToString(
        arena.allocator(),
        "fn main() -> UInt8 { var i: UInt8 = 0; while i < 2 { i = i + 1; } i }",
    );
    try testing.expect(std.mem.indexOf(u8, got, "branch") != null);
    try testing.expect(std.mem.indexOf(u8, got, "jump @1") != null);
}

test "a copy is shown with the type that decides how many bytes it moves" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try dumpToString(arena.allocator(),
        \\struct Pair {
        \\    a: UInt64,
        \\    b: UInt64,
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Pair = .{ a = 1, b = 2 }
        \\    let q = p
        \\    match q {
        \\        Pair { a: _a, b: _b } => 0,
        \\    }
        \\}
    );

    // The width of a blit is its type's size, and the dump said neither which
    // type nor that there was one -- so two blits of different aggregates read
    // as the same instruction.
    try testing.expect(std.mem.indexOf(u8, got, "move_value Pair") != null);
    try testing.expect(std.mem.indexOf(u8, got, "local $0 Pair value storage=bytes") != null);
    try testing.expect(std.mem.indexOf(u8, got, "addr_of Pair managed-address") != null);
    try testing.expect(std.mem.indexOf(u8, got, "<compound>") == null);
}
