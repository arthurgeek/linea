//! Source provenance selects already optimized native text, never the module
//! presented to the optimizer. An absent native body has no inferred cause.
const std = @import("std");
const inspection = @import("inspection.zig");
const native = @import("native_text.zig");
const backend = @import("../backend/mlir.zig");
const Module = @import("../mir/mir.zig").Module;
const ExpandedProgram = @import("../syntax/expanded_program.zig").ExpandedProgram;

fn nativeName(gpa: std.mem.Allocator, index: native.Index, name: []const u8, format: native.Format) ![]const u8 {
    // LLVM's explicit assembler-name marker suppresses object-format mangling.
    // It remains part of the LLVM identifier, but is absent from assembly.
    if (format == .assembly and name.len > 0 and name[0] == 1) return gpa.dupe(u8, name[1..]);
    return if (format == .assembly and index.darwin) std.mem.concat(gpa, u8, &.{ "_", name }) else gpa.dupe(u8, name);
}

fn hasSourceDefinition(module: *const Module, index: usize) bool {
    return index < module.origins.len and module.origins[index].decl != .none and !module.isExternal(.at(@intCast(index)));
}

/// Work is linear in native text/references and materialized functions, plus
/// the retained source declaration/name scan when a selector is supplied.
/// Each native entity enters the support queue once; symbol lookup is indexed, not a body scan.
pub fn write(gpa: std.mem.Allocator, w: *std.Io.Writer, program: *const ExpandedProgram, module: *const Module, symbols: backend.NativeSymbols, text: []const u8, request: inspection.Request, format: native.Format) !void {
    if (request.scope == .all and request.detail == .full and request.function == null) return w.writeAll(text);
    const definitions = try inspection.select(gpa, program, module, request);
    defer gpa.free(definitions);
    // Native optimization may inline authored work into its dispatcher.
    // Readable MIR/MLIR retain standalone source bodies and do not need this
    // execution root; it belongs only to the native projection.
    if (request.function == null and module.entry != .none) {
        const entry = module.entry.index();
        if (entry < definitions.len and !module.isExternal(module.entry) and
            (entry >= module.origins.len or module.origins[entry].decl == .none))
            definitions[entry] = true;
    }
    const index = try native.parse(gpa, text, format);
    defer index.deinit(gpa);
    const roots = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(roots);
    @memset(roots, false);
    const blocked = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(blocked);
    @memset(blocked, false);
    const prefix = if (format == .llvm or index.darwin) "; " else "# ";
    try w.print("{s}Inspection projection of production-optimized Linea module; not a standalone artifact.\n", .{prefix});
    for (symbols.primary, definitions, 0..) |symbol, selected, i| {
        if (selected) try inspection.writeIdentityPrefix(w, program, module, i, prefix);
        const name = symbol orelse {
            if (selected) try w.print("{s}native symbol binding unavailable for instance={d}\n", .{ prefix, i });
            continue;
        };
        const actual = try nativeName(gpa, index, name, format);
        defer gpa.free(actual);
        const entity = index.find(actual);
        if (entity) |id| {
            if (selected) roots[id] = true else if (hasSourceDefinition(module, i)) blocked[id] = true;
        }
        if (selected) {
            if (entity == null or !index.entities[entity.?].body) {
                try w.print("{s}native symbol {f}: no standalone function body in optimized artifact; instance={d}\n", .{ prefix, std.zig.fmtString(actual), i });
            } else {
                try w.print("{s}native symbol {f} for instance={d}\n", .{ prefix, std.zig.fmtString(actual), i });
            }
        }
    }
    for (symbols.adapters) |adapter| {
        const selected = definitions[adapter.function.index()];
        const actual = try nativeName(gpa, index, adapter.name, format);
        defer gpa.free(actual);
        if (index.find(actual)) |id| {
            if (selected) roots[id] = true else if (hasSourceDefinition(module, adapter.function.index())) blocked[id] = true;
            if (selected) try w.print("{s}native {s} adapter {f} for instance={d}\n", .{ prefix, @tagName(adapter.kind), std.zig.fmtString(actual), adapter.function.index() });
        } else if (selected) {
            try w.print("{s}native {s} adapter {f}: no standalone function body in optimized artifact\n", .{ prefix, @tagName(adapter.kind), std.zig.fmtString(actual) });
        }
    }
    // Shared symbol aliases can have several source owners. A selected owner
    // wins over an omitted owner; ownership never comes from native spelling.
    for (roots, blocked) |root, *omit| if (root) {
        omit.* = false;
    };
    const included = try native.closure(gpa, index, format, roots, blocked);
    defer gpa.free(included);
    try native.writeProjection(w, index, included);
}

