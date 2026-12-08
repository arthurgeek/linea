const std = @import("std");
const slow_tests = @import("../support/slow_tests.zig");
const testing = std.testing;
const lsp = @import("lsp");

const analysis_mod = @import("analysis.zig");
const loader = @import("../driver/loader.zig");
const test_library = @import("../driver/test_library.zig");
const Analysis = analysis_mod.Analysis;
const positions = @import("positions.zig");
const references = @import("references.zig");
const uri_mod = @import("uri.zig");
const isIdentifier = @import("../lexer/lexer.zig").isIdentifier;
const ast_mod = @import("../syntax/ast.zig");
const TokenId = @import("../lexer/token.zig").TokenId;
const resolve = @import("../sema/resolve.zig");
const BindingId = resolve.BindingId;
const Kind = resolve.Kind;
const DeclId = @import("../syntax/node.zig").DeclId;
const FileId = @import("../support/source.zig").FileId;
const name_case = @import("../support/name_case.zig");

/// Why a rename was refused.
///
/// Named one by one rather than answered as a single refusal, because they
/// have nothing in common for a reader: most say the name is not the
/// programmer's to change, and one says the new spelling is not a name. A
/// client shows the message, and "cannot rename" leaves a reader guessing
/// which.
///
/// Each of these is reached by some request. A name here that no input could
/// produce would be a promise about what the server checks, kept by nothing
/// and tested by nothing.
pub const Refused = error{
    APrimitiveIsNotRenameable,
    AModuleIsNamedByItsDirectory,
    AReExportedNameIsSpelledByWhatItNames,
    ANewNameMustBeAnIdentifier,
    ANewNameMustStartInItsKindsCase,
    ALibraryNameIsNotThisWorkspaceToChange,
    AnEntryPointIsNamedByItsSpelling,
    ACallableInterfaceRelationIsNotRenameable,
    AGeneratedMemberIsNotRenameable,
    /// A use the rename rewrites would reach another binding of the new name.
    ANewNameWouldBeCapturedByAnotherBinding,
    /// A use of another binding of the new name would reach the renamed one.
    ANewNameWouldShadowAnotherBinding,
    /// The program renamed reports an error it did not.
    ANewNameWouldNotCheck,
    /// A program the rename reaches cannot be held to it: it holds the
    /// declaration elsewhere than the request's program does, it does not
    /// read the name there as one to rename, or an edit lands in a file no
    /// program checked holds. `ProgramRefusal` names it and why.
    AProgramTheRenameEditsCouldNotBeChecked,
    /// A program reaching the declaration does not load, so what the rename
    /// does to it cannot be checked. `ProgramRefusal` names it and why.
    AProgramTheRenameReachesDoesNotLoad,
    /// One file is open twice, under two spellings, with different text, so
    /// no one text says what the rename edits. `ProgramRefusal` names both.
    AFileIsOpenTwiceWithDifferentText,
};

/// An invariant a rename's edits are held to before they are returned, which
/// no input should break: reaching it is a defect in the server, refused
/// rather than written into the reader's files.
pub const Broken = error{
    /// An edit does not cover an old spelling of what is renamed, in the one
    /// text its file has.
    AnEditDoesNotCoverTheNameItRenames,
};

/// The program a refusal is about: the entry it is loaded from, and why.
pub const ProgramRefusal = struct { entry: []const u8, reason: []const u8 };

/// The first error a load of `checked` reported where the program could not
/// be assembled: a dependency its manifest names that cannot be loaded, or no
/// entry. Its modules are then not all of what it reaches, and no check of it
/// can say what a rename does to it. An error in its source is not one.
fn loadFailure(checked: *const Analysis) ?[]const u8 {
    for (checked.sink.items()) |d| {
        if (d.severity != .err) continue;
        const code = d.code orelse continue;
        if (code == .m_dependency or code == .m_entry) return d.message;
    }
    return null;
}

/// Return edits for the name under the cursor, or null if no name is selected.
///
/// Include every use in the analysis, including public declarations; `across`
/// renames in every program of a workspace.
///
/// Refuse primitive names without source declarations, generated members,
/// modules whose rename requires moving a directory, re-exports whose spelling
/// belongs to another module, and the runtime entry point. The new name must
/// lex as one identifier and cannot be a reserved word. Refuse library names
/// and trait relations that would require edits to library declarations.
/// Inactive template interfaces return null. Callable interfaces whose uses
/// cannot be paired safely are refused.
///
/// Expand shorthand pattern binders when needed: renaming `f` in `S { f }`
/// writes `S { f: new_name }`, preserving the field name.
/// Callback implementation binders are independent of contextual labels;
/// renaming either one leaves the other unchanged.
///
/// Rename a trait operation together with its supplying implementation members.
/// Parameter renames include the signature, the corresponding parameter in
/// each implementation, and named arguments. `references.spelledAlike` supplies
/// these related bindings so rename and references use the same relation.
///
/// For related declarations, preserve each site's leading `_` when the new
/// name has none. The marker records deliberate non-use in that implementation
/// and prevents an N-Unused error after renaming. For a single declaration,
/// replace the complete spelling, allowing `_spare` to become `spare`.
///
/// Order edits by module file order and source position for deterministic
/// responses. Clients can apply each file's edits from last to first to keep
/// replacement lengths from invalidating later source ranges.
///
/// Cost depends on the related names, their uses and the affected files:
/// one binding lookup, traversal of the related-name record and reverse indexes,
/// sorting the selected sites, traversal of template-member plans and their
/// parameters, one scan of each affected file's bytes, and one read of each
/// affected library file.
pub fn forPosition(
    gpa: std.mem.Allocator,
    io: std.Io,
    checked: *const Analysis,
    file: FileId,
    position: lsp.types.Position,
    encoding: lsp.offsets.Encoding,
    /// The directory the client opened, which the library's source sits under
    /// when the workspace is the compiler's own checkout.
    root: []const u8,
    new_name: []const u8,
) !?lsp.types.WorkspaceEdit {
    return forPositionReporting(gpa, io, checked, file, position, encoding, root, new_name, null);
}

/// As `forPosition`, and where a new name is refused for its case, writes the
/// kind it was held to into `refused_kind`: the one answer a server words the
/// refusal from, rather than finding the declaration again.
pub fn forPositionReporting(
    gpa: std.mem.Allocator,
    io: std.Io,
    checked: *const Analysis,
    file: FileId,
    position: lsp.types.Position,
    encoding: lsp.offsets.Encoding,
    root: []const u8,
    new_name: []const u8,
    refused_kind: ?*?name_case.Kind,
) !?lsp.types.WorkspaceEdit {
    return across(gpa, io, &.{checked}, &.{}, &.{}, file, position, encoding, root, new_name, refused_kind, null);
}

/// As `forPositionReporting`, over every program of the workspace, as one
/// change or none: `programs` holds the program the request was made in
/// first, then every other program of the workspace that could be analysed.
///
/// The programs affected are the ones holding the file that declares the
/// name. Each must load (`loadFailure`); one that does not refuses the rename
/// with `AProgramTheRenameReachesDoesNotLoad` and names itself in `unloaded`; one the rename cannot be held to refuses with
/// `AProgramTheRenameEditsCouldNotBeChecked`, named the same way. A reason is
/// allocated in `gpa`.
/// A program holding no file of the declaration is not affected, however
/// broken. Each affected program is renamed by the same rules, the edits
/// joined, and every affected program checked with the joined edits applied;
/// the edits are returned only when every one of them holds, so a library two
/// programs depend on is renamed for both or for neither.
///
/// Costs what `forPositionReporting` costs, once per affected program, and a
/// look-up of the declaring file in each other one: exact where the program
/// spells it the same way, and otherwise one canonicalisation per file of
/// that program, built once for the request (`analysis.FileIdentities`).
pub fn across(
    gpa: std.mem.Allocator,
    io: std.Io,
    programs: []const *const Analysis,
    /// The directory of each program of the workspace that could not be
    /// analysed. One that may hold the declaring file (`loader.mayHold`)
    /// refuses the rename, since its uses cannot be found.
    unanalysed: []const []const u8,
    /// The path of every document the client has open. A file open under
    /// several of them has its edits written under each, since each is a
    /// buffer the client edits and saves.
    open: []const []const u8,
    file: FileId,
    position: lsp.types.Position,
    encoding: lsp.offsets.Encoding,
    root: []const u8,
    new_name: []const u8,
    refused_kind: ?*?name_case.Kind,
    unloaded: ?*?ProgramRefusal,
) !?lsp.types.WorkspaceEdit {
    const first = programs[0];
    if (loadFailure(first)) |reason| {
        if (unloaded) |out| out.* = .{ .entry = first.made_from.entry, .reason = reason };
        return Refused.AProgramTheRenameReachesDoesNotLoad;
    }
    // What one request learns about each program's files, dropped with it.
    var request = std.heap.ArenaAllocator.init(gpa);
    defer request.deinit();
    const identities = try request.allocator().alloc(analysis_mod.FileIdentities, programs.len);
    for (programs, identities) |program, *slot| slot.* = .{ .checked = program, .io = io, .arena = request.allocator() };

    var plans: std.ArrayList(Plan) = .empty;
    defer {
        for (plans.items) |plan| plan.deinit(gpa);
        plans.deinit(gpa);
    }
    var planned: std.ArrayList(*analysis_mod.FileIdentities) = .empty;
    defer planned.deinit(gpa);
    {
        const plan = try planAt(gpa, io, first, file, position, encoding, root, new_name, refused_kind) orelse return null;
        errdefer plan.deinit(gpa);
        // `planned` first: a plan is freed by `plans` once it is in it, and
        // by the `errdefer` above until then, never by both.
        try planned.append(gpa, &identities[0]);
        try plans.append(gpa, plan);
    }

    // The declaration, by its file and byte, which is how another program
    // holding that file finds it.
    const ast = &first.program.ast;
    const declared = plans.items[0].declared[0];
    const declared_path = first.table.get(ast.fileOf(declared)).path;
    const declared_span = ast.tokenSpan(declared);
    // The reason is allocated in `gpa`, which a server passes as the arena
    // of the message it answers.
    for (unanalysed) |dir| {
        if (try loader.mayHold(gpa, io, dir, declared_path)) |reason| {
            if (unloaded) |out| out.* = .{ .entry = dir, .reason = reason };
            return Refused.AProgramTheRenameReachesDoesNotLoad;
        }
    }
    for (programs[1..], identities[1..]) |other, *known| {
        const in = try known.fileNamed(declared_path) orelse continue;
        if (loadFailure(other)) |reason| {
            if (unloaded) |out| out.* = .{ .entry = other.made_from.entry, .reason = reason };
            return Refused.AProgramTheRenameReachesDoesNotLoad;
        }
        const text = other.table.get(in).text;
        const token = tokenWithin(&other.program.ast, in, .{ .start = declared_span.start, .end = declared_span.start }, ast.tokenText(declared)) orelse {
            if (unloaded) |out| out.* = .{ .entry = other.made_from.entry, .reason = try std.fmt.allocPrint(gpa, "`{s}` does not declare `{s}` where the edited program reads it", .{ other.table.get(in).path, ast.tokenText(declared) }) };
            return Refused.AProgramTheRenameEditsCouldNotBeChecked;
        };
        const there = lsp.offsets.indexToPosition(text, other.program.ast.tokenSpan(token).start, encoding);
        const plan = try planAt(gpa, io, other, in, there, encoding, root, new_name, refused_kind) orelse {
            if (unloaded) |out| out.* = .{ .entry = other.made_from.entry, .reason = try std.fmt.allocPrint(gpa, "it does not read `{s}` in `{s}` as a name to rename", .{ ast.tokenText(declared), other.table.get(in).path }) };
            return Refused.AProgramTheRenameEditsCouldNotBeChecked;
        };
        errdefer plan.deinit(gpa);
        try planned.append(gpa, known);
        try plans.append(gpa, plan);
    }

    const edit = try joined(gpa, io, plans.items, open);
    errdefer free(gpa, edit);

    // Every edited document is one some program was checked with.
    var it = edit.changes.?.map.iterator();
    while (it.next()) |entry| {
        const path = try uri_mod.pathOf(request.allocator(), entry.key_ptr.*);
        const held = for (planned.items) |known| {
            if (try known.fileNamed(path) != null) break true;
        } else false;
        if (!held) {
            if (unloaded) |out| out.* = .{ .entry = first.made_from.entry, .reason = try std.fmt.allocPrint(gpa, "no program checked holds `{s}`, which the rename edits", .{path}) };
            return Refused.AProgramTheRenameEditsCouldNotBeChecked;
        }
    }
    for (plans.items, planned.items) |plan, known| try refuseChangedMeaning(gpa, plan.checked, known, plan.declared, new_name, edit, encoding, unloaded);

    // Each edit covers an old spelling of what is renamed, in the one text
    // its file has.
    var old_names: std.StringHashMapUnmanaged(void) = .empty;
    for (plans.items) |plan| {
        for (plan.declared) |token| try old_names.put(request.allocator(), plan.checked.program.ast.tokenText(token), {});
    }
    var covered = edit.changes.?.map.iterator();
    while (covered.next()) |entry| {
        const path = try uri_mod.pathOf(request.allocator(), entry.key_ptr.*);
        const text = for (planned.items) |known| {
            if (try known.fileNamed(path)) |held| break known.checked.table.get(held).text;
        } else unreachable;
        if (!coversOldNames(text, entry.value_ptr.*, &old_names, encoding)) return Broken.AnEditDoesNotCoverTheNameItRenames;
    }
    return edit;
}

/// Whether every edit in `edits` covers, in `text`, exactly one of
/// `old_names`.
fn coversOldNames(text: []const u8, edits: []const lsp.types.TextEdit, old_names: *const std.StringHashMapUnmanaged(void), encoding: lsp.offsets.Encoding) bool {
    for (edits) |e| {
        const start = lsp.offsets.positionToIndex(text, e.range.start, encoding);
        const end = lsp.offsets.positionToIndex(text, e.range.end, encoding);
        if (start > end or end > text.len or !old_names.contains(text[start..end])) return false;
    }
    return true;
}

test "an edit covering anything but an old name is caught" {
    var names: std.StringHashMapUnmanaged(void) = .empty;
    defer names.deinit(testing.allocator);
    try names.put(testing.allocator, "frost", {});
    const text = "pub fn frost() -> UInt8 { 1 }\n// a calendar\n";
    const on_name: lsp.types.TextEdit = .{ .range = .{ .start = .{ .line = 0, .character = 7 }, .end = .{ .line = 0, .character = 12 } }, .newText = "chill" };
    const off_name: lsp.types.TextEdit = .{ .range = .{ .start = .{ .line = 1, .character = 5 }, .end = .{ .line = 1, .character = 10 } }, .newText = "chill" };
    try testing.expect(coversOldNames(text, &.{on_name}, &names, .@"utf-16"));
    try testing.expect(!coversOldNames(text, &.{ on_name, off_name }, &names, .@"utf-16"));
}

/// What renaming the name at one place of one program edits, and the tokens
/// declaring what it renames.
const Plan = struct {
    checked: *const Analysis,
    edit: lsp.types.WorkspaceEdit,
    declared: []const TokenId,

    fn deinit(self: Plan, gpa: std.mem.Allocator) void {
        free(gpa, self.edit);
        gpa.free(self.declared);
    }
};

