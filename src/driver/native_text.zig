//! A span/reference index over the production optimizer's text. It knows native
//! syntax, never source ownership. Entity text is borrowed and printed verbatim.
const std = @import("std");

pub const Format = enum { llvm, assembly };
pub const Entity = struct {
    name: []const u8,
    start: usize,
    end: usize,
    body: bool,
    alias: bool = false,
};
pub const Index = struct {
    text: []const u8,
    entities: []Entity,
    darwin: bool,
    by_name: std.StringHashMapUnmanaged(usize),

    pub fn deinit(self: Index, gpa: std.mem.Allocator) void {
        for (self.entities) |entity| gpa.free(entity.name);
        gpa.free(self.entities);
        var names = self.by_name;
        names.deinit(gpa);
    }

    pub fn find(self: Index, name: []const u8) ?usize {
        return self.by_name.get(name);
    }
};

const Name = struct { text: []const u8, end: usize };

fn symbolByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '.' or c == '$' or c == '-';
}

/// LLVM quoted identifiers use hex escapes; assembly quoted identifiers use
/// backslash quoting. Names alone are decoded, never their enclosing text.
fn nameAt(gpa: std.mem.Allocator, text: []const u8, start: usize, format: Format) !Name {
    if (start >= text.len) return error.UnsupportedNativeText;
    if (text[start] != '"') {
        var end = start;
        while (end < text.len and symbolByte(text[end])) : (end += 1) {}
        if (end == start) return error.UnsupportedNativeText;
        return .{ .text = try gpa.dupe(u8, text[start..end]), .end = end };
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var at = start + 1;
    while (at < text.len) : (at += 1) {
        const c = text[at];
        if (c == '"') return .{ .text = try out.toOwnedSlice(gpa), .end = at + 1 };
        if (c != '\\') {
            try out.append(gpa, c);
        } else if (format == .llvm) {
            if (at + 2 >= text.len) return error.UnsupportedNativeText;
            const value = std.fmt.parseInt(u8, text[at + 1 ..][0..2], 16) catch return error.UnsupportedNativeText;
            try out.append(gpa, value);
            at += 2;
        } else {
            at += 1;
            if (at >= text.len) return error.UnsupportedNativeText;
            try out.append(gpa, text[at]);
        }
    }
    return error.UnsupportedNativeText;
}

fn assemblyCommentStart(line: []const u8, at: usize) bool {
    const c = line[at];
    return c == ';' or (c == '/' and at + 1 < line.len and line[at + 1] == '/') or
        (c == '#' and (at + 1 == line.len or std.ascii.isWhitespace(line[at + 1]) or line[at + 1] == '#'));
}

fn directive(line: []const u8, name: []const u8) bool {
    return std.mem.startsWith(u8, line, name) and (line.len == name.len or std.ascii.isWhitespace(line[name.len]));
}

fn assemblyComment(line: []const u8) []const u8 {
    var quoted = false;
    var at: usize = 0;
    while (at < line.len) : (at += 1) {
        const c = line[at];
        if (quoted and c == '\\' and at + 1 < line.len) {
            at += 1;
        } else if (c == '"') {
            quoted = !quoted;
        } else if (!quoted and assemblyCommentStart(line, at)) {
            return line[at + 1 ..];
        }
    }
    return "";
}

pub fn parse(gpa: std.mem.Allocator, text: []const u8, format: Format) !Index {
    var entities: std.ArrayList(Entity) = .empty;
    errdefer {
        for (entities.items) |entity| gpa.free(entity.name);
        entities.deinit(gpa);
    }
    var active: ?usize = null;
    var executable_section = false;
    var darwin = false;
    var apple_section = false;
    var start: usize = 0;
    while (start < text.len) {
        const end = if (std.mem.indexOfScalarPos(u8, text, start, '\n')) |at| at + 1 else text.len;
        const line = std.mem.trim(u8, text[start..end], " \t\r\n");
        const comment = if (format == .assembly) assemblyComment(line) else "";
        if (format == .assembly) {
            if (directive(line, ".build_version")) {
                var words = std.mem.tokenizeAny(u8, line, " \t,");
                _ = words.next();
                const platform = words.next() orelse return error.UnsupportedNativeText;
                if (!std.mem.eql(u8, platform, "macos")) return error.UnsupportedNativeText;
                darwin = true;
            }
            if (directive(line, ".macosx_version_min")) darwin = true;
            if (directive(line, ".ios_version_min") or directive(line, ".tvos_version_min") or directive(line, ".watchos_version_min")) return error.UnsupportedNativeText;
            if (directive(line, ".section") and (std.mem.indexOf(u8, line, "__TEXT,") != null or std.mem.indexOf(u8, line, "__DATA,") != null or std.mem.indexOf(u8, line, "__DATA_CONST,") != null)) apple_section = true;
            if (std.mem.eql(u8, line, ".text")) executable_section = true;
            if (std.mem.eql(u8, line, ".data") or std.mem.eql(u8, line, ".bss")) executable_section = false;
            if (std.mem.startsWith(u8, line, ".section")) executable_section = std.mem.indexOf(u8, line, "__TEXT,__text") != null or std.mem.indexOf(u8, line, ".text") != null or std.mem.indexOf(u8, line, "\"ax\"") != null;
        }
        if (format == .llvm) {
            if (active) |id| {
                if (std.mem.eql(u8, line, "}")) {
                    entities.items[id].end = end;
                    active = null;
                }
            } else if (std.mem.startsWith(u8, line, "define ") or std.mem.startsWith(u8, line, "@")) {
                const body = std.mem.startsWith(u8, line, "define ");
                const marker = std.mem.indexOfScalar(u8, line, '@') orelse return error.UnsupportedNativeText;
                const name = try nameAt(gpa, line, marker + 1, format);
                errdefer gpa.free(name.text);
                try entities.append(gpa, .{ .name = name.text, .start = start, .end = end, .body = body, .alias = !body and (std.mem.indexOf(u8, line, " alias ") != null or std.mem.indexOf(u8, line, " ifunc ") != null) });
                if (body) active = entities.items.len - 1;
            }
        } else if (std.mem.indexOf(u8, comment, "-- Begin function") != null) {
            if (active) |id| {
                if (entities.items[id].body) return error.UnsupportedNativeText;
                entities.items[id].end = start;
            }
            // The actual label, not the comment's display name, supplies identity.
            try entities.append(gpa, .{ .name = try gpa.dupe(u8, ""), .start = start, .end = end, .body = true });
            active = entities.items.len - 1;
        } else if (active != null and entities.items[active.?].body) {
            const id = active.?;
            if (std.mem.indexOf(u8, comment, "-- End function") != null) {
                if (entities.items[id].name.len == 0) return error.UnsupportedNativeText;
                entities.items[id].end = end;
                active = null;
            } else if (entities.items[id].name.len == 0 and executable_section and line.len != 0 and line[0] != '.') {
                const name = nameAt(gpa, line, 0, format) catch return error.UnsupportedNativeText;
                if (name.end >= line.len or line[name.end] != ':') {
                    gpa.free(name.text);
                    return error.UnsupportedNativeText;
                }
                gpa.free(entities.items[id].name);
                entities.items[id].name = name.text;
            }
        } else {
            if (std.mem.eql(u8, line, ".cfi_startproc")) return error.UnsupportedNativeText;
            const declaration = for ([_][]const u8{ ".type", ".globl", ".global", ".local", ".weak", ".hidden", ".protected", ".weak_definition", ".private_extern", ".p2align", ".balign", ".align" }) |name| {
                if (directive(line, name)) break true;
            } else false;
            if (declaration) {
                if (active) |id| entities.items[id].end = start;
                active = null;
            }
            const alias_start: ?usize = if (std.mem.startsWith(u8, line, ".set ") or std.mem.startsWith(u8, line, ".set\t")) 5 else null;
            if (alias_start) |at| {
                if (active) |id| entities.items[id].end = start;
                active = null;
                const name = try nameAt(gpa, line, std.mem.indexOfNonePos(u8, line, at, " \t") orelse return error.UnsupportedNativeText, format);
                errdefer gpa.free(name.text);
                try entities.append(gpa, .{ .name = name.text, .start = start, .end = end, .body = false, .alias = true });
                start = end;
                continue;
            }
            const label: ?Name = if (line.len > 0 and line[0] != ';' and line[0] != '#' and !std.mem.startsWith(u8, line, "//")) blk: {
                const name = try nameAt(gpa, line, 0, format);
                if (name.end < line.len and line[name.end] == ':') break :blk name;
                gpa.free(name.text);
                break :blk null;
            } else null;
            const section = std.mem.startsWith(u8, line, ".section") or std.mem.eql(u8, line, ".text") or std.mem.eql(u8, line, ".data") or std.mem.eql(u8, line, ".bss");
            if (label != null or section) {
                if (active) |id| entities.items[id].end = start;
                active = null;
            }
            if (label) |name| {
                errdefer gpa.free(name.text);
                if (executable_section) return error.UnsupportedNativeText;
                try entities.append(gpa, .{ .name = name.text, .start = start, .end = end, .body = false });
                active = entities.items.len - 1;
            }
            if (active) |id| entities.items[id].end = end;
        }
        start = end;
    }
    if (active) |id| if (entities.items[id].body) return error.UnsupportedNativeText;
    if (apple_section and !darwin) return error.UnsupportedNativeText;
    var by_name: std.StringHashMapUnmanaged(usize) = .empty;
    errdefer by_name.deinit(gpa);
    for (entities.items, 0..) |entity, i| {
        const held = try by_name.getOrPut(gpa, entity.name);
        if (held.found_existing) return error.UnsupportedNativeText;
        held.value_ptr.* = i;
    }
    return .{ .text = text, .entities = try entities.toOwnedSlice(gpa), .by_name = by_name, .darwin = darwin };
}

test "native text indexes optimized LLVM bodies, aliases and constants without interpreting strings" {
    const text =
        \\target triple = "arm64-apple-macosx14.0.0"
        \\@"visible\22name" = private constant [8 x i8] c"@hidden\00"
        \\@alias = alias i8, ptr @"visible\22name"
        \\define i8 @marker(i64 %index) {
        \\entry:
        \\  %value = load i8, ptr @alias
        \\  ret i8 %value
        \\}
        \\define void @unrelated() {
        \\  ret void
        \\}
        \\
    ;
    const index = try parse(std.testing.allocator, text, .llvm);
    defer index.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 4), index.entities.len);
    try std.testing.expect(index.find("visible\"name") != null);
    const marker = index.entities[index.find("marker").?];
    try std.testing.expect(marker.body);
    try std.testing.expectEqualStrings("define i8 @marker(i64 %index) {\nentry:\n  %value = load i8, ptr @alias\n  ret i8 %value\n}\n", text[marker.start..marker.end]);
}