test "native inspection retains reachable generated support without assigning it source ownership" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = @import("../diagnostics/sink.zig").Sink.init(gpa);
    var names: @import("../support/interner.zig").Interner = .empty;
    var parsing = @import("../parser/parser.zig").Modules.init(gpa, &sink, &names);
    defer parsing.deinit();
    const decls = try parsing.add(&.{.{ .file = .from(0), .source = .{ .path = "project/main.lin", .text = "fn chosen() {} fn omitted() {} extern fn provider()" } }});
    const ast = try parsing.finish();
    var modules = [_]@import("../syntax/program.zig").Module{
        .{ .name = "project", .dir = "project", .files = &.{.from(0)}, .decls = decls, .imports = &.{} },
    };
    const source: @import("../syntax/program.zig").Program = .{ .modules = &modules, .ast = ast };
    var expanded = try ExpandedProgram.borrowSource(gpa, &source);
    // Only identity tables are consumed: native bodies are the optimizer text.
    var functions: [4]@import("../mir/mir.zig").Mir = undefined;
    var spellings = [_][]const u8{ "chosen", "support", "omitted", "provider" };
    var types = try @import("../sema/types.zig").Typing.Builder.init(gpa);
    const module: Module = .{
        .functions = &functions,
        .external = &.{ false, false, false, true },
        .bytes = &.{},
        .names = &spellings,
        .types = types.view(),
        .origins = &.{ .{ .decl = .at(decls.start) }, .{ .decl = .none }, .{ .decl = .at(decls.start + 1) }, .{ .decl = .at(decls.start + 2) } },
        .layouts = &.{},
        .entry = .none,
    };
    var primary = [_]?[]const u8{ "chosen", "support", "omitted", "provided" };
    const symbols: backend.NativeSymbols = .{ .primary = &primary, .adapters = &.{} };
    const text =
        \\@payload = private constant [4 x i8] c"data"
        \\define void @chosen() {
        \\  call void @support()
        \\  call void @provided()
        \\  call void @omitted()
        \\  ret void
        \\}
        \\define void @support() {
        \\  ret void
        \\}
        \\define void @provided() {
        \\  %value = load i8, ptr @payload
        \\  ret void
        \\}
        \\define void @omitted() {
        \\  ret void
        \\}
        \\
    ;
    var out: std.Io.Writer.Allocating = .init(gpa);
    try write(gpa, &out.writer, &expanded, &module, symbols, text, .{ .function = "chosen" }, .llvm);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "define void @provided()") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "@payload = private constant") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "define void @support()") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "define void @omitted()") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "source declaration omitted") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "source declaration support") == null);

    // Authored benchmark/test bodies can disappear into the generated entry.
    // Keep that real execution root by default without claiming its source
    // provenance, and do not manufacture it for a selected missing body.
    var executable = module;
    executable.entry = .at(1);
    const optimized =
        \\define void @support() {
        \\  call void @provided()
        \\  ret void
        \\}
        \\define void @provided() {
        \\  ret void
        \\}
    ;
    out.clearRetainingCapacity();
    try write(gpa, &out.writer, &expanded, &executable, symbols, optimized, .{}, .llvm);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "define void @support()") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "source declaration support") == null);
    out.clearRetainingCapacity();
    try write(gpa, &out.writer, &expanded, &executable, symbols, optimized, .{ .function = "chosen" }, .llvm);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "define void @support()") == null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "no standalone function body") != null);
}

test "native linkage spelling respects the explicit assembler name marker" {
    const cases = [_]struct { name: []const u8, darwin: bool, format: native.Format, expected: []const u8 }{
        .{ .name = "plain", .darwin = false, .format = .assembly, .expected = "plain" },
        .{ .name = "plain", .darwin = true, .format = .assembly, .expected = "_plain" },
        .{ .name = "\x01physical", .darwin = true, .format = .assembly, .expected = "physical" },
        .{ .name = "\x01physical", .darwin = false, .format = .assembly, .expected = "physical" },
        .{ .name = "\x01physical", .darwin = false, .format = .llvm, .expected = "\x01physical" },
    };
    for (cases) |one| {
        const index: native.Index = .{ .text = "", .entities = &.{}, .darwin = one.darwin, .by_name = .empty };
        const name = try nativeName(std.testing.allocator, index, one.name, one.format);
        defer std.testing.allocator.free(name);
        try std.testing.expectEqualStrings(one.expected, name);
    }
}