/// The edits of every plan, as one: a file several programs hold gets each
/// edit once, in order. Two programs may spell one file two ways -- through
/// a symlink, or in another case -- so files are told apart by identity
/// (`loader.identityOf`), and every program read one text for each
/// (`Documents.openTwiceApart`). A file's edits are written under every URI
/// in `open` that names it, since each is a buffer the client edits and
/// saves, and under the URI the first plan wrote where none does. Two plans
/// writing one range two ways would be two renames of one name, which no
/// rule here makes, and is refused.
fn joined(gpa: std.mem.Allocator, io: std.Io, plans: []const Plan, open: []const []const u8) !lsp.types.WorkspaceEdit {
    var scratch = std.heap.ArenaAllocator.init(gpa);
    defer scratch.deinit();
    const a = scratch.allocator();
    var open_by_identity: std.StringHashMapUnmanaged(std.ArrayList([]const u8)) = .empty;
    for (open) |path| {
        const slot = try open_by_identity.getOrPut(a, try loader.identityOf(a, io, path));
        if (!slot.found_existing) slot.value_ptr.* = .empty;
        try slot.value_ptr.append(a, try uri_mod.uriOf(a, path));
    }
    const Document = struct { uri: []const u8, edits: std.ArrayList(lsp.types.TextEdit) = .empty };
    var lists: std.StringArrayHashMapUnmanaged(Document) = .empty;
    for (plans) |plan| {
        var it = plan.edit.changes.?.map.iterator();
        while (it.next()) |entry| {
            const identity = try loader.identityOf(a, io, try uri_mod.pathOf(a, entry.key_ptr.*));
            const slot = try lists.getOrPut(a, identity);
            if (!slot.found_existing) slot.value_ptr.* = .{ .uri = entry.key_ptr.* };
            for (entry.value_ptr.*) |e| {
                const present = for (slot.value_ptr.edits.items) |held| {
                    if (!std.meta.eql(held.range, e.range)) continue;
                    if (!std.mem.eql(u8, held.newText, e.newText)) return Refused.ANewNameWouldNotCheck;
                    break true;
                } else false;
                if (!present) try slot.value_ptr.edits.append(a, e);
            }
        }
    }

    var changes: Changes = .empty;
    errdefer release(gpa, &changes);
    for (lists.keys(), lists.values()) |identity, *document| {
        std.mem.sort(lsp.types.TextEdit, document.edits.items, {}, earlier);
        const uris: []const []const u8 = if (open_by_identity.get(identity)) |opened| opened.items else &.{document.uri};
        for (uris) |target| {
            if (changes.contains(target)) continue;
            const uri = try gpa.dupe(u8, target);
            errdefer gpa.free(uri);
            const written = try gpa.alloc(lsp.types.TextEdit, document.edits.items.len);
            var initialized: usize = 0;
            errdefer {
                for (written[0..initialized]) |e| gpa.free(e.newText);
                gpa.free(written);
            }
            for (document.edits.items, written) |e, *w| {
                w.* = .{ .range = e.range, .newText = try gpa.dupe(u8, e.newText) };
                initialized += 1;
            }
            try changes.put(gpa, uri, written);
        }
    }
    return .{ .changes = .{ .map = changes } };
}

fn earlier(_: void, a: lsp.types.TextEdit, b: lsp.types.TextEdit) bool {
    if (a.range.start.line != b.range.start.line) return a.range.start.line < b.range.start.line;
    return a.range.start.character < b.range.start.character;
}

/// The rename of the name at `position` in one program, with every refusal
/// but the check of what the edits mean.
fn planAt(
    gpa: std.mem.Allocator,
    io: std.Io,
    checked: *const Analysis,
    file: FileId,
    position: lsp.types.Position,
    encoding: lsp.offsets.Encoding,
    root: []const u8,
    new_name: []const u8,
    refused_kind: ?*?name_case.Kind,
) !?Plan {
    const named = references.namedAt(checked, file, position, encoding);
    if (named == BindingId.none) {
        const field = references.sourceNameAt(checked, file, position, encoding);
        if (field == .none) return null;
        if (checked.uses.sourceNameIsUnpairedInterface(field)) return Refused.ACallableInterfaceRelationIsNotRenameable;
        if (checked.library[checked.program.ast.fileOf(field).index()]) return Refused.ALibraryNameIsNotThisWorkspaceToChange;
        if (!try isIdentifier(gpa, new_name)) return Refused.ANewNameMustBeAnIdentifier;
        if (breaksCase(checked.semantics.res.nameKindAt(field), new_name)) |kind| {
            if (refused_kind) |out| out.* = kind;
            return Refused.ANewNameMustStartInItsKindsCase;
        }
        const sites = try references.sourceNameSites(gpa, checked, field, true, null);
        defer gpa.free(sites);
        const edit = try editsAtSites(gpa, io, checked, sites, encoding, root, new_name, false);
        errdefer free(gpa, edit);
        return .{ .checked = checked, .edit = edit, .declared = try gpa.dupe(TokenId, &.{field}) };
    }

    // The binding introduced at no token, which is the one recognition
    // `definition` refuses to point at: nothing in source declares a primitive,
    // so there is no declaration to rewrite.
    const declared_token = checked.semantics.res.declaringToken(named);
    if (declared_token == TokenId.none) {
        return Refused.APrimitiveIsNotRenameable;
    }
    // A lambda's pattern written with no label stands at the bracket that
    // opens it, which is no name to rewrite.
    if (checked.program.ast.tokenTag(declared_token) != .identifier) return null;
    if (references.hasGeneratedSupplier(checked, named)) {
        return Refused.AGeneratedMemberIsNotRenameable;
    }
    // Template interfaces remain queryable in source but are not active. The
    // declaring token makes a parameter reference answer like its declaration;
    // the resolver's plan identifies the interface without enclosing locals.
    if (checked.semantics.expanded.isTemplateInterfaceToken(declared_token)) return null;
    if (checked.semantics.res.kindOf(named) == .parameter) {
        switch (checked.semantics.res.parameterOwner(named)) {
            .closure => |closure| if (checked.semantics.res.unpaired_template_closures.contains(closure))
                return Refused.ACallableInterfaceRelationIsNotRenameable,
            .declaration => {},
        }
    }

    // Every name this one rename has to change, which for all but a trait's
    // operation is the one under the cursor. Asked of `references`, because the
    // names a rename edits and the names a reader is shown are one answer: a
    // second reading here would rewrite a byte no highlight lit up.
    const spelled_alike = try references.spelledAlike(gpa, checked, named);
    defer gpa.free(spelled_alike);

    // Before the rest, because a library name is not this workspace's to
    // change whatever else is true of it, and because the alternative is a
    // rename reaching out of the project the editor opened and rewriting the
    // source the compiler was built from.
    //
    // Asked of every name that must change together: an implementation of a
    // library trait is this workspace's, and the signature it supplies is not,
    // so editing the member alone would leave it supplying nothing.
    for (spelled_alike) |b| {
        const declared_at = checked.semantics.res.declaringToken(b);
        if (checked.library[checked.program.ast.partOf(declared_at).file.index()]) {
            return Refused.ALibraryNameIsNotThisWorkspaceToChange;
        }
    }
    if (namesADirectory(checked.semantics.res.kindOf(named))) {
        return Refused.AModuleIsNamedByItsDirectory;
    }
    // A `use` binds the name its path ends with and offers no other spelling,
    // so the token that declares the re-export is the token naming what it
    // re-exports. Rewriting it asks the other module for a declaration of a
    // name it does not have.
    if (checked.semantics.res.isReExport(named)) {
        return Refused.AReExportedNameIsSpelledByWhatItNames;
    }
    // Which declaration the runtime calls, read from where the rule that there
    // is exactly one of them was enforced. Asking which name is the entry
    // point's would be that rule written a second time, and the two would
    // disagree the first time the spelling stopped being the whole of it.
    if (checked.semantics.res.entry != DeclId.none and
        checked.semantics.res.entry == checked.semantics.res.declIfDeclared(named))
    {
        return Refused.AnEntryPointIsNamedByItsSpelling;
    }
    if (!try isIdentifier(gpa, new_name)) return Refused.ANewNameMustBeAnIdentifier;
    if (breaksCase(recordedKind(checked, spelled_alike), new_name)) |kind| {
        if (refused_kind) |out| out.* = kind;
        return Refused.ANewNameMustStartInItsKindsCase;
    }

    const sites = try references.sitesOf(gpa, checked, spelled_alike, true, null);
    defer gpa.free(sites);

    const edit = try editsAtSites(gpa, io, checked, sites, encoding, root, new_name, spelled_alike.len > 1);
    errdefer free(gpa, edit);
    const declared = try gpa.alloc(TokenId, spelled_alike.len);
    for (spelled_alike, declared) |b, *t| t.* = checked.semantics.res.declaringToken(b);
    return .{ .checked = checked, .edit = edit, .declared = declared };
}

/// Refuses a rename that would change what the program means, by checking the
/// program the edits write. The sources are edited in memory and checked as
/// this analysis was (`analysis.rechecked`). Every name the old program wrote
/// -- in an expression, a written type, a pattern, a path, a field written by
/// its own name, a field read and an operation selected after a dot or
/// through its type -- must reach in the new program the declaration it
/// reached, moved by the edits, and no error may appear that the old program
/// did not report. A use of a renamed declaration reaching another is
/// `ANewNameWouldBeCapturedByAnotherBinding`; another name reaching a renamed
/// declaration is `ANewNameWouldShadowAnotherBinding`; a new error is
/// `ANewNameWouldNotCheck`.
///
/// Costs one check of the program and one pass over its sources' tokens, each
/// looked up by a binary search in the new program's tokens.
fn refuseChangedMeaning(
    gpa: std.mem.Allocator,
    checked: *const Analysis,
    /// Which of `checked`'s files a document of `edit` is, however its URI
    /// spells it.
    known: *analysis_mod.FileIdentities,
    renamed: []const TokenId,
    new_name: []const u8,
    edit: lsp.types.WorkspaceEdit,
    encoding: lsp.offsets.Encoding,
    /// Names `checked` and why, where the renamed program cannot be held to
    /// the old one. Its reason is allocated in `gpa`.
    refusal: ?*?ProgramRefusal,
) !void {
    const ast = &checked.program.ast;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    // Each edited source's new text, and where its edits sit in the old.
    var moves: std.StringHashMapUnmanaged([]const Move) = .empty;
    var sources: std.ArrayList(loader.InMemoryFile) = .empty;
    var it = edit.changes.?.map.iterator();
    while (it.next()) |entry| {
        // A document another program holds; `across` refuses one none holds.
        // Keyed by this program's own spelling of the file, which the URI
        // may spell another way.
        const file = try known.fileNamed(try uri_mod.pathOf(a, entry.key_ptr.*)) orelse continue;
        const path = checked.table.get(file).path;
        // A file open under two URIs has one set of edits under each.
        if (moves.contains(path)) continue;
        const text = checked.table.get(file).text;
        const edits = entry.value_ptr.*;
        const placed = try a.alloc(Move, edits.len);
        for (edits, placed) |e, *m| m.* = .{
            .start = @intCast(lsp.offsets.positionToIndex(text, e.range.start, encoding)),
            .end = @intCast(lsp.offsets.positionToIndex(text, e.range.end, encoding)),
            .written = @intCast(e.newText.len),
        };
        try moves.put(a, path, placed);
        try sources.append(a, .{ .path = path, .text = try applyTo(a, text, edits, encoding) });
    }

    var after = try analysis_mod.rechecked(gpa, checked, sources.items);
    defer after.deinit();
    const after_ast = &after.program.ast;

    for (checked.program.modules) |m| {
        if (m.library) continue;
        for (m.files) |file| {
            const path = checked.table.get(file).path;
            const part = ast.partOfFile(file) orelse continue;
            const after_file = after.fileNamed(path) orelse {
                if (refusal) |out| out.* = .{ .entry = checked.made_from.entry, .reason = try std.fmt.allocPrint(gpa, "renamed, it no longer holds `{s}`", .{path}) };
                return Refused.AProgramTheRenameEditsCouldNotBeChecked;
            };
            for (part.token_start..part.token_end) |i| {
                const token = TokenId.at(@intCast(i));
                if (ast.tokenTag(token) != .identifier) continue;
                const reached = referenceOf(checked, file, token);
                if (reached == TokenId.none) {
                    // A use that reached nothing, already spelled the new
                    // name, must not come to reach what the rename declares.
                    if (!std.mem.eql(u8, ast.tokenText(token), new_name)) continue;
                    const now = tokenWithin(after_ast, after_file, placeOf(&moves, path, ast.tokenSpan(token).start), ast.tokenText(token)) orelse continue;
                    const reaches = referenceOf(&after, after_file, now);
                    if (reaches == TokenId.none) continue;
                    const reaches_path = after.table.get(after_ast.fileOf(reaches)).path;
                    for (renamed) |r| {
                        const r_path = checked.table.get(ast.fileOf(r)).path;
                        if (!std.mem.eql(u8, r_path, reaches_path)) continue;
                        if (placeOf(&moves, r_path, ast.tokenSpan(r).start).holds(after_ast.tokenSpan(reaches).start))
                            return Refused.ANewNameWouldShadowAnotherBinding;
                    }
                    continue;
                }
                const reached_path = checked.table.get(ast.fileOf(reached)).path;
                // A declaration the expansion generated has no place the
                // edits move, and its uses answer for it.
                if (!checked.library[ast.fileOf(reached).index()] and after.fileNamed(reached_path) == null) continue;
                // A use of a renamed declaration is spelled the new way where
                // an edit rewrote it; any other name keeps its spelling.
                // A use of something the language spells alike with it, such
                // as a `use` re-exporting it, is rewritten too, so the other
                // spelling is looked for where the first is not.
                const is_renamed = std.mem.indexOfScalar(TokenId, renamed, reached) != null;
                const spelled = if (is_renamed) new_name else ast.tokenText(token);
                const other = if (is_renamed) ast.tokenText(token) else new_name;
                // A name no longer written where the edits moved it reaches
                // nothing it reached.
                const place = placeOf(&moves, path, ast.tokenSpan(token).start);
                const now = tokenWithin(after_ast, after_file, place, spelled) orelse tokenWithin(after_ast, after_file, place, other);
                const reaches = if (now) |t| referenceOf(&after, after_file, t) else TokenId.none;
                const expected = placeOf(&moves, reached_path, ast.tokenSpan(reached).start);
                const same = reaches != TokenId.none and
                    std.mem.eql(u8, after.table.get(after_ast.fileOf(reaches)).path, reached_path) and
                    expected.holds(after_ast.tokenSpan(reaches).start);
                if (same) continue;
                if (std.mem.indexOfScalar(TokenId, renamed, reached) != null) return Refused.ANewNameWouldBeCapturedByAnotherBinding;
                return Refused.ANewNameWouldShadowAnotherBinding;
            }
        }
    }

    // An error the edited program reports that the old one did not, at the
    // place the edits moved it to.
    var reported: std.StringHashMapUnmanaged(void) = .empty;
    for (checked.sink.items()) |d| {
        if (d.severity != .err) continue;
        try reported.put(a, try errorKey(a, &checked.table, &moves, d), {});
    }
    for (after.sink.items()) |d| {
        if (d.severity != .err) continue;
        if (!reported.contains(try errorKey(a, &after.table, null, d))) return Refused.ANewNameWouldNotCheck;
    }
}

/// One edit as byte offsets in the old text, and how many bytes it writes.
const Move = struct { start: u32, end: u32, written: u32 };

/// Where the byte at `offset` of the file at `path` sits once the file's
/// edits are applied; a byte inside an edit sits where the edit starts.
fn moved(moves: *const std.StringHashMapUnmanaged([]const Move), path: []const u8, offset: u32) u32 {
    const edits = moves.get(path) orelse return offset;
    var shift: i64 = 0;
    for (edits) |e| {
        if (offset < e.start) break;
        if (offset < e.end) return @intCast(@as(i64, e.start) + shift);
        shift += @as(i64, e.written) - @as(i64, e.end - e.start);
    }
    return @intCast(@as(i64, offset) + shift);
}

/// What identifies an error: its rule, its file and where its primary label
/// starts, moved by `moves` where given.
fn errorKey(a: std.mem.Allocator, table: anytype, moves: ?*const std.StringHashMapUnmanaged([]const Move), d: anytype) ![]const u8 {
    const code = if (d.code) |c| @tagName(c) else "";
    const label = d.primaryLabel() orelse return std.fmt.allocPrint(a, "{s}", .{code});
    const path = table.get(label.file).path;
    const start = if (moves) |m| moved(m, path, label.span.start) else label.span.start;
    return std.fmt.allocPrint(a, "{s} {s}:{d}", .{ code, path, start });
}

/// Where a byte of the old text sits in the new: one place, or the bytes an
/// edit wrote where the edit covered it.
const Place = struct {
    start: u32,
    end: u32,

    fn holds(self: Place, offset: u32) bool {
        return offset >= self.start and offset <= self.end;
    }
};