test "native text assembly boundaries retain every internal instruction and local label" {
    const text =
        \\ .build_version macos, 14, 0
        \\ .section __TEXT,__text,regular,pure_instructions
        \\ .globl _marker ; -- Begin function marker
        \\_marker: ; @marker
        \\ .cfi_startproc
        \\Linside:
        \\ adrp x0, _constant@PAGE
        \\ ret
        \\ .cfi_endproc
        \\ ; -- End function
        \\ .section __TEXT,__const
        \\_constant:
        \\ .ascii "_unrelated"
        \\
    ;
    const index = try parse(std.testing.allocator, text, .assembly);
    defer index.deinit(std.testing.allocator);
    try std.testing.expect(index.darwin);
    try std.testing.expectEqual(@as(usize, 2), index.entities.len);
    const marker = index.entities[index.find("_marker").?];
    try std.testing.expect(marker.body);
    try std.testing.expect(std.mem.indexOf(u8, text[marker.start..marker.end], "Linside:\n adrp x0, _constant@PAGE\n ret") != null);
}

/// Follow actual native symbol references, leaving omitted source bodies out.
pub fn closure(gpa: std.mem.Allocator, index: Index, format: Format, roots: []const bool, blocked: []const bool) ![]bool {
    std.debug.assert(roots.len == index.entities.len and blocked.len == roots.len);
    const included = try gpa.dupe(bool, roots);
    errdefer gpa.free(included);
    var queue: std.ArrayList(usize) = .empty;
    defer queue.deinit(gpa);
    for (roots, 0..) |root, i| if (root) try queue.append(gpa, i);
    var cursor: usize = 0;
    while (cursor < queue.items.len) : (cursor += 1) {
        const entity = index.entities[queue.items[cursor]];
        const source = index.text[entity.start..entity.end];
        var lines = std.mem.splitScalar(u8, source, '\n');
        while (lines.next()) |line| {
            const trimmed = std.mem.trimStart(u8, line, " \t");
            if (format == .assembly and (std.mem.startsWith(u8, trimmed, ".ascii") or std.mem.startsWith(u8, trimmed, ".asciz") or std.mem.startsWith(u8, trimmed, ".string"))) continue;
            var at: usize = 0;
            while (at < line.len) {
                const c = line[at];
                if ((format == .llvm and c == ';') or (format == .assembly and assemblyCommentStart(line, at))) break;
                if (format == .llvm) {
                    if (c == '@') {
                        const name = try nameAt(gpa, line, at + 1, format);
                        defer gpa.free(name.text);
                        try follow(gpa, index, name.text, included, blocked, entity.alias, &queue);
                        at = name.end;
                        continue;
                    }
                    if (c == '"') {
                        at += 1;
                        while (at < line.len and line[at] != '"') : (at += 1) {
                            if (line[at] == '\\' and at + 1 < line.len) at += 1;
                        }
                    }
                } else if (c == '"' or std.ascii.isAlphabetic(c) or c == '_' or c == '.' or c == '$') {
                    const name = try nameAt(gpa, line, at, format);
                    defer gpa.free(name.text);
                    try follow(gpa, index, name.text, included, blocked, entity.alias, &queue);
                    at = name.end;
                    continue;
                }
                at += 1;
            }
        }
    }
    return included;
}