/// `moved`, as the bytes an edit wrote where one covered `offset`.
fn placeOf(moves: *const std.StringHashMapUnmanaged([]const Move), path: []const u8, offset: u32) Place {
    const here = moved(moves, path, offset);
    const edits = moves.get(path) orelse return .{ .start = here, .end = here };
    for (edits) |e| {
        if (offset >= e.start and offset < e.end) return .{ .start = here, .end = here + e.written };
    }
    return .{ .start = here, .end = here };
}

/// The first token of `file` starting in `place` and spelled `text`, found by
/// a binary search over the file's tokens, whose starts ascend, and a walk of
/// the few an edit wrote.
fn tokenWithin(ast: *const ast_mod.Ast, file: FileId, place: Place, text: []const u8) ?TokenId {
    const part = ast.partOfFile(file) orelse return null;
    const spans = ast.tokens.items(.span);
    var lo = part.token_start;
    var hi = part.token_end;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (spans[mid].start < place.start) lo = mid + 1 else hi = mid;
    }
    while (lo < part.token_end and place.holds(spans[lo].start)) : (lo += 1) {
        if (std.mem.eql(u8, ast.tokenText(TokenId.at(lo)), text)) return TokenId.at(lo);
    }
    return null;
}

/// The token declaring what `token` names where it is written, or `.none`
/// where it names nothing or declares what it names.
fn referenceOf(checked: *const Analysis, file: FileId, token: TokenId) TokenId {
    const ast = &checked.program.ast;
    const res = &checked.semantics.res;
    if (checked.uses.declaredAt(token) != BindingId.none and checked.uses.initializerBindingAt(token) == null) return .none;
    // A field written by its own name names the field and reads the local;
    // what a rename can move is the local.
    if (checked.uses.initializerBindingAt(token)) |b| return res.declaringToken(b);
    const field = checked.uses.sourceNameAt(token);
    if (field != .none and field != token) return field;
    const written = checked.uses.writesAt(res, token);
    if (written != BindingId.none) return res.declaringToken(written);
    var chain = checked.cursors.enclosing(ast, file, ast.tokenSpan(token).start);
    while (chain.next()) |n| switch (n) {
        .expr => |e| {
            if (ast.exprMain(e) != token) continue;
            const b = checked.uses.reachedBy(ast, res, e);
            if (b != BindingId.none) return res.declaringToken(b);
        },
        .decl, .stmt => return .none,
    };
    return .none;
}

/// The kind whose case `new_name` breaks, or null where it keeps the case of
/// `kind` or has no case to keep.
fn breaksCase(kind: ?name_case.Kind, new_name: []const u8) ?name_case.Kind {
    const k = kind orelse return null;
    const new_case = name_case.of(new_name) orelse return null;
    return if (k.case() == new_case) null else k;
}

/// The kind resolution recorded for a set of declarations spelled alike.
///
/// Read from what resolution recorded when it held each declaring token to
/// [N-Case], so a rename and the diagnostic ask one question once. A trait
/// implementation's member restates its trait's name and records no kind of
/// its own, so every declaration spelled alike is asked, and the first that
/// records one answers.
fn recordedKind(checked: *const Analysis, alike: []const BindingId) ?name_case.Kind {
    const res = &checked.semantics.res;
    for (alike) |b| {
        if (res.nameKindAt(res.declaringToken(b))) |k| return k;
    }
    return null;
}

/// Why a rename to `new_name` was refused for the case of `kind`, as the
/// diagnostic would say it: the kind, and the respelling to write instead.
/// The server shows it beside `ANewNameMustStartInItsKindsCase`, which is all
/// a refusal can carry.
pub fn caseRefusal(gpa: std.mem.Allocator, kind: name_case.Kind, new_name: []const u8) ![]u8 {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    return switch (try resolve.respelling(arena.allocator(), new_name, kind)) {
        .offered => |respelled| try std.fmt.allocPrint(gpa, "{s} start with {s}: rename it `{s}`", .{ kind.plural(), kind.case().describe(), respelled }),
        .unusable => |respelled| try std.fmt.allocPrint(gpa, "{s} start with {s}: `{s}` is not a name a program declares", .{ kind.plural(), kind.case().describe(), respelled }),
    };
}

fn editsAtSites(gpa: std.mem.Allocator, io: std.Io, checked: *const Analysis, sites: []const references.Site, encoding: lsp.offsets.Encoding, root: []const u8, new_name: []const u8, shared: bool) !lsp.types.WorkspaceEdit {
    var changes: Changes = .empty;
    errdefer release(gpa, &changes);

    // Grouped by file, which the ordering already did: a file's URI is
    // resolved once for the run and the run's offsets are converted in one
    // pass over that file. Inserted in that order too, so the answer is the
    // same object twice for one request rather than whatever a table's
    // iteration happened to hold.
    var from: usize = 0;
    while (from < sites.len) {
        const in = sites[from].file;
        var end = from;
        while (end < sites.len and sites[end].file == in) end += 1;
        const run = sites[from..end];
        from = end;

        // The one file this workspace cannot offer is the library's, and the
        // refusal above already established that this name is not the
        // library's -- nothing the library declares is edited here, and
        // nothing it holds names anything this workspace declared. So the same
        // fact answers from this side, rather than a second refusal saying it
        // in other words.
        const uri = try uri_mod.openable(gpa, io, checked, in, root) orelse
            return Refused.ALibraryNameIsNotThisWorkspaceToChange;
        errdefer gpa.free(uri);

        const offsets = try gpa.alloc(u32, run.len * 2);
        defer gpa.free(offsets);
        for (run, 0..) |s, i| {
            offsets[i * 2] = s.span.start;
            offsets[i * 2 + 1] = s.span.end;
        }

        const text = checked.program.ast.partOfFile(in).?.source;
        const places = try positions.positionsOf(gpa, text, offsets, encoding);
        defer gpa.free(places);

        const written = try gpa.alloc(lsp.types.TextEdit, run.len);
        errdefer gpa.free(written);
        var initialized: usize = 0;
        errdefer for (written[0..initialized]) |edit| gpa.free(edit.newText);
        for (written, run, 0..) |*w, site, i| {
            w.* = .{
                .range = .{ .start = places[i * 2], .end = places[i * 2 + 1] },
                .newText = try spelling(gpa, text[site.span.start..site.span.end], new_name, site, shared),
            };
            initialized += 1;
        }

        try changes.put(gpa, uri, written);
    }
    return .{ .changes = .{ .map = changes } };
}

/// What one site is written as: the new name, and whatever the bytes there say
/// about this place that the name does not carry.
///
/// The long form where the bytes name a field too: `S { f }` is `S { f: f }`
/// written short, so a binder renamed there is spelled out rather than replaced
/// -- replacing it renames the field with it and names a field the type does
/// not have.
///
/// And the `_` that marks a value deliberately unused, where the new name
/// brings none of its own -- but only while several declarations are being
/// edited together. One member of an `impl` marks a parameter its body ignores
/// while another uses it, and [N-Unused] admits no other spelling of the first;
/// the name under the marker is what the signature declares and what a call
/// writes, so the two halves move separately and only the name is the
/// programmer's to change. Where one declaration writes the name, the mark is
/// part of what the programmer asked to replace -- keeping it would make a
/// leading `_` something no rename can remove. A new name already marked is
/// written as it was given.
fn spelling(
    gpa: std.mem.Allocator,
    was: []const u8,
    new_name: []const u8,
    site: references.Site,
    /// Whether this site is one of several declarations the language holds to
    /// one spelling.
    shared: bool,
) ![]u8 {
    const marked = shared and
        std.mem.startsWith(u8, was, "_") and !std.mem.startsWith(u8, new_name, "_");
    const mark = if (marked) "_" else "";
    const separator = if (site.initializer) " = " else ": ";
    if (site.spells_a_binding) return std.fmt.allocPrint(gpa, "{s}{s}{s}", .{ new_name, separator, was });
    if (site.spells_a_field) {
        return std.fmt.allocPrint(gpa, "{s}{s}{s}{s}", .{ was, separator, mark, new_name });
    }
    return std.fmt.allocPrint(gpa, "{s}{s}", .{ mark, new_name });
}

/// Whether this kind of name is the name of something the filesystem holds.
///
/// A module is a directory, so its name is that directory's name and every
/// path spelling it is spelling the directory. Rewriting those paths produces a
/// program importing a module that is not there, and the edit that would make
/// it true -- moving the directory -- is not one a `WorkspaceEdit` of text
/// changes carries.
///
/// Written over every kind rather than as a list of the ones that are refused,
/// so a kind added later has to say which side it is on instead of being
/// renamed by default.
fn namesADirectory(kind: Kind) bool {
    return switch (kind) {
        // A value's name, and a value is written where an expression is.
        .local, .parameter, .capture, .binder, .constant, .function, .length_parameter => false,
        // A type and a trait are named in source and nowhere else. Every place
        // one is written -- as an expression, as an annotation, as a type
        // argument, as a bound, as an `impl` head -- is a site the reverse
        // index holds, so a rename of one reaches all of them.
        .declared_type, .builtin_type, .trait, .associated_type, .type_parameter, .type_alias => false,
        .module => true,
    };
}

/// What a document is edited to, by the URI a client opens it at.
const Changes = std.StringArrayHashMapUnmanaged([]const lsp.types.TextEdit);

/// Releases what `forPosition` returned.
pub fn free(gpa: std.mem.Allocator, edit: lsp.types.WorkspaceEdit) void {
    var changes = edit.changes orelse return;
    release(gpa, &changes.map);
}

fn release(gpa: std.mem.Allocator, changes: *Changes) void {
    var it = changes.iterator();
    while (it.next()) |entry| {
        for (entry.value_ptr.*) |e| gpa.free(e.newText);
        gpa.free(entry.value_ptr.*);
        gpa.free(entry.key_ptr.*);
    }
    changes.deinit(gpa);
}

/// One document's text with one document's edits applied.
///
/// What a client does with the answer, kept beside the answer: a case that
/// checks a rename has to apply it, and an applier written beside the case
/// would be a second opinion about what an edit means.
///
/// Applied from the last edit to the first, so no replacement moves a range
/// that has not been used yet. That the edits arrive in order is what makes it
/// sound, and it is why they are ordered.
pub fn applyTo(
    gpa: std.mem.Allocator,
    text: []const u8,
    edits: []const lsp.types.TextEdit,
    encoding: lsp.offsets.Encoding,
) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try out.appendSlice(gpa, text);

    var i = edits.len;
    while (i > 0) {
        i -= 1;
        const start = lsp.offsets.positionToIndex(text, edits[i].range.start, encoding);
        const end = lsp.offsets.positionToIndex(text, edits[i].range.end, encoding);
        try out.replaceRange(gpa, start, end - start, edits[i].newText);
    }
    return out.toOwnedSlice(gpa);
}

const local_program =
    \\fn twice(a: UInt8) -> UInt8 {
    \\    a + a
    \\}
    \\
    \\fn main() -> UInt8 {
    \\    let total: UInt8 = twice(1)
    \\    total + total
    \\}
    \\
;

/// Where a byte of a case's text sits, as the protocol names it.
fn at(text: []const u8, offset: usize) lsp.types.Position {
    return lsp.offsets.indexToPosition(text, offset, .@"utf-16");
}

/// The edits the answer holds for the document whose path ends this way.
fn editsFor(edit: lsp.types.WorkspaceEdit, path: []const u8) []const lsp.types.TextEdit {
    var it = edit.changes.?.map.iterator();
    while (it.next()) |entry| {
        if (std.mem.endsWith(u8, entry.key_ptr.*, path)) return entry.value_ptr.*;
    }
    return &.{};
}

test "a name is changed everywhere it is used" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "main.lin", .text = local_program },
    }, "main.lin");
    defer checked.deinit();

    const use = std.mem.lastIndexOf(u8, local_program, "total").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(local_program, use + 1), .@"utf-16", "", "sum")).?;
    defer free(gpa, edit);

    // The `let` that declared it, and both halves of the sum below it.
    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 3), edits.len);
    for (edits) |e| try testing.expectEqualStrings("sum", e.newText);

    var last: usize = 0;
    for (edits) |e| {
        const start = lsp.offsets.positionToIndex(local_program, e.range.start, .@"utf-16");
        try testing.expect(start >= last);
        last = lsp.offsets.positionToIndex(local_program, e.range.end, .@"utf-16");
    }

    const applied = try applyTo(gpa, local_program, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\fn twice(a: UInt8) -> UInt8 {
        \\    a + a
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let sum: UInt8 = twice(1)
        \\    sum + sum
        \\}
        \\
    , applied);
}

test "a type is renamed where a test inside a trait names it" {
    const gpa = testing.allocator;
    const program =
        \\trait Sized {
        \\    fn size(self: Self) -> UInt8
        \\
        \\    test "a parcel has its weight for a size" {
        \\        let parcel = Parcel { weight = 2 }
        \\        let _ = parcel.size()
        \\    }
        \\}
        \\
        \\struct Parcel {
        \\    weight: UInt8,
        \\}
        \\
        \\impl Sized for Parcel {
        \\    fn size(self: Self) -> UInt8 {
        \\        self.weight
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let parcel = Parcel { weight = 0 }
        \\    parcel.size()
        \\}
        \\
    ;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "main.lin", .text = program },
    }, "main.lin");
    defer checked.deinit();

    const use = std.mem.lastIndexOf(u8, program, "Parcel").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(program, use + 1), .@"utf-16", "", "Crate")).?;
    defer free(gpa, edit);

    // The declaration, the implementation's head, the test inside the trait
    // and `main`.
    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 4), edits.len);
    const applied = try applyTo(gpa, program, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "Parcel") == null);
    try testing.expect(std.mem.indexOf(u8, applied, "let parcel = Crate { weight = 2 }") != null);
}

test "a lambda pattern's binder is renamed and its parenthesis is not a name" {
    const gpa = testing.allocator;
    const text =
        \\fn apply[F: fn(read pair: (UInt8, UInt8)) -> UInt8](pair: (UInt8, UInt8), check: F) -> UInt8 {
        \\    check(pair)
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    apply((3, 4), |(left, right)| left + right)
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const binder = std.mem.indexOf(u8, text, "left").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, binder + 1), .@"utf-16", "", "near")).?;
    defer free(gpa, edit);
    const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "|(near, right)| near + right") != null);

    const paren = std.mem.indexOf(u8, text, "|(").? + 1;
    try testing.expectEqual(@as(?lsp.types.WorkspaceEdit, null), try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, paren), .@"utf-16", "", "near"));
}

test "a parameter's label and its pattern's binder are renamed apart" {
    const gpa = testing.allocator;
    const text =
        \\fn total(entry (entry, other): (UInt8, UInt8)) -> UInt8 {
        \\    entry + other
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    total(entry: (3, 4)) + total((1, 2))
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const file = checked.fileNamed("main.lin").?;

    // From the named argument: the label and every call that writes it.
    const argument = std.mem.indexOf(u8, text, "entry: (3").?;
    const by_label = (try forPosition(gpa, testing.io, &checked, file, at(text, argument + 1), .@"utf-16", "", "pair")).?;
    defer free(gpa, by_label);
    const relabelled = try applyTo(gpa, text, editsFor(by_label, "main.lin"), .@"utf-16");
    defer gpa.free(relabelled);
    try testing.expectEqualStrings(
        \\fn total(pair (entry, other): (UInt8, UInt8)) -> UInt8 {
        \\    entry + other
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    total(pair: (3, 4)) + total((1, 2))
        \\}
        \\
    , relabelled);

    // From the binder of the same spelling: the binder and its uses only.
    const binder = std.mem.indexOf(u8, text, "(entry,").? + 1;
    const by_binder = (try forPosition(gpa, testing.io, &checked, file, at(text, binder + 1), .@"utf-16", "", "first")).?;
    defer free(gpa, by_binder);
    const rebound = try applyTo(gpa, text, editsFor(by_binder, "main.lin"), .@"utf-16");
    defer gpa.free(rebound);
    try testing.expectEqualStrings(
        \\fn total(entry (first, other): (UInt8, UInt8)) -> UInt8 {
        \\    first + other
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    total(entry: (3, 4)) + total((1, 2))
        \\}
        \\
    , rebound);
}

test "a qualified trait is renamed at every final component" {
    const gpa = testing.allocator;
    const main_text =
        \\import protocol
        \\
        \\struct Item {}
        \\impl protocol.Marker for Item {}
        \\fn accepts[T: protocol.Marker](_: T) {}
        \\
        \\fn main() -> UInt8 {
        \\    let item: Item = .{}
        \\    accepts(item)
        \\    0
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/protocol/protocol.lin", .text = "pub trait Marker {}\n" },
    }, "app");
    defer checked.deinit();

    const main_file = checked.fileNamed("app/main.lin").?;
    const marker = std.mem.indexOf(u8, main_text, "Marker").? + 1;
    const edit = (try forPosition(gpa, testing.io, &checked, main_file, at(main_text, marker), .@"utf-16", "", "Label")).?;
    defer free(gpa, edit);

    try testing.expectEqual(@as(usize, 2), editsFor(edit, "app/main.lin").len);
    try testing.expectEqual(@as(usize, 1), editsFor(edit, "app/protocol/protocol.lin").len);
}

test "a selected function parameter is renamed independently of its structural interface" {
    const gpa = testing.allocator;
    const text =
        \\fn increment(value: UInt8) -> UInt8 { value }
        \\fn main() -> UInt8 {
        \\    let selected: fn(read value: UInt8) -> UInt8 = increment
        \\    selected(value: 2)
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "value: UInt8").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared + 1), .@"utf-16", "", "item")).?;
    defer free(gpa, edit);

    const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\fn increment(item: UInt8) -> UInt8 { item }
        \\fn main() -> UInt8 {
        \\    let selected: fn(read value: UInt8) -> UInt8 = increment
        \\    selected(value: 2)
        \\}
        \\
    , applied);
}

test "generated generic template calls do not enter source rename analysis" {
    const gpa = testing.allocator;
    const text =
        \\trait Structural {
        \\    fn value[T: Copyable](self: Self, item: T) -> T where carries(item)
        \\}
        \\fn identity[T: Copyable](item: T) -> T { copy(item) }
        \\template impl Structural {
        \\    fn value[U: Copyable](self: Self, item: U) -> U where carries(item) { let _ = borrow self; identity(item) }
        \\}
        \\@derive(Structural)
        \\struct Box {}
        \\
        \\fn rename_me(item: UInt8) -> UInt8 { item }
        \\fn main() -> UInt8 {
        \\    let box: Box = .{}
        \\    let _ = Structural.value(box, UInt8(1))
        \\    rename_me(UInt8(2))
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const parameter = std.mem.indexOf(u8, text, "item: UInt8").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, parameter + 1), .@"utf-16", "", "byte")).?;
    defer free(gpa, edit);
    try testing.expectEqual(@as(usize, 2), editsFor(edit, "main.lin").len);
}

fn expectCheckedRename(gpa: std.mem.Allocator, checked: *const Analysis, text: []const u8, offset: usize, name: []const u8) !void {
    const edit = (try forPosition(gpa, testing.io, checked, checked.program.primaryFile(), at(text, offset), .@"utf-16", "", name)).?;
    defer free(gpa, edit);
    const edits = editsFor(edit, "main.lin");
    try testing.expect(edits.len >= 2);
    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
}

test "borrow callback parameter rename keeps its own contract roots" {
    const gpa = testing.allocator;
    const text =
        \\fn observe(value: UInt8) -> borrow UInt8 where borrows(value) { borrow value }
        \\fn invoke(action: fn(read value: UInt8) -> borrow UInt8 where borrows(value), value: UInt8) -> borrow UInt8 where borrows(value) { action(value) }
        \\fn main() -> UInt8 {
        \\    let number: UInt8 = 7
        \\    let view = invoke(observe, number)
        \\    return *view
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const parameter = std.mem.indexOf(u8, text, "value: UInt8").?;
    try expectCheckedRename(gpa, &checked, text, parameter + 1, "item");
}

test "a callable-bound parameter is renamed independently of its interface" {
    const gpa = testing.allocator;
    const text =
        \\fn apply[F: fn(read value: UInt8) -> UInt8](f: F) -> UInt8 {
        \\    f(value: 1)
        \\}
        \\fn main() -> UInt8 {
        \\    apply(|value: UInt8| value)
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const lambda_parameter = std.mem.lastIndexOf(u8, text, "value: UInt8").?;
    try expectCheckedRename(gpa, &checked, text, lambda_parameter + 1, "item");
}

test "a parameter passed through a library callable bound is renamed locally" {
    const gpa = testing.allocator;
    const text =
        \\fn increment(sink item: Int64) -> Int64 { item + 1 }
        \\fn main() -> UInt8 {
        \\    let selected: fn(sink item: Int64) -> Int64 = increment
        \\    let incremented = (7..=7).map(selected)
        \\    let _: Option[Int64] = incremented.find_map(|sink item| .Some(item))
        \\    return 0
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const parameter = std.mem.indexOf(u8, text, "item: Int64").?;
    try expectCheckedRename(gpa, &checked, text, parameter + 1, "value");
}

test "a parameter stored through a library implementation generic is renamed locally" {
    const gpa = testing.allocator;
    const text =
        \\import std.mem
        \\fn increment(value: UInt64) -> UInt64 { value + 1 }
        \\fn double(value: UInt64) -> UInt64 { value * 2 }
        \\fn main() -> UInt8 {
        \\    var functions: mem.Vec[fn(value: UInt64) -> UInt64, mem.SystemAllocator] = mem.Vec.new()
        \\    let operation: fn(value: UInt64) -> UInt64 = if true { increment } else { double }
        \\    match mem.Vec.push(&functions, operation) { Ok(_) => {}, Err(_) => panic("push failed") }
        \\    let selected = match mem.Vec.remove(&functions, 0) { Some(f) => f, None => panic("missing function") }
        \\    let answer = selected(7)
        \\    match mem.Vec.finish(functions) { Ok(_) => {}, Err(_) => panic("not empty") }
        \\    UInt8(answer)
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const parameter = std.mem.indexOf(u8, text, "value: UInt64").?;
    try expectCheckedRename(gpa, &checked, text, parameter + 1, "item");
}

test "a callable alias chain into a library generic preserves local parameter rename" {
    const gpa = testing.allocator;
    const text =
        \\fn increment(sink item: Int64) -> Int64 { item + 1 }
        \\fn main() -> UInt8 {
        \\    let selected: fn(sink item: Int64) -> Int64 = increment
        \\    let forwarded = selected
        \\    let incremented = (7..=7).map(forwarded)
        \\    let _: Option[Int64] = incremented.find_map(|sink item| .Some(item))
        \\    return 0
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const parameter = std.mem.indexOf(u8, text, "item: Int64").?;
    try expectCheckedRename(gpa, &checked, text, parameter + 1, "value");
}

test "an unrelated same-signature library callable leaves function parameter rename local" {
    const gpa = testing.allocator;
    const text =
        \\fn local_increment(sink item: Int64) -> Int64 { item + 1 }
        \\fn library_increment(sink item: Int64) -> Int64 { item + 2 }
        \\fn main() -> UInt8 {
        \\    let local: fn(sink item: Int64) -> Int64 = local_increment
        \\    let _ = local(item: 1)
        \\    let library: fn(sink item: Int64) -> Int64 = library_increment
        \\    let incremented = (7..=7).map(library)
        \\    let _: Option[Int64] = incremented.find_map(|sink item| .Some(item))
        \\    return 0
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const parameter = std.mem.indexOf(u8, text, "item: Int64").?;
    try expectCheckedRename(gpa, &checked, text, parameter + 1, "value");
}

test "an unrelated same-signature library callable leaves closure parameter rename local" {
    const gpa = testing.allocator;
    const text =
        \\fn main() -> UInt8 {
        \\    let local: fn(sink item: Int64) -> Int64 = |sink item: Int64| item + 1
        \\    let _ = local(item: 1)
        \\    let library: fn(sink item: Int64) -> Int64 = |sink item: Int64| item + 2
        \\    let incremented = (7..=7).map(library)
        \\    let _: Option[Int64] = incremented.find_map(|sink item| .Some(item))
        \\    return 0
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const parameter = std.mem.indexOf(u8, text, "item: Int64| item + 1").?;
    try expectCheckedRename(gpa, &checked, text, parameter + 1, "value");
}

test "a name declared in a sibling file is changed in both" {
    const gpa = testing.allocator;

    const main_text = "fn main() -> UInt8 {\n    size() + twice()\n}\n";
    const sizes_text = "fn size() -> UInt8 {\n    1\n}\n\nfn twice() -> UInt8 {\n    size() + size()\n}\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/sizes.lin", .text = sizes_text },
    }, "app");
    defer checked.deinit();

    const wanted = checked.fileNamed("app/main.lin").?;
    const call = std.mem.indexOf(u8, main_text, "size()").? + 1;
    const edit = (try forPosition(gpa, testing.io, &checked, wanted, at(main_text, call), .@"utf-16", "", "width")).?;
    defer free(gpa, edit);

    const in_main = editsFor(edit, "app/main.lin");
    const in_sizes = editsFor(edit, "app/sizes.lin");
    try testing.expectEqual(@as(usize, 1), in_main.len);
    // The declaration and the two calls written beside it.
    try testing.expectEqual(@as(usize, 3), in_sizes.len);

    const applied = try applyTo(gpa, sizes_text, in_sizes, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        "fn width() -> UInt8 {\n    1\n}\n\nfn twice() -> UInt8 {\n    width() + width()\n}\n",
        applied,
    );
}

test "a new name another binding would answer for at a use is refused" {
    const gpa = testing.allocator;

    // Each pair is a program and the name `first` (or `helper`) is
    // renamed to. Renamed, a use the rename rewrote would reach the other
    // binding spelled that way, and the program would still check while
    // computing something else.
    const cases = [_]struct { text: []const u8, old: []const u8, new: []const u8 }{
        // A later local of the new name stands between the declaration and the use.
        .{ .text = "fn main() -> UInt8 {\n    let first: UInt8 = 1\n    let second: UInt8 = 2\n    first + second\n}\n", .old = "first", .new = "second" },
        // A local of the new name stands between the function and its call.
        .{ .text = "fn helper() -> UInt8 {\n    1\n}\n\nfn main() -> UInt8 {\n    let size: UInt8 = 2\n    helper() + size\n}\n", .old = "helper", .new = "size" },
    };
    for (cases) |case| {
        var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = case.text }}, "main.lin");
        defer checked.deinit();
        const declared = std.mem.indexOf(u8, case.text, case.old).?;
        try testing.expectError(
            Refused.ANewNameWouldBeCapturedByAnotherBinding,
            forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(case.text, declared + 1), .@"utf-16", "", case.new),
        );
    }
}

test "a new name another binding would answer for is refused where the program already has errors" {
    const gpa = testing.allocator;

    // Each program already reports an error the rename does not touch: a
    // name nothing declares, or a value of the wrong type.
    const errors = [_][]const u8{ "missing", "true" };
    for (errors) |wrong| {
        const text = try std.fmt.allocPrint(gpa, "fn main() -> UInt8 {{\n    let first: UInt8 = 1\n    let second: UInt8 = 2\n    let _: UInt8 = {s}\n    first + second\n}}\n", .{wrong});
        defer gpa.free(text);
        var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
        defer checked.deinit();
        try testing.expect(checked.sink.hasErrors());
        const declared = std.mem.indexOf(u8, text, "first").?;
        try testing.expectError(
            Refused.ANewNameWouldBeCapturedByAnotherBinding,
            forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared + 1), .@"utf-16", "", "second"),
        );

        // A call the rename would hand from the trait's `score` to the
        // type's own operation.
        const calls = try std.fmt.allocPrint(gpa,
            \\trait Score {{
            \\    fn score(self: Self) -> UInt8
            \\}}
            \\
            \\struct P {{ x: UInt8 }}
            \\
            \\impl Score for P {{
            \\    fn score(self: Self) -> UInt8 {{
            \\        self.x - 2
            \\    }}
            \\}}
            \\
            \\impl P {{
            \\    fn bonus(self: Self) -> UInt8 {{
            \\        self.x + 2
            \\    }}
            \\}}
            \\
            \\fn main() -> UInt8 {{
            \\    let p = P {{ x = 3 }}
            \\    let _: UInt8 = {s}
            \\    p.score() + p.bonus() + p.x
            \\}}
            \\
        , .{wrong});
        defer gpa.free(calls);
        var called = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = calls }}, "main.lin");
        defer called.deinit();
        try testing.expect(called.sink.hasErrors());
        const bonus = std.mem.indexOf(u8, calls, "fn bonus").? + "fn ".len;
        try testing.expectError(
            Refused.ANewNameWouldShadowAnotherBinding,
            forPosition(gpa, testing.io, &called, called.fileNamed("main.lin").?, at(calls, bonus + 1), .@"utf-16", "", "score"),
        );
    }
}

test "a new name a use that reaches nothing would reach is refused" {
    const gpa = testing.allocator;

    // Each program writes a name that reaches nothing, which is an error.
    // Renaming a declaration to that name would make the use reach it, and
    // the error would go away by changing what the program says.
    const cases = [_]struct { text: []const u8, old: []const u8, new: []const u8 }{
        .{ .text = "fn main() -> UInt8 {\n    let first: UInt8 = 1\n    let third: UInt8 = later\n    first + third\n}\n", .old = "first", .new = "later" },
        .{ .text = "struct P { x: UInt8 }\n\nimpl P {\n    fn bonus(self: Self) -> UInt8 {\n        self.x\n    }\n}\n\nfn main() -> UInt8 {\n    let p = P { x = 3 }\n    p.score() + p.bonus()\n}\n", .old = "bonus", .new = "score" },
    };
    for (cases) |case| {
        var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = case.text }}, "main.lin");
        defer checked.deinit();
        try testing.expect(checked.sink.hasErrors());
        const declared = std.mem.indexOf(u8, case.text, case.old).?;
        try testing.expectError(
            Refused.ANewNameWouldShadowAnotherBinding,
            forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(case.text, declared + 1), .@"utf-16", "", case.new),
        );
    }
}

test "a new name that would answer for another binding's use is refused" {
    const gpa = testing.allocator;

    // Renamed, the binding would stand between another binding of the new
    // name and a use of it, and that use would reach the renamed one.
    const cases = [_]struct { text: []const u8, old: []const u8, new: []const u8 }{
        .{ .text = "fn main() -> UInt8 {\n    let second: UInt8 = 2\n    let first: UInt8 = 1\n    first + second\n}\n", .old = "first", .new = "second" },
        .{ .text = "fn size() -> UInt8 {\n    1\n}\n\nfn main() -> UInt8 {\n    let n: UInt8 = 2\n    n + size()\n}\n", .old = "n", .new = "size" },
    };
    for (cases) |case| {
        var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = case.text }}, "main.lin");
        defer checked.deinit();
        const site = std.mem.lastIndexOf(u8, case.text, case.old).?;
        try testing.expectError(
            Refused.ANewNameWouldShadowAnotherBinding,
            forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(case.text, site + 1), .@"utf-16", "", case.new),
        );
    }
}