fn follow(gpa: std.mem.Allocator, index: Index, name: []const u8, included: []bool, blocked: []const bool, from_alias: bool, queue: *std.ArrayList(usize)) !void {
    const target = index.find(name) orelse return;
    if (included[target] or (blocked[target] and !from_alias)) return;
    included[target] = true;
    try queue.append(gpa, target);
}

/// Original offsets define the projection; no body instruction is interpreted
/// or rewritten. Nonentity directives and metadata retain their original order.
pub fn writeProjection(w: *std.Io.Writer, index: Index, included: []const bool) std.Io.Writer.Error!void {
    var cursor: usize = 0;
    for (index.entities, included) |entity, keep| {
        try w.writeAll(index.text[cursor..entity.start]);
        if (keep) try w.writeAll(index.text[entity.start..entity.end]);
        cursor = entity.end;
    }
    try w.writeAll(index.text[cursor..]);
}

test "native text closure follows support and aliases but excludes literal and omitted source edges" {
    const text =
        \\@message = private constant [9 x i8] c"@unused\00"
        \\@unused = private constant i8 0
        \\@alias = alias i8, ptr @message
        \\define i8 @selected() {
        \\  %answer = call i8 @support(ptr @alias)
        \\  call void @omitted()
        \\  ret i8 %answer
        \\}
        \\define i8 @support(ptr %p) {
        \\  %answer = load i8, ptr %p
        \\  ret i8 %answer
        \\}
        \\define void @omitted() {
        \\  ret void
        \\}
        \\
    ;
    const gpa = std.testing.allocator;
    const index = try parse(gpa, text, .llvm);
    defer index.deinit(gpa);
    const roots = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(roots);
    @memset(roots, false);
    roots[index.find("selected").?] = true;
    const blocked = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(blocked);
    @memset(blocked, false);
    blocked[index.find("omitted").?] = true;
    const included = try closure(gpa, index, .llvm, roots, blocked);
    defer gpa.free(included);
    for ([_][]const u8{ "selected", "support", "alias", "message" }) |name| try std.testing.expect(included[index.find(name).?]);
    try std.testing.expect(!included[index.find("unused").?]);
    try std.testing.expect(!included[index.find("omitted").?]);
}