test "a new name that would change which type a written type names is refused" {
    const gpa = testing.allocator;

    // A type parameter is in scope across its function, signature included:
    // `T` renamed to `Unit` would stand for the parameter's type where
    // `_: Unit` names the struct, and the struct renamed to `T` would be
    // reached as the type parameter there.
    const text =
        \\struct Unit { n: UInt8 }
        \\
        \\fn pick[T](x: T, _: Unit) -> T {
        \\    x
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    pick(1, .{ n = 2 })
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const file = checked.fileNamed("main.lin").?;

    const parameter = std.mem.indexOf(u8, text, "[T]").? + 1;
    try testing.expectError(
        Refused.ANewNameWouldShadowAnotherBinding,
        forPosition(gpa, testing.io, &checked, file, at(text, parameter), .@"utf-16", "", "Unit"),
    );
    const declared = std.mem.indexOf(u8, text, "Unit").?;
    try testing.expectError(
        Refused.ANewNameWouldBeCapturedByAnotherBinding,
        forPosition(gpa, testing.io, &checked, file, at(text, declared + 1), .@"utf-16", "", "T"),
    );
}

test "a new name that would change which operation a call reaches is refused" {
    const gpa = testing.allocator;

    // A call reaches the type's own operation before a trait's. Renaming the
    // own `bonus` to `score` would take `p.score()` from the trait, and
    // renaming the trait's `score` to `bonus` would hand its call to the
    // type's own `bonus`. Either program checks, and computes something else.
    const text =
        \\trait Score {
        \\    fn score(self: Self) -> UInt8
        \\}
        \\
        \\struct P { x: UInt8 }
        \\
        \\impl Score for P {
        \\    fn score(self: Self) -> UInt8 {
        \\        self.x - 2
        \\    }
        \\}
        \\
        \\impl P {
        \\    fn bonus(self: Self) -> UInt8 {
        \\        self.x + 2
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p = P { x = 3 }
        \\    p.score() + p.bonus() + p.x
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const file = checked.fileNamed("main.lin").?;

    const bonus = std.mem.indexOf(u8, text, "fn bonus").? + "fn ".len;
    try testing.expectError(
        Refused.ANewNameWouldShadowAnotherBinding,
        forPosition(gpa, testing.io, &checked, file, at(text, bonus + 1), .@"utf-16", "", "score"),
    );
    const score = std.mem.indexOf(u8, text, "fn score").? + "fn ".len;
    try testing.expectError(
        Refused.ANewNameWouldBeCapturedByAnotherBinding,
        forPosition(gpa, testing.io, &checked, file, at(text, score + 1), .@"utf-16", "", "bonus"),
    );
}

test "a new name that would change what a call written through its type reaches is refused" {
    const gpa = testing.allocator;

    // `P.score(p)` reaches the trait's `score` while the type declares none;
    // the type's own `bonus` renamed to `score` would take it.
    const text =
        \\trait Score {
        \\    fn score(self: Self) -> UInt8
        \\}
        \\
        \\struct P { x: UInt8 }
        \\
        \\impl Score for P {
        \\    fn score(self: Self) -> UInt8 {
        \\        self.x + 10
        \\    }
        \\}
        \\
        \\impl P {
        \\    fn bonus(self: Self) -> UInt8 {
        \\        self.x + 20
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p = P { x = 3 }
        \\    let q = P { x = 4 }
        \\    P.score(p) + q.bonus()
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const bonus = std.mem.indexOf(u8, text, "fn bonus").? + "fn ".len;
    try testing.expectError(
        Refused.ANewNameWouldShadowAnotherBinding,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, bonus + 1), .@"utf-16", "", "score"),
    );
}

test "a new name that would change what a call in another module reaches is refused" {
    const gpa = testing.allocator;

    // The call is written in `main.lin`, which holds no site of the rename.
    const lib =
        \\pub trait Score {
        \\    fn score(self: Self) -> UInt8
        \\}
        \\
        \\pub struct P { x: UInt8 }
        \\
        \\impl Score for P {
        \\    fn score(self: Self) -> UInt8 {
        \\        self.x + 10
        \\    }
        \\}
        \\
        \\impl P {
        \\    pub fn bonus(self: Self) -> UInt8 {
        \\        self.x + 20
        \\    }
        \\
        \\    pub fn make(x: UInt8) -> P {
        \\        .{ x = x }
        \\    }
        \\}
        \\
    ;
    const main =
        \\import lib
        \\
        \\use lib.Score
        \\
        \\fn main() -> UInt8 {
        \\    let p = lib.P.make(3)
        \\    p.score()
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main },
        .{ .path = "app/lib/lib.lin", .text = lib },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const bonus = std.mem.indexOf(u8, lib, "fn bonus").? + "fn ".len;
    try testing.expectError(
        Refused.ANewNameWouldShadowAnotherBinding,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("app/lib/lib.lin").?, at(lib, bonus + 1), .@"utf-16", "", "score"),
    );
}

test "a new name a field of the same spelling leaves alone is accepted" {
    const gpa = testing.allocator;

    // `p.x` reads the field, which no operation's name reaches, so the
    // operation may be named `x`.
    const text =
        \\struct P { x: UInt8 }
        \\
        \\impl P {
        \\    fn bonus(self: Self) -> UInt8 {
        \\        self.x + 2
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p = P { x = 3 }
        \\    p.bonus() + p.x
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const bonus = std.mem.indexOf(u8, text, "fn bonus").? + "fn ".len;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, bonus + 1), .@"utf-16", "", "x")).?;
    defer free(gpa, edit);
    try testing.expectEqual(@as(usize, 2), editsFor(edit, "main.lin").len);
}

test "a new name that would leave a call answered by two traits is refused" {
    const gpa = testing.allocator;

    const text =
        \\trait A {
        \\    fn foo(self: Self) -> UInt8
        \\}
        \\
        \\trait B {
        \\    fn bar(self: Self) -> UInt8
        \\}
        \\
        \\struct P { x: UInt8 }
        \\
        \\impl A for P {
        \\    fn foo(self: Self) -> UInt8 {
        \\        self.x
        \\    }
        \\}
        \\
        \\impl B for P {
        \\    fn bar(self: Self) -> UInt8 {
        \\        self.x + 1
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p = P { x = 3 }
        \\    p.foo() + p.bar()
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const bar = std.mem.indexOf(u8, text, "fn bar").? + "fn ".len;
    try testing.expectError(
        Refused.ANewNameWouldShadowAnotherBinding,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, bar + 1), .@"utf-16", "", "foo"),
    );
}

test "a new name that a field written by its own name would reach is refused" {
    const gpa = testing.allocator;

    // `P { x, y = q }` writes the field `x` from the local `x`. Renamed to
    // `x`, the later `q` would be the local the shorthand reads.
    const text =
        \\struct P { x: UInt8, y: UInt8 }
        \\
        \\fn main() -> UInt8 {
        \\    let x: UInt8 = 1
        \\    let q: UInt8 = 2
        \\    let p = P { x, y = q }
        \\    p.x + p.y
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const q = std.mem.indexOf(u8, text, "let q").? + "let ".len;
    try testing.expectError(
        Refused.ANewNameWouldShadowAnotherBinding,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, q), .@"utf-16", "", "x"),
    );
}

test "a new name no use would reach differently is accepted" {
    const gpa = testing.allocator;

    // The earlier `x` is last used before `z` is declared, so `z` renamed to
    // `x` shadows it only where nothing names it; and `y` in another function
    // shares no scope with the `x` there.
    const text =
        \\fn other() -> UInt8 {
        \\    let x: UInt8 = 4
        \\    x
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let x: UInt8 = 1
        \\    let y: UInt8 = x
        \\    let z: UInt8 = 2
        \\    y + z + other()
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const file = checked.fileNamed("main.lin").?;

    const z = std.mem.lastIndexOf(u8, text, "z").?;
    const renamed = (try forPosition(gpa, testing.io, &checked, file, at(text, z), .@"utf-16", "", "x")).?;
    defer free(gpa, renamed);
    try testing.expectEqual(@as(usize, 2), editsFor(renamed, "main.lin").len);
}

test "a primitive is not the programmer's to rename" {
    const gpa = testing.allocator;

    // The one place a primitive is written as an expression: the receiver of a
    // member of it. `UInt8` is a name in every scope bound to no declaration,
    // so there is nothing to rewrite and every use of it belongs to someone
    // else.
    const text = "fn main() -> UInt8 {\n    UInt8.max\n}\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();

    const primitive = std.mem.lastIndexOf(u8, text, "UInt8").?;
    try testing.expectError(
        Refused.APrimitiveIsNotRenameable,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, primitive + 1), .@"utf-16", "", "Byte"),
    );
}

test "a new name the lexer would not read as one is refused" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "main.lin", .text = local_program },
    }, "main.lin");
    defer checked.deinit();

    const use = std.mem.lastIndexOf(u8, local_program, "total").?;
    // A reserved word, a digit where a name may not begin, two names, an
    // operator, and nothing at all. Each produces a program that does not
    // parse, and none of them is a rename anybody meant.
    for ([_][]const u8{ "let", "1st", "two names", "a+b", "", " total" }) |spelled| {
        try testing.expectError(
            Refused.ANewNameMustBeAnIdentifier,
            forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(local_program, use + 1), .@"utf-16", "", spelled),
        );
    }
}

test "a new name in the wrong case for its kind is refused, with the respelling" {
    const gpa = testing.allocator;
    const text =
        \\enum Signal {
        \\    Ready,
        \\    Idle,
        \\}
        \\
        \\struct Gauge {
        \\    level: UInt8,
        \\}
        \\
        \\fn total(signal: Signal, gauge: Gauge) -> UInt8 {
        \\    match read signal {
        \\        Ready => gauge.level,
        \\        Idle => 0,
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    total(Signal.Ready, Gauge { level = 1 })
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const cases = [_]struct { cursor: []const u8, new_name: []const u8, why: []const u8 }{
        .{ .cursor = "Ready,", .new_name = "ready", .why = "variants start with a capital letter: rename it `Ready`" },
        .{ .cursor = "total(signal", .new_name = "Total", .why = "functions start with a lowercase letter: rename it `total`" },
        .{ .cursor = "level: UInt8", .new_name = "Level", .why = "fields start with a lowercase letter: rename it `level`" },
        .{ .cursor = "Gauge {\n", .new_name = "gauge", .why = "types start with a capital letter: rename it `Gauge`" },
        .{ .cursor = "signal: Signal", .new_name = "For", .why = "parameters start with a lowercase letter: `for` is not a name a program declares" },
    };
    for (cases) |c| {
        const cursor = std.mem.indexOf(u8, text, c.cursor).?;
        var refused: ?name_case.Kind = null;
        try testing.expectError(
            Refused.ANewNameMustStartInItsKindsCase,
            forPositionReporting(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, cursor + 1), .@"utf-16", "", c.new_name, &refused),
        );
        const why = try caseRefusal(gpa, refused.?, c.new_name);
        defer gpa.free(why);
        try testing.expectEqualStrings(c.why, why);
    }

    // A name already in its kind's case is renamed as before.
    const kept = std.mem.indexOf(u8, text, "Ready,").?;
    var refused: ?name_case.Kind = null;
    const edit = (try forPositionReporting(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, kept + 1), .@"utf-16", "", "Waiting", &refused)).?;
    defer free(gpa, edit);
    try testing.expect(editsFor(edit, "main.lin").len > 0);
    try testing.expectEqual(@as(?name_case.Kind, null), refused);
}

test "a type is changed everywhere it is written" {
    const gpa = testing.allocator;

    // `Point` is written as a declaration, as an `impl` head, as a return, as
    // an annotation, as a type argument and as the receiver of a member of it.
    // Only the last is an expression, and a rename that changed only that one
    // would leave the rest naming something no longer there.
    const text =
        \\struct Point {
        \\    x: UInt8,
        \\}
        \\
        \\struct Cell[T] {
        \\    v: T,
        \\}
        \\
        \\impl Point {
        \\    fn zero() -> Point {
        \\        .{ x = 0 }
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Point = Point.zero()
        \\    let c: Cell[Point] = .{ v = p }
        \\    c.v.x
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "Point").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared + 1), .@"utf-16", "", "Spot")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 6), edits.len);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\struct Spot {
        \\    x: UInt8,
        \\}
        \\
        \\struct Cell[T] {
        \\    v: T,
        \\}
        \\
        \\impl Spot {
        \\    fn zero() -> Spot {
        \\        .{ x = 0 }
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Spot = Spot.zero()
        \\    let c: Cell[Spot] = .{ v = p }
        \\    c.v.x
        \\}
        \\
    , applied);
}

test "a name written once is changed once" {
    const gpa = testing.allocator;

    // A match arm's binder is declared at the token an expression reaching it
    // is written at. Two edits over one range are applied twice, and the
    // second lands on bytes the first already replaced.
    const text =
        \\enum Held { Some(UInt8), Empty }
        \\
        \\fn main() -> UInt8 {
        \\    match Held.Some(1) {
        \\        Some(n) => n,
        \\        Empty => 0,
        \\    }
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "Some(n)").? + 5;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared), .@"utf-16", "", "held")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 2), edits.len);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\enum Held { Some(UInt8), Empty }
        \\
        \\fn main() -> UInt8 {
        \\    match Held.Some(1) {
        \\        Some(held) => held,
        \\        Empty => 0,
        \\    }
        \\}
        \\
    , applied);
}

test "an enum is changed everywhere it is written, and its variants are left alone" {
    const gpa = testing.allocator;

    // A qualified variant names two things and only one of them is the enum.
    // An answer that rewrote `Dim` would leave the program selecting a variant
    // the enum does not declare, which is the failure a refusal exists to
    // avoid and is worse than either.
    const text =
        \\enum Shade {
        \\    Dim,
        \\    Bright,
        \\}
        \\
        \\fn pick(s: Shade) -> UInt8 {
        \\    match read s {
        \\        Dim => 1,
        \\        Bright => 2,
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    pick(Shade.Dim) + pick(Shade.Bright)
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "Shade").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared + 1), .@"utf-16", "", "Tone")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    // The declaration, the annotation on `s`, and the two selections.
    try testing.expectEqual(@as(usize, 4), edits.len);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\enum Tone {
        \\    Dim,
        \\    Bright,
        \\}
        \\
        \\fn pick(s: Tone) -> UInt8 {
        \\    match read s {
        \\        Dim => 1,
        \\        Bright => 2,
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    pick(Tone.Dim) + pick(Tone.Bright)
        \\}
        \\
    , applied);
}

test "a trait is changed everywhere it is written" {
    const gpa = testing.allocator;

    // A bound and an `impl` header name a trait outside every expression.
    const text =
        \\trait Measure {
        \\    fn of(x: Self) -> UInt8
        \\}
        \\
        \\struct Coins {
        \\    count: UInt8,
        \\}
        \\
        \\impl Measure for Coins {
        \\    fn of(x: Self) -> UInt8 {
        \\        x.count
        \\    }
        \\}
        \\
        \\fn total[T: Measure](a: T) -> UInt8 {
        \\    Measure.of(a)
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let c: Coins = .{ count = 4 }
        \\    total(c)
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "Measure").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared + 1), .@"utf-16", "", "Sized")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 4), edits.len);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\trait Sized {
        \\    fn of(x: Self) -> UInt8
        \\}
        \\
        \\struct Coins {
        \\    count: UInt8,
        \\}
        \\
        \\impl Sized for Coins {
        \\    fn of(x: Self) -> UInt8 {
        \\        x.count
        \\    }
        \\}
        \\
        \\fn total[T: Sized](a: T) -> UInt8 {
        \\    Sized.of(a)
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let c: Coins = .{ count = 4 }
        \\    total(c)
        \\}
        \\
    , applied);
}

test "component requirement rename edits source only" {
    const gpa = testing.allocator;
    const text = references.structural_derive_source;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(checked.semantics.expanded.generated_sources.buffers.len > 0);

    var generated_plain = false;
    for (checked.semantics.expanded.generated_sources.buffers) |generated| {
        generated_plain = generated_plain or std.mem.indexOf(u8, generated, "impl Plain for Generated") != null;
    }
    try testing.expect(generated_plain);

    const Case = struct {
        cursor: []const u8,
        within: usize,
        replacement: []const u8,
        count: usize,
    };
    const cases = [_]Case{
        .{ .cursor = "(Inspect[UInt64]", .within = 1, .replacement = "Inspectable", .count = 3 },
        .{ .cursor = ", Marker[T]", .within = 2, .replacement = "Marked", .count = 4 },
        .{ .cursor = "reflect.components: Lookup", .within = 21, .replacement = "Find", .count = 4 },
        .{ .cursor = "Linear + Project", .within = 10, .replacement = "Projected", .count = 2 },
        .{ .cursor = "struct Box[T]", .within = 7, .replacement = "Crate", .count = 2 },
        .{ .cursor = ", Marker[T]", .within = 9, .replacement = "Element", .count = 5 },
        .{ .cursor = "T.Item: Lookup", .within = 3, .replacement = "Output", .count = 2 },
        .{ .cursor = "@derive(Plain)", .within = 8, .replacement = "Ordinary", .count = 3 },
    };

    for (cases) |case| {
        const cursor = std.mem.indexOf(u8, text, case.cursor).? + case.within;
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, cursor), .@"utf-16", "", case.replacement)).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(case.count, edits.len);
        try testing.expectEqual(@as(usize, 1), edit.changes.?.map.count());
        for (edits) |source_edit| try testing.expectEqualStrings(case.replacement, source_edit.newText);
    }

    const primitive = std.mem.indexOf(u8, text, "reflect.components: Lookup[UInt64]").? + 27;
    try testing.expectError(
        Refused.APrimitiveIsNotRenameable,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, primitive), .@"utf-16", "", "Word"),
    );
}