test "native text rejects assembly function syntax without reliable boundaries" {
    try std.testing.expectError(error.UnsupportedNativeText, parse(std.testing.allocator,
        \\ .text
        \\ .globl marker
        \\marker:
        \\ .cfi_startproc
        \\ ret
        \\ .cfi_endproc
        \\
    , .assembly));
}

test "native text assembly aliases retain their actual definition closure" {
    const text =
        \\ .text
        \\ .globl body # -- Begin function body
        \\body:
        \\ ret
        \\ # -- End function
        \\ .globl published
        \\ .set published, body
        \\
    ;
    const gpa = std.testing.allocator;
    const index = try parse(gpa, text, .assembly);
    defer index.deinit(gpa);
    try std.testing.expect(index.find("published") != null);
    const roots = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(roots);
    @memset(roots, false);
    roots[index.find("published").?] = true;
    // A native alias shares the actual body even when its other source owner
    // is outside the requested scope. Ordinary calls still respect blocking.
    const blocked = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(blocked);
    @memset(blocked, false);
    blocked[index.find("body").?] = true;
    const included = try closure(gpa, index, .assembly, roots, blocked);
    defer gpa.free(included);
    try std.testing.expect(included[index.find("body").?]);
}

test "native text rejects unmarked executable labels even without CFI directives" {
    try std.testing.expectError(error.UnsupportedNativeText, parse(std.testing.allocator,
        \\ .text
        \\ .globl marker
        \\marker:
        \\ ret
        \\
    , .assembly));
}