/// A trait, one implementation of it, and the operation called both ways.
const trait_program =
    \\struct Account {
    \\    balance: UInt8,
    \\}
    \\
    \\trait Measure {
    \\    fn of(x: Self, since: UInt8) -> UInt8
    \\}
    \\
    \\impl Measure for Account {
    \\    fn of(x: Self, since: UInt8) -> UInt8 {
    \\        x.balance + since
    \\    }
    \\}
    \\
    \\fn main() -> UInt8 {
    \\    let a: Account = .{ balance = 1 }
    \\    let b: Account = .{ balance = 2 }
    \\    Measure.of(a, 4) + b.of(1)
    \\}
    \\
;

test "a trait operation is renamed together with what supplies it" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = trait_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    // Four places one name is written: the signature the trait declares, the
    // member the implementation wrote to supply it, and the operation called
    // both ways. Each answers the same edit, because they are one rename --
    // changing the signature alone leaves the member declaring a name the
    // trait does not declare, and changing the member alone leaves it
    // supplying nothing.
    const signature = std.mem.indexOf(u8, trait_program, "fn of(x: Self, since: UInt8) -> UInt8\n").? + 3;
    const member = std.mem.lastIndexOf(u8, trait_program, "fn of(x: Self, since: UInt8) -> UInt8 {").? + 3;
    const dotted = std.mem.indexOf(u8, trait_program, "b.of(1)").? + 2;
    const written = std.mem.indexOf(u8, trait_program, "Measure.of(a, 4)").? + 8;

    for ([_]usize{ signature, member, dotted, written }) |offset| {
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(trait_program, offset), .@"utf-16", "", "size")).?;
        defer free(gpa, edit);

        const applied = try applyTo(gpa, trait_program, editsFor(edit, "main.lin"), .@"utf-16");
        defer gpa.free(applied);
        try testing.expectEqualStrings(
            \\struct Account {
            \\    balance: UInt8,
            \\}
            \\
            \\trait Measure {
            \\    fn size(x: Self, since: UInt8) -> UInt8
            \\}
            \\
            \\impl Measure for Account {
            \\    fn size(x: Self, since: UInt8) -> UInt8 {
            \\        x.balance + since
            \\    }
            \\}
            \\
            \\fn main() -> UInt8 {
            \\    let a: Account = .{ balance = 1 }
            \\    let b: Account = .{ balance = 2 }
            \\    Measure.size(a, 4) + b.size(1)
            \\}
            \\
        , applied);
    }
}

test "a trait operation supplied by a generated derive is not renameable" {
    const gpa = testing.allocator;
    const text =
        \\trait Structural {
        \\    fn value(self: Self) -> UInt8
        \\}
        \\
        \\template impl Structural {
        \\    fn value(self: Self) -> UInt8 { let _ = borrow self; 7 }
        \\}
        \\
        \\@derive(Structural)
        \\struct Mark {
        \\    value: UInt8,
        \\}
        \\
        \\
        \\fn main() -> UInt8 {
        \\    let mark: Mark = .{ value = 1 }
        \\    Structural.value(mark)
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const signature = std.mem.indexOf(u8, text, "fn value(self: Self) -> UInt8\n").? + 3;
    try testing.expectError(
        Refused.AGeneratedMemberIsNotRenameable,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, signature), .@"utf-16", "", "size"),
    );
}

const template_rename_program =
    \\trait Structural {
    \\    fn value(self: Self, amount: UInt8) -> UInt8
    \\}
    \\
    \\template impl Structural {
    \\    fn value(self: Self, amount: UInt8) -> UInt8 {
    \\        let _ = borrow self
    \\        let local = amount
    \\        local
    \\    }
    \\}
    \\
    \\fn main() -> UInt8 { 0 }
    \\
;

test "an inactive source template member offers no rename edit" {
    const gpa = testing.allocator;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = template_rename_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const member = std.mem.lastIndexOf(u8, template_rename_program, "fn value(self").? + 3;
    const edit = try forPosition(
        gpa,
        testing.io,
        &checked,
        checked.fileNamed("main.lin").?,
        at(template_rename_program, member),
        .@"utf-16",
        "",
        "size",
    );
    defer if (edit) |owned| free(gpa, owned);
    try testing.expect(edit == null);
}

test "an inactive source template parameter declaration offers no rename edit" {
    const gpa = testing.allocator;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = template_rename_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const member = std.mem.lastIndexOf(u8, template_rename_program, "fn value(self").?;
    const parameter = member + std.mem.indexOf(u8, template_rename_program[member..], "amount: UInt8").?;
    const edit = try forPosition(
        gpa,
        testing.io,
        &checked,
        checked.fileNamed("main.lin").?,
        at(template_rename_program, parameter),
        .@"utf-16",
        "",
        "quantity",
    );
    defer if (edit) |owned| free(gpa, owned);
    try testing.expect(edit == null);
}

test "an inactive source template parameter reference offers no rename edit" {
    const gpa = testing.allocator;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = template_rename_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const parameter = std.mem.lastIndexOf(u8, template_rename_program, "amount").?;
    const edit = try forPosition(
        gpa,
        testing.io,
        &checked,
        checked.fileNamed("main.lin").?,
        at(template_rename_program, parameter),
        .@"utf-16",
        "",
        "quantity",
    );
    defer if (edit) |owned| free(gpa, owned);
    try testing.expect(edit == null);
}

test "a local inside an inactive source template remains renameable" {
    const gpa = testing.allocator;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = template_rename_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const local = std.mem.indexOf(u8, template_rename_program, "local =").?;
    const edit = (try forPosition(
        gpa,
        testing.io,
        &checked,
        checked.fileNamed("main.lin").?,
        at(template_rename_program, local),
        .@"utf-16",
        "",
        "result",
    )).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 2), edits.len);
    const applied = try applyTo(gpa, template_rename_program, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "let result = amount\n        result") != null);
}

/// A trait declaring a type, and the implementation that settles it.
const alias_program =
    \\alias Meters = UInt64
    \\
    \\fn double(m: Meters) -> Meters {
    \\    m * 2
    \\}
    \\
    \\fn main() -> UInt8 {
    \\    let d: Meters = double(3)
    \\    UInt8(d)
    \\}
    \\
;

test "an alias is renamed where it is declared and everywhere it is written" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = alias_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, alias_program, "Meters").? + 1;
    const written = std.mem.indexOf(u8, alias_program, "d: Meters").? + 4;
    for ([_]usize{ declared, written }) |offset| {
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(alias_program, offset), .@"utf-16", "", "Distance")).?;
        defer free(gpa, edit);

        const applied = try applyTo(gpa, alias_program, editsFor(edit, "main.lin"), .@"utf-16");
        defer gpa.free(applied);
        try testing.expectEqualStrings(
            \\alias Distance = UInt64
            \\
            \\fn double(m: Distance) -> Distance {
            \\    m * 2
            \\}
            \\
            \\fn main() -> UInt8 {
            \\    let d: Distance = double(3)
            \\    UInt8(d)
            \\}
            \\
        , applied);
    }
}

const generic_alias_head_program =
    \\struct Cell[T] {
    \\    value: T,
    \\}
    \\
    \\impl[T] Cell[T] {
    \\    fn wrap(sink value: T) -> Cell[T] {
    \\        .{ value = value }
    \\    }
    \\}
    \\
    \\alias Slot[T] = Cell[T]
    \\
    \\fn main() -> UInt8 {
    \\    let held: Slot[UInt8] = Slot.wrap(3)
    \\    let Cell { value } = held
    \\    value
    \\}
    \\
;

test "a generic alias heading a path is renamed with its declaration and every use" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = generic_alias_head_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, generic_alias_head_program, "Slot[T]").? + 1;
    const written = std.mem.indexOf(u8, generic_alias_head_program, "held: Slot").? + 7;
    const head = std.mem.indexOf(u8, generic_alias_head_program, "Slot.wrap").? + 1;
    for ([_]usize{ declared, written, head }) |offset| {
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(generic_alias_head_program, offset), .@"utf-16", "", "Pocket")).?;
        defer free(gpa, edit);

        const applied = try applyTo(gpa, generic_alias_head_program, editsFor(edit, "main.lin"), .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, "alias Pocket[T] = Cell[T]") != null);
        try testing.expect(std.mem.indexOf(u8, applied, "let held: Pocket[UInt8] = Pocket.wrap(3)") != null);
        try testing.expect(std.mem.indexOf(u8, applied, "Slot") == null);
    }
}

const declared_type_program =
    \\struct Account {
    \\    balance: UInt8,
    \\}
    \\
    \\trait Measure {
    \\    type Item
    \\    fn of(x: Self) -> UInt8
    \\}
    \\
    \\impl Measure for Account {
    \\    type Item = UInt8
    \\
    \\    fn of(x: Self) -> UInt8 {
    \\        x.balance
    \\    }
    \\}
    \\
    \\fn main() -> UInt8 {
    \\    let a: Account = .{ balance = 1 }
    \\    Measure.of(a)
    \\}
    \\
;

test "a declared type is renamed together with what settles it" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = declared_type_program }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    // Two declarations of one name, and either end answers the same edit:
    // renaming the trait's side alone leaves the implementation settling a
    // type the trait does not declare, and renaming the implementation's alone
    // leaves the trait's unsettled.
    const declared = std.mem.indexOf(u8, declared_type_program, "type Item\n").? + 5;
    const settled = std.mem.indexOf(u8, declared_type_program, "type Item = UInt8").? + 5;

    for ([_]usize{ declared, settled }) |offset| {
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(declared_type_program, offset), .@"utf-16", "", "Held")).?;
        defer free(gpa, edit);

        const applied = try applyTo(gpa, declared_type_program, editsFor(edit, "main.lin"), .@"utf-16");
        defer gpa.free(applied);
        try testing.expectEqualStrings(
            \\struct Account {
            \\    balance: UInt8,
            \\}
            \\
            \\trait Measure {
            \\    type Held
            \\    fn of(x: Self) -> UInt8
            \\}
            \\
            \\impl Measure for Account {
            \\    type Held = UInt8
            \\
            \\    fn of(x: Self) -> UInt8 {
            \\        x.balance
            \\    }
            \\}
            \\
            \\fn main() -> UInt8 {
            \\    let a: Account = .{ balance = 1 }
            \\    Measure.of(a)
            \\}
            \\
        , applied);
    }
}

test "written type selection rename follows the checked declaration" {
    const gpa = testing.allocator;
    const text =
        \\trait Source { type Item }
        \\struct Wrapper[T] { value: T }
        \\impl[T] Source for Wrapper[T] { type Item = T }
        \\pub fn identity[T](sink value: Wrapper[T].Item) -> T where carries(value) { value }
        \\fn main() -> UInt8 {
        \\    let value: Wrapper[UInt8].Item = 7
        \\    value - 7
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    for ([_][]const u8{ "type Item }", "type Item =", "Wrapper[T].Item", "Wrapper[UInt8].Item" }) |written| {
        const offset = std.mem.indexOf(u8, text, written).? + std.mem.indexOf(u8, written, "Item").?;
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, offset), .@"utf-16", "", "Held")).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(@as(usize, 4), edits.len);
        const applied = try applyTo(gpa, text, edits, .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, "Item") == null);
        var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer renamed.deinit();
        try testing.expect(!renamed.sink.hasErrors());
    }
}

test "construction descriptor rename includes its component type" {
    const gpa = testing.allocator;
    const text =
        \\trait Zero { fn zero() -> Self }
        \\impl Zero for UInt8 { fn zero() -> Self { 0 } }
        \\template impl Zero where reflect.target: struct, reflect.components: Zero {
        \\    fn zero() -> Self {
        \\        reflect.construct(reflect.product, |component| {
        \\            let value: component.Type = Zero.zero()
        \\            value
        \\        }, {})
        \\    }
        \\}
        \\@derive(Zero)
        \\struct Pair { first: UInt8, second: UInt8 }
        \\fn main() -> UInt8 { let pair: Pair = Zero.zero(); pair.first + pair.second }
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const offset = std.mem.indexOf(u8, text, "|component|").? + 1;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, offset), .@"utf-16", "", "field")).?;
    defer free(gpa, edit);
    const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "field.Type") != null);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
}

test "a library trait member with generated suppliers is not renamed" {
    const gpa = testing.allocator;

    // The member is this workspace's, but the signature it supplies also has
    // generated structural implementations. Renaming the relation would have
    // to rewrite generated source, which no workspace edit can name.
    const text =
        \\struct Coins {
        \\    count: UInt8,
        \\}
        \\
        \\impl Display for Coins {
        \\    fn fmt[W: Writer](self: Coins, inout w: W) -> Result[(), W.Error] where carries(.Err: w) {
        \\        Display.fmt(self.count, &w)
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let c: Coins = .{ count = 4 }
        \\    c.count
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const member = std.mem.indexOf(u8, text, "fn fmt[W: Writer]").? + 3;
    try testing.expectError(
        Refused.AGeneratedMemberIsNotRenameable,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, member), .@"utf-16", "", "render"),
    );
}

test "a member a type declares for itself is changed everywhere it is used" {
    const gpa = testing.allocator;

    // An inherent `impl` supplies no trait operation: the member is the whole
    // of what the name means, and every call to it selects it by that name in
    // the type's own namespace. Renaming it reaches all of them.
    const text =
        \\struct Point {
        \\    x: UInt8,
        \\}
        \\
        \\impl Point {
        \\    fn zero() -> Point {
        \\        .{ x = 0 }
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Point = Point.zero()
        \\    p.x
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "fn zero()").? + 3;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared), .@"utf-16", "", "origin")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 2), edits.len);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\struct Point {
        \\    x: UInt8,
        \\}
        \\
        \\impl Point {
        \\    fn origin() -> Point {
        \\        .{ x = 0 }
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Point = Point.origin()
        \\    p.x
        \\}
        \\
    , applied);
}

test "a binder written as the field's own name is changed into the long form" {
    const gpa = testing.allocator;

    // `S { f }` binds the field to its own name, and the field and the binder
    // are one token. Rewriting that token in place renames the field with the
    // binder and names a field the type does not have, so the edit writes back
    // what a reader spelling it out would have written.
    const text =
        \\struct Point {
        \\    x: UInt8,
        \\    y: UInt8,
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Point = .{ x = 4, y = 3 }
        \\    let Point { x, y } = p
        \\    x + y
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "{ x, y }").? + 2;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared), .@"utf-16", "", "across")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 2), edits.len);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\struct Point {
        \\    x: UInt8,
        \\    y: UInt8,
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let p: Point = .{ x = 4, y = 3 }
        \\    let Point { x: across, y } = p
        \\    across + y
        \\}
        \\
    , applied);
}

test "the mark on a name one declaration writes is renamed away with it" {
    const gpa = testing.allocator;

    // A `_` says the value is deliberately unused, and where one declaration
    // writes the name it says it about that declaration alone -- so it is part
    // of what the programmer asked to replace. Kept, a rename could never
    // remove a leading `_` from anything, and asking to drop one would answer
    // with the spelling that was already there.
    const text =
        \\fn main() -> UInt8 {
        \\    let _spare: UInt8 = 1
        \\    _spare + 1
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, text, "_spare").? + 1;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, declared), .@"utf-16", "", "spare")).?;
    defer free(gpa, edit);

    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 2), edits.len);
    for (edits) |e| try testing.expectEqualStrings("spare", e.newText);

    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\fn main() -> UInt8 {
        \\    let spare: UInt8 = 1
        \\    spare + 1
        \\}
        \\
    , applied);
}

test "a type is changed where a pattern in another module takes it apart" {
    const gpa = testing.allocator;

    // A pattern cannot qualify its head, so a module holding no type of that
    // name writes the spelling alone and is still taking apart what the other
    // module's function returned. That head is a place the type's name is
    // written, and a rename leaving it behind gives a pattern naming a type
    // that is no longer there.
    const main_text =
        \\import shapes
        \\
        \\fn main() -> UInt8 {
        \\    match shapes.make() {
        \\        Point { x: c, y: d } => c + d,
        \\    }
        \\}
        \\
    ;
    const shapes_text =
        \\pub struct Point {
        \\    x: UInt8,
        \\    y: UInt8,
        \\}
        \\
        \\pub fn make() -> Point {
        \\    .{ x = 1, y = 2 }
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/shapes/shapes.lin", .text = shapes_text },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = checked.fileNamed("app/shapes/shapes.lin").?;
    const at_type = std.mem.indexOf(u8, shapes_text, "Point").?;
    const edit = (try forPosition(gpa, testing.io, &checked, declared, at(shapes_text, at_type + 1), .@"utf-16", "", "Spot")).?;
    defer free(gpa, edit);

    const in_main = editsFor(edit, "app/main.lin");
    try testing.expectEqual(@as(usize, 1), in_main.len);

    const applied = try applyTo(gpa, main_text, in_main, .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings(
        \\import shapes
        \\
        \\fn main() -> UInt8 {
        \\    match shapes.make() {
        \\        Spot { x: c, y: d } => c + d,
        \\    }
        \\}
        \\
    , applied);
}

test "a re-exported name is not the re-exporting module's to change" {
    const gpa = testing.allocator;

    // A `use` binds the name the path ends with and offers no other spelling,
    // so the token that declares the re-export is the token that names what it
    // re-exports. Rewriting it asks the other module for a declaration of a
    // name it does not have.
    const main_text =
        \\import sizes
        \\
        \\use sizes.Width
        \\
        \\fn main() -> UInt8 {
        \\    let w: Width = .{ of = 2 }
        \\    w.of
        \\}
        \\
    ;
    const sizes_text =
        \\pub struct Width {
        \\    of: UInt8,
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/sizes/sizes.lin", .text = sizes_text },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const wanted = checked.fileNamed("app/main.lin").?;
    const path = std.mem.indexOf(u8, main_text, "sizes.Width").? + 6;
    try testing.expectError(
        Refused.AReExportedNameIsSpelledByWhatItNames,
        forPosition(gpa, testing.io, &checked, wanted, at(main_text, path), .@"utf-16", "", "Span"),
    );
}

test "the entry point is named by its spelling and is not renamed" {
    const gpa = testing.allocator;

    // The runtime calls `main` because it is called `main`. A rename answers
    // with the one edit there is to make, and applying it leaves a program
    // declaring no entry point at all.
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "main.lin", .text = local_program },
    }, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const declared = std.mem.indexOf(u8, local_program, "fn main()").? + 3;
    try testing.expectError(
        Refused.AnEntryPointIsNamedByItsSpelling,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(local_program, declared), .@"utf-16", "", "start"),
    );
}

test "a cursor on what names nothing is renamed nowhere" {
    const gpa = testing.allocator;

    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "main.lin", .text = local_program },
    }, "main.lin");
    defer checked.deinit();

    const literal = std.mem.indexOf(u8, local_program, "twice(1)").? + 6;
    try testing.expectEqual(
        @as(?lsp.types.WorkspaceEdit, null),
        try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(local_program, literal), .@"utf-16", "", "other"),
    );
}

test "a name the standard library declared is refused" {
    const gpa = testing.allocator;

    // `Option` is the library's, and a rename of it would rewrite files under
    // the checkout the compiler was built from rather than anything this
    // workspace opened.
    const text = "fn main() -> UInt8 {\n    let held: Option[UInt8] = Option.some(1)\n    match held {\n        Option.some(n) => n,\n        Option.none => 0,\n    }\n}\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "main.lin", .text = text },
    }, "main.lin");
    defer checked.deinit();

    const written = std.mem.indexOf(u8, text, "Option[UInt8]").?;
    try testing.expectError(
        Refused.ALibraryNameIsNotThisWorkspaceToChange,
        forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, written + 1), .@"utf-16", ".", "Maybe"),
    );
}

test "intrinsic integer properties cannot be renamed but their parameter can" {
    const gpa = testing.allocator;
    const text = "fn limit[T: Integer](_: T) -> T { T.max }\nfn main() -> UInt8 { limit(UInt8.min) }\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    for ([_][]const u8{ "max", "min" }) |property| {
        const edit = try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, std.mem.indexOf(u8, text, property).?), .@"utf-16", "", "endpoint");
        try testing.expect(edit == null);
    }
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, std.mem.indexOf(u8, text, "T.max").?), .@"utf-16", "", "Number")).?;
    defer free(gpa, edit);
    const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
    defer gpa.free(applied);
    try testing.expectEqualStrings("fn limit[Number: Integer](_: Number) -> Number { Number.max }\nfn main() -> UInt8 { limit(UInt8.min) }\n", applied);
}

test "record shorthand renames locals and fields independently" {
    const gpa = testing.allocator;
    const text =
        \\struct Entry { value: UInt8 }
        \\fn main() -> UInt8 {
        \\    let value: UInt8 = 3
        \\    let entry: Entry = .{ value }
        \\    entry.value + value
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const cases = [_]struct { offset: usize, preserved: []const u8, count: usize }{
        .{ .offset = std.mem.indexOf(u8, text, ".{ value").? + ".{ ".len, .preserved = ".{ value = amount }", .count = 3 },
        .{ .offset = std.mem.indexOf(u8, text, "value:").?, .preserved = ".{ amount = value }", .count = 3 },
    };
    for (cases) |case| {
        const cursor = at(text, case.offset);
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", "amount")).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(case.count, edits.len);
        const applied = try applyTo(gpa, text, edits, .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, case.preserved) != null);
        var again = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer again.deinit();
        try testing.expect(!again.sink.hasErrors());
    }
}

test "transparent fields share definition references and rename across instances" {
    const gpa = testing.allocator;
    const text =
        \\struct Entry[T] { value: T }
        \\struct Other { value: UInt8 }
        \\fn main() -> UInt8 {
        \\    let first: Entry[UInt8] = .{ value = 3 }
        \\    let second: Entry[UInt16] = .{ value = 4 }
        \\    let other: Other = .{ value = 5 }
        \\    let view = borrow first
        \\    let nested = borrow view
        \\    nested.value + UInt8(second.value) + other.value
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const cursor = at(text, std.mem.indexOf(u8, text, "nested.value").? + "nested.".len);
    const target = try @import("definition.zig").forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "");
    try testing.expect(target != null);
    defer gpa.free(target.?.uri);
    try testing.expectEqual(@as(u32, 0), target.?.range.start.line);
    const found = (try references.forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", true, null)).?;
    defer references.free(gpa, found);
    try testing.expectEqual(@as(usize, 5), found.len);
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", "amount")).?;
    defer free(gpa, edit);
    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(found.len, edits.len);
    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "nested.amount") != null);
    try testing.expect(std.mem.indexOf(u8, applied, "other.value") != null);
    var again = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
    defer again.deinit();
    try testing.expect(!again.sink.hasErrors());
}

test "transparent fields rename contract labels and preserve pattern binders" {
    const gpa = testing.allocator;
    const cases = [_]struct { source: []const u8, count: usize, preserved: []const u8 }{
        .{ .source =
        \\struct Entry { value: UInt8 }
        \\fn main() -> UInt8 {
        \\    let entry: Entry = .{ value = 3 }
        \\    let Entry { value } = entry
        \\    value
        \\}
        , .count = 3, .preserved = "amount: value" },
        .{ .source =
        \\struct Entry { value: UInt8 }
        \\fn main() -> UInt8 {
        \\    let entry: Entry = .{ value = 3 }
        \\    let { value } = entry
        \\    value
        \\}
        , .count = 3, .preserved = "amount: value" },
        .{ .source =
        \\struct Holder { value: borrow UInt8 }
        \\fn extract(view: borrow Holder) -> borrow UInt8 where carries(view.value) {
        \\    copy(view.value)
        \\}
        \\fn main() -> UInt8 {
        \\    let number: UInt8 = 7
        \\    let holder: Holder = .{ value = borrow number }
        \\    let saved = extract(borrow holder)
        \\    return *saved
        \\}
        , .count = 4, .preserved = "carries(view.amount)" },
    };
    for (cases) |case| {
        var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = case.source }}, "main.lin");
        defer checked.deinit();
        try testing.expect(!checked.sink.hasErrors());
        const cursor = at(case.source, std.mem.indexOf(u8, case.source, "value:").?);
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", "amount")).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(case.count, edits.len);
        const applied = try applyTo(gpa, case.source, edits, .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, case.preserved) != null);
        var again = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer again.deinit();
        try testing.expect(!again.sink.hasErrors());
    }
}

fn renameFieldsWithFailures(gpa: std.mem.Allocator, checked: *const Analysis, cursor: lsp.types.Position) !void {
    const edit = (try forPosition(gpa, testing.io, checked, checked.program.primaryFile(), cursor, .@"utf-16", "", "amount")).?;
    defer free(gpa, edit);
}

test "transparent fields release partial rename edits on allocation failure" {
    const gpa = testing.allocator;
    const text = "struct Entry { value: UInt8 }\nfn main() -> UInt8 { let entry: Entry = .{ value = 3 }; entry.value }";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    try testing.checkAllAllocationFailures(gpa, renameFieldsWithFailures, .{ &checked, at(text, std.mem.indexOf(u8, text, "value:").?) });
}

test "constructor interface rename follows contracts and named arguments" {
    const gpa = testing.allocator;
    const text =
        \\enum Held { Some(borrow UInt64) }
        \\fn main() -> UInt8 {
        \\    let make: fn(sink payload: borrow UInt64) -> Held where carries(.Some: payload) = Held.Some
        \\    let owner: UInt64 = 7
        \\    match make(payload: borrow owner) { Some(value) => if *value == 7 { 0 } else { 1 } }
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const offset = std.mem.lastIndexOf(u8, text, "payload").?;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, offset), .@"utf-16", "", "item")).?;
    defer free(gpa, edit);
    const edits = editsFor(edit, "main.lin");
    try testing.expectEqual(@as(usize, 3), edits.len);
    const applied = try applyTo(gpa, text, edits, .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "payload") == null);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
}

test "constructor interface rename preserves an escaping exact signature" {
    const gpa = testing.allocator;
    const text =
        \\enum Held { Some(UInt8) }
        \\fn invoke(callback: fn(sink payload: UInt8) -> Held) -> UInt8 {
        \\    match callback(payload: 7) { Some(value) => value }
        \\}
        \\fn main() -> UInt8 {
        \\    let make: fn(sink payload: UInt8) -> Held = Held.Some
        \\    invoke(make)
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const offset = std.mem.lastIndexOf(u8, text, "payload").?;
    try testing.expectError(Refused.ACallableInterfaceRelationIsNotRenameable, forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, offset), .@"utf-16", "", "item"));
}

test "explicit read capture rename separates shorthand source and alias" {
    const gpa = testing.allocator;
    const text =
        \\fn main() -> UInt8 {
        \\    let threshold = UInt8(3)
        \\    let above = read [read threshold] |item: UInt8| item > threshold
        \\    if above(4) { 0 } else { 1 }
        \\}
        \\
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    const capture_positions = [_]usize{
        std.mem.indexOf(u8, text, "threshold").?,
        std.mem.lastIndexOf(u8, text, "threshold").?,
    };
    const expansions = [_][]const u8{ "read threshold = limit", "read limit = threshold" };
    for (capture_positions, expansions) |position, expansion| {
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, position + 1), .@"utf-16", "", "limit")).?;
        defer free(gpa, edit);
        const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, expansion) != null);
        var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer renamed.deinit();
        try testing.expect(!renamed.sink.hasErrors());
    }
}

test "slow: capture recovery fields rename with aliases and preserve local binders" {
    try slow_tests.skipUnlessRun();
    const gpa = testing.allocator;
    const text =
        \\struct Other { value: UInt8 }
        \\fn main() -> UInt8 {
        \\    let source: UInt8 = 3
        \\    let callback = [sink value = source] || value
        \\    let environment = callback.into_captures()
        \\    let observed = environment.value
        \\    let { value: recovered } = environment
        \\    let second = [sink value = source] || value
        \\    let { value } = second.into_captures()
        \\    let other: Other = .{ value = 1 }
        \\    observed + recovered + value + other.value
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const cases = [_]struct { needle: []const u8, expected: []const u8, count: usize }{
        .{ .needle = "value = source", .expected = "{ amount: recovered }", .count = 4 },
        .{ .needle = "value\n    let { value: recovered", .expected = "environment.amount", .count = 4 },
        .{ .needle = "value = source] || value\n    let { value }", .expected = "{ amount: value }", .count = 3 },
        .{ .needle = "value } = second", .expected = "{ value: amount }", .count = 2 },
    };
    for (cases) |case| {
        const cursor = at(text, std.mem.indexOf(u8, text, case.needle).?);
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", "amount")).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(case.count, edits.len);
        const applied = try applyTo(gpa, text, edits, .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, case.expected) != null);
        try testing.expect(std.mem.indexOf(u8, applied, "other.value") != null);
        var again = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer again.deinit();
        try testing.expect(!again.sink.hasErrors());
    }
}

test "captured contract roots rename with their bindings" {
    const gpa = testing.allocator;
    const text =
        \\fn main() -> UInt8 {
        \\    let first: UInt8 = 1
        \\    let second: UInt8 = 7
        \\    var remember = inout [sink saved = borrow first] |value: borrow UInt8| -> where retains(saved: value) {
        \\        saved = copy(value)
        \\    }
        \\    &remember(borrow second)
        \\    let { saved: result } = remember.into_captures()
        \\    *result
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const cases = [_]struct { needle: []const u8, replacement: []const u8, expected: []const u8 }{
        .{ .needle = "saved: value", .replacement = "stored", .expected = "retains(stored: value)" },
        .{ .needle = "value) {", .replacement = "incoming", .expected = "retains(saved: incoming)" },
    };
    for (cases) |case| {
        const cursor = at(text, std.mem.indexOf(u8, text, case.needle).?);
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", case.replacement)).?;
        defer free(gpa, edit);
        const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
        defer gpa.free(applied);
        try testing.expect(std.mem.indexOf(u8, applied, case.expected) != null);
        var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer renamed.deinit();
        try testing.expect(!renamed.sink.hasErrors());
    }
}

const construction_closure_rename_program =
    \\trait Zero { fn zero() -> Self }
    \\impl Zero for UInt64 { fn zero() -> Self { 0 } }
    \\template impl Zero where reflect.target: struct, reflect.components: Zero {
    \\    fn zero() -> Self {
    \\        reflect.construct(reflect.product, |component| {
    \\            let callback = |value: UInt64| -> where borrows(value) borrow value
    \\            let number: UInt64 = 7
    \\            let alias = callback
    \\            let viewed = alias(value: number)
    \\            let capture = [viewed] || -> where carries(viewed) copy(viewed)
    \\            let _ = capture()
    \\            let converted: fn(read external: UInt64) -> UInt64 = |local_value: UInt64| local_value
    \\            let _ = converted(external: number)
    \\            let field: component.Type = Zero.zero()
    \\            field
    \\        }, {})
    \\    }
    \\}
    \\@derive(Zero)
    \\struct Pair { first: UInt64, second: UInt64 }
    \\fn main() -> UInt8 {
    \\    let pair: Pair = Zero.zero()
    \\    if pair.first == 0 && pair.second == 0 { 0 } else { 1 }
    \\}
;

test "slow: construction recipe closure names rename contracts and direct call labels" {
    try slow_tests.skipUnlessRun();
    const gpa = testing.allocator;
    const text = construction_closure_rename_program;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    for ([_]struct { needle: []const u8, offset: usize }{
        .{ .needle = "value: UInt64|", .offset = 0 },
        .{ .needle = "borrows(value)", .offset = "borrows(".len },
        .{ .needle = "alias(value:", .offset = "alias(".len },
        .{ .needle = "[viewed]", .offset = 1 },
        .{ .needle = "let viewed", .offset = "let ".len },
        .{ .needle = "local_value: UInt64|", .offset = 0 },
    }) |case| {
        const at_name = std.mem.indexOf(u8, text, case.needle).? + case.offset;
        try expectCheckedRename(gpa, &checked, text, at_name, "renamed");
    }
}

fn expectSafeSourceClosureRename(gpa: std.mem.Allocator, text: []const u8, allow_refusal: bool) !void {
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const name = std.mem.indexOf(u8, text, "value: UInt64|").?;
    const edit = forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, name), .@"utf-16", "", "renamed") catch |err| {
        if (allow_refusal and err == Refused.ACallableInterfaceRelationIsNotRenameable) return;
        return err;
    };
    if (edit == null) {
        try testing.expect(allow_refusal);
        return;
    }
    defer free(gpa, edit.?);
    const applied = try applyTo(gpa, text, editsFor(edit.?, "main.lin"), .@"utf-16");
    defer gpa.free(applied);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
}