test "native text ignores function marker words inside assembly string literals" {
    const text =
        \\ .build_version macos, 14, 0
        \\ .section __TEXT,__const
        \\_message:
        \\ .ascii "-- Begin function forged"
        \\
    ;
    const index = try parse(std.testing.allocator, text, .assembly);
    defer index.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 1), index.entities.len);
    try std.testing.expect(!index.entities[0].body);
}

test "native portability GNU AArch64 comments and local constant closure" {
    const text =
        \\ .file "input.ll"
        \\ .text
        \\ .globl marker // -- Begin function marker
        \\ .type marker,@function
        \\marker: // @marker
        \\ and x8, x0, #0x3
        \\ adrp x9, .Lmessage
        \\ add x9, x9, :lo12:.Lmessage
        \\ ldrb w0, [x9, x8]
        \\ ret
        \\.Lfunc_end0:
        \\ .size marker, .Lfunc_end0-marker
        \\ // -- End function
        \\ .type .Lmessage,@object // @message
        \\ .section .rodata.cst4,"aM",@progbits,4
        \\.Lmessage:
        \\ .ascii "show"
        \\ .size .Lmessage, 4
        \\ .type .Lunrelated,@object // @unrelated
        \\ .p2align 2, 0
        \\.Lunrelated:
        \\ .ascii "hide"
        \\ .size .Lunrelated, 4
        \\
    ;
    const gpa = std.testing.allocator;
    const index = try parse(gpa, text, .assembly);
    defer index.deinit(gpa);
    try std.testing.expect(!index.darwin);
    try std.testing.expect(index.find(".Lmessage") != null);
    try std.testing.expect(index.find(".Lunrelated") != null);
    const roots = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(roots);
    @memset(roots, false);
    roots[index.find("marker").?] = true;
    const blocked = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(blocked);
    @memset(blocked, false);
    const included = try closure(gpa, index, .assembly, roots, blocked);
    defer gpa.free(included);
    try std.testing.expect(included[index.find(".Lmessage").?]);
    try std.testing.expect(!included[index.find(".Lunrelated").?]);
    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    try writeProjection(&out.writer, index, included);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "and x8, x0, #0x3") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), ".ascii \"show\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), ".ascii \"hide\"") == null);
}

test "native portability derives Mach-O ABI from actual target directives only" {
    const gpa = std.testing.allocator;
    const legacy = try parse(gpa,
        \\ .macosx_version_min 10, 13
        \\ .section __TEXT,__const
        \\_message:
        \\ .ascii "show"
        \\
    , .assembly);
    defer legacy.deinit(gpa);
    try std.testing.expect(legacy.darwin);
    const literal = try parse(gpa,
        \\ .data
        \\message:
        \\ .ascii ".build_version macos"
        \\
    , .assembly);
    defer literal.deinit(gpa);
    try std.testing.expect(!literal.darwin);
}

test "native portability rejects unknown or missing Apple target identity" {
    try std.testing.expectError(error.UnsupportedNativeText, parse(std.testing.allocator,
        \\ .build_version ios, 13, 0
        \\ .section __TEXT,__const
        \\_message:
        \\ .ascii "show"
        \\
    , .assembly));
    try std.testing.expectError(error.UnsupportedNativeText, parse(std.testing.allocator,
        \\ .section __TEXT,__const
        \\_message:
        \\ .ascii "show"
        \\
    , .assembly));
}

test "native portability ARM hash relocation immediates remain reference operands" {
    const text =
        \\ .text
        \\ .globl marker // -- Begin function marker
        \\marker:
        \\ movz x8, #:abs_g0_nc:.Lmessage
        \\ movk x8, #:abs_g1_nc:.Lmessage
        \\ ret
        \\ // -- End function
        \\ .section .rodata
        \\.Lmessage:
        \\ .ascii "show"
        \\
    ;
    const gpa = std.testing.allocator;
    const index = try parse(gpa, text, .assembly);
    defer index.deinit(gpa);
    const roots = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(roots);
    @memset(roots, false);
    roots[index.find("marker").?] = true;
    const blocked = try gpa.alloc(bool, index.entities.len);
    defer gpa.free(blocked);
    @memset(blocked, false);
    const included = try closure(gpa, index, .assembly, roots, blocked);
    defer gpa.free(included);
    try std.testing.expect(included[index.find(".Lmessage").?]);
}

test "native portability leading constant pools retain the actual executable function identity" {
    const text =
        \\ .build_version macos, 14, 0
        \\ .section __TEXT,__literal8,8byte_literals
        \\ .p2align 3, 0 ## -- Begin function magnitude
        \\LCPI0_0:
        \\ .quad 0x7ff8000000000000
        \\ .section __TEXT,__text,regular,pure_instructions
        \\ .globl _magnitude
        \\_magnitude: ## @magnitude
        \\ movsd LCPI0_0(%rip), %xmm0
        \\ retq
        \\ ## -- End function
        \\
    ;
    const gpa = std.testing.allocator;
    const index = try parse(gpa, text, .assembly);
    defer index.deinit(gpa);
    try std.testing.expect(index.find("_magnitude") != null);
    try std.testing.expect(index.find("LCPI0_0") == null);
    const entity = index.entities[index.find("_magnitude").?];
    try std.testing.expect(entity.body);
    try std.testing.expect(std.mem.indexOf(u8, text[entity.start..entity.end], "LCPI0_0:\n .quad") != null);
    try std.testing.expect(std.mem.indexOf(u8, text[entity.start..entity.end], "movsd LCPI0_0(%rip), %xmm0\n retq") != null);
}