test "source template closure provenance follows a captured callable" {
    const gpa = testing.allocator;
    const text = try std.mem.replaceOwned(
        u8,
        gpa,
        construction_closure_rename_program,
        "let alias = callback",
        "let alias = [callback] |argument: UInt64| -> where borrows(argument) callback(value: argument)",
    );
    defer gpa.free(text);
    const called = try std.mem.replaceOwned(u8, gpa, text, "alias(value: number)", "alias(argument: number)");
    defer gpa.free(called);
    try expectSafeSourceClosureRename(gpa, called, false);
}

test "source template closure provenance follows a copied callable" {
    const gpa = testing.allocator;
    const capturing = try std.mem.replaceOwned(
        u8,
        gpa,
        construction_closure_rename_program,
        "|value: UInt64| -> where borrows(value) borrow value",
        "[sink held = UInt64(1)] |value: UInt64| -> where borrows(value) { let _ = held; borrow value }",
    );
    defer gpa.free(capturing);
    const text = try std.mem.replaceOwned(u8, gpa, capturing, "let alias = callback", "let alias = copy(callback)\n            let _ = callback(value: number)");
    defer gpa.free(text);
    try expectSafeSourceClosureRename(gpa, text, false);
}

test "source template closure provenance never returns incomplete edits through a generic call" {
    const gpa = testing.allocator;
    const helper = "fn identity[T: Copyable](value: T) -> T where carries(value) { copy(value) }\n";
    const source = try std.mem.concat(gpa, u8, &.{ helper, construction_closure_rename_program });
    defer gpa.free(source);
    const text = try std.mem.replaceOwned(u8, gpa, source, "let alias = callback", "let alias = identity(callback)");
    defer gpa.free(text);
    try expectSafeSourceClosureRename(gpa, text, true);
}

test "field delegation shares field definition references and rename" {
    const gpa = testing.allocator;
    const text =
        \\struct Board { scores: [UInt8; 2] }
        \\struct Other { scores: UInt8 }
        \\impl Index[UInt64] for Board via scores
        \\impl Index[FromEnd] for Board via scores
        \\impl Board { trav positions via scores }
        \\fn main() -> UInt8 {
        \\    let board: Board = .{ scores = [1, 2] }
        \\    let other: Other = .{ scores = 3 }
        \\    board[UInt64(0)] + other.scores
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    var offset: usize = 0;
    while (std.mem.indexOfPos(u8, text, offset, "via scores")) |start| {
        const cursor = at(text, start + "via ".len);
        offset = start + "via scores".len;
        const target = (try @import("definition.zig").forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "")).?;
        defer gpa.free(target.uri);
        try testing.expectEqual(@as(u32, 0), target.range.start.line);
        try testing.expectEqual(@as(u32, 15), target.range.start.character);
        const found = (try references.forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", true, null)).?;
        defer references.free(gpa, found);
        try testing.expectEqual(@as(usize, 5), found.len);
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, cursor, .@"utf-16", "", "points")).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(found.len, edits.len);
        const applied = try applyTo(gpa, text, edits, .@"utf-16");
        defer gpa.free(applied);
        try testing.expectEqual(@as(usize, 3), std.mem.count(u8, applied, "via points"));
        try testing.expect(std.mem.indexOf(u8, applied, "struct Other { scores: UInt8 }") != null);
        try testing.expect(std.mem.indexOf(u8, applied, "other.scores") != null);
        var again = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer again.deinit();
        try testing.expect(!again.sink.hasErrors());
    }
}

test "contextual constructor rename keeps selected variants separate from their enums" {
    const gpa = testing.allocator;
    const text =
        \\enum RenderError { Allocation(UInt8) }
        \\enum OtherError { Allocation(UInt8) }
        \\fn code(error: RenderError) -> UInt8 {
        \\    match read error { Allocation(value) => value }
        \\}
        \\fn other_code(error: OtherError) -> UInt8 {
        \\    match read error { Allocation(value) => value }
        \\}
        \\fn main() -> UInt8 {
        \\    let first: fn(sink value: UInt8) -> RenderError = .Allocation
        \\    let second: fn(sink value: UInt8) -> RenderError = RenderError.Allocation
        \\    let other: fn(sink value: UInt8) -> OtherError = .Allocation
        \\    let direct = RenderError.Allocation(3)
        \\    code(first(value: 1)) + code(second(value: 2)) + other_code(other(value: 4)) + code(direct)
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());

    const Request = struct { offset: usize, name: []const u8, count: usize };
    const requests = [_]Request{
        .{ .offset = std.mem.indexOf(u8, text, "= .Allocation").? + 4, .name = "OutOfMemory", .count = 5 },
        .{ .offset = std.mem.lastIndexOf(u8, text, "= .Allocation").? + 4, .name = "Unavailable", .count = 3 },
        .{ .offset = std.mem.indexOf(u8, text, "RenderError").?, .name = "RenderFailure", .count = 6 },
    };
    for (requests) |request| {
        const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("main.lin").?, at(text, request.offset), .@"utf-16", "", request.name)).?;
        defer free(gpa, edit);
        const edits = editsFor(edit, "main.lin");
        try testing.expectEqual(request.count, edits.len);
        const applied = try applyTo(gpa, text, edits, .@"utf-16");
        defer gpa.free(applied);
        if (std.mem.eql(u8, request.name, "OutOfMemory")) {
            try testing.expect(std.mem.indexOf(u8, applied, "enum OtherError { Allocation(UInt8) }") != null);
            try testing.expect(std.mem.indexOf(u8, applied, "OtherError = .Allocation") != null);
        } else if (std.mem.eql(u8, request.name, "RenderFailure")) {
            try testing.expect(std.mem.indexOf(u8, applied, "RenderFailure.Allocation") != null);
            try testing.expect(std.mem.indexOf(u8, applied, "RenderError") == null);
        }
        var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
        defer renamed.deinit();
        try testing.expect(!renamed.sink.hasErrors());
    }
}

test "an exported declaration rename follows use bindings through attached derives" {
    const gpa = testing.allocator;
    const main_text =
        \\import origin
        \\import facade
        \\use facade.Marker
        \\
        \\@derive(origin.Marker)
        \\struct Item {}
        \\
        \\pub fn accepts[T: Marker](_: T) {}
        \\fn main() -> UInt8 { Marker.score(Item {}) }
    ;
    const origin_text =
        \\pub trait Marker { fn score(self: Self) -> UInt8 }
        \\template impl Marker { fn score(self: Self) -> UInt8 { let _ = borrow self; 7 } }
    ;
    const facade_text = "import origin\npub use origin.Marker\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/origin/origin.lin", .text = origin_text },
        .{ .path = "app/facade/facade.lin", .text = facade_text },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const wanted = std.mem.indexOf(u8, main_text, "origin.Marker").? + "origin.".len;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("app/main.lin").?, at(main_text, wanted), .@"utf-16", "", "Label")).?;
    defer free(gpa, edit);
    try testing.expectEqual(@as(usize, 4), editsFor(edit, "app/main.lin").len);
    try testing.expectEqual(@as(usize, 2), editsFor(edit, "app/origin/origin.lin").len);
    try testing.expectEqual(@as(usize, 1), editsFor(edit, "app/facade/facade.lin").len);
    const main_after = try applyTo(gpa, main_text, editsFor(edit, "app/main.lin"), .@"utf-16");
    defer gpa.free(main_after);
    const origin_after = try applyTo(gpa, origin_text, editsFor(edit, "app/origin/origin.lin"), .@"utf-16");
    defer gpa.free(origin_after);
    const facade_after = try applyTo(gpa, facade_text, editsFor(edit, "app/facade/facade.lin"), .@"utf-16");
    defer gpa.free(facade_after);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_after },
        .{ .path = "app/origin/origin.lin", .text = origin_after },
        .{ .path = "app/facade/facade.lin", .text = facade_after },
    }, "app");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
    try testing.expect(std.mem.indexOf(u8, main_after, "use facade.Label") != null);
    try testing.expect(std.mem.indexOf(u8, main_after, "@derive(origin.Label)") != null);
    try testing.expect(std.mem.indexOf(u8, main_after, "T: Label") != null);
    try testing.expect(std.mem.indexOf(u8, main_after, "Label.score") != null);
    const Query = struct {
        fn run(allocator: std.mem.Allocator, analysis: *const Analysis, cursor: lsp.types.Position) !void {
            const changes = (try forPosition(allocator, testing.io, analysis, analysis.fileNamed("app/main.lin").?, cursor, .@"utf-16", "", "Label")).?;
            defer free(allocator, changes);
        }
    };
    try testing.checkAllAllocationFailures(gpa, Query.run, .{ &checked, at(main_text, wanted) });
}

test "an exported enum rename preserves its same-named variant through use bindings" {
    const gpa = testing.allocator;
    const main_text =
        \\import origin
        \\import facade
        \\use facade.State
        \\fn main() -> UInt8 {
        \\    let value: State = origin.State.State
        \\    match value { State => 0, Ready => 1 }
        \\}
    ;
    const origin_text = "pub enum State { State, Ready }\n";
    const facade_text = "import origin\npub use origin.State\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/origin/origin.lin", .text = origin_text },
        .{ .path = "app/facade/facade.lin", .text = facade_text },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const wanted = std.mem.indexOf(u8, main_text, "origin.State").? + "origin.".len;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("app/main.lin").?, at(main_text, wanted), .@"utf-16", "", "Status")).?;
    defer free(gpa, edit);
    try testing.expectEqual(@as(usize, 3), editsFor(edit, "app/main.lin").len);
    try testing.expectEqual(@as(usize, 1), editsFor(edit, "app/origin/origin.lin").len);
    try testing.expectEqual(@as(usize, 1), editsFor(edit, "app/facade/facade.lin").len);
    const main_after = try applyTo(gpa, main_text, editsFor(edit, "app/main.lin"), .@"utf-16");
    defer gpa.free(main_after);
    const origin_after = try applyTo(gpa, origin_text, editsFor(edit, "app/origin/origin.lin"), .@"utf-16");
    defer gpa.free(origin_after);
    const facade_after = try applyTo(gpa, facade_text, editsFor(edit, "app/facade/facade.lin"), .@"utf-16");
    defer gpa.free(facade_after);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_after },
        .{ .path = "app/origin/origin.lin", .text = origin_after },
        .{ .path = "app/facade/facade.lin", .text = facade_after },
    }, "app");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
    try testing.expect(std.mem.indexOf(u8, main_after, "let value: Status = origin.Status.State") != null);
    try testing.expect(std.mem.indexOf(u8, main_after, "match value { State => 0, Ready => 1 }") != null);
    try testing.expectEqualStrings("pub enum Status { State, Ready }\n", origin_after);
}

test "an exported alias rename follows use bindings" {
    const gpa = testing.allocator;
    const main_text =
        \\import origin
        \\use origin.Meters
        \\fn main() -> UInt8 {
        \\    let near: Meters = 1
        \\    let far: origin.Meters = 2
        \\    UInt8(near + far)
        \\}
    ;
    const origin_text = "pub alias Meters = UInt64\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/origin/origin.lin", .text = origin_text },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const wanted = std.mem.indexOf(u8, main_text, "origin.Meters =").? + "origin.".len;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("app/main.lin").?, at(main_text, wanted), .@"utf-16", "", "Distance")).?;
    defer free(gpa, edit);
    const main_after = try applyTo(gpa, main_text, editsFor(edit, "app/main.lin"), .@"utf-16");
    defer gpa.free(main_after);
    const origin_after = try applyTo(gpa, origin_text, editsFor(edit, "app/origin/origin.lin"), .@"utf-16");
    defer gpa.free(origin_after);
    try testing.expectEqualStrings(
        \\import origin
        \\use origin.Distance
        \\fn main() -> UInt8 {
        \\    let near: Distance = 1
        \\    let far: origin.Distance = 2
        \\    UInt8(near + far)
        \\}
    , main_after);
    try testing.expectEqualStrings("pub alias Distance = UInt64\n", origin_after);
}

test "an exported constant rename follows use bindings and preserves module aliases" {
    const gpa = testing.allocator;
    const main_text = "import origin as source\nuse source.amount\nfn main() -> UInt8 { amount + source.amount }\n";
    const origin_text = "pub let amount: UInt8 = 3\n";
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_text },
        .{ .path = "app/origin/origin.lin", .text = origin_text },
    }, "app");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const wanted = std.mem.lastIndexOf(u8, main_text, "source.amount").? + "source.".len;
    const edit = (try forPosition(gpa, testing.io, &checked, checked.fileNamed("app/main.lin").?, at(main_text, wanted), .@"utf-16", "", "total")).?;
    defer free(gpa, edit);
    try testing.expectEqual(@as(usize, 3), editsFor(edit, "app/main.lin").len);
    try testing.expectEqual(@as(usize, 1), editsFor(edit, "app/origin/origin.lin").len);
    const main_after = try applyTo(gpa, main_text, editsFor(edit, "app/main.lin"), .@"utf-16");
    defer gpa.free(main_after);
    const origin_after = try applyTo(gpa, origin_text, editsFor(edit, "app/origin/origin.lin"), .@"utf-16");
    defer gpa.free(origin_after);
    var renamed = try analysis_mod.of(gpa, gpa, test_library.get(), &.{
        .{ .path = "app/main.lin", .text = main_after },
        .{ .path = "app/origin/origin.lin", .text = origin_after },
    }, "app");
    defer renamed.deinit();
    try testing.expect(!renamed.sink.hasErrors());
    try testing.expectEqualStrings("import origin as source\nuse source.total\nfn main() -> UInt8 { total + source.total }\n", main_after);
}

test "columnar and row-first selections share editor field identity" {
    const gpa = testing.allocator;
    const text =
        \\@(copyable)
        \\struct Particle { id: UInt8, kind: UInt8 }
        \\fn main() -> UInt8 {
        \\    let particles: @soa [Particle; 2] = [.{ id = 1, kind = 2 }, .{ id = 3, kind = 4 }]
        \\    particles.id[0] + particles[1].id
        \\}
    ;
    var checked = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = text }}, "main.lin");
    defer checked.deinit();
    try testing.expect(!checked.sink.hasErrors());
    const file = checked.fileNamed("main.lin").?;
    const column = at(text, std.mem.indexOf(u8, text, "particles.id").? + "particles.".len);
    const row = at(text, std.mem.indexOf(u8, text, "particles[1].id").? + "particles[1].".len);
    const definition = @import("definition.zig").forPosition;
    const column_target = (try definition(gpa, testing.io, &checked, file, column, .@"utf-16", "")).?;
    defer gpa.free(column_target.uri);
    const row_target = (try definition(gpa, testing.io, &checked, file, row, .@"utf-16", "")).?;
    defer gpa.free(row_target.uri);
    try testing.expectEqualStrings(row_target.uri, column_target.uri);
    try testing.expectEqual(row_target.range, column_target.range);
    try testing.expectEqual(@as(u32, 1), column_target.range.start.line);

    const edit = (try forPosition(gpa, testing.io, &checked, file, column, .@"utf-16", "", "serial")).?;
    defer free(gpa, edit);
    const applied = try applyTo(gpa, text, editsFor(edit, "main.lin"), .@"utf-16");
    defer gpa.free(applied);
    try testing.expect(std.mem.indexOf(u8, applied, "particles.serial[0] + particles[1].serial") != null);
    var again = try analysis_mod.of(gpa, gpa, test_library.get(), &.{.{ .path = "main.lin", .text = applied }}, "main.lin");
    defer again.deinit();
    try testing.expect(!again.sink.hasErrors());
}
