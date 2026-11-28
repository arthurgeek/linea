const std = @import("std");
const slow_tests = @import("../support/slow_tests.zig");
const loader_mod = @This();
const module_route = @import("../support/module_route.zig");
const manifest_source = @import("../support/manifest_source.zig");
const tracy = @import("../support/tracy.zig");
const symbol_names = @import("../support/symbol.zig");
const isIdentifier = @import("../lexer/lexer.zig").isIdentifier;
const testing = std.testing;
const library = @import("library.zig");
const dependencies = @import("dependencies.zig");
const Span = @import("../support/span.zig").Span;

const source_mod = @import("../support/source.zig");
const Source = source_mod.Source;
const FileId = source_mod.FileId;
const FileTable = source_mod.FileTable;
const Sink = @import("../diagnostics/sink.zig").Sink;
const Code = @import("../diagnostics/diagnostic.zig").Code;
const Interner = @import("../support/interner.zig").Interner;
const resolve = @import("../sema/resolve.zig").resolve;
const Resolution = @import("../sema/resolve.zig").Resolution;
const ExpandedProgram = @import("../syntax/expanded_program.zig").ExpandedProgram;
const Typing = @import("../sema/types.zig").Typing;
const typecheck = @import("../sema/typecheck.zig").typecheck;
const checkOwnership = @import("../ownership/check.zig").check;
const DisposalPlan = @import("../ownership/cfg.zig").DisposalPlan;
const node = @import("../syntax/node.zig");
const DeclId = node.DeclId;
const program_mod = @import("../syntax/program.zig");
const ModuleId = program_mod.ModuleId;
const Module = program_mod.Module;
const Import = program_mod.Import;
const Program = program_mod.Program;
const RootId = program_mod.RootId;
const RootFacts = program_mod.RootFacts;
const standard_root = RootId.standard;
const Embedded = program_mod.Embedded;
const EmbedSite = program_mod.EmbedSite;
const EmbedId = program_mod.EmbedId;
const embedded = @import("embedded.zig");
const firstInvalidUtf8 = @import("../support/text.zig").firstInvalidUtf8;
const lineColumnOf = @import("../support/text.zig").lineColumnOf;
const strings = @import("../support/strings.zig");
const Modules = @import("../parser/parser.zig").Modules;
const ParsedFile = @import("../parser/parser.zig").ParsedFile;
const instantiate = @import("../sema/instantiate.zig").instantiate;
const Purpose = @import("../sema/resolve.zig").Purpose;

/// The first element of an import path that reaches the `std` dependency
/// rather than the importing root. A directory of the program with that name
/// cannot capture it, so what `std` means does not depend on what happens to
/// sit beside the importing module.
pub const standard_dependency = library.dependency_name;

/// A file as a test supplies it, without touching the filesystem.
pub const InMemoryFile = struct {
    path: []const u8,
    text: []const u8,
    /// For a manifest read from disk, where its directory is as the
    /// filesystem resolves it, so a load from these files tells libraries
    /// apart as a load from disk does. Empty where nothing resolved it.
    identity: []const u8 = "",
    /// Whether the file's text was left on disk: `text` is then empty, and
    /// the load reads the file when the program reaches it. A program that
    /// does not reach it never reads it, as a load from disk does not. Such a
    /// file is loaded only where the load was given a way to read
    /// (`copy_reading_disk` or `borrow_reading_disk`).
    deferred: bool = false,
};

fn lessByPath(_: void, a: InMemoryFile, b: InMemoryFile) bool {
    return std.mem.lessThan(u8, a.path, b.path);
}

/// The directory part of a path, or "" for a bare filename.
fn dirOf(path: []const u8) []const u8 {
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return "";
    return path[0..slash];
}

/// A directory as a prefix of the paths beneath it, in `canonical` spelling,
/// with the working directory written as nothing. The root's manifest may be
/// spelled `./site/linea.json` or `/abs//site/linea.json` while the sources
/// beneath it are spelled `site/src/main.lin`, and an embed compares the two.
/// The caller owns the result.
fn rootDir(gpa: std.mem.Allocator, dir: []const u8) std.mem.Allocator.Error![]u8 {
    if (dir.len == 0) return gpa.dupe(u8, "");
    const spelled = try canonical(gpa, dir);
    if (std.mem.eql(u8, spelled, ".")) {
        gpa.free(spelled);
        return gpa.dupe(u8, "");
    }
    return spelled;
}

test "a directory is compared in one spelling" {
    const gpa = testing.allocator;
    for ([_][2][]const u8{
        .{ ".", "" },
        .{ "./", "" },
        .{ "./site", "site" },
        .{ "site/.", "site" },
        .{ "./site/./", "site" },
        .{ "/abs/dot//site", "/abs/dot/site" },
        .{ "/abs/dot/./site", "/abs/dot/site" },
    }) |pair| {
        const got = try rootDir(gpa, pair[0]);
        defer gpa.free(got);
        try testing.expectEqualStrings(pair[1], got);
    }
}

/// The last element of a path, which for a directory is the module's name.
pub fn nameOf(dir: []const u8) []const u8 {
    if (dir.len == 0) return "";
    const slash = std.mem.lastIndexOfScalar(u8, dir, '/') orelse return dir;
    return dir[slash + 1 ..];
}

/// Whether source paths and text borrow the input buffers or are copied into
/// a source allocator. Copied buffers have that allocator's lifetime; module
/// metadata uses the allocator supplied to loading and is owned by the program.
pub const MemoryOwnership = union(enum) {
    borrow,
    copy: std.mem.Allocator,
    /// The sources are copied, and the files an `embed` names are read from
    /// disk rather than looked for among them: an editor holds the program's
    /// own buffers, and never a template or an image the program embeds.
    copy_reading_disk: CopyReadingDisk,
    /// The texts supplied are borrowed, and a file supplied without one
    /// (`InMemoryFile.deferred`) is read from disk into `allocator` when the
    /// program reaches it. A file an `embed` names is looked for among the
    /// files supplied, as under `borrow`. What is read is never freed one
    /// text at a time, so `allocator` is one released whole, with the
    /// sources.
    borrow_reading_disk: CopyReadingDisk,

    pub const CopyReadingDisk = struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        /// The deferred files read so far, where two loads of one program
        /// share their reads: the second is given what the first read and
        /// reads nothing again. Kept in `allocator`, with the texts.
        read: ?*ReadOnce = null,
    };

    /// The text of each deferred file a load has read, by its path.
    pub const ReadOnce = struct {
        texts: std.StringHashMapUnmanaged([]const u8) = .empty,
    };

    /// The text of the deferred file at `path`, read from disk the first
    /// time it is asked for and kept in the reader's allocator.
    fn readDeferred(reading: CopyReadingDisk, path: []const u8) ![]const u8 {
        const shared = reading.read orelse return source_mod.readFileAlloc(reading.io, reading.allocator, path);
        if (shared.texts.get(path)) |text| return text;
        const text = try source_mod.readFileAlloc(reading.io, reading.allocator, path);
        try shared.texts.put(reading.allocator, try reading.allocator.dupe(u8, path), text);
        return text;
    }
};

const Input = union(enum) { disk: std.Io, memory: MemoryOwnership };

/// Every module the entry reaches, with its imports resolved.
///
/// `entry` is either one file's path -- in which case that file alone is the
/// root module -- or a directory prefix, in which case every `.lin` file
/// directly inside it is. The asymmetry is deliberate: a conformance corpus is
/// a flat directory of unrelated single-file programs, and a directory-only
/// rule would make one module of them all.
pub fn loadFromMemory(
    gpa: std.mem.Allocator,
    table: *FileTable,
    sink: *Sink,
    interner: *Interner,
    entry: []const u8,
    files: []const InMemoryFile,
    /// What the compilation is for, which decides whether every module beneath
    /// the root is loaded or only those an import reaches.
    purpose: Purpose,
    /// Whether the standard library is loaded beside the program.
    ///
    /// The caller's decision rather than this pass's: a test that asks what a
    /// set of files loads to is asking about those files, and a compilation
    /// is asking about a program, which the library is part of.
    with_library: bool,
    ownership: MemoryOwnership,
) !Program {
    return loadInputs(gpa, .{ .memory = ownership }, table, sink, interner, entry, null, files, purpose, with_library, null);
}

/// Parsed embedded library storage shared by compilations in one driver session.
/// The prefix must outlive every compilation loaded from it.
pub const LibraryPrefix = struct {
    arena: std.heap.ArenaAllocator,
    program: Program,
    table: FileTable,
    interner: Interner,

    pub fn init(backing: std.mem.Allocator) !LibraryPrefix {
        return initFor(backing, &.{});
    }

    /// The prelude's closure and the library modules in `dirs` with what
    /// they import: the library a fresh load of a program importing those
    /// modules loads.
    pub fn initFor(backing: std.mem.Allocator, dirs: []const []const u8) !LibraryPrefix {
        var arena: std.heap.ArenaAllocator = .init(backing);
        errdefer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var sink: Sink = .init(gpa);
        var interner: Interner = .empty;
        const program: Program = blk: {
            var loader: Loader = .{
                .gpa = gpa,
                .table = &table,
                .sink = &sink,
                .files = &.{},
                .input = .{ .memory = .borrow },
                .scratch = .init(gpa),
                .trees = Modules.init(gpa, &sink, &interner),
            };
            defer loader.deinit();
            try loader.loadLibrary();
            // The modules a program's own imports reach, beside the prelude's
            // closure every program loads.
            for (dirs) |dir| {
                if (!libraryHolds(dir)) return error.InvalidLibraryPrefix;
                _ = try loader.inLibrary(dir);
            }
            if (sink.hasErrors()) return error.InvalidLibraryPrefix;
            break :blk .{
                .modules = try loader.modules.toOwnedSlice(gpa),
                .import_routes = try loader.routes.toOwnedSlice(gpa),
                .primary = loader.prelude,
                .prelude = loader.prelude,
                .kind = .library,
                .embeds = try loader.takeEmbeds(),
                .ast = try loader.trees.finish(),
            };
        };
        return .{ .arena = arena, .program = program, .table = table, .interner = interner };
    }

    pub fn deinit(self: *LibraryPrefix) void {
        self.arena.deinit();
        self.* = undefined;
    }

    /// Loads with stable library source IDs into an empty file/name context.
    /// Mutable syntax and module storage belongs to the supplied allocator.
    pub fn loadFromMemory(
        self: *const LibraryPrefix,
        gpa: std.mem.Allocator,
        table: *FileTable,
        sink: *Sink,
        interner: *Interner,
        entry: []const u8,
        files: []const InMemoryFile,
        purpose: Purpose,
        ownership: MemoryOwnership,
    ) !Program {
        std.debug.assert(table.count() == 0 and interner.count() == 0);
        // The library compiled as itself shares nothing with the copy a
        // prefix holds; it is loaded on its own.
        if (try isStandard(gpa, files, dirOfEntry(entry))) return loadInputs(gpa, .{ .memory = ownership }, table, sink, interner, entry, null, files, purpose, true, null);
        interner.* = try Interner.initPrefix(gpa, &self.interner);
        for (self.table.sources.items) |source| _ = try table.add(gpa, source);
        return loadInputs(gpa, .{ .memory = ownership }, table, sink, interner, entry, null, files, purpose, true, self);
    }
};

/// Immutable library state shared by compilations in a driver session.
/// Each resumed compilation owns its mutable tables and must end before this
/// session is released. The heap address keeps borrowed program pointers stable.
pub const CheckedLibrary = struct {
    backing: std.mem.Allocator,
    arena: std.heap.ArenaAllocator,
    sources: LibraryPrefix,
    resolved: @import("../sema/resolve.zig").LibraryPrefix,
    checked: @import("../sema/typecheck.zig").LibraryPrefix,
    disposals: DisposalPlan,

    /// The prelude's closure, checked: what a program importing nothing
    /// else from the library loads.
    pub fn init(backing: std.mem.Allocator) !*CheckedLibrary {
        return initFor(backing, &.{});
    }

    /// The library modules a fresh load of a program importing `dirs` loads,
    /// checked. A program resumes from it only where that load is exactly
    /// these modules (`canResume`).
    pub fn initFor(backing: std.mem.Allocator, dirs: []const []const u8) !*CheckedLibrary {
        const self = try backing.create(CheckedLibrary);
        errdefer backing.destroy(self);
        self.backing = backing;
        self.arena = std.heap.ArenaAllocator.init(backing);
        errdefer self.arena.deinit();
        self.sources = try LibraryPrefix.initFor(backing, dirs);
        errdefer self.sources.deinit();
        var sink = Sink.init(self.arena.allocator());
        self.resolved = try @import("../sema/resolve.zig").resolveLibraryPrefix(backing, &self.sources.program, &self.sources.interner, &sink);
        errdefer self.resolved.deinit();
        self.checked = try @import("../sema/typecheck.zig").typecheckLibraryPrefix(backing, &self.resolved.result.expanded, &self.resolved.result.resolution, &sink);
        errdefer self.checked.deinit();
        var scratch = std.heap.ArenaAllocator.init(backing);
        defer scratch.deinit();
        self.disposals = try checkOwnership(self.arena.allocator(), scratch.allocator(), &self.resolved.result.expanded, &self.resolved.result.resolution, &self.checked.typing, &sink);
        if (sink.hasErrors()) return error.InvalidLibraryPrefix;
        return self;
    }

    pub fn deinit(self: *CheckedLibrary) void {
        const backing = self.backing;
        self.checked.deinit();
        self.resolved.deinit();
        self.sources.deinit();
        self.arena.deinit();
        backing.destroy(self);
    }

    pub fn loadFromMemory(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        table: *FileTable,
        sink: *Sink,
        interner: *Interner,
        entry: []const u8,
        files: []const InMemoryFile,
        purpose: Purpose,
        ownership: MemoryOwnership,
    ) !Program {
        return self.loadModuleFromMemory(gpa, table, sink, interner, entry, null, files, purpose, ownership);
    }

    /// `loadFromMemory` with `module`, a directory inside the source root
    /// `entry` names, as the entry module, as a command line names a file of
    /// it: imports still resolve from `entry`.
    pub fn loadModuleFromMemory(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        table: *FileTable,
        sink: *Sink,
        interner: *Interner,
        entry: []const u8,
        module: ?[]const u8,
        files: []const InMemoryFile,
        purpose: Purpose,
        ownership: MemoryOwnership,
    ) !Program {
        return self.loadInputs(gpa, .{ .memory = ownership }, table, sink, interner, entry, module, files, purpose);
    }

    /// `loader.loadFromDisk`, with the library's sources in place of
    /// loading the library where the program can resume from this library.
    pub fn loadFromDisk(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        io: std.Io,
        table: *FileTable,
        sink: *Sink,
        interner: *Interner,
        entry: []const u8,
        purpose: Purpose,
    ) !Program {
        return loadFromDiskWith(gpa, io, table, sink, interner, entry, purpose, true, self);
    }

    /// `reading`, with its reads shared through `shared` unless the caller
    /// already shares them.
    fn sharing(reading: MemoryOwnership.CopyReadingDisk, shared: *MemoryOwnership.ReadOnce) MemoryOwnership.CopyReadingDisk {
        var with = reading;
        if (with.read == null) with.read = shared;
        return with;
    }

    fn loadInputs(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        given: Input,
        table: *FileTable,
        sink: *Sink,
        interner: *Interner,
        entry: []const u8,
        module: ?[]const u8,
        files: []const InMemoryFile,
        purpose: Purpose,
    ) !Program {
        std.debug.assert(table.count() == 0 and interner.count() == 0);
        // The library compiled as itself shares nothing with the copy a
        // prefix holds; it is loaded on its own.
        if (try isStandard(gpa, files, dirOfEntry(entry))) return loader_mod.loadInputs(gpa, given, table, sink, interner, entry, module, files, purpose, true, null);
        const diagnostics = sink.checkpoint();
        interner.* = try Interner.initPrefix(gpa, &self.resolved.interner);
        for (self.sources.table.sources.items) |source| _ = try table.add(gpa, source);
        // Borrow while deciding eligibility: copied source buffers belong to the
        // caller and cannot be reclaimed through Program or FileTable. A disk
        // load owns what it reads, so its candidate is the answer when it can
        // resume.
        // A load that may read deferred files keeps its reader while it
        // decides, since the files the program reaches are what decide it,
        // and the load that follows is given what this one read: each file
        // is read once and the decision and the load see one text.
        var read_once: MemoryOwnership.ReadOnce = .{};
        const input: Input = switch (given) {
            .memory => |ownership| switch (ownership) {
                .copy_reading_disk => |reading| .{ .memory = .{ .copy_reading_disk = sharing(reading, &read_once) } },
                .borrow_reading_disk => |reading| .{ .memory = .{ .borrow_reading_disk = sharing(reading, &read_once) } },
                .borrow, .copy => given,
            },
            .disk => given,
        };
        const candidate_input: Input = switch (input) {
            .memory => |ownership| switch (ownership) {
                .copy_reading_disk, .borrow_reading_disk => |reading| .{ .memory = .{ .borrow_reading_disk = reading } },
                .borrow, .copy => .{ .memory = .borrow },
            },
            .disk => input,
        };
        var candidate = try loader_mod.loadInputs(gpa, candidate_input, table, sink, interner, entry, module, files, purpose, true, &self.sources);
        const compatible = try self.resolved.canResume(gpa, &candidate, interner);
        const kept = switch (input) {
            .memory => |ownership| ownership == .borrow or ownership == .borrow_reading_disk,
            .disk => true,
        };
        if (compatible and kept) return candidate;
        candidate.deinit(gpa);
        interner.deinit(gpa);
        table.deinit(gpa);
        interner.* = .empty;
        table.* = .empty;
        sink.restore(diagnostics);
        if (compatible) {
            interner.* = try Interner.initPrefix(gpa, &self.resolved.interner);
            for (self.sources.table.sources.items) |source| _ = try table.add(gpa, source);
        }
        return loader_mod.loadInputs(gpa, input, table, sink, interner, entry, module, files, purpose, true, if (compatible) &self.sources else null);
    }

    pub fn checkProgram(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        scratch: std.mem.Allocator,
        program: *const Program,
        source_interner: *const Interner,
        sink: *Sink,
        purpose: Purpose,
    ) !Semantics {
        return checkProgramInternal(gpa, scratch, program, source_interner, sink, purpose, self, false);
    }

    /// `loader.checkWhole`, resuming from this library where the program can.
    pub fn checkWhole(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        scratch: std.mem.Allocator,
        program: *const Program,
        source_interner: *const Interner,
        sink: *Sink,
        purpose: Purpose,
    ) !Semantics {
        return checkWholeInternal(gpa, scratch, program, source_interner, sink, purpose, self);
    }

    /// Editor analysis prepares complete method lists at written selections.
    pub fn checkEditorProgram(
        self: *const CheckedLibrary,
        gpa: std.mem.Allocator,
        scratch: std.mem.Allocator,
        program: *const Program,
        source_interner: *const Interner,
        sink: *Sink,
    ) !Semantics {
        return checkProgramInternal(gpa, scratch, program, source_interner, sink, .program, self, true);
    }
};

fn loadInputs(
    gpa: std.mem.Allocator,
    input: Input,
    table: *FileTable,
    sink: *Sink,
    interner: *Interner,
    entry: []const u8,
    /// The directory of the module a named file selected as the entry, inside
    /// the source root `entry` names; null makes the root's own module the
    /// entry.
    module: ?[]const u8,
    files: []const InMemoryFile,
    purpose: Purpose,
    with_library: bool,
    prefix: ?*const LibraryPrefix,
) !Program {
    const zone = tracy.beginZone(@src(), "load");
    defer zone.end();

    const sorted = try gpa.dupe(InMemoryFile, files);
    defer gpa.free(sorted);
    std.mem.sort(InMemoryFile, sorted, {}, lessByPath);

    var l: Loader = .{
        .gpa = gpa,
        .table = table,
        .sink = sink,
        .files = sorted,
        .input = input,
        .scratch = .init(gpa),
        .trees = if (prefix) |cached|
            try Modules.initPrefix(gpa, sink, interner, &cached.program.ast)
        else
            Modules.init(gpa, sink, interner),
    };
    defer l.deinit();
    if (prefix) |cached| try l.seedLibrary(cached);
    const prefix_modules = l.modules.items.len;

    const entry_is_file = std.mem.endsWith(u8, entry, ".lin");
    const dir = if (entry_is_file) dirOf(entry) else entry;
    l.primary_dir = dir;

    // Decided before anything is loaded, because the first import followed may
    // already be a rooted one and the answer decides what it names. Read from
    // the root's manifest, which is what says a root is the library every
    // program depends on -- never from where the root sits or how it is named.
    const declared = try declaredGiven(gpa, sorted, dir);
    defer declared.deinit(gpa);
    l.program_is_library = declared.standard;
    if (try rootManifestOf(gpa, sorted, dir)) |manifest| {
        l.bound = try rootDir(gpa, dirOf(manifest.path));
        l.bound_kind = if (declared.kind == .library) .library else .program;
    } else {
        l.bound = try rootDir(gpa, dir);
        l.bound_kind = .alone;
    }
    // A grant naming a directory that holds no source is a typo in the one
    // file that decides what may call C, so a command run against the root
    // stops on it. An editor's in-memory root keeps loading.
    if (input == .disk) {
        for (declared.externs) |granted| {
            if (!holdsModule(sorted, dir, granted)) return error.ManifestGrantsNoModule;
        }
        for (declared.native) |path| {
            std.Io.Dir.cwd().access(input.disk, path, .{}) catch return error.ManifestNativeMissing;
        }
    }

    // Which libraries the root depends on, read from every manifest the graph
    // reaches before the first import is followed: an import's first element
    // may name one of them.
    try l.readGraph();
    l.graph.items[RootId.primary.index()].native = declared.native;
    l.graph.items[RootId.primary.index()].headers = declared.headers;

    var primary = if (module) |named| try l.load(named, null, .primary) else try l.load(dir, if (entry_is_file) entry else null, .primary);

    // Every module beneath the root, and not only those an import reaches.
    //
    // What a program's artefact needs is what its entry point reaches, which
    // is why loading follows imports. What a root's tests are is a different
    // question with a different answer: a module written to hold tests is
    // exactly the one nothing imports, so answering it by reachability finds
    // none of them and says so in a transcript that reads as success.
    //
    // Idempotent, because a module already loaded is returned rather than
    // loaded twice -- one directory is one module however many routes reach
    // it, and this is another route.
    if (purpose != .program and !entry_is_file) {
        for (sorted) |f| {
            // A named module's tests are its own and those beneath it.
            if (module) |named| if (!within(dirOf(f.path), named)) continue;
            // A dependency's tests are its own, and a directory holding a
            // manifest of its own is another root: neither is this root's.
            if (!l.ownedByPrimary(dirOf(f.path))) continue;
            _ = try l.load(dirOf(f.path), null, .primary);
        }
    }

    // What else an import written in the root could load, before the library
    // is loaded and the loader reads its directories instead.
    const unloaded = try l.unloadedRoutes(sorted);
    errdefer {
        for (unloaded) |route| gpa.free(route);
        gpa.free(unloaded);
    }

    // A program with no readable entry still has to be a program: every pass
    // below takes a tree, and an empty one reports the missing entry point
    // exactly as an empty file does.
    //
    // Before the library rather than after, for the reason the library is
    // loaded last at all: the root module is index zero, and a program that
    // read nothing would otherwise leave that index to the library -- which
    // then answers every question asked of the program, including which
    // source is missing a `main`.
    if (l.modules.items.len == prefix_modules) {
        // The directory, copied once and held by the module, which is what
        // releases it. The table and module name borrow that owned copy:
        // the entry argument only needs to live through the load.
        var transferred = false;
        const named = try gpa.dupe(u8, dir);
        errdefer if (!transferred) gpa.free(named);
        const empty: Source = .{ .path = named, .text = "" };
        const files_of = try gpa.alloc(FileId, 1);
        errdefer if (!transferred) gpa.free(files_of);
        files_of[0] = try table.add(gpa, empty);
        const decls = try l.trees.add(&.{.{ .file = files_of[0], .source = empty }});
        try l.modules.append(gpa, .{
            .name = nameOf(named),
            .dir = named,
            .files = files_of,
            .decls = decls,
            .imports = &.{},
        });
        transferred = true;
        const route = try gpa.dupe(u8, "");
        l.routes.append(gpa, route) catch |err| {
            gpa.free(route);
            return err;
        };
    }

    if (primary == .none) primary = .from(prefix_modules);

    {
        const z = tracy.beginZone(@src(), "load.library");
        defer z.end();
        // A package is never its own dependency: the library compiled as
        // itself is already every module an import of it could reach.
        if (with_library and !l.program_is_library) try l.loadLibrary();
    }

    // The library loaded as the program is its own prelude. Nothing else can
    // be: the prelude is what every module names without asking, and the
    // module that publishes those names is the root here rather than something
    // loaded beside it. Without this the library compiles unable to see
    // `Option`, which is a program that cannot be built out of its own source.
    // The library loaded as the program rather than beside one, which is what
    // testing it on its own terms means.
    //
    // Both of these are otherwise `loadLibrary`'s to say, and it did not run:
    // which modules are the library's, so that a generated call can find what
    // it needs, and which module is the prelude, so that every module can name
    // `Option` without asking. Read from the root's manifest, the same answer
    // that kept the embedded copy from loading -- a second rule about what
    // counts as the library is the one thing this must not become.
    if (l.program_is_library) {
        // The library's own root module is its prelude, whichever of its
        // modules a named file made the entry.
        l.prelude = if (module != null) try l.load(dir, null, .primary) else primary;
        for (l.modules.items[prefix_modules..]) |*m| m.library = true;
    }

    // What the root's manifest grants, its modules may do. The library loaded
    // beside it took its own manifest's grant as it was loaded.
    // A dependency's modules take its own manifest's grant, which its
    // consumer consented to or the dependency was refused.
    for (l.modules.items[prefix_modules..], l.routes.items[prefix_modules..]) |*m, route| {
        if (m.root == .primary) m.externs = declared.grants(route, if (m.library) library.dependency_name else "");
        if (m.root.isDependency()) {
            const held = l.graph.items[m.root.index()];
            m.externs = grantedTo(held.externs, route, held.name);
        }
    }
    const roots = try l.rootFacts();
    errdefer {
        for (roots) |r| r.deinit(gpa);
        gpa.free(roots);
    }

    const z_tree = tracy.beginZone(@src(), "load.tree");
    defer z_tree.end();
    const kind = declared.kind;
    var ast = try l.trees.finish();
    errdefer ast.deinit(gpa);
    const modules = try l.modules.toOwnedSlice(gpa);
    errdefer {
        for (modules) |loaded| deinitModule(gpa, loaded);
        gpa.free(modules);
    }
    const foreign = try l.foreignOf(declared, modules);
    errdefer {
        strings.free(gpa, foreign.native);
        strings.free(gpa, foreign.link);
    }
    const routes = try l.routes.toOwnedSlice(gpa);
    errdefer {
        for (routes) |route| gpa.free(route);
        gpa.free(routes);
    }
    const embeds = try l.takeEmbeds();
    return .{
        .modules = modules,
        .primary = primary,
        .import_routes = routes,
        .embeds = embeds,
        .prelude = l.prelude,
        .named_module = module != null,
        // Read from the files in hand, because a manifest among them is what
        // marks the root whichever way they were gathered. A caller that read a
        // directory and one that built a program in memory are both loading a
        // root, and a kind recorded on only one of those paths is a library
        // that is a library to the compiler and a program to everything that
        // tests it.
        .kind = kind,
        .roots = roots,
        .unloaded_routes = unloaded,
        .native = foreign.native,
        .link = foreign.link,
        .ast = ast,
    };
}

/// The text the compiler carries for a file of the standard library, by its
/// path relative to the library's root, or null where it carries none. The
/// carried files are sorted by path, so one lookup is a binary search.
fn carriedText(relative: []const u8) ?[]const u8 {
    const prefix = library.prelude_dir ++ "/";
    const at = std.sort.binarySearch(InMemoryFile, &library.files, relative, struct {
        fn order(wanted: []const u8, file: InMemoryFile) std.math.Order {
            return std.mem.order(u8, wanted, file.path[prefix.len..]);
        }
    }.order) orelse return null;
    return library.files[at].text;
}

test "the carried standard library is found by its relative paths" {
    try testing.expect(carriedText("linea.json") != null);
    try testing.expect(carriedText("mem/buffer.lin") != null);
    try testing.expect(carriedText("mem/forged.lin") == null);
    try testing.expect(carriedText("") == null);
}

/// Whether the root's manifest among `files` names it the standard library.
fn isStandard(gpa: std.mem.Allocator, files: []const InMemoryFile, root_dir: ?[]const u8) std.mem.Allocator.Error!bool {
    const declared = try declaredGiven(gpa, files, root_dir);
    defer declared.deinit(gpa);
    return declared.standard;
}

/// What a manifest among these files declares about the root.
///
/// The shallowest one, because a root's manifest sits above every module of it:
/// a program holding a submodule that carries a manifest of its own would
/// otherwise be read as whatever that submodule said.
pub fn declaredGiven(gpa: std.mem.Allocator, files: []const InMemoryFile, root_dir: ?[]const u8) std.mem.Allocator.Error!Declared {
    // Total, unlike the read from disk. A manifest that will not parse stops a
    // command run against a root, because the person who ran it is there to be
    // told; in memory it leaves the files standing, because an editor holds
    // whatever is being typed and a half-written manifest is a normal state for
    // a file to be in. A root read as a program is what one without a manifest
    // already is.
    const manifest = (try rootManifestOf(gpa, files, root_dir)) orelse return .{};
    var declared = declaredFromText(gpa, manifest.text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return .{},
    };
    errdefer declared.deinit(gpa);
    // A source is named relative to the manifest, and built from wherever the
    // files were read, so it is joined to the manifest's directory here.
    const dir = dirOf(manifest.path);
    if (dir.len == 0 or declared.native.len == 0) return declared;
    const joined = try gpa.alloc([]const u8, declared.native.len);
    var made: usize = 0;
    errdefer {
        for (joined[0..made]) |path| gpa.free(path);
        gpa.free(joined);
    }
    for (declared.native) |path| {
        joined[made] = try std.fs.path.join(gpa, &.{ dir, path });
        made += 1;
    }
    for (declared.native) |path| gpa.free(path);
    gpa.free(declared.native);
    declared.native = joined;
    return declared;
}

/// The manifest that marks the root among `files`: the nearest one at or above
/// `root_dir` whose `source` holds `root_dir`, or, where the caller names no
/// directory, the shallowest. One below the root marks a library of its own,
/// which a root may depend on, and so does one above it whose source is
/// elsewhere: a program whose source holds a library's directory is marked by
/// its own manifest, not the library's. A manifest that will not parse holds
/// its own directory, as the root it then reads as does. This is the
/// containment `rootOf` asks of the path it was given, so a load from these
/// files is marked by the manifest `rootOf` found.
pub fn rootManifestOf(gpa: std.mem.Allocator, files: []const InMemoryFile, root_dir: ?[]const u8) std.mem.Allocator.Error!?InMemoryFile {
    var chosen: ?InMemoryFile = null;
    var depth: usize = 0;
    for (files) |f| {
        if (!std.mem.eql(u8, std.fs.path.basename(f.path), manifest_name)) continue;
        const at = std.mem.count(u8, f.path, "/");
        if (root_dir) |root| {
            if (!spelledWithin(root, dirOf(f.path))) continue;
            if (chosen != null and at <= depth) continue;
            if (!try sourceHolds(gpa, f, root)) continue;
            chosen = f;
            depth = at;
        } else if (chosen == null or at < depth) {
            chosen = f;
            depth = at;
        }
    }
    return chosen;
}

/// Whether the source the manifest `file` names holds the directory `dir`.
fn sourceHolds(gpa: std.mem.Allocator, file: InMemoryFile, dir: []const u8) std.mem.Allocator.Error!bool {
    const Named = struct { source: ?[]const u8 = null };
    const parsed = std.json.parseFromSlice(Named, gpa, file.text, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return true,
    };
    defer parsed.deinit();
    const named = manifest_source.named(parsed.value.source) orelse return true;
    if (!manifest_source.staysInside(named)) return true;
    const source = try manifest_source.directory(gpa, dirOf(file.path), named);
    defer gpa.free(source);
    return spelledWithin(dir, source);
}

/// Whether `dir` is `bound` or beneath it, read the way `canonical` spells a
/// path: a `.` part and an empty one, as in `./site/./` or `/abs//site`, name
/// nothing, so every spelling of one directory compares as that directory.
fn spelledWithin(dir: []const u8, bound: []const u8) bool {
    if ((dir.len > 0 and dir[0] == '/') != (bound.len > 0 and bound[0] == '/')) return false;
    var outer = std.mem.tokenizeScalar(u8, bound, '/');
    var inner = std.mem.tokenizeScalar(u8, dir, '/');
    while (nextNamed(&outer)) |part| {
        const against = nextNamed(&inner) orelse return false;
        if (!std.mem.eql(u8, part, against)) return false;
    }
    return true;
}

fn nextNamed(parts: *std.mem.TokenIterator(u8, .scalar)) ?[]const u8 {
    while (parts.next()) |part| {
        if (!std.mem.eql(u8, part, ".")) return part;
    }
    return null;
}

test "a directory lies within another however either is spelled" {
    try testing.expect(spelledWithin("site/.", "./site"));
    try testing.expect(spelledWithin("./site/./src", "site"));
    try testing.expect(spelledWithin("/abs/dot//site", "/abs/dot/./site"));
    try testing.expect(spelledWithin("site", "."));
    try testing.expect(!spelledWithin("sites", "site"));
    try testing.expect(!spelledWithin("site", "site/src"));
    try testing.expect(!spelledWithin("/site", "site"));
}

test "the manifest at or above the root declares it, and one below it does not" {
    const files: []const InMemoryFile = &.{
        .{ .path = "app/linea.json", .text = "{}" },
        .{ .path = "app/lib/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"lib\" }" },
        .{ .path = "app/main.lin", .text = "" },
    };
    const gpa = testing.allocator;
    try testing.expectEqualStrings("app/linea.json", (try rootManifestOf(gpa, files, "app")).?.path);
    try testing.expectEqualStrings("app/linea.json", (try rootManifestOf(gpa, files, "app/src")).?.path);
    try testing.expect((try rootManifestOf(gpa, files[1..], "app")) == null);
    try testing.expectEqualStrings("app/linea.json", (try rootManifestOf(gpa, files, null)).?.path);
    const dotted: []const InMemoryFile = &.{.{ .path = "./std/linea.json", .text = "{}" }};
    try testing.expect((try rootManifestOf(gpa, dotted, "std")) != null);
}

test "a library's manifest in a program's source does not mark the program" {
    const gpa = testing.allocator;
    const files: []const InMemoryFile = &.{
        .{ .path = "app/linea.json", .text = "{ \"source\": \"code\" }" },
        .{ .path = "app/code/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"lib\", \"source\": \"x\" }" },
        .{ .path = "app/code/main.lin", .text = "" },
    };
    try testing.expectEqualStrings("app/linea.json", (try rootManifestOf(gpa, files, "app/code")).?.path);
    try testing.expectEqualStrings("app/code/linea.json", (try rootManifestOf(gpa, files, "app/code/x")).?.path);
}

test "the shallowest manifest among the files declares the root" {
    const declared = try declaredGiven(testing.allocator, &.{
        .{ .path = "lib/inner/linea.json", .text = "{}" },
        .{ .path = "lib/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"std\", \"extern\": [\".\"] }" },
        .{ .path = "lib/main.lin", .text = "" },
    }, null);
    defer declared.deinit(testing.allocator);
    try testing.expect(declared.standard);
    try testing.expect(declared.grants("std", library.dependency_name));
    const broken = try declaredGiven(testing.allocator, &.{.{ .path = "a/linea.json", .text = "{ not json" }}, null);
    try testing.expect(!broken.standard and broken.externs.len == 0);
    const absent = try declaredGiven(testing.allocator, &.{.{ .path = "a/main.lin", .text = "" }}, null);
    try testing.expect(!absent.standard and absent.externs.len == 0);
}

/// Every module the entry reaches, read from the filesystem.
///
/// Paths beneath the entry's directory are indexed up front. Source bytes are
/// read when a module is reached, so unrelated modules consume no source
/// buffers and cannot fail a compilation through an unreadable source file.
///
/// An entry naming a file is opened before that subtree is walked, so a path
/// that is not there is refused as itself. The walk starts one directory up
/// from a file, and a directory always answers with whatever it holds: a path
/// naming no file loaded that directory's other files and reported the module
/// they make short of a `main`, which is a statement about a program nobody
/// asked about.
pub fn loadFromDisk(
    gpa: std.mem.Allocator,
    io: std.Io,
    table: *FileTable,
    sink: *Sink,
    interner: *Interner,
    entry: []const u8,
    purpose: Purpose,
    with_library: bool,
) !Program {
    return loadFromDiskWith(gpa, io, table, sink, interner, entry, purpose, with_library, null);
}

/// The library modules the program at `entry` imports, directly or through
/// one another, sorted and allocated in `gpa`: the modules beside the
/// prelude's closure a checked library must hold for the program to resume
/// from it. Null where the program cannot resume, judged from its own files
/// loaded without the library, so a program that cannot pays nothing for
/// reading one; a program that does not load is answered null too, and the
/// ordinary load reports why.
pub fn resumableLibraryOf(gpa: std.mem.Allocator, io: std.Io, entry: []const u8, purpose: Purpose) !?[]const []const u8 {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const scratch = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(scratch);
    var interner: Interner = .empty;
    const program = loadFromDiskWith(scratch, io, &table, &sink, &interner, entry, purpose, false, null) catch return null;
    return resumableLibraryIn(gpa, &program);
}

/// `resumableLibraryOf` for a program held in memory.
pub fn resumableLibraryOfMemory(gpa: std.mem.Allocator, entry: []const u8, files: []const InMemoryFile, purpose: Purpose) !?[]const []const u8 {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const scratch = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(scratch);
    var interner: Interner = .empty;
    const program = loadFromMemory(scratch, &table, &sink, &interner, entry, files, purpose, false, .borrow) catch return null;
    return resumableLibraryIn(gpa, &program);
}

/// The library modules `program`, loaded without the checked library, holds,
/// sorted, or null where its own files keep it from resuming.
fn resumableLibraryIn(gpa: std.mem.Allocator, program: *const Program) !?[]const []const u8 {
    if (!@import("../sema/resolve.zig").applicationMayResume(program)) return null;
    var dirs: std.ArrayList([]const u8) = .empty;
    for (program.modules) |module| {
        if (module.library) try dirs.append(gpa, try gpa.dupe(u8, module.dir));
    }
    std.mem.sort([]const u8, dirs.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.lessThan);
    return try dirs.toOwnedSlice(gpa);
}

/// Whether the embedded library holds a module in `dir`.
fn libraryHolds(dir: []const u8) bool {
    for (library.files) |file| {
        if (std.mem.endsWith(u8, file.path, ".lin") and std.mem.eql(u8, std.fs.path.dirname(file.path) orelse "", dir)) return true;
    }
    return false;
}

fn loadFromDiskWith(
    gpa: std.mem.Allocator,
    io: std.Io,
    table: *FileTable,
    sink: *Sink,
    interner: *Interner,
    entry: []const u8,
    purpose: Purpose,
    with_library: bool,
    resumed_from: ?*const CheckedLibrary,
) !Program {
    // A command line says which it means and is believed. Bounded by the
    // directory the compiler was run in, so a manifest further up names
    // somebody else's program and not this one.
    // `rootOf` reads the manifest that marks the root, strictly: one that
    // will not parse, or says what a root cannot be, stops the command here,
    // and is not checked a second time before the load.
    const found = try rootOf(gpa, io, entry, .as_named, "");
    defer found.deinit(gpa);
    const given = found.entry;

    if (std.mem.endsWith(u8, given, ".lin")) {
        const named = try std.Io.Dir.cwd().openFile(io, given, .{});
        named.close(io);
    }

    const paths = try pathsOfRoot(gpa, io, found, &.{});
    defer freeListed(gpa, paths);

    var files: std.ArrayList(InMemoryFile) = .empty;
    defer files.deinit(gpa);

    // Sources are read when their module is reached. Each manifest carries
    // the text the walk read, the root's from `rootOf`: what they declare
    // decides how the first module is loaded and which libraries it reaches.
    for (paths) |listed| {
        try files.append(gpa, .{ .path = listed.path, .text = listed.text orelse "" });
    }

    if (resumed_from) |checked| return checked.loadInputs(gpa, .{ .disk = io }, table, sink, interner, given, found.module, files.items, purpose);
    return loadInputs(gpa, .{ .disk = io }, table, sink, interner, given, found.module, files.items, purpose, with_library, null);
}

test "an embed reads a file supplied beside the source, once however often it is named" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const program = try loadFromMemory(gpa, &table, &sink, &interner, "app", &.{
        .{ .path = "app/linea.json", .text = "{}" },
        .{ .path = "app/main.lin", .text = "let a = embed(\"pages/page.txt\")\nlet b = embed_bytes(\"pages/page.txt\")\nlet c = embed(\"none.txt\")\n" },
        .{ .path = "app/pages/page.txt", .text = "page" },
    }, .program, false, .borrow);
    try testing.expectEqual(@as(usize, 1), program.embeds.files.len);
    try testing.expectEqual(@as(usize, 3), program.embeds.sites.len);
    try testing.expectEqualStrings("app/pages/page.txt", program.embeds.files[0].path);
    try testing.expectEqualStrings("page", program.embeds.bytesOf(program.embeds.sites[1].expr).?);
    try testing.expectEqual(EmbedId.none, program.embeds.sites[2].embed);
    try testing.expectEqual(@as(usize, 1), sink.items().len);
    try testing.expectEqual(Code.m_embed, sink.items()[0].code.?);
}

test "a file left on disk is read only by a program that reaches it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "kept");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "kept/kept.lin", .data = "pub fn size() -> UInt8 {\n    4\n}\n" });
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const kept: InMemoryFile = .{ .path = try std.fs.path.join(gpa, &.{ root, "kept/kept.lin" }), .text = "", .deferred = true };
    // Listed and never written: a load that read it would fail.
    const gone: InMemoryFile = .{ .path = try std.fs.path.join(gpa, &.{ root, "gone/gone.lin" }), .text = "", .deferred = true };
    const manifest: InMemoryFile = .{ .path = try std.fs.path.join(gpa, &.{ root, manifest_name }), .text = "{}" };
    const main_path = try std.fs.path.join(gpa, &.{ root, "main.lin" });
    const reading: MemoryOwnership = .{ .borrow_reading_disk = .{ .allocator = gpa, .io = testing.io } };

    // The program imports one of the two, and that one is read from disk.
    {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const program = try loadFromMemory(gpa, &table, &sink, &interner, root, &.{
            manifest,
            .{ .path = main_path, .text = "import kept\n\nfn main() -> UInt8 {\n    kept.size()\n}\n" },
            kept,
            gone,
        }, .program, false, reading);
        try testing.expect(!sink.hasErrors());
        try testing.expectEqual(@as(usize, 2), program.modules.len);
    }

    // The program imports the other, which is not there to read.
    {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        try testing.expectError(error.FileNotFound, loadFromMemory(gpa, &table, &sink, &interner, root, &.{
            manifest,
            .{ .path = main_path, .text = "import gone\n\nfn main() -> UInt8 {\n    gone.size()\n}\n" },
            kept,
            gone,
        }, .program, false, reading));
    }
}

test "an embedded file left on disk is read where the load can read, and is otherwise not there" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "page.txt", .data = "page" });
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const files = [_]InMemoryFile{
        .{ .path = try std.fs.path.join(gpa, &.{ root, manifest_name }), .text = "{}" },
        .{ .path = try std.fs.path.join(gpa, &.{ root, "main.lin" }), .text = "let page = embed(\"page.txt\")\n\nfn main() -> UInt8 {\n    UInt8.try_from(page.len()).unwrap()\n}\n" },
        .{ .path = try std.fs.path.join(gpa, &.{ root, "page.txt" }), .text = "", .deferred = true },
    };

    // The load reads from disk, so the file's bytes are the ones on disk.
    {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const reading: MemoryOwnership = .{ .borrow_reading_disk = .{ .allocator = gpa, .io = testing.io } };
        const program = try loadFromMemory(gpa, &table, &sink, &interner, root, &files, .program, false, reading);
        try testing.expect(!sink.hasErrors());
        try testing.expectEqualStrings("page", program.embeds.bytesOf(program.embeds.sites[0].expr).?);
    }

    // The load has nothing to read with: the file is refused as missing, and
    // is never the empty text it was listed with.
    {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const program = try loadFromMemory(gpa, &table, &sink, &interner, root, &files, .program, false, .borrow);
        try testing.expectEqual(EmbedId.none, program.embeds.sites[0].embed);
        try testing.expectEqual(@as(usize, 1), sink.items().len);
        try testing.expectEqual(Code.m_embed, sink.items()[0].code.?);
    }
}

test "a file's bytes are checked as text for the first site that asks, and not again" {
    var read: Loader.EmbedRead = .{ .id = .from(0) };
    try testing.expectEqual(@as(?Loader.TextCheck, null), read.text);
    try testing.expectEqual(Loader.TextCheck.valid, read.textCheck("page"));
    // The answer is the file's, so bytes that are not text do not change it.
    try testing.expectEqual(Loader.TextCheck.valid, read.textCheck("\xff"));

    var broken: Loader.EmbedRead = .{ .id = .from(0) };
    const found = broken.textCheck("one\ntwo \xff");
    try testing.expectEqual(@as(usize, 8), found.invalid.at);
    try testing.expectEqual(@as(usize, 2), found.invalid.line);
    try testing.expectEqual(@as(usize, 5), found.invalid.column);
    try testing.expectEqual(found, broken.textCheck("page"));
}

test "a file that is not text is refused at each site embedding it as text, and embeds as bytes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const program = try loadFromMemory(gpa, &table, &sink, &interner, "app", &.{
        .{ .path = "app/linea.json", .text = "{}" },
        .{ .path = "app/main.lin", .text = "let a = embed(\"raw.bin\")\nlet b = embed_bytes(\"raw.bin\")\nlet c = embed(\"raw.bin\")\n" },
        .{ .path = "app/raw.bin", .text = "ok \xff" },
    }, .program, false, .borrow);
    try testing.expectEqual(@as(usize, 1), program.embeds.files.len);
    try testing.expectEqual(EmbedId.none, program.embeds.sites[0].embed);
    try testing.expectEqualStrings("ok \xff", program.embeds.bytesOf(program.embeds.sites[1].expr).?);
    try testing.expectEqual(EmbedId.none, program.embeds.sites[2].embed);
    try testing.expectEqual(@as(usize, 2), sink.items().len);
    for (sink.items()) |item| try testing.expectEqual(Code.m_embed_text, item.code.?);
    try testing.expect(sink.items()[0].primaryLabel().?.span.start != sink.items()[1].primaryLabel().?.span.start);
}

test "a path naming no file is refused as that path" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.lin", .data = "fn main() -> UInt8 { 0 }\n" });

    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);
    const absent = try std.fs.path.join(gpa, &.{ root, "not_here.lin" });
    defer gpa.free(absent);

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    var table: FileTable = .empty;
    defer table.deinit(gpa);
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(gpa);

    // The directory the path sits in holds a `main.lin`, so a load reaching the
    // walk would return that program and answer nothing about what was named.
    try testing.expectError(
        error.FileNotFound,
        loadFromDisk(gpa, testing.io, &table, &sink, &interner, absent, .program, false),
    );
}

test "disk loading reads source bytes only for reached modules" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.lin", .data = "fn main() -> UInt8 { 0 }\n" });
    try tmp.dir.createDirPath(testing.io, "unimported");
    const oversized = try tmp.dir.createFile(testing.io, "unimported/payload.lin", .{});
    defer oversized.close(testing.io);
    try oversized.setLength(testing.io, source_mod.max_bytes + 1);

    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const program = try loadFromDisk(gpa, testing.io, &table, &sink, &interner, root, .program, false);
    try testing.expectEqual(@as(usize, 1), program.modules.len);
    try testing.expect(!sink.hasErrors());

    // Test discovery reaches modules even when the entry imports none of them.
    try testing.expectError(error.SourceTooLarge, loadFromDisk(gpa, testing.io, &table, &sink, &interner, root, .tests, false));
}

/// Whether an import can name the directory at `relative`, a `/`-separated
/// path beneath a program's root.
///
/// The loader follows the identifiers an import path was lexed into, so every
/// directory name on the path has to be one: a name the lexer reads as
/// anything else, such as `my-lib` or `a.b`, has no import that spells it. A
/// path whose first element is `std` names the standard library wherever it
/// appears, so a program's own directory of that name is one no import
/// reaches either.
pub fn importable(gpa: std.mem.Allocator, relative: []const u8) std.mem.Allocator.Error!bool {
    var elements = std.mem.splitScalar(u8, relative, '/');
    if (std.mem.eql(u8, elements.first(), standard_dependency)) return false;
    return elementsAreIdentifiers(gpa, relative);
}

fn elementsAreIdentifiers(gpa: std.mem.Allocator, relative: []const u8) std.mem.Allocator.Error!bool {
    var elements = std.mem.splitScalar(u8, relative, '/');
    while (elements.next()) |element| {
        if (!try isIdentifier(gpa, element)) return false;
    }
    return true;
}

test "an import names a directory whose every name is an identifier, outside `std`" {
    try testing.expect(try importable(testing.allocator, "app/util"));
    try testing.expect(!try importable(testing.allocator, "my-lib/ledger"));
    try testing.expect(!try importable(testing.allocator, "a.b"));
    try testing.expect(!try importable(testing.allocator, "std/mem"));
    try testing.expect(try importable(testing.allocator, "tools/std"));
}

/// An entry as every comparison against it is written.
///
/// A trailing slash is what a shell's completion writes, and every path this
/// compares against is written without one -- so `dir/` matched no file, the
/// module loaded empty, and the compiler reported a program with no `main`
/// about source it never read.
///
/// One slash, not every trailing one: `trimEnd` turns `/` into the empty
/// string, which `rootOfEntry` reads as "no directory given" and resolves to
/// the working one, so naming the root would silently compile something else
/// entirely.
pub fn trimmedEntry(entry: []const u8) []const u8 {
    if (entry.len > 1 and entry[entry.len - 1] == '/') return entry[0 .. entry.len - 1];
    return entry;
}

/// The directory whose files an entry is looked for among.
///
/// Naming a file compiles the module that file belongs to, so the search
/// starts one level up; naming a directory starts there.
pub fn dirOfEntry(entry: []const u8) []const u8 {
    if (std.mem.endsWith(u8, entry, ".lin")) return dirOf(entry);
    return entry;
}

/// What marks a directory as the root of a program.
///
/// Its presence is the whole fact; an empty object is a complete one. It is
/// read rather than assumed, so a manifest that will not parse stops the
/// compilation instead of marking nothing.
pub const manifest_name = "linea.json";

/// What a caller can say about the path it named.
pub const Naming = enum {
    /// The path is what the caller meant. A directory names the program it
    /// sits in. A `.lin` file names its own module, as the entry of the
    /// program whose source holds it, or stands on its own where no
    /// program's source does.
    as_named,
    /// The path is a file or directory the caller found and nothing more, so it
    /// resolves to the program whose source holds it. An editor has a file and
    /// cannot say which program it meant.
    its_program,
};

/// A root a load starts from, and the manifest that identified it.
pub const Root = struct {
    /// Names what the load reads: the source root directory, or a file that
    /// stands on its own.
    entry: []u8,
    /// The path of the manifest that made `entry` a program's source root, or
    /// null where no manifest did. Its keys decide how the root is loaded, so
    /// it is found by the walk that found the root and never by another.
    manifest: ?[]u8 = null,
    /// The text of `manifest`, read once by the walk that found it. Where the
    /// source begins, which libraries the root names and what a load of it
    /// declares are all read from this text, so a manifest rewritten during a
    /// load cannot give one load two answers.
    manifest_text: ?[]u8 = null,
    /// The directory of the module a named `.lin` file belongs to, when that
    /// module is the entry rather than the source root's own module. Import
    /// paths still resolve from `entry`.
    module: ?[]u8 = null,

    pub fn deinit(self: Root, gpa: std.mem.Allocator) void {
        gpa.free(self.entry);
        if (self.manifest) |path| gpa.free(path);
        if (self.manifest_text) |text| gpa.free(text);
        if (self.module) |dir| gpa.free(dir);
    }
};

/// Finds where a load starts, given a path somebody named, and the manifest
/// that identified it.
///
/// One composition of the three steps -- trim what a shell's completion wrote,
/// find the program the path belongs to, read where that program's source
/// begins -- because a command line and an editor must reach the same program
/// from the same path. The manifest comes from the same walk, so it always
/// describes the entry returned beside it.
///
/// A file the program's source root does not hold is a program on its own. An
/// editor opens such a file -- a scratch beside `src/`, a tool the build does
/// not compile -- and a program it is not part of has nothing to say about it,
/// so resolving it there leaves the document analysed by nothing at all.
/// Where a file under no manifest already lands is exactly here. A file the
/// source root does hold, named on the command line, names its own module as
/// the program's entry (`module`); a directory named on the command line
/// names the program it sits in, and an editor's path always names the whole
/// program, which is the whole of what `naming` says.
///
/// The walk covers the ancestors of the path that `bound` contains: the
/// command line does not look above the directory it was run in, and the
/// server does not look above the root the client sent. Unbounded, a manifest
/// in a home directory would capture every project beneath it.
///
/// Costs one `stat` per ancestor of the path, against a depth that is the
/// path's own and not the program's. The caller owns the result.
pub fn rootOf(
    gpa: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    naming: Naming,
    bound: []const u8,
) !Root {
    const trimmed = trimmedEntry(path);
    const marked = programRootOf(io, trimmed, bound);
    if (std.mem.endsWith(u8, marked, ".lin")) return .{ .entry = try canonical(gpa, marked) };

    const text = try manifestTextOf(gpa, io, marked);
    errdefer if (text) |held| gpa.free(held);
    const root = try sourceRootOf(gpa, marked, text);
    defer gpa.free(root);
    const settled = try canonical(gpa, root);
    errdefer gpa.free(settled);

    // A file, or a directory an editor found, stands on its own where the
    // program's source does not hold it.
    const is_file = std.mem.endsWith(u8, trimmed, ".lin");
    var module: ?[]u8 = null;
    errdefer if (module) |dir| gpa.free(dir);
    if (naming == .its_program or is_file) {
        const named = try canonical(gpa, trimmed);
        defer gpa.free(named);
        if (!within(dirOfEntry(named), settled)) {
            // Spelled before anything is freed, so a refused allocation
            // leaves the `errdefer`s above each a value still held.
            const alone = try canonical(gpa, named);
            gpa.free(settled);
            if (text) |held| gpa.free(held);
            return .{ .entry = alone };
        }
        if (naming == .as_named and is_file and !std.mem.eql(u8, dirOfEntry(named), settled)) {
            module = try gpa.dupe(u8, dirOfEntry(named));
        }
    }
    const manifest = if (text != null)
        try std.fs.path.join(gpa, &.{ if (marked.len == 0) "." else marked, manifest_name })
    else
        null;
    return .{ .entry = settled, .manifest = manifest, .manifest_text = text, .module = module };
}

test "a file inside a program's source is that program's entry module, with its manifest" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linea.json", .data = "{\"kind\": \"library\"}" });
    try tmp.dir.createDirPath(testing.io, "mem");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib.lin", .data = "pub fn one() -> UInt8 { 1 }\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "mem/allocator.lin", .data = "pub fn two() -> UInt8 { 2 }\n" });

    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);
    const file = try std.fs.path.join(gpa, &.{ root, "mem/allocator.lin" });
    defer gpa.free(file);
    const manifest = try std.fs.path.join(gpa, &.{ root, manifest_name });
    defer gpa.free(manifest);

    const mem = try std.fs.path.join(gpa, &.{ root, "mem" });
    defer gpa.free(mem);
    // The command line names the file's own module as the entry; an editor
    // names the whole program. Both read the program's manifest.
    const named = try rootOf(gpa, testing.io, file, .as_named, "");
    defer named.deinit(gpa);
    try testing.expectEqualStrings(root, named.entry);
    try testing.expectEqualStrings(manifest, named.manifest.?);
    try testing.expectEqualStrings(mem, named.module.?);
    const opened = try rootOf(gpa, testing.io, file, .its_program, "");
    defer opened.deinit(gpa);
    try testing.expectEqualStrings(root, opened.entry);
    try testing.expectEqualStrings(manifest, opened.manifest.?);
    try testing.expect(opened.module == null);
    const directory = try rootOf(gpa, testing.io, root, .as_named, "");
    defer directory.deinit(gpa);
    try testing.expectEqualStrings(root, directory.entry);
    try testing.expectEqualStrings(manifest, directory.manifest.?);
}

/// Returns `rootOf`'s entry, freeing the rest of what it found.
pub fn entryOf(
    gpa: std.mem.Allocator,
    io: std.Io,
    path: []const u8,
    naming: Naming,
    bound: []const u8,
) ![]u8 {
    const found = try rootOf(gpa, io, path, naming, bound);
    if (found.manifest) |manifest| gpa.free(manifest);
    if (found.manifest_text) |text| gpa.free(text);
    if (found.module) |module| gpa.free(module);
    return found.entry;
}

/// Every file a root is made of, by path: its sources, and the manifest that
/// identified it. Both readers of a root from disk -- the command line and the
/// editor -- take their files here, so a root's manifest reaches both.
///
/// `unsaved` names files an editor holds that may not be on disk yet. Each one
/// a root's source directory holds (`holdsSource`) is listed with that root's
/// files, as it will be once it is written; the command line names none.
///
/// Each manifest the walk read is listed with its text: the root's, as `rootOf`
/// read it, and each library's, read once. A load given these files reads
/// every manifest from that text, so one load reads each manifest once.
/// Release the result with `freeListed`.
pub fn pathsOfRoot(gpa: std.mem.Allocator, io: std.Io, root: Root, unsaved: []const []const u8) ![]Listed {
    var all: std.ArrayList([]const u8) = .empty;
    defer {
        for (all.items) |p| gpa.free(p);
        all.deinit(gpa);
    }
    var listed: std.StringHashMapUnmanaged(void) = .empty;
    defer listed.deinit(gpa);
    var texts: std.StringHashMapUnmanaged([]const u8) = .empty;
    defer freeTexts(gpa, &texts);

    const own = pathsOfModule(gpa, io, dirOfEntry(root.entry)) catch |err| switch (err) {
        // A source that is a symbolic link leading back to itself names no
        // directory, and the manifest naming it is the mistake.
        error.SymLinkLoop => return if (root.manifest != null) error.ManifestSourceLoops else err,
        else => return err,
    };
    try appendPaths(gpa, &all, &listed, own);
    try appendHeld(gpa, io, dirOfEntry(root.entry), unsaved, &all, &listed);
    const manifest = root.manifest orelse return listedOf(gpa, &all, &texts);
    try appendPaths(gpa, &all, &listed, try gpa.dupe([]const u8, &.{try gpa.dupe(u8, manifest)}));
    if (root.manifest_text) |text| try keepText(gpa, &texts, manifest, text);

    // Every library the manifest names, and every one theirs name, once each:
    // a load reads a dependency's sources from the same list it reads the
    // root's from.
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer {
        var keys = seen.keyIterator();
        while (keys.next()) |k| gpa.free(k.*);
        seen.deinit(gpa);
    }
    const root_dir = if (dirOf(manifest).len == 0) "." else dirOf(manifest);
    {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const where = std.Io.Dir.cwd().realPathFileAlloc(io, root_dir, arena.allocator()) catch root_dir;
        try seen.put(gpa, try gpa.dupe(u8, where), {});
    }
    const text = root.manifest_text orelse return listedOf(gpa, &all, &texts);
    try appendDependencyPaths(gpa, io, dirOf(manifest), text, unsaved, &all, &listed, &seen, &texts);
    return listedOf(gpa, &all, &texts);
}

/// A file `pathsOfRoot` lists: its path, and for a manifest the walk read, the
/// text it read.
pub const Listed = struct {
    path: []const u8,
    text: ?[]const u8 = null,
};

/// Releases what `pathsOfRoot` returned.
pub fn freeListed(gpa: std.mem.Allocator, files: []const Listed) void {
    for (files) |f| {
        gpa.free(f.path);
        if (f.text) |text| gpa.free(text);
    }
    gpa.free(files);
}

/// Moves each listed path, with the text read for it, into one slice, leaving
/// `all` and `texts` empty.
fn listedOf(gpa: std.mem.Allocator, all: *std.ArrayList([]const u8), texts: *std.StringHashMapUnmanaged([]const u8)) ![]Listed {
    const out = try gpa.alloc(Listed, all.items.len);
    for (all.items, out) |path, *o| {
        o.* = .{ .path = path, .text = if (texts.fetchRemove(path)) |held| text: {
            gpa.free(held.key);
            break :text held.value;
        } else null };
    }
    all.clearRetainingCapacity();
    return out;
}

/// Records the text read for the manifest at `path`, once.
fn keepText(gpa: std.mem.Allocator, texts: *std.StringHashMapUnmanaged([]const u8), path: []const u8, text: []const u8) !void {
    if (texts.contains(path)) return;
    const key = try gpa.dupe(u8, path);
    errdefer gpa.free(key);
    const value = try gpa.dupe(u8, text);
    errdefer gpa.free(value);
    try texts.put(gpa, key, value);
}

fn freeTexts(gpa: std.mem.Allocator, texts: *std.StringHashMapUnmanaged([]const u8)) void {
    var it = texts.iterator();
    while (it.next()) |e| {
        gpa.free(e.key_ptr.*);
        gpa.free(e.value_ptr.*);
    }
    texts.deinit(gpa);
}

/// Appends each of `unsaved` that the source directory `dir` holds and that is
/// not already listed.
fn appendHeld(gpa: std.mem.Allocator, io: std.Io, dir: []const u8, unsaved: []const []const u8, all: *std.ArrayList([]const u8), listed: *std.StringHashMapUnmanaged(void)) !void {
    for (unsaved) |path| {
        if (!holdsSource(io, dir, path)) continue;
        try appendPaths(gpa, all, listed, try gpa.dupe([]const u8, &.{try gpa.dupe(u8, path)}));
    }
}

/// Whether `path` is one of the sources of the root whose source directory is
/// `dir`: a `.lin` file inside it, beneath no directory between them that
/// holds a manifest of its own. The membership `pathsOfModule` lists from
/// disk, asked of one path that need not exist yet.
///
/// Costs one `stat` per directory between the file and `dir`.
fn holdsSource(io: std.Io, dir: []const u8, path: []const u8) bool {
    if (!std.mem.endsWith(u8, path, ".lin")) return false;
    var at = dirOf(path);
    if (!within(at, dir)) return false;
    while (at.len > dir.len) : (at = dirOf(at)) {
        if (holdsManifest(io, at)) return false;
    }
    return true;
}

/// Appends the paths not already listed, taking ownership of `paths` and
/// freeing those it does not keep.
fn appendPaths(gpa: std.mem.Allocator, all: *std.ArrayList([]const u8), listed: *std.StringHashMapUnmanaged(void), paths: [][]const u8) !void {
    defer gpa.free(paths);
    for (paths, 0..) |p, i| {
        if (listed.contains(p)) {
            gpa.free(p);
            continue;
        }
        all.append(gpa, p) catch |err| {
            for (paths[i..]) |rest| gpa.free(rest);
            return err;
        };
        try listed.put(gpa, p, {});
    }
}

/// The manifests and sources of the libraries the manifest in `manifest_dir`
/// names under `dependencies`, and theirs. A library that cannot be read is
/// left for the load to report against the manifest that names it.
///
/// `text` is the manifest in `manifest_dir`; each library's manifest is read
/// once, for its source directory and for the libraries it names in turn.
fn appendDependencyPaths(
    gpa: std.mem.Allocator,
    io: std.Io,
    manifest_dir: []const u8,
    text: []const u8,
    unsaved: []const []const u8,
    all: *std.ArrayList([]const u8),
    listed: *std.StringHashMapUnmanaged(void),
    seen: *std.StringHashMapUnmanaged(void),
    texts: *std.StringHashMapUnmanaged([]const u8),
) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const written = (try dependencies.read(a, text)) orelse return;
    // In the order the loader reads them, so the spelling a library's sources
    // are listed under is the one the loader reaches it by first.
    const entries = try a.dupe(dependencies.Entry, written.entries);
    std.mem.sort(dependencies.Entry, entries, {}, dependencies.Entry.lessByName);
    for (entries) |entry| {
        const named = entry.path orelse continue;
        const dir = try dependencyDir(a, io, manifest_dir, named);
        const library_text = (try manifestTextOf(a, io, dir)) orelse continue;
        // The manifest under every spelling a manifest uses, whatever it
        // holds, so a load from these files finds and reports it as a load
        // from disk does; the sources once, under the first.
        const manifest_path = try std.fs.path.join(a, &.{ dir, manifest_name });
        try appendPaths(gpa, all, listed, try gpa.dupe([]const u8, &.{try gpa.dupe(u8, manifest_path)}));
        try keepText(gpa, texts, manifest_path, library_text);
        const where = std.Io.Dir.cwd().realPathFileAlloc(io, dir, a) catch dir;
        if (seen.contains(where)) continue;
        try seen.put(gpa, try gpa.dupe(u8, where), {});
        const manifest = parseManifest(a, library_text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => continue,
        };
        const source = try manifest_source.directory(a, dir, manifest.source);
        const sources = pathsOfModule(gpa, io, source) catch continue;
        try appendPaths(gpa, all, listed, sources);
        try appendHeld(gpa, io, source, unsaved, all, listed);
        try appendDependencyPaths(gpa, io, dir, library_text, unsaved, all, listed, seen, texts);
    }
}

test "a root's paths are its sources and the manifest that identified it" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linea.json", .data = "{\"source\": \"src\"}" });
    try tmp.dir.createDirPath(testing.io, "src");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "src/main.lin", .data = "fn main() -> UInt8 { 0 }\n" });
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);

    const found = try rootOf(gpa, testing.io, root, .as_named, "");
    defer found.deinit(gpa);
    const paths = try pathsOfRoot(gpa, testing.io, found, &.{});
    defer freeListed(gpa, paths);
    try testing.expectEqual(@as(usize, 2), paths.len);
    try testing.expect(std.mem.endsWith(u8, paths[0].path, "src/main.lin"));
    try testing.expect(paths[0].text == null);
    try testing.expect(std.mem.endsWith(u8, paths[1].path, manifest_name));
    try testing.expectEqualStrings("{\"source\": \"src\"}", paths[1].text.?);
}

/// A path with the spellings that name one file written one way: `.` segments,
/// repeated separators and a trailing separator removed.
///
/// Which file a path names is decided by comparing the string, and two
/// spellings are two files. A buffer the editor holds is keyed by the path its
/// URI names and found by the path the loader's walk produced, so a manifest
/// of `{"source": "."}` -- which joins to `p/.` and walks to `p/./main.lin` --
/// was enough to make the server check the file on disk while the programmer
/// typed into the buffer, and to answer `null` to every question about the
/// document.
///
/// `..` is left alone: which directory it names is a question for the
/// filesystem, and this decides how a name is written rather than what it
/// points at. The empty path is left empty, since that is not a spelling
/// anybody wrote but the one that means no directory was given.
pub fn canonical(gpa: std.mem.Allocator, path: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);

    const rooted = path.len > 0 and path[0] == '/';
    if (rooted) try out.append(gpa, '/');

    var segments = std.mem.tokenizeScalar(u8, path, '/');
    var wrote = false;
    while (segments.next()) |segment| {
        if (std.mem.eql(u8, segment, ".")) continue;
        if (wrote) try out.append(gpa, '/');
        try out.appendSlice(gpa, segment);
        wrote = true;
    }

    // A relative path of nothing but `.` names where it started, which is
    // written `.` rather than left empty.
    if (!wrote and !rooted and path.len > 0) try out.append(gpa, '.');
    return out.toOwnedSlice(gpa);
}

/// The program an entry belongs to: the nearest ancestor directory holding a
/// manifest, or the entry itself where there is none.
///
/// A module is a directory, and this says which module is the *program*.
/// Resolving a file to itself asks a module member to declare `main`, and
/// resolving it to its own directory asks the same of whichever submodule it
/// sits in.
///
/// The result is a slice of `entry`.
fn programRootOf(io: std.Io, entry: []const u8, bound: []const u8) []const u8 {
    var dir = dirOfEntry(entry);
    // A path the bound does not contain has no ancestor inside it, so there is
    // nothing to walk. Compared as a prefix rather than by length: a path
    // outside the workspace is longer than one inside it as often as not, and
    // a walk that stopped when the string got short enough climbed three
    // directories of somebody else's project and read the manifest it found
    // there.
    if (!within(dir, bound)) return entry;
    while (true) {
        if (holdsManifest(io, dir)) return dir;
        if (dir.len <= bound.len) return entry;
        const parent = dirOf(dir);
        if (parent.len == dir.len) return entry;
        dir = parent;
    }
}

/// How far above the working directory a project is looked for.
///
/// A bound rather than a walk to the filesystem root, because ascending by
/// `..` cannot tell the root from its own parent: `/..` is `/`, so an
/// unbounded loop would stat the same directory until something stopped it.
/// Deep enough that no real checkout is missed.
const roots_looked_up_through = 64;

/// The root of the project the working directory sits in, or null where none
/// does.
///
/// What a command with no path means. The manifest is what marks a program
/// ([ADR 0075](../../docs/adr/0075-a-program-root-is-a-directory-holding-a-manifest.md)),
/// so the nearest one above the working directory is the project a command run
/// without one is about -- and where there is none, there is no project here
/// and the caller says so rather than this guessing at a file.
///
/// Ascended by `..` rather than from an absolute path, because the answer is
/// handed to the same resolution a written path gets and a relative one is
/// what that already takes.
///
/// The caller owns the result.
pub fn rootFromHere(gpa: std.mem.Allocator, io: std.Io) !?[]const u8 {
    var above: std.ArrayList(u8) = .empty;
    defer above.deinit(gpa);
    try above.appendSlice(gpa, ".");

    for (0..roots_looked_up_through) |_| {
        if (holdsManifest(io, above.items)) return try gpa.dupe(u8, above.items);
        // `./..`, `./../..`, and so on. Kept as one string rather than
        // rebuilt, so the walk costs a stat per level and nothing else.
        try above.appendSlice(gpa, "/..");
    }
    return null;
}

/// Whether a directory is `bound` or sits beneath it. An empty bound contains
/// every path, which is what a caller that named no workspace means.
fn within(dir: []const u8, bound: []const u8) bool {
    if (bound.len == 0) return true;
    if (!std.mem.startsWith(u8, dir, bound)) return false;
    return dir.len == bound.len or dir[bound.len] == '/';
}

/// The directory whose files form a program's root module.
///
/// The manifest marks the program; this says where its source begins. They are
/// the same directory unless the manifest says otherwise, which is what keeps
/// a manifest holding `{}` a complete one and a flat layout the default.
///
/// A named source root is a directory like any other -- its subdirectories are
/// submodules exactly as they would be one level up -- so this decides one
/// thing only, and nothing downstream learns that `src` was involved.
///
/// `text` is the manifest `root` holds, or null where it holds none. The
/// directory is `manifest_source.directory`'s spelling, the one a library's
/// source directory takes, so a program and the same directory loaded as a
/// library name the same files. The caller owns the result.
fn sourceRootOf(gpa: std.mem.Allocator, root: []const u8, text: ?[]const u8) ![]const u8 {
    const written = text orelse return gpa.dupe(u8, root);
    const manifest = try parseManifest(gpa, written);
    defer freeManifest(gpa, manifest);
    return manifest_source.directory(gpa, root, manifest.source);
}

/// What a directory's manifest names as its source root, if it names one.
///
/// A manifest that will not parse is `error.ManifestNotJson` rather than a
/// program laid out flat. Read as flat, a typo in a project's one
/// configuration file reads back as a program with no `main`, which sends the
/// programmer looking through their source for a problem in a line of JSON.
///
/// A manifest that cannot be opened is no manifest, which is a different
/// thing: the walk that found this directory looked for the file, and a race
/// between the two is not a broken project.
/// A manifest as it was written, with every key this compiler reads.
///
/// One reader, because a file read twice is a file that can be answered two
/// ways. What each key means is decided beside it and nowhere else.
const Manifest = struct {
    /// Where the root module's source begins, or null for the manifest's own
    /// directory.
    source: ?[]const u8,
    /// The library's name, where the manifest gives one.
    name: ?[]const u8 = null,
    declared: Declared,
};

/// What a root's manifest says about the root beyond where its source sits:
/// how it is built, whether it is the library every program depends on, and
/// which of its modules may declare `extern` functions. A root without a
/// manifest is a program that is neither and grants no module.
pub const Declared = struct {
    kind: program_mod.Kind = .program,
    /// Whether the manifest names the root `std`. That root is the library
    /// every program depends on, so compiling it loads its own modules as the
    /// library rather than beside a second copy: a package is never its own
    /// dependency.
    standard: bool = false,
    /// The modules that may declare `extern` functions ([M-Extern]), each
    /// spelled as an import inside the root names it, with `.` for the root
    /// module. Owned; `deinit` releases it.
    externs: []const []const u8 = &.{},
    /// The C sources a build compiles beside the program, as the manifest
    /// writes them: relative to the manifest's directory. Owned.
    native: []const []const u8 = &.{},
    /// The C libraries a build links, each a name `cc` takes after `-l`.
    /// Owned.
    link: []const []const u8 = &.{},
    /// The C headers that declare what the root's `extern` declarations name
    /// beyond its own `native` sources, each as `#include <...>` takes it,
    /// found first beside the manifest. Owned.
    headers: []const []const u8 = &.{},

    pub fn deinit(self: Declared, gpa: std.mem.Allocator) void {
        inline for (.{ self.externs, self.native, self.link, self.headers }) |list| {
            for (list) |item| gpa.free(item);
            gpa.free(list);
        }
    }

    /// Whether the module an import reaches by `route` may declare `extern`
    /// functions. See `grantedTo`.
    pub fn grants(self: Declared, route: []const u8, root_name: []const u8) bool {
        return grantedTo(self.externs, route, root_name);
    }
};

/// Whether `externs`, the modules a root's manifest grants, include the module
/// an import reaches by `route`. A library's module is reached through the
/// library's name, `root_name`, which its own manifest does not write, so it
/// is stripped; a program's root has no name.
fn grantedTo(externs: []const []const u8, route: []const u8, root_name: []const u8) bool {
    const relative = module_route.withinRoot(route, root_name);
    for (externs) |granted| {
        if (std.mem.eql(u8, granted, ".") and relative.len == 0) return true;
        if (std.mem.eql(u8, granted, relative)) return true;
    }
    return false;
}

/// Whether `text` spells a module as an import inside its root does: `.` for
/// the root module, or identifiers joined by dots.
fn spellsModule(text: []const u8) bool {
    if (std.mem.eql(u8, text, ".")) return true;
    if (text.len == 0) return false;
    var parts = std.mem.splitScalar(u8, text, '.');
    while (parts.next()) |part| {
        if (part.len == 0) return false;
        if (!(std.ascii.isAlphabetic(part[0]) or part[0] == '_')) return false;
        for (part) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_')) return false;
    }
    return true;
}

/// Whether `text` is a library name `cc` takes after `-l`: letters, digits
/// and `_.+-`, so a manifest cannot pass the linker a flag.
fn namesLibrary(text: []const u8) bool {
    if (text.len == 0 or text[0] == '-') return false;
    for (text) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '.' or c == '+' or c == '-')) return false;
    return true;
}

/// Whether `text` names a C source below the manifest's directory, as a C
/// file's `#include "..."` takes it.
fn namesSource(text: []const u8) bool {
    return namesCFile(text, ".c");
}

/// Whether `text` names a C header as `#include <...>` takes it, below the
/// manifest's directory or on the compiler's path.
fn namesHeader(text: []const u8) bool {
    return namesCFile(text, ".h");
}

/// Whether `text` is a relative path ending in `suffix` with no `.` or `..`
/// part and no empty one, spelled with letters, digits and `_.+-/`, so an
/// `#include` line naming it holds nothing else.
fn namesCFile(text: []const u8, suffix: []const u8) bool {
    if (!std.mem.endsWith(u8, text, suffix) or text.len <= suffix.len) return false;
    for (text) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or c == '.' or c == '+' or c == '-' or c == '/')) return false;
    var parts = std.mem.splitScalar(u8, text, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

test "a header is named as an include takes it, below the manifest or on the compiler's path" {
    try testing.expect(namesHeader("sqlite3.h"));
    try testing.expect(namesHeader("score/score.h"));
    try testing.expect(namesHeader("sys/stat.h"));
    try testing.expect(!namesHeader("../outside.h"));
    try testing.expect(!namesHeader("/usr/include/stdio.h"));
    try testing.expect(!namesHeader("bind.c"));
    try testing.expect(!namesHeader("a.h>\n#include <b.h"));
    try testing.expect(!namesHeader(".h"));
}

/// Copies a manifest list whose every entry is a string `accepts` takes, or
/// refuses it with `refusal`. An absent key is an empty list.
/// Why a manifest's list of strings was refused.
const ListRefusal = error{ ManifestExternNotModules, ManifestNativeNotSource, ManifestLinkNotLibrary, ManifestHeaderNotHeader };

fn stringsOf(
    gpa: std.mem.Allocator,
    value: ?std.json.Value,
    accepts: *const fn ([]const u8) bool,
    refusal: ListRefusal,
) (ListRefusal || std.mem.Allocator.Error)![]const []const u8 {
    const listed = switch (value orelse return &.{}) {
        .array => |array| array.items,
        else => return refusal,
    };
    for (listed) |item| switch (item) {
        .string => |text| if (!accepts(text)) return refusal,
        else => return refusal,
    };
    const copies = try gpa.alloc([]const u8, listed.len);
    var copied: usize = 0;
    errdefer {
        for (copies[0..copied]) |text| gpa.free(text);
        gpa.free(copies);
    }
    for (listed) |item| {
        copies[copied] = try gpa.dupe(u8, item.string);
        copied += 1;
    }
    return copies;
}

/// Reads the keys that make up `Declared`, refusing a `kind` it does not know,
/// an `extern` grant that is not a list of module spellings, and C to build
/// that nothing could call.
fn declaredFrom(gpa: std.mem.Allocator, written: Written) !Declared {
    const kind = try kindNamed(written.kind);
    const standard = if (written.name) |name| std.mem.eql(u8, name, library.dependency_name) else false;
    // The name every program's dependency answers to belongs to a library. A
    // program taking it would be loaded as the library and lose the prelude
    // it expects, which reads as every ordinary name gone undefined.
    if (standard and kind != .library) return error.ManifestNamesTheLibrary;
    var declared: Declared = .{ .kind = kind, .standard = standard };
    errdefer declared.deinit(gpa);
    declared.externs = try stringsOf(gpa, written.@"extern", spellsModule, error.ManifestExternNotModules);
    declared.native = try stringsOf(gpa, written.native, namesSource, error.ManifestNativeNotSource);
    declared.link = try stringsOf(gpa, written.link, namesLibrary, error.ManifestLinkNotLibrary);
    declared.headers = try stringsOf(gpa, written.headers, namesHeader, error.ManifestHeaderNotHeader);
    // Only a granted module can call what these build or declare, so C named
    // without a grant is C nothing reaches.
    if (declared.native.len + declared.link.len + declared.headers.len > 0 and declared.externs.len == 0) return error.ManifestLinksWithoutExtern;
    return declared;
}

fn declaredFromText(gpa: std.mem.Allocator, text: []const u8) !Declared {
    const parsed = try std.json.parseFromSlice(Written, gpa, text, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    return declaredFrom(gpa, parsed.value);
}

test "a manifest declares a library's name and the modules it grants extern" {
    const gpa = testing.allocator;
    const standard = try declaredFromText(gpa, "{ \"kind\": \"library\", \"name\": \"std\", \"extern\": [\"mem\", \"io.core\"] }");
    defer standard.deinit(gpa);
    try testing.expectEqual(program_mod.Kind.library, standard.kind);
    try testing.expect(standard.standard);
    try testing.expect(standard.grants("std.mem", "std"));
    try testing.expect(standard.grants("std.io.core", "std"));
    try testing.expect(!standard.grants("std.io", "std"));
    try testing.expect(!standard.grants("std", "std"));

    const rooted = try declaredFromText(gpa, "{ \"extern\": [\".\"] }");
    defer rooted.deinit(gpa);
    try testing.expect(rooted.grants("", ""));
    try testing.expect(!rooted.grants("store", ""));

    const other = try declaredFromText(gpa, "{ \"kind\": \"library\", \"name\": \"geometry\" }");
    defer other.deinit(gpa);
    try testing.expect(!other.standard);
    try testing.expectEqual(@as(usize, 0), other.externs.len);

    try testing.expectError(error.ManifestKindUnknown, declaredFromText(gpa, "{ \"kind\": \"plugin\" }"));
    try testing.expectError(error.ManifestNamesTheLibrary, declaredFromText(gpa, "{ \"name\": \"std\" }"));
    try testing.expectError(error.ManifestExternNotModules, declaredFromText(gpa, "{ \"extern\": true }"));
    try testing.expectError(error.ManifestExternNotModules, declaredFromText(gpa, "{ \"extern\": [\"store/sql\"] }"));
    try testing.expectError(error.ManifestExternNotModules, declaredFromText(gpa, "{ \"extern\": [\"\"] }"));
}

test "a manifest names the C a program builds and links" {
    const gpa = testing.allocator;
    const built = try declaredFromText(gpa, "{ \"extern\": [\"store\"], \"native\": [\"store/bind.c\"], \"link\": [\"sqlite3\", \"c++\"] }");
    defer built.deinit(gpa);
    try testing.expectEqualStrings("store/bind.c", built.native[0]);
    try testing.expectEqualStrings("sqlite3", built.link[0]);
    try testing.expectEqualStrings("c++", built.link[1]);

    try testing.expectError(error.ManifestLinkNotLibrary, declaredFromText(gpa, "{ \"extern\": [\".\"], \"link\": [\"m -lfoo\"] }"));
    try testing.expectError(error.ManifestLinkNotLibrary, declaredFromText(gpa, "{ \"extern\": [\".\"], \"link\": [\"-Wl,-rpath\"] }"));
    try testing.expectError(error.ManifestNativeNotSource, declaredFromText(gpa, "{ \"extern\": [\".\"], \"native\": [\"../outside.c\"] }"));
    try testing.expectError(error.ManifestNativeNotSource, declaredFromText(gpa, "{ \"extern\": [\".\"], \"native\": [\"/abs.c\"] }"));
    try testing.expectError(error.ManifestNativeNotSource, declaredFromText(gpa, "{ \"extern\": [\".\"], \"native\": [\"shim.h\"] }"));
    try testing.expectError(error.ManifestNativeNotSource, declaredFromText(gpa, "{ \"extern\": [\".\"], \"native\": [\"a.c\\\"\\nint f(void);\\n/* .c\"] }"));
    try testing.expectError(error.ManifestLinksWithoutExtern, declaredFromText(gpa, "{ \"link\": [\"sqlite3\"] }"));

    const declaring = try declaredFromText(gpa, "{ \"extern\": [\"store\"], \"headers\": [\"sqlite3.h\", \"store/shim.h\"] }");
    defer declaring.deinit(gpa);
    try testing.expectEqualStrings("sqlite3.h", declaring.headers[0]);
    try testing.expectEqualStrings("store/shim.h", declaring.headers[1]);
    try testing.expectError(error.ManifestHeaderNotHeader, declaredFromText(gpa, "{ \"extern\": [\".\"], \"headers\": [\"../shim.h\"] }"));
    try testing.expectError(error.ManifestHeaderNotHeader, declaredFromText(gpa, "{ \"extern\": [\".\"], \"headers\": \"sqlite3.h\" }"));
    try testing.expectError(error.ManifestLinksWithoutExtern, declaredFromText(gpa, "{ \"headers\": [\"sqlite3.h\"] }"));
}

/// The text of the manifest `dir` holds, or null where it holds none that
/// can be read. The caller owns the result.
fn manifestTextOf(gpa: std.mem.Allocator, io: std.Io, dir: []const u8) std.mem.Allocator.Error!?[]u8 {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&buffer, "{s}{s}{s}", .{
        dir,
        if (dir.len == 0) "" else "/",
        manifest_name,
    }) catch return null;

    return source_mod.readFileAlloc(io, gpa, path) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => null,
    };
}

/// A manifest's text read into the keys this compiler reads: the one reader
/// of a manifest, for a root and for a library a manifest depends on. The
/// caller owns `source` and `name`.
fn parseManifest(gpa: std.mem.Allocator, text: []const u8) !Manifest {
    const parsed = std.json.parseFromSlice(Written, gpa, text, .{
        .ignore_unknown_fields = true,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.ManifestNotJson,
    };
    defer parsed.deinit();

    const declared = try declaredFrom(gpa, parsed.value);
    errdefer declared.deinit(gpa);
    // A `source` that is not a path down from the directory holding the
    // manifest is refused here, for a root and for a library alike: the one
    // check either takes.
    const written = manifest_source.named(parsed.value.source);
    if (written) |named| if (!manifest_source.staysInside(named)) return error.ManifestSourceLeavesRoot;
    const source: ?[]const u8 = if (written) |named| try gpa.dupe(u8, named) else null;
    errdefer if (source) |named| gpa.free(named);
    const name: ?[]const u8 = if (parsed.value.name) |named| try gpa.dupe(u8, named) else null;
    return .{ .source = source, .name = name, .declared = declared };
}

fn freeManifest(gpa: std.mem.Allocator, manifest: Manifest) void {
    if (manifest.source) |named| gpa.free(named);
    if (manifest.name) |named| gpa.free(named);
    manifest.declared.deinit(gpa);
}

/// The keys a manifest may write. Unknown ones are ignored, so a manifest may
/// carry what a later version of this compiler reads.
const Written = struct {
    source: ?[]const u8 = null,
    kind: ?[]const u8 = null,
    /// The library's name, which is how a root is known to be a dependency
    /// that programs import.
    name: ?[]const u8 = null,
    /// The modules trusted to declare `extern` functions, as a list of
    /// module spellings. Read as a JSON value so that a grant of any other
    /// shape is refused by name rather than as text that is not JSON.
    @"extern": ?std.json.Value = null,
    /// C sources to compile beside the program, relative to the manifest.
    native: ?std.json.Value = null,
    /// C libraries to link, by the name `cc` takes after `-l`.
    link: ?std.json.Value = null,
    /// C headers declaring what the root's `extern` declarations name.
    headers: ?std.json.Value = null,
};

/// The directory a manifest in `base` names with `path`, spelled without `.`
/// or `..` where they can be taken out: `../names` from `guests` is `names`.
///
/// Resolved by spelling rather than by the filesystem, so a load from memory
/// and one from disk name a library's directory the same way, and the walk
/// that lists its files (`pathsOfRoot`) spells its paths through this too.
pub fn joinedDir(gpa: std.mem.Allocator, base: []const u8, path: []const u8) std.mem.Allocator.Error![]u8 {
    if (path.len > 0 and path[0] == '/') return std.fs.path.resolvePosix(gpa, &.{path});
    if (base.len == 0) return std.fs.path.resolvePosix(gpa, &.{path});
    return std.fs.path.resolvePosix(gpa, &.{ base, path });
}

/// The directory a dependency's `path` names from `base`, the directory
/// holding the manifest that writes it. Spelled as `joinedDir` spells it,
/// except where `io` reads the disk and the file system reads a `..` in it
/// otherwise: a `..` after a symbolic link leaves the directory the link
/// names, which the spelling cannot know, and there the directory is the file
/// system's canonical path. A path the file system cannot resolve keeps its
/// spelling, and whatever refuses it names the spelling.
///
/// **Bound:** two canonicalisations for a path holding `..`, and none
/// otherwise.
fn dependencyDir(gpa: std.mem.Allocator, io: ?std.Io, base: []const u8, path: []const u8) std.mem.Allocator.Error![]u8 {
    const spelled = try joinedDir(gpa, base, path);
    const disk = io orelse return spelled;
    var steps = std.mem.splitScalar(u8, path, '/');
    while (steps.next()) |step| {
        if (std.mem.eql(u8, step, "..")) break;
    } else return spelled;
    var written_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const written = if (path.len > 0 and path[0] == '/')
        path
    else
        std.fmt.bufPrint(&written_buffer, "{s}/{s}", .{ if (base.len == 0) "." else base, path }) catch return spelled;
    var real_buffer: [std.fs.max_path_bytes]u8 = undefined;
    const real = real_buffer[0 .. std.Io.Dir.cwd().realPathFile(disk, written, &real_buffer) catch return spelled];
    var spelled_buffer: [std.fs.max_path_bytes]u8 = undefined;
    if (std.Io.Dir.cwd().realPathFile(disk, if (spelled.len == 0) "." else spelled, &spelled_buffer)) |n| {
        if (std.mem.eql(u8, spelled_buffer[0..n], real)) return spelled;
    } else |_| {}
    gpa.free(spelled);
    return gpa.dupe(u8, real);
}

/// Whether the directory at `dir` goes through a symbolic link that leads back
/// to itself, so the file system names no directory there at all.
fn linkLoops(io: std.Io, dir: []const u8) bool {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    _ = std.Io.Dir.cwd().realPathFile(io, dir, &buffer) catch |err| return err == error.SymLinkLoop;
    return false;
}

/// What identifies the file or directory at `path`: its canonical absolute
/// path, so two spellings of one file -- through a symlink, through `..`, or
/// in another case where the file system ignores case -- are one identity. A
/// path that does not exist takes the identity of its nearest existing
/// ancestor, followed by the rest as written.
///
/// **Bound:** one canonicalisation per component the path has that does not
/// exist, and one that does.
pub fn identityOf(arena: std.mem.Allocator, io: std.Io, path: []const u8) std.mem.Allocator.Error![]const u8 {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    var end = path.len;
    while (true) {
        const at = if (end == 0) (if (path.len > 0 and path[0] == '/') "/" else ".") else path[0..end];
        if (std.Io.Dir.cwd().realPathFile(io, at, &buffer)) |n| {
            const real = buffer[0..n];
            if (end == 0 and !(path.len > 0 and path[0] == '/')) return std.fs.path.join(arena, &.{ real, path });
            return std.mem.concat(arena, u8, &.{ real, path[end..] });
        } else |_| {}
        if (end == 0) return arena.dupe(u8, path);
        end = std.mem.lastIndexOfScalar(u8, path[0..end], '/') orelse 0;
    }
}

test "two spellings of one directory have one identity, and a missing path its ancestor's" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "real/inner");
    try tmp.dir.symLink(testing.io, "real", "link", .{ .is_directory = true });
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});

    const real = try identityOf(a, testing.io, try std.fs.path.join(a, &.{ root, "real/inner" }));
    try testing.expectEqualStrings(real, try identityOf(a, testing.io, try std.fs.path.join(a, &.{ root, "link/inner" })));
    try testing.expectEqualStrings(real, try identityOf(a, testing.io, try std.fs.path.join(a, &.{ root, "real/inner/../inner" })));
    const missing = try identityOf(a, testing.io, try std.fs.path.join(a, &.{ root, "link/gone/file.lin" }));
    try testing.expect(std.mem.endsWith(u8, missing, "/real/gone/file.lin"));
}

/// Whether the program a manifest in `dir` makes could load `file`, decided
/// without loading it: null where its paths exclude the file, and otherwise
/// why it may hold it. A program may hold a file under its own directory or
/// under the directory of any library its manifests name, followed
/// transitively, each compared by identity (`identityOf`). A manifest that
/// cannot be read, or is not a JSON object, names no library, so the program
/// holds nothing past its own directory.
///
/// **Bound:** one read of each manifest the program and its libraries hold,
/// each library once, and one identity for each.
pub fn mayHold(arena: std.mem.Allocator, io: std.Io, dir: []const u8, file: []const u8) std.mem.Allocator.Error!?[]const u8 {
    const holding = try identityOf(arena, io, dirOfEntry(file));
    var pending: std.ArrayList([]const u8) = .empty;
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    try pending.append(arena, dir);
    try seen.put(arena, try identityOf(arena, io, dir), {});
    while (pending.pop()) |at| {
        if (within(holding, try identityOf(arena, io, at))) return if (at.ptr == dir.ptr)
            try std.fmt.allocPrint(arena, "`{s}` holds it", .{dir})
        else
            try std.fmt.allocPrint(arena, "it depends on the library at `{s}`, which holds it", .{at});
        const text = try manifestTextOf(arena, io, at) orelse continue;
        const written = try dependencies.read(arena, text) orelse continue;
        for (written.entries) |entry| {
            const path = entry.path orelse continue;
            const named = try dependencyDir(arena, io, at, path);
            if ((try seen.getOrPut(arena, try identityOf(arena, io, named))).found_existing) continue;
            try pending.append(arena, named);
        }
    }
    return null;
}

test "a program may hold a file under its directory or its libraries', by identity" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "lib", "app", "linked", "other", "broken", "broken/inside" }) |d| try tmp.dir.createDirPath(testing.io, d);
    try tmp.dir.symLink(testing.io, "lib", "link", .{ .is_directory = true });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"lib\" }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/linea.json", .data = "{ \"dependencies\": { \"lib\": { \"path\": \"../lib\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linked/linea.json", .data = "{ \"dependencies\": { \"lib\": { \"path\": \"../link\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "other/linea.json", .data = "{}" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "broken/linea.json", .data = "{ not json" });
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const file = try std.fs.path.join(a, &.{ root, "lib/lib.lin" });

    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "lib" }), file) != null);
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "app" }), file) != null);
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "linked" }), file) != null);
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "other" }), file) == null);
    // A manifest that names no library holds only its own directory.
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "broken" }), file) == null);
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "broken" }), try std.fs.path.join(a, &.{ root, "broken/inside/x.lin" })) != null);
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "gone" }), file) == null);
}

test "a program's libraries follow a `..` after a symlink as the file system does, and a cycle of links ends" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "store/lib", "store/other", "other", "app", "looped", "ring_a", "ring_b" }) |d| try tmp.dir.createDirPath(testing.io, d);
    try tmp.dir.symLink(testing.io, "store/lib", "link", .{ .is_directory = true });
    try tmp.dir.symLink(testing.io, "loop", "loop", .{ .is_directory = true });
    try tmp.dir.symLink(testing.io, "ring_a", "ring_a_link", .{ .is_directory = true });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "store/other/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"other\" }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "other/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"other\" }" });
    // `link/..` is `store`, the directory holding what `link` names, and
    // not the directory holding `link`.
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/linea.json", .data = "{ \"dependencies\": { \"other\": { \"path\": \"../link/../other\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "looped/linea.json", .data = "{ \"dependencies\": { \"x\": { \"path\": \"../loop\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "ring_a/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"ring_a\", \"dependencies\": { \"ring_b\": { \"path\": \"../ring_b\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "ring_b/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"ring_b\", \"dependencies\": { \"ring_a\": { \"path\": \"../ring_a_link\" } } }" });
    const root = try std.fmt.allocPrint(a, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    const app = try std.fs.path.join(a, &.{ root, "app" });

    try testing.expect(try mayHold(a, testing.io, app, try std.fs.path.join(a, &.{ root, "store/other/other.lin" })) != null);
    try testing.expect(try mayHold(a, testing.io, app, try std.fs.path.join(a, &.{ root, "other/other.lin" })) == null);
    try testing.expectEqualStrings(
        try identityOf(a, testing.io, try std.fs.path.join(a, &.{ root, "store/other" })),
        try identityOf(a, testing.io, try std.fs.path.join(a, &.{ root, "link/../other" })),
    );
    // A link that names itself has no identity of its own, and the walk ends.
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "looped" }), try std.fs.path.join(a, &.{ root, "other/other.lin" })) == null);
    try testing.expect(try mayHold(a, testing.io, try std.fs.path.join(a, &.{ root, "ring_a" }), try std.fs.path.join(a, &.{ root, "other/other.lin" })) == null);
}

test "a dependency path follows a `..` after a symlink as the file system does, and a link naming itself is refused" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{ "store/lib", "store/shelf", "app", "looped" }) |d| try tmp.dir.createDirPath(testing.io, d);
    try tmp.dir.symLink(testing.io, "store/lib", "link", .{ .is_directory = true });
    try tmp.dir.symLink(testing.io, "loop", "loop", .{ .is_directory = true });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "store/shelf/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"shelf\" }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "store/shelf/shelf.lin", .data = "pub fn count() -> UInt8 {\n    3\n}\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/linea.json", .data = "{ \"dependencies\": { \"shelf\": { \"path\": \"../link/../shelf\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/main.lin", .data = "import shelf\n\nfn main() -> UInt8 {\n    shelf.count()\n}\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "looped/linea.json", .data = "{ \"dependencies\": { \"shelf\": { \"path\": \"../loop\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "looped/main.lin", .data = "import shelf\n\nfn main() -> UInt8 {\n    shelf.count()\n}\n" });
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});

    {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        _ = try loadFromDisk(gpa, testing.io, &table, &sink, &interner, try std.fs.path.join(gpa, &.{ root, "app/main.lin" }), .program, false);
        try testing.expect(!sink.hasErrors());
    }
    {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        _ = try loadFromDisk(gpa, testing.io, &table, &sink, &interner, try std.fs.path.join(gpa, &.{ root, "looped/main.lin" }), .program, false);
        try testing.expectEqual(@as(usize, 1), sink.items().len);
        try testing.expectEqual(Code.m_dependency, sink.items()[0].code.?);
        try testing.expect(std.mem.indexOf(u8, sink.items()[0].message, "symbolic link") != null);
    }
}

test "a dependency's C is built once from its own directory, and its libraries keep each manifest's order" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(a);
    var interner: Interner = .empty;
    const program = try loadFromMemory(a, &table, &sink, &interner, "app", &.{
        .{ .path = "app/linea.json", .text = "{ \"extern\": [\".\"], \"link\": [\"m\"], \"dependencies\": { \"zeta\": { \"path\": \"zeta\", \"extern\": true }, \"alpha\": { \"path\": \"alpha\", \"extern\": true } } }" },
        .{ .path = "app/main.lin", .text = "import alpha\nimport zeta\n" },
        .{ .path = "app/alpha/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"alpha\", \"extern\": [\".\"], \"native\": [\"c/alpha.c\"], \"link\": [\"ssl\", \"crypto\"] }" },
        .{ .path = "app/alpha/alpha.lin", .text = "" },
        .{ .path = "app/zeta/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"zeta\", \"extern\": [\".\"], \"native\": [\"zeta.c\"], \"link\": [\"ssl\"] }" },
        .{ .path = "app/zeta/zeta.lin", .text = "" },
    }, .program, false, .borrow);
    try testing.expect(!sink.hasErrors());
    try testing.expectEqual(@as(usize, 2), program.native.len);
    try testing.expectEqualStrings("app/alpha/c/alpha.c", program.native[0]);
    try testing.expectEqualStrings("app/zeta/zeta.c", program.native[1]);
    // Each manifest's libraries keep their order, and one named by two
    // manifests is named twice, so a static archive meets everything that
    // needs it whichever order the manifests are read in.
    try testing.expectEqual(@as(usize, 4), program.link.len);
    for ([_][]const u8{ "m", "ssl", "crypto", "ssl" }, program.link) |want, got| try testing.expectEqualStrings(want, got);
}

test "a library two manifests name is one root, numbered by name whatever the order written" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(a);
    var interner: Interner = .empty;
    const program = try loadFromMemory(a, &table, &sink, &interner, "app", &.{
        .{ .path = "app/linea.json", .text = "{ \"dependencies\": { \"zeta\": { \"path\": \"zeta\" }, \"alpha\": { \"path\": \"alpha\" } } }" },
        .{ .path = "app/main.lin", .text = "import alpha\nimport zeta\n" },
        .{ .path = "app/alpha/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"alpha\", \"dependencies\": { \"zeta\": { \"path\": \"../zeta\" } } }" },
        .{ .path = "app/alpha/alpha.lin", .text = "import zeta\n" },
        .{ .path = "app/zeta/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"zeta\" }" },
        .{ .path = "app/zeta/zeta.lin", .text = "" },
    }, .program, false, .borrow);
    try testing.expect(!sink.hasErrors());
    try testing.expectEqual(@as(usize, 4), program.roots.len);
    try testing.expectEqualStrings("alpha", program.roots[2].name);
    try testing.expectEqualStrings("zeta", program.roots[3].name);
    try testing.expectEqualSlices(RootId, &.{.from(3)}, program.roots[2].dependencies);
    try testing.expectEqualSlices(RootId, &.{ .from(2), .from(3) }, program.roots[0].dependencies);

    // Three modules: the root's, alpha's and zeta's, reached twice and loaded once.
    try testing.expectEqual(@as(usize, 3), program.modules.len);
    const zeta = program.roots[3].module;
    try testing.expectEqual(RootId.from(3), program.get(zeta).root);
    try testing.expectEqualStrings("zeta", program.modulePath(zeta));
    try testing.expect(program.importRoute(program.primary, zeta) != null);
    try testing.expect(program.importRoute(zeta, program.roots[2].module) == null);
    try testing.expect(program.inLibraryRoot(zeta));
    try testing.expect(!program.inLibraryRoot(program.primary));
}

test "a load from memory refuses a dependency only one side grants extern" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(a);
    var interner: Interner = .empty;
    const program = try loadFromMemory(a, &table, &sink, &interner, "app", &.{
        .{ .path = "app/linea.json", .text = "{ \"dependencies\": { \"io\": { \"path\": \"io\" } } }" },
        .{ .path = "app/main.lin", .text = "" },
        .{ .path = "app/io/linea.json", .text = "{ \"kind\": \"library\", \"name\": \"io\", \"extern\": true }" },
        .{ .path = "app/io/io.lin", .text = "" },
    }, .program, false, .borrow);
    try testing.expectEqual(@as(u32, 1), sink.error_count);
    try testing.expectEqual(Code.m_dependency, sink.items()[0].code.?);
    try testing.expectEqual(@as(usize, 0), program.roots[0].dependencies.len);
}

test "a directory holding its own manifest is not a module of the root that holds it" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.lin", .data = "" });
    try tmp.dir.createDirPath(testing.io, "lib");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"lib\" }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/lib.lin", .data = "" });
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);

    const paths = try pathsOfModule(gpa, testing.io, root);
    defer {
        for (paths) |q| gpa.free(q);
        gpa.free(paths);
    }
    var listed_manifest = false;
    for (paths) |q| {
        try testing.expect(!std.mem.endsWith(u8, q, "lib/lib.lin"));
        if (std.mem.endsWith(u8, q, "lib/linea.json")) listed_manifest = true;
    }
    try testing.expect(listed_manifest);
}

test "a root's paths hold every library its manifest names" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "guests");
    try tmp.dir.createDirPath(testing.io, "names");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "guests/linea.json", .data = "{ \"dependencies\": { \"names\": { \"path\": \"../names\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "guests/main.lin", .data = "" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "names/linea.json", .data = "{ \"kind\": \"library\", \"name\": \"names\" }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "names/names.lin", .data = "" });
    const guests = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/guests", .{tmp.sub_path});
    defer gpa.free(guests);
    const names = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/names/names.lin", .{tmp.sub_path});
    defer gpa.free(names);

    const found = try rootOf(gpa, testing.io, guests, .as_named, "");
    defer found.deinit(gpa);
    const paths = try pathsOfRoot(gpa, testing.io, found, &.{});
    defer freeListed(gpa, paths);
    var holds = false;
    for (paths) |q| holds = holds or std.mem.eql(u8, q.path, names);
    try testing.expect(holds);
}

test "a root's paths list a library's manifest that will not parse" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "app");
    try tmp.dir.createDirPath(testing.io, "lib");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/linea.json", .data = "{ \"dependencies\": { \"lib\": { \"path\": \"../lib\" } } }" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "app/main.lin", .data = "" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "lib/linea.json", .data = "{ not json" });
    const app = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/app", .{tmp.sub_path});
    defer gpa.free(app);
    const broken = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/lib/linea.json", .{tmp.sub_path});
    defer gpa.free(broken);

    const found = try rootOf(gpa, testing.io, app, .as_named, "");
    defer found.deinit(gpa);
    const paths = try pathsOfRoot(gpa, testing.io, found, &.{});
    defer freeListed(gpa, paths);
    // Listed with the text the walk read, which is what a load reads it from.
    const listed = for (paths) |q| {
        if (std.mem.eql(u8, q.path, broken)) break q;
    } else return error.TestExpectedListed;
    try testing.expectEqualStrings("{ not json", listed.text.?);
}

test "two sources share modules unless a manifest stands between them" {
    const Manifests = struct {
        dirs: []const []const u8,
        fn holdsAManifest(self: @This(), dir: []const u8) bool {
            for (self.dirs) |held| if (std.mem.eql(u8, held, dir)) return true;
            return false;
        }
    };
    // One directory read twice.
    try testing.expect(Loader.swallows("/w/lib", "/w/lib", Manifests{ .dirs = &.{"/w/lib"} }));
    // A library nested below another's source, with its manifest below it.
    try testing.expect(!Loader.swallows("/w/outer", "/w/outer/inner", Manifests{ .dirs = &.{ "/w/outer", "/w/outer/inner" } }));
    // A library's source beneath its manifest, which stands between.
    try testing.expect(!Loader.swallows("/w", "/w/lib/src", Manifests{ .dirs = &.{ "/w", "/w/lib" } }));
    // A source reaching into a library whose manifest sits at that source.
    try testing.expect(Loader.swallows("/w", "/w/lib/src", Manifests{ .dirs = &.{"/w"} }));
    // A source the program reads, whatever manifest is elsewhere.
    try testing.expect(Loader.swallows("/w", "/w/util", Manifests{ .dirs = &.{ "/w", "/w/lib" } }));
    // Apart.
    try testing.expect(!Loader.swallows("/w/a", "/w/b", Manifests{ .dirs = &.{} }));
}

test "a dependency's directory is spelled from its manifest's directory" {
    const gpa = testing.allocator;
    const cases = [_]struct { base: []const u8, path: []const u8, want: []const u8 }{
        .{ .base = "guests", .path = "../names", .want = "names" },
        .{ .base = "tests/case", .path = "shelf", .want = "tests/case/shelf" },
        .{ .base = ".", .path = "libs/x", .want = "libs/x" },
        .{ .base = "", .path = "../x", .want = "../x" },
        .{ .base = "a", .path = "/abs/lib", .want = "/abs/lib" },
    };
    for (cases) |case| {
        const got = try joinedDir(gpa, case.base, case.path);
        defer gpa.free(got);
        try testing.expectEqualStrings(case.want, got);
    }
}

/// What a manifest says its root is built as.
///
/// An absent `kind` is a program, which is what leaves `{}` a complete manifest
/// and every root written before this keeping its meaning. A `kind` this
/// compiler does not know is refused rather than read as the default: a value
/// that falls back to `program` is a typo whose only symptom is a library that
/// quietly demands an entry point.
fn kindNamed(written: ?[]const u8) !program_mod.Kind {
    const named = written orelse return .program;
    if (std.mem.eql(u8, named, "program")) return .program;
    if (std.mem.eql(u8, named, "library")) return .library;
    return error.ManifestKindUnknown;
}

/// Whether a module spelled `granted` (`.` or dotted names) is a directory
/// beneath `root` that holds a source file.
fn holdsModule(files: []const InMemoryFile, root: []const u8, granted: []const u8) bool {
    for (files) |f| {
        if (!std.mem.endsWith(u8, f.path, ".lin")) continue;
        const dir = dirOf(f.path);
        if (std.mem.eql(u8, granted, ".")) {
            if (std.mem.eql(u8, dir, root)) return true;
            continue;
        }
        const start = root.len + @intFromBool(root.len > 0);
        if (dir.len <= start or !std.mem.startsWith(u8, dir, root)) continue;
        if (root.len > 0 and dir[root.len] != '/') continue;
        const relative = dir[start..];
        if (relative.len != granted.len) continue;
        for (relative, granted) |a, b| {
            if (a != b and !(a == '/' and b == '.')) break;
        } else return true;
    }
    return false;
}

test "a grant names a directory of the root that holds source" {
    const files: []const InMemoryFile = &.{
        .{ .path = "app/main.lin", .text = "" },
        .{ .path = "app/io/core/read.lin", .text = "" },
        .{ .path = "app/store/linea.txt", .text = "" },
    };
    try testing.expect(holdsModule(files, "app", "."));
    try testing.expect(holdsModule(files, "app", "io.core"));
    try testing.expect(!holdsModule(files, "app", "io"));
    try testing.expect(!holdsModule(files, "app", "store"));
    try testing.expect(holdsModule(&.{.{ .path = "store/a.lin", .text = "" }}, "", "store"));
}

fn holdsManifest(io: std.Io, dir: []const u8) bool {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = std.fmt.bufPrint(&buffer, "{s}{s}{s}", .{
        dir,
        if (dir.len == 0) "" else "/",
        manifest_name,
    }) catch return false;
    const opened = std.Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    opened.close(io);
    return true;
}

/// Every source file a module directory holds, by path.
///
/// Recursive, because a module's own subdirectories are part of it: a program
/// laid out as a directory of directories is one program, and a walk stopping
/// at the first level would compile a different one.
///
/// Separate from reading them, so that a caller holding text of its own --
/// an editor's unsaved buffer -- substitutes it without deciding for itself
/// what the module contains. Which files a module holds is one question, and
/// a second walk answering it agrees on the corpus and diverges on the first
/// program with a subdirectory in it.
pub fn pathsOfModule(gpa: std.mem.Allocator, io: std.Io, root: []const u8) ![][]const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    errdefer {
        for (found.items) |q| gpa.free(q);
        found.deinit(gpa);
    }

    var dir = try std.Io.Dir.cwd().openDir(io, if (root.len == 0) "." else root, .{ .iterate = true });
    defer dir.close(io);

    var walker = try dir.walkSelectively(gpa);
    defer walker.deinit();

    while (try walker.next(io)) |e| {
        if (e.kind == .directory) {
            // A directory holding a manifest of its own is another root: its
            // sources are not this module's, and the manifest is listed so a
            // load knows the directory is a root rather than a module.
            const inner = if (root.len == 0) try gpa.dupe(u8, e.path) else try std.fs.path.join(gpa, &.{ root, e.path });
            defer gpa.free(inner);
            if (holdsManifest(io, inner)) {
                try found.append(gpa, try std.fs.path.join(gpa, &.{ inner, manifest_name }));
                continue;
            }
        }
        try enterListed(&walker, io, e);
        // A source may be a symlink to one, read through it as the file
        // system reads it.
        const source = e.kind == .file or (e.kind == .sym_link and namesAFile(io, dir, e.path));
        if (!source) continue;
        if (!std.mem.endsWith(u8, e.basename, ".lin")) continue;

        const rel = if (root.len == 0)
            try gpa.dupe(u8, e.path)
        else
            try std.fs.path.join(gpa, &.{ root, e.path });
        try found.append(gpa, rel);
    }

    return found.toOwnedSlice(gpa);
}

/// Whether `path` in `dir`, followed through any symlink, is a regular file.
fn namesAFile(io: std.Io, dir: std.Io.Dir, path: []const u8) bool {
    const stat = dir.statFile(io, path, .{}) catch return false;
    return stat.kind == .file;
}

test "a module holds a source that is a symlink to a file, and not one that dangles" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "mod");
    try tmp.dir.createDirPath(testing.io, "store");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "store/held.lin", .data = "pub fn one() -> UInt8 { 1 }\n" });
    try tmp.dir.symLink(testing.io, "../store/held.lin", "mod/linked.lin", .{});
    try tmp.dir.symLink(testing.io, "../store/gone.lin", "mod/dangling.lin", .{});
    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}/mod", .{tmp.sub_path});
    defer gpa.free(root);
    const paths = try pathsOfModule(gpa, testing.io, root);
    defer {
        for (paths) |p| gpa.free(p);
        gpa.free(paths);
    }
    try testing.expectEqual(@as(usize, 1), paths.len);
    try testing.expect(std.mem.endsWith(u8, paths[0], "mod/linked.lin"));
}

/// Descends into a directory the walk listed, skipping one removed since.
///
/// A directory beside the entry can be removed between the listing that names
/// it and the open that enters it: another program's build directory, an
/// editor's backup. It holds nothing this load can read either way, so
/// failing the load on it reports a missing source for a file that is present.
fn enterListed(walker: *std.Io.Dir.SelectiveWalker, io: std.Io, entry: std.Io.Dir.Walker.Entry) !void {
    walker.enter(io, entry) catch |err| switch (err) {
        error.FileNotFound => {},
        else => |e| return e,
    };
}

test "a directory removed after the walk listed it is skipped" {
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "gone");

    var walker = try tmp.dir.walkSelectively(gpa);
    defer walker.deinit();
    const listed = (try walker.next(testing.io)).?;
    try testing.expectEqualStrings("gone", listed.basename);
    try tmp.dir.deleteDir(testing.io, "gone");

    try enterListed(&walker, testing.io, listed);
    try testing.expect((try walker.next(testing.io)) == null);
}

/// Walks the import graph depth-first from the entry.
///
/// A module already loaded is reused rather than reloaded: one directory is
/// one module however many routes reach it, which is what makes `a.b` and
/// `a` then `b` name the same thing.
///
/// A ring needs no separate cycle state. The module enters `by_dir` before its
/// imports are followed, so a route returning to it reuses the existing ID.
fn deinitModule(gpa: std.mem.Allocator, module: Module) void {
    gpa.free(module.dir);
    gpa.free(module.files);
    gpa.free(module.imports);
}

const Loader = struct {
    const LoadError = std.mem.Allocator.Error || @typeInfo(@typeInfo(@TypeOf(source_mod.readFileAlloc)).@"fn".return_type.?).error_union.error_set;

    gpa: std.mem.Allocator,
    table: *FileTable,
    sink: *Sink,
    files: []const InMemoryFile,
    /// Source buffers are acquired only when the import walk reaches a file.
    /// Embedded library sources have static lifetime and need no copy.
    input: Input,
    /// The one tree every module is parsed into, a module at a time.
    trees: Modules,
    modules: std.ArrayList(Module) = .empty,
    /// Canonical root-relative source spelling for each module.
    routes: std.ArrayList([]const u8) = .empty,
    /// Directory that import paths in the primary root are relative to.
    primary_dir: []const u8 = "",
    /// The prelude, once it is loaded.
    prelude: ModuleId = .none,
    /// Directory to module, so a diamond loads once.
    by_dir: std.StringHashMapUnmanaged(ModuleId) = .empty,
    /// Which of `files` each directory holds, built once on first use.
    ///
    /// A module took its files by reading every file the program supplies, so
    /// loading a program of many modules read all of them once per module --
    /// and a module is a directory, so both sides of that grow together.
    ///
    /// Not a range over the sorted list: sorting by whole path does not order
    /// directories, since `p/b/b.lin` sorts before `p/z.lin` while their
    /// directories sort the other way. The keys borrow from the paths, which
    /// outlive this.
    in_dir: std.StringHashMapUnmanaged(std.ArrayList(u32)) = .empty,
    indexed: bool = false,
    /// What a load of the library has already read, held between calls.
    ///
    /// A program's walk may name the library more than once, and each of the
    /// three above is about whichever set of files is being read. Rebuilding
    /// them per import would reparse the library once for every import that
    /// names it.
    library_dirs: std.StringHashMapUnmanaged(ModuleId) = .empty,
    library_in_dir: std.StringHashMapUnmanaged(std.ArrayList(u32)) = .empty,
    library_indexed: bool = false,
    /// Whether the four fields above are the ones in play, which is what makes
    /// reaching a library module from inside the library an ordinary load.
    in_library: bool = false,
    /// Whether the program being loaded is the library, which is what testing
    /// the library on its own terms means.
    ///
    /// A rooted path then names a module of this program: the modules `std.`
    /// would reach are the ones already being loaded, and fetching a second
    /// copy of them declares every name in the library twice.
    program_is_library: bool = false,
    /// The roots this compilation holds, indexed by `RootId`: the primary root,
    /// the standard library's row, then every library a manifest names under
    /// `dependencies`, depth first over each manifest's names in order.
    graph: std.ArrayList(GraphRoot) = .empty,
    /// A library's manifest directory to its root, so a library two manifests
    /// name is one root and one identity for every type it declares.
    graph_dirs: std.StringHashMapUnmanaged(RootId) = .empty,
    /// A dependency's source directory to its root.
    source_roots: std.StringHashMapUnmanaged(RootId) = .empty,
    /// The name each library in the graph answers to.
    graph_names: std.StringHashMapUnmanaged(RootId) = .empty,
    /// Every directory among the files holding a manifest. A directory below a
    /// root that holds one is a root of its own rather than a module.
    manifest_dirs: std.StringHashMapUnmanaged(void) = .empty,
    /// Each manifest a diagnostic was reported in, as a file of the table.
    manifest_files: std.StringHashMapUnmanaged(FileId) = .empty,
    /// What reading the graph allocates and the program does not keep.
    scratch: std.heap.ArenaAllocator,
    /// The directory an embedded path may climb to, and what marks it: the
    /// program's or library's manifest, or nothing, for a file alone. The
    /// library's own embeds are bounded by its directory instead.
    bound: []const u8 = "",
    bound_kind: BoundKind = .alone,
    /// Every file an embed read, and which expression read which, in the
    /// order the modules were parsed, so the sites ascend.
    embed_files: std.ArrayList(Embedded) = .empty,
    embed_sites: std.ArrayList(EmbedSite) = .empty,
    /// What each path named so far gave, by the path it was read from, so a
    /// file named from two directories or twice is read once, and a refusal
    /// is reported at every site naming it. The library's apart from the
    /// program's.
    embed_states: std.StringHashMapUnmanaged(EmbedState) = .empty,
    library_embed_states: std.StringHashMapUnmanaged(EmbedState) = .empty,
    /// Every path the program's embeds resolved to, read or refused, which an
    /// editor watches. Owned until handed to the program.
    embed_watched: std.ArrayList([]const u8) = .empty,

    const GraphRoot = struct {
        /// The name imports of it start with; empty for the primary root.
        name: []const u8,
        manifest_dir: []const u8,
        source_dir: []const u8,
        /// The modules its manifest grants `extern`, the C sources it builds,
        /// joined to its manifest's directory, and the libraries it links,
        /// owned by the scratch arena the graph is read into.
        externs: []const []const u8 = &.{},
        native: []const []const u8 = &.{},
        link: []const []const u8 = &.{},
        /// The headers its manifest names, as an include spells each.
        headers: []const []const u8 = &.{},
        dependencies: std.ArrayList(RootId) = .empty,
        /// The names its manifest wrote under `dependencies` and that were
        /// refused, so an import of one reports nothing beyond the refusal.
        refused: std.ArrayList([]const u8) = .empty,
        /// Where the library is, for telling one library from another: the
        /// directory as the filesystem resolves it when loading from disk,
        /// and as spelled when loading from memory.
        identity: []const u8 = "",
        /// The same for its source directory.
        source_identity: []const u8 = "",
        /// Where the primary root's manifest names it, for a library the
        /// primary root depends on.
        primary_key: ?Span = null,
    };
    const BoundKind = enum { program, library, alone };
    const EmbedState = union(enum) { read: EmbedRead, unread: embedded.Unread };

    /// A file an embed read, and whether its bytes are UTF-8.
    const EmbedRead = struct {
        id: EmbedId,
        /// Null until a site embeds the file as text. A file embedded only as
        /// bytes is never scanned.
        text: ?TextCheck = null,

        /// Whether `bytes`, the bytes of this file, are UTF-8. The bytes are
        /// scanned for the first site that asks and never again: a file's
        /// bytes are the same at every site of one load.
        fn textCheck(read: *EmbedRead, bytes: []const u8) TextCheck {
            if (read.text) |known| return known;
            const check: TextCheck = if (firstInvalidUtf8(bytes)) |at| blk: {
                const place = lineColumnOf(bytes, at);
                break :blk .{ .invalid = .{ .at = at, .line = place.line, .column = place.column } };
            } else .valid;
            read.text = check;
            return check;
        }
    };

    /// Whether a file's bytes are UTF-8, and where the first byte that is not
    /// sits.
    const TextCheck = union(enum) {
        valid,
        invalid: struct { at: usize, line: usize, column: usize },
    };

    fn seedLibrary(self: *Loader, prefix: *const LibraryPrefix) !void {
        try self.modules.ensureTotalCapacity(self.gpa, prefix.program.modules.len);
        try self.routes.ensureTotalCapacity(self.gpa, prefix.program.import_routes.len);
        try self.library_dirs.ensureTotalCapacity(self.gpa, @intCast(prefix.program.modules.len));
        for (prefix.program.modules, prefix.program.import_routes, 0..) |module, route, i| {
            const dir = try self.gpa.dupe(u8, module.dir);
            errdefer self.gpa.free(dir);
            const files = try self.gpa.dupe(FileId, module.files);
            errdefer self.gpa.free(files);
            const imports = try self.gpa.dupe(Import, module.imports);
            errdefer self.gpa.free(imports);
            const copied_route = try self.gpa.dupe(u8, route);
            self.modules.appendAssumeCapacity(.{
                .name = nameOf(dir),
                .dir = dir,
                .files = files,
                .decls = module.decls,
                .imports = imports,
                .root = module.root,
                .library = true,
                .externs = module.externs,
            });
            self.routes.appendAssumeCapacity(copied_route);
            self.library_dirs.putAssumeCapacity(dir, .from(i));
        }
        self.prelude = prefix.program.prelude;
        try self.embed_files.appendSlice(self.gpa, prefix.program.embeds.files);
        try self.embed_sites.appendSlice(self.gpa, prefix.program.embeds.sites);
    }

    /// The embeds the loader recorded, handed to the program that owns them.
    fn takeEmbeds(self: *Loader) std.mem.Allocator.Error!program_mod.Embeds {
        const files = try self.embed_files.toOwnedSlice(self.gpa);
        errdefer self.gpa.free(files);
        const sites = try self.embed_sites.toOwnedSlice(self.gpa);
        errdefer self.gpa.free(sites);
        return .{ .files = files, .sites = sites, .watched = try self.embed_watched.toOwnedSlice(self.gpa) };
    }

    fn deinit(self: *Loader) void {
        self.scratch.deinit();
        self.gpa.free(self.bound);
        self.embed_files.deinit(self.gpa);
        self.embed_sites.deinit(self.gpa);
        for ([_]*std.StringHashMapUnmanaged(EmbedState){ &self.embed_states, &self.library_embed_states }) |states| {
            var read_paths = states.keyIterator();
            while (read_paths.next()) |path| self.gpa.free(path.*);
            states.deinit(self.gpa);
        }
        for (self.embed_watched.items) |path| self.gpa.free(path);
        self.embed_watched.deinit(self.gpa);
        self.by_dir.deinit(self.gpa);
        var held = self.in_dir.valueIterator();
        while (held.next()) |v| v.deinit(self.gpa);
        self.in_dir.deinit(self.gpa);

        // The library's, which outlive each load of it rather than each call.
        self.library_dirs.deinit(self.gpa);
        var library_held = self.library_in_dir.valueIterator();
        while (library_held.next()) |v| v.deinit(self.gpa);
        self.library_in_dir.deinit(self.gpa);
        for (self.routes.items) |route| self.gpa.free(route);
        self.routes.deinit(self.gpa);
        for (self.modules.items) |module| deinitModule(self.gpa, module);
        self.modules.deinit(self.gpa);
        self.trees.deinit();
    }

    /// Groups the supplied files by the directory each sits in.
    fn indexFiles(self: *Loader) std.mem.Allocator.Error!void {
        if (self.indexed) return;
        self.indexed = true;
        for (self.files, 0..) |f, i| {
            if (!std.mem.endsWith(u8, f.path, ".lin")) continue;
            const gop = try self.in_dir.getOrPut(self.gpa, dirOf(f.path));
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            try gop.value_ptr.append(self.gpa, @intCast(i));
        }
    }

    /// Loads the standard library beside the program.
    ///
    /// After the entry, so the root module keeps index zero -- the runtime
    /// calls the root module's `main`, and which module is the root is not a
    /// question the library should be able to change by existing.
    /// Loads a library module, with the loader looking at the library rather
    /// than at the program.
    ///
    /// The library is a second set of files under a directory namespace of its
    /// own, so reaching one of its modules means repointing what a load reads
    /// and what a load has already read. Two callers need that: the bootstrap
    /// below, and an `import std.…` followed while a program is still being
    /// walked, which happens at a moment the bootstrap has not run.
    fn inLibrary(self: *Loader, dir: []const u8) LoadError!ModuleId {
        // Already looking at it, which is a library module importing a sibling.
        // Swapping again would hand this load the program's maps and load a
        // module the library already holds a second time -- and two modules for
        // one directory are two identities for every type it declares.
        if (self.in_library) {
            const from = self.modules.items.len;
            const loaded = try self.load(dir, null, standard_root);
            try self.grantLibrary(from);
            return loaded;
        }

        self.in_library = true;
        defer self.in_library = false;

        const program_files = self.files;
        defer self.files = program_files;
        self.files = &library.files;

        // Its own directory namespace. A program whose entry is a directory
        // called `std` had already claimed that name, so the library was never
        // loaded -- or worse, the program's directory was pulled into the
        // library's own graph and the compiler reported errors inside its
        // source at a path the user cannot open.
        const program_dirs = self.by_dir;
        self.by_dir = self.library_dirs;
        defer {
            self.library_dirs = self.by_dir;
            self.by_dir = program_dirs;
        }

        // The index holds positions in `files`, which is another list for the
        // length of this call, so it is put aside with everything else that was
        // about the program.
        const program_in_dir = self.in_dir;
        const program_indexed = self.indexed;
        self.in_dir = self.library_in_dir;
        self.indexed = self.library_indexed;
        defer {
            self.library_in_dir = self.in_dir;
            self.library_indexed = self.indexed;
            self.in_dir = program_in_dir;
            self.indexed = program_indexed;
        }

        const from = self.modules.items.len;
        const loaded = try self.load(dir, null, standard_root);
        try self.grantLibrary(from);
        return loaded;
    }

    /// Marks the library modules loaded from `from` on as the library's, and
    /// grants each the `extern` capability the embedded library's manifest
    /// gives it, read the way every root's manifest is read.
    fn grantLibrary(self: *Loader, from: usize) std.mem.Allocator.Error!void {
        const declared = try declaredGiven(self.gpa, &library.files, null);
        defer declared.deinit(self.gpa);
        for (self.modules.items[from..], self.routes.items[from..]) |*m, route| {
            m.root = standard_root;
            m.library = true;
            m.externs = declared.grants(route, library.dependency_name);
        }
    }

    fn loadLibrary(self: *Loader) LoadError!void {
        // Kept rather than discarded: which module the prelude is, is what
        // loading it decides, and every later pass that wants to know has
        // otherwise to guess from where it sits.
        self.prelude = try self.inLibrary(library.prelude_dir);
    }

    /// What reading `full` gives where it is a file supplied with its text
    /// left on disk, or null where it is not one. The text such a file is
    /// listed with is empty and is never its content: a load given a reader
    /// reads the file, and to any other load it is not there, as a source
    /// left on disk is not.
    fn leftOnDisk(self: *Loader, full: []const u8) std.mem.Allocator.Error!?embedded.Read {
        const file = for (self.files) |f| {
            if (std.mem.eql(u8, f.path, full)) break f;
        } else return null;
        if (!file.deferred) return null;
        const reading = switch (self.input) {
            .memory => |ownership| switch (ownership) {
                .borrow_reading_disk, .copy_reading_disk => |reading| reading,
                .borrow, .copy => return .{ .unread = .missing },
            },
            .disk => return null,
        };
        const text = MemoryOwnership.readDeferred(reading, full) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return .{ .unread = .missing },
        };
        if (text.len > embedded.max_bytes) return .{ .unread = .{ .too_large = text.len } };
        return .{ .bytes = @constCast(text) };
    }

    fn sourceFor(self: *Loader, file: InMemoryFile) !Source {
        if (self.in_library) return .{ .path = file.path, .text = file.text };
        const storage = switch (self.input) {
            .memory => |ownership| switch (ownership) {
                .borrow => {
                    // Nothing to read with: whoever deferred a file's text
                    // gives the load a reader.
                    if (file.deferred) return error.FileNotFound;
                    return .{ .path = file.path, .text = file.text };
                },
                .borrow_reading_disk => |reading| {
                    if (!file.deferred) return .{ .path = file.path, .text = file.text };
                    return .{ .path = file.path, .text = try MemoryOwnership.readDeferred(reading, file.path) };
                },
                .copy => |allocator| allocator,
                .copy_reading_disk => |reading| reading.allocator,
            },
            .disk => self.gpa,
        };
        const path = try storage.dupe(u8, file.path);
        errdefer storage.free(path);
        const text = switch (self.input) {
            .memory => |ownership| if (!file.deferred)
                try storage.dupe(u8, file.text)
            else switch (ownership) {
                // Read into the same allocator the copy would go to, so what
                // an earlier load of this program read is the text itself.
                .copy_reading_disk => |reading| try MemoryOwnership.readDeferred(reading, path),
                .copy, .borrow, .borrow_reading_disk => return error.FileNotFound,
            },
            .disk => |io| try source_mod.readFileAlloc(io, storage, path),
        };
        return .{ .path = path, .text = text };
    }

    /// Refuses a file of a root named `std` whose text is not the one the
    /// compiler carries at the same path ([M-Standard]). Such a root is
    /// compiled as the standard library, whose modules alone may declare the
    /// runtime functions that hand out allocations, descriptors, threads and
    /// queues, and whose types the checker certifies. The name is anyone's to
    /// write in a manifest; the carried text is not. Held where the root is
    /// read from disk, which is what a command builds from; an editor's
    /// in-memory root, and a test assembling a library from the carried files
    /// and its own, keep loading.
    fn holdToCarried(self: *Loader, id: FileId, source: Source) LoadError!void {
        const spelled = try canonical(self.gpa, source.path);
        defer self.gpa.free(spelled);
        const relative = if (self.bound.len == 0)
            spelled
        else if (std.mem.startsWith(u8, spelled, self.bound) and spelled.len > self.bound.len and spelled[self.bound.len] == '/')
            spelled[self.bound.len + 1 ..]
        else
            spelled;
        if (carriedText(relative)) |text| if (std.mem.eql(u8, text, source.text)) return;
        try self.sink.addErrorFmt(
            .m_standard,
            id,
            .empty,
            "give the library another name, or build the compiler from this source",
            "`{s}` is not the standard library this compiler carries, and only that library may be named `std`",
            .{source.path},
        );
    }

    /// Loads the module in `dir`, or returns the one already there.
    /// `only` names a single entry file; null takes every `.lin` file in `dir`.
    fn load(self: *Loader, dir: []const u8, only: ?[]const u8, root: RootId) LoadError!ModuleId {
        if (self.by_dir.get(dir)) |already| return already;

        const zone = tracy.beginZone(@src(), "load.module");
        defer zone.end();

        var ids: std.ArrayList(FileId) = .empty;
        errdefer ids.deinit(self.gpa);

        // The id and the bytes travel as one value, so nothing downstream can
        // pair a span with the wrong file.
        var parsed: std.ArrayList(ParsedFile) = .empty;
        defer parsed.deinit(self.gpa);

        if (only) |one| {
            for (self.files) |f| {
                if (!std.mem.eql(u8, f.path, one)) continue;
                const source = try self.sourceFor(f);
                const id = try self.table.add(self.gpa, source);
                if (self.program_is_library and root == .primary and self.input == .disk) try self.holdToCarried(id, source);
                try ids.append(self.gpa, id);
                try parsed.append(self.gpa, .{ .file = id, .source = source });
            }
        } else {
            try self.indexFiles();
            if (self.in_dir.get(dir)) |held| {
                for (held.items) |i| {
                    const f = self.files[i];
                    const source = try self.sourceFor(f);
                    const id = try self.table.add(self.gpa, source);
                    if (self.program_is_library and root == .primary and self.input == .disk) try self.holdToCarried(id, source);
                    try ids.append(self.gpa, id);
                    try parsed.append(self.gpa, .{ .file = id, .source = source });
                }
            }
        }
        if (parsed.items.len == 0) return .none;

        // The module owns its directory string from here on: the caller's may
        // be a scratch buffer, and `by_dir` keys and `Module.dir` both outlive
        // the walk that produced it.
        var transferred = false;
        const owned_dir = try self.gpa.dupe(u8, dir);
        errdefer if (!transferred) self.gpa.free(owned_dir);

        const file_ids = try ids.toOwnedSlice(self.gpa);
        errdefer if (!transferred) self.gpa.free(file_ids);
        const first_expr = self.trees.view().exprCount();
        const decls = try self.trees.add(parsed.items);
        try self.readEmbeds(first_expr, root);

        const id: ModuleId = .from(self.modules.items.len);
        try self.by_dir.put(self.gpa, owned_dir, id);
        try self.modules.append(self.gpa, .{
            .name = nameOf(owned_dir),
            .dir = owned_dir,
            .files = file_ids,
            .decls = decls,
            .imports = &.{},
            .root = root,
        });
        transferred = true;
        self.modules.items[id.index()].importable = try self.importableDir(owned_dir, root);
        const route = try self.routeTo(owned_dir, root);
        self.routes.append(self.gpa, route) catch |err| {
            self.gpa.free(route);
            return err;
        };

        var imports: std.ArrayList(Import) = .empty;
        errdefer imports.deinit(self.gpa);

        // A fresh view per declaration. Following an import loads a module,
        // which appends to the tree and moves it, so a view taken before the
        // loop is stale from the first import onwards -- and reads whatever
        // now sits where the declarations used to be.
        for (decls.start..decls.end) |i| {
            const d = DeclId.at(@intCast(i));
            if (self.trees.view().declTag(d) != .import_) continue;
            // The one place a module's imports are recorded, and they are
            // recorded ascending -- which is what `Module.importedBy` searches
            // on rather than walks. A loader that collected them any other way
            // would leave that search answering wrongly rather than slowly, so
            // the order is asserted where it is produced.
            if (imports.items.len > 0) {
                std.debug.assert(imports.items[imports.items.len - 1].decl.index() < i);
            }
            try imports.append(self.gpa, .{ .decl = d, .module = try self.follow(d, root) });
        }
        self.modules.items[id.index()].imports = try imports.toOwnedSlice(self.gpa);

        return id;
    }

    /// Reads every file the expressions from `first` onwards embed: the module
    /// just parsed, which owns the run of the tree from there to its end.
    ///
    /// **Bound:** one visit per expression of that module, and one read per
    /// file it embeds that no earlier module read.
    fn readEmbeds(self: *Loader, first: u32, root: RootId) LoadError!void {
        const ast = self.trees.view();
        var i = first;
        while (i < ast.exprCount()) : (i += 1) {
            const id = node.ExprId.at(i);
            switch (ast.exprTag(id)) {
                .embed, .embed_bytes => try self.embedSite(id, root),
                else => {},
            }
        }
    }

    fn embedSite(self: *Loader, id: node.ExprId, root: RootId) LoadError!void {
        const read = try self.readEmbed(id, root);
        try self.embed_sites.append(self.gpa, .{ .expr = id, .embed = read });
    }

    /// The file one embed names, read once for the compilation, or `.none`
    /// once the reason it names none is reported.
    fn readEmbed(self: *Loader, id: node.ExprId, owner: RootId) LoadError!EmbedId {
        const ast = self.trees.view();
        const file = ast.fileOfExpr(id);
        var written: std.ArrayList(u8) = .empty;
        defer written.deinit(self.gpa);
        // An escape that names nothing was reported by the lexer, and a path
        // decoded around it would name some other file.
        if (!try ast.embeddedPath(self.gpa, &written, id)) return .none;

        // A module's root bounds its embeds: the standard library's directory,
        // the directory holding a dependency's manifest, or the primary root's.
        const library_bound = self.in_library;
        const dependency: ?[]const u8 = if (!library_bound and owner != .primary and owner != standard_root and owner.index() < self.graph.items.len)
            self.graph.items[owner.index()].manifest_dir
        else
            null;
        const bound = try rootDir(self.gpa, if (library_bound) library.prelude_dir else dependency orelse self.bound);
        defer self.gpa.free(bound);
        const kind: BoundKind = if (library_bound or dependency != null) .library else self.bound_kind;
        const source_dir = try rootDir(self.gpa, dirOf(self.table.get(file).path));
        defer self.gpa.free(source_dir);
        const relative_dir = if (bound.len == 0)
            source_dir
        else if (std.mem.eql(u8, source_dir, bound))
            ""
        else if (source_dir.len > bound.len and std.mem.startsWith(u8, source_dir, bound) and source_dir[bound.len] == '/')
            source_dir[bound.len + 1 ..]
        else
            null;
        // A file outside the root it was loaded with stands alone, as a file
        // no program's source holds does.
        const root = if (relative_dir == null) source_dir else bound;
        const root_kind: BoundKind = if (relative_dir == null) .alone else kind;

        const rel = switch (try embedded.resolve(self.gpa, relative_dir orelse "", written.items)) {
            .path => |p| p,
            .refused => |why| {
                try self.refuseSpelling(id, why, root_kind);
                return .none;
            },
        };
        defer self.gpa.free(rel);
        const full = if (root.len == 0) try self.gpa.dupe(u8, rel) else try std.mem.concat(self.gpa, u8, &.{ root, "/", rel });
        var full_owned = true;
        defer if (full_owned) self.gpa.free(full);
        const where: Where = .{ .dir = relative_dir orelse "", .rel = rel };

        // The library's files and the program's are read apart, so a program
        // file spelled `std/x.txt` from a root in the working directory is
        // never the library's `std/x.txt`.
        const states = if (library_bound) &self.library_embed_states else &self.embed_states;
        if (states.getPtr(full)) |known| switch (known.*) {
            .read => |*already| {
                if (ast.exprTag(id) == .embed and !try self.isText(id, self.embed_files.items[already.id.index()].bytes, already)) return .none;
                return already.id;
            },
            .unread => |why| {
                try self.refuseRead(id, why, where);
                return .none;
            },
        };

        // Where the bytes come from, and whose lifetime they share: the same
        // answer `sourceFor` gives a source.
        const disk_io: ?std.Io, const storage: ?std.mem.Allocator = if (library_bound) .{ null, null } else switch (self.input) {
            .disk => |io| .{ io, self.gpa },
            .memory => |ownership| switch (ownership) {
                .borrow => .{ null, null },
                .copy => |allocator| .{ null, allocator },
                .borrow_reading_disk => .{ null, null },
                .copy_reading_disk => |reading| .{ reading.io, reading.allocator },
            },
        };
        // A file the program names is one a change to which changes the
        // program, whether or not it could be read: an editor watches it.
        if (!library_bound) try self.embed_watched.append(self.gpa, try self.gpa.dupe(u8, full));
        const read: embedded.Read = if (disk_io) |io|
            try embedded.readFromDisk(storage orelse self.gpa, io, root, rel)
        else if (try self.leftOnDisk(full)) |left|
            left
        else
            embedded.readFromFiles(InMemoryFile, self.files, full);
        const bytes: []const u8 = switch (read) {
            .bytes => |b| if (disk_io == null) if (storage) |a| try a.dupe(u8, b) else b else b,
            .unread => |why| {
                try states.put(self.gpa, full, .{ .unread = why });
                full_owned = false;
                try self.refuseRead(id, why, where);
                return .none;
            },
        };
        // The path the bytes were read from, with the bytes' lifetime: the
        // supplied file's own where the bytes are borrowed from it.
        const path = if (storage) |a| try a.dupe(u8, full) else for (self.files) |f| {
            if (std.mem.eql(u8, f.path, full)) break f.path;
        } else unreachable;
        const embed_id: EmbedId = .from(self.embed_files.items.len);
        try self.embed_files.append(self.gpa, .{ .path = path, .bytes = bytes });
        var read_state: EmbedRead = .{ .id = embed_id };
        const as_text = ast.exprTag(id) == .embed;
        // Asked before the state is filed, so the answer is filed with it.
        if (as_text) _ = read_state.textCheck(bytes);
        try states.put(self.gpa, full, .{ .read = read_state });
        full_owned = false;
        if (as_text and !try self.isText(id, bytes, &read_state)) return .none;
        return embed_id;
    }

    /// Where a site's path resolved to, relative to its root: the directory of
    /// the file writing it, and the file it names. What a refusal says to
    /// place the path, and the same wherever the program sits.
    const Where = struct { dir: []const u8, rel: []const u8 };

    /// Whether a file embedded as text is UTF-8, reporting [M-EmbedText] where
    /// it is not: a `Str`'s bytes are text by construction, as a literal's are
    /// because the file holding it is.
    ///
    /// Every embed diagnostic names the path as the literal wrote it, which is
    /// what the reader has in front of them and what reads the same wherever
    /// the program sits.
    fn isText(self: *Loader, id: node.ExprId, bytes: []const u8, read: *EmbedRead) LoadError!bool {
        const place = switch (read.textCheck(bytes)) {
            .valid => return true,
            .invalid => |found| found,
        };
        const at = place.at;
        const ast = self.trees.view();
        const arena = self.sink.arena;
        const written = ast.tokenText(ast.exprMain(id));
        const remarks = try arena.alloc([]const u8, 1);
        remarks[0] = try std.fmt.allocPrint(arena, "that byte is at line {d}, column {d} of the file", .{ place.line, place.column });
        const notes = try arena.alloc([]const u8, 1);
        notes[0] = try std.fmt.allocPrint(arena, "`embed_bytes({s})` embeds a file of any bytes as a `mem.Slice[UInt8]`", .{written});
        const byte = bytes[at];
        // What is wrong at the byte: one that only continues a character, one
        // no character begins with, or one beginning a character the bytes
        // after it do not complete or that UTF-8 does not allow.
        const why: []const u8 = if (byte >= 0x80 and byte < 0xc0)
            "which continues a character none began"
        else if (std.unicode.utf8ByteSequenceLength(byte)) |len| blk: {
            if (at + len > bytes.len) break :blk "which begins a character the file ends before completing";
            for (bytes[at + 1 .. at + len]) |next| {
                if (next & 0xc0 != 0x80) break :blk "which begins a character the bytes after it do not continue";
            }
            break :blk "which begins a character written in more bytes than it needs, or one Unicode does not have";
        } else |_| "which begins no UTF-8 character";
        try self.reportEmbedWith(.m_embed_text, id, try std.fmt.allocPrint(arena, "{s} is not UTF-8 text", .{written}), try std.fmt.allocPrint(arena, "byte {d} is 0x{X:0>2}, {s}", .{ at, byte, why }), notes, remarks);
        return false;
    }

    fn reportEmbed(self: *Loader, code: Code, id: node.ExprId, message: []const u8, label: []const u8, notes: []const []const u8) LoadError!void {
        return self.reportEmbedWith(code, id, message, label, notes, &.{});
    }

    fn reportEmbedWith(self: *Loader, code: Code, id: node.ExprId, message: []const u8, label: []const u8, notes: []const []const u8, remarks: []const []const u8) LoadError!void {
        const ast = self.trees.view();
        const labels = try self.sink.arena.alloc(@import("../diagnostics/diagnostic.zig").Label, 1);
        labels[0] = .{ .file = ast.fileOfExpr(id), .span = ast.tokenSpan(ast.exprMain(id)), .message = label };
        try self.sink.add(.{ .severity = .err, .code = code, .message = message, .labels = labels, .notes = notes, .remarks = remarks });
    }

    fn refuseSpelling(self: *Loader, id: node.ExprId, why: embedded.Spelling, kind: BoundKind) LoadError!void {
        const arena = self.sink.arena;
        const ast = self.trees.view();
        const written = ast.tokenText(ast.exprMain(id));
        const message: []const u8, const label: []const u8 = switch (why) {
            .empty => .{ "an embedded path names a file", "write the file's path here" },
            .absolute => .{ "an embedded path is relative to the file that writes it", "remove the leading `/`" },
            .empty_component => .{ "an embedded path has an empty part", "write one `/` between two names, and none at the end" },
            .dot => .{ "a `.` in an embedded path names nothing", "remove it" },
            .inner_parent => .{ "`..` may only begin an embedded path", "write the path without stepping back out of a directory it named" },
            .backslash => .{ "`\\` is not a path separator", "write `/` between directories" },
            .nul => .{ "an embedded path cannot hold a NUL byte", "remove it" },
            .colon => .{ "an embedded path cannot hold `:`", "a `:` names a drive or a stream on some systems" },
            .leaves_root => switch (kind) {
                .program => .{ try std.fmt.allocPrint(arena, "{s} climbs above the program's root", .{written}), "an embedded file is inside the directory holding the program's `linea.json`" },
                .library => .{ try std.fmt.allocPrint(arena, "{s} climbs above the library's root", .{written}), "an embedded file is inside the directory holding the library's `linea.json`" },
                .alone => .{ try std.fmt.allocPrint(arena, "{s} climbs above the directory of the file that writes it", .{written}), "a file that no program holds embeds only what sits beside it or below it" },
            },
        };
        try self.reportEmbed(.m_embed, id, message, label, &.{});
    }

    fn refuseRead(self: *Loader, id: node.ExprId, why: embedded.Unread, where: Where) LoadError!void {
        const arena = self.sink.arena;
        const ast = self.trees.view();
        const written = ast.tokenText(ast.exprMain(id));
        const beside = std.fs.path.basename(self.table.get(ast.fileOfExpr(id)).path);
        const message: []const u8, const label: []const u8 = switch (why) {
            .missing => .{ try std.fmt.allocPrint(arena, "no file {s} beside `{s}`", .{ written, beside }), if (where.dir.len == 0)
                try std.fmt.allocPrint(arena, "the path is relative to the directory of `{s}`, so this names `{s}` there", .{ beside, where.rel })
            else
                try std.fmt.allocPrint(arena, "the path is relative to `{s}`, so this names `{s}`", .{ where.dir, where.rel }) },
            .other_form => |spelled| .{ try std.fmt.allocPrint(arena, "no file {s} beside `{s}`", .{ written, beside }), try std.fmt.allocPrint(arena, "the directory holds `{s}`, which looks alike but is written with other Unicode characters", .{spelled}) },
            .other_case => |spelled| .{ try std.fmt.allocPrint(arena, "no file {s} beside `{s}`", .{ written, beside }), try std.fmt.allocPrint(arena, "the directory holds `{s}`, spelled differently", .{spelled}) },
            .directory => .{ try std.fmt.allocPrint(arena, "{s} is a directory", .{written}), "an embedded path names a file" },
            .symlink => |link| .{ try std.fmt.allocPrint(arena, "{s} goes through a symbolic link", .{written}), try std.fmt.allocPrint(arena, "`{s}` is a link, and an embedded path names files and directories themselves", .{std.fs.path.basename(link)}) },
            .special => .{ try std.fmt.allocPrint(arena, "{s} is not a regular file", .{written}), "an embedded path names a file" },
            .too_large => |size| .{ try std.fmt.allocPrint(arena, "{s} holds {d} bytes, and a file embeds at most {d}", .{ written, size, embedded.max_bytes }), std.fmt.comptimePrint("a file embeds at most {d} MiB", .{embedded.max_bytes >> 20}) },
            .unreadable => |err| .{ try std.fmt.allocPrint(arena, "cannot read {s}: {s}", .{ written, err }), "the file named here" },
        };
        try self.reportEmbed(.m_embed, id, message, label, &.{});
    }

    /// Whether an import can name the loaded directory `dir`. The embedded
    /// library's directories are named by imports through `std`, and the
    /// root's own module is reached by no import, which `Program.importRoute`
    /// answers by its empty route.
    fn importableDir(self: *Loader, dir: []const u8, root: RootId) std.mem.Allocator.Error!bool {
        if (root.isDependency()) {
            const source_dir = self.graph.items[root.index()].source_dir;
            if (std.mem.eql(u8, dir, source_dir)) return true;
            return elementsAreIdentifiers(self.gpa, dir[source_dir.len + @intFromBool(source_dir.len > 0) ..]);
        }
        if (self.in_library or std.mem.eql(u8, dir, self.primary_dir)) return true;
        const start = self.primary_dir.len + @intFromBool(self.primary_dir.len > 0);
        // The library compiled as itself names its modules through `std`, so
        // only what lies beneath its root has to be spelled by identifiers.
        if (self.program_is_library) return elementsAreIdentifiers(self.gpa, dir[start..]);
        return importable(self.gpa, dir[start..]);
    }

    /// Retains the canonical import spelling for one loaded directory.
    fn routeTo(self: *Loader, dir: []const u8, root: RootId) std.mem.Allocator.Error![]const u8 {
        // The embedded library's directories are spelled the way an import
        // reaches them already.
        if (self.in_library) return self.spelledRoute(dir);
        // A dependency's module is reached through the library's name, as
        // `sqlite` or `sqlite.statement`, from whichever directory it sits in.
        if (root.isDependency()) {
            const held = self.graph.items[root.index()];
            const named = if (std.mem.eql(u8, dir, held.source_dir))
                try self.gpa.dupe(u8, held.name)
            else
                try std.mem.concat(self.gpa, u8, &.{ held.name, "/", dir[held.source_dir.len + @intFromBool(held.source_dir.len > 0) ..] });
            defer self.gpa.free(named);
            return self.spelledRoute(named);
        }
        const relative = if (std.mem.eql(u8, dir, self.primary_dir))
            ""
        else blk: {
            std.debug.assert(std.mem.startsWith(u8, dir, self.primary_dir));
            const start = self.primary_dir.len + @intFromBool(self.primary_dir.len > 0);
            std.debug.assert(start <= dir.len);
            break :blk dir[start..];
        };
        // The library compiled as itself is reached as `std` wherever its
        // directory sits, exactly as its embedded copy is.
        if (self.program_is_library) {
            const named = if (relative.len == 0)
                try self.gpa.dupe(u8, standard_dependency)
            else
                try std.mem.concat(self.gpa, u8, &.{ standard_dependency, "/", relative });
            defer self.gpa.free(named);
            return self.spelledRoute(named);
        }
        // A program's own directory named `std` is part of the program, and
        // spelled plainly its route would be the library module's: `std/mem`
        // and the library's `std.mem` would give their functions one symbol.
        // Its first byte is escaped, which `appendRoute` never does to a
        // letter, so `std/mem` is `$73td.mem` and no other path spells that.
        // So is one spelled like a library the graph holds, whose modules
        // are routed through its name.
        var first = std.mem.splitScalar(u8, relative, '/');
        const leading = first.first();
        if (std.mem.eql(u8, leading, standard_dependency) or (leading.len > 0 and self.graph_names.contains(leading))) {
            var route: std.ArrayList(u8) = .empty;
            errdefer route.deinit(self.gpa);
            try symbol_names.appendByteEscape(self.gpa, &route, relative[0]);
            try symbol_names.appendRoute(self.gpa, &route, relative[1..]);
            return route.toOwnedSlice(self.gpa);
        }
        return self.spelledRoute(relative);
    }

    /// A directory path written with the dots an import path uses, and a byte
    /// of a directory name no identifier holds escaped by `symbol.appendRoute`.
    fn spelledRoute(self: *Loader, relative: []const u8) std.mem.Allocator.Error![]const u8 {
        var route: std.ArrayList(u8) = .empty;
        errdefer route.deinit(self.gpa);
        try symbol_names.appendRoute(self.gpa, &route, relative);
        return route.toOwnedSlice(self.gpa);
    }

    /// Resolves one `import` against its independently loaded root.
    ///
    /// Every read of the tree takes a fresh view: loading a module appends to
    /// it, so a view held across the recursion below would point into storage
    /// that has since moved.
    fn follow(self: *Loader, d: DeclId, from: RootId) LoadError!ModuleId {
        const path = self.trees.view().declPath(d);
        if (path.len() == 0) return .none;

        // A first element naming a library this root depends on reaches that
        // library's source directory. Only the importing root's own manifest
        // answers it: another root's dependencies are that root's business,
        // and every other first element is a directory of this root.
        const first = self.trees.view().tokenText(path.start);
        if (!self.in_library) {
            if (self.dependencyNamed(from, first)) |dependency| return self.followDependency(d, dependency, from);
            if (self.refusedBy(from, first)) return .none;
        }

        // The dots are path separators, so the whole path is one directory
        // reached from here. Nothing named by an element other than the last
        // is loaded, and no enclosing package is implied.
        var joined: std.ArrayList(u8) = .empty;
        defer joined.deinit(self.gpa);

        // Where the path starts. `std` names the `std` dependency wherever it
        // appears, so it is answered here and every other first element is
        // resolved against the root that wrote the import -- one routine, so
        // there is no second rule about what `std` means.
        //
        // The dependency's modules sit under its own directory: the embedded
        // copy's `std/…`, or, where the library is the root being compiled,
        // that root's directory. So a rooted path is that directory followed
        // by the path's remaining elements.
        const rooted = std.mem.eql(u8, self.trees.view().tokenText(path.start), standard_dependency);
        const root_dir = if (self.in_library)
            library.prelude_dir
        else if (rooted and !self.program_is_library)
            library.prelude_dir
        else if (from.isDependency())
            self.graph.items[from.index()].source_dir
        else
            self.primary_dir;
        if (root_dir.len > 0) try joined.appendSlice(self.gpa, root_dir);

        {
            const ast = self.trees.view();
            var elements = ast.pathElements(d);
            if (rooted) _ = elements.next();
            while (elements.next()) |tok| {
                if (joined.items.len > 0) try joined.append(self.gpa, '/');
                try joined.appendSlice(self.gpa, ast.tokenText(tok));
            }
        }

        if (rooted and path.len() == 1) {
            try self.report(d, "this names no module", "`{s}` says where a path starts, and holds nothing of its own", .{standard_dependency});
            return .none;
        }

        const dir = joined.items;

        // The library's own directories are `std` and what sits below it, so a
        // rooted path is already the directory -- and one directory is one
        // module, whichever route reached it.
        // Which module a directory already is, is `load`'s answer and only its:
        // the map holding it is swapped for the length of a library load, so a
        // reader here would have to know which of the two is live and would be
        // reading a stale copy of the other.
        if (rooted) {
            // The library reaching its own sibling while it *is* the program:
            // an ordinary load, against the modules already here. Fetching the
            // library separately would load a second copy of every module and
            // declare every name in it twice.
            const loaded = if (self.program_is_library)
                try self.load(dir, null, .primary)
            else
                try self.inLibrary(dir);
            if (loaded != .none) return loaded;

            // Named the way the program wrote it, after `std`: a message
            // answering `std.nosuch` with `std/nosuch` names a spelling the
            // language does not have.
            var written: std.ArrayList(u8) = .empty;
            defer written.deinit(self.gpa);
            var local: std.ArrayList(u8) = .empty;
            defer local.deinit(self.gpa);
            if (self.primary_dir.len > 0) try local.appendSlice(self.gpa, self.primary_dir);
            {
                const ast = self.trees.view();
                var elements = ast.pathElements(d);
                while (elements.next()) |tok| {
                    if (local.items.len > 0) try local.append(self.gpa, '/');
                    try local.appendSlice(self.gpa, ast.tokenText(tok));
                    if (tok == path.start) continue;
                    if (written.items.len > 0) try written.append(self.gpa, '.');
                    try written.appendSlice(self.gpa, ast.tokenText(tok));
                }
            }
            // A directory of the program's own spelled the same way is not
            // what the import reached, and saying so is the only way the
            // programmer learns why the file they can see was not found.
            if (!self.in_library and !self.program_is_library) {
                try self.indexFiles();
                if (self.in_dir.contains(local.items)) {
                    try self.report(d, "cannot import it", "the standard library holds no module named `{s}`; an import starting with `std` names it, so this program's `{s}` cannot be imported", .{ written.items, local.items });
                    return .none;
                }
            }
            try self.report(d, "cannot import it", "the standard library holds no module named `{s}`", .{written.items});
            return .none;
        }

        // A directory below the root holding a manifest of its own is another
        // root, reached only by naming it as a dependency. Asked before the
        // module a directory already is, since another root may have loaded
        // it first.
        if (!self.in_library) if (self.nestedRootAt(dir, root_dir)) |nested| {
            try self.reportNestedRoot(d, nested, root_dir, from);
            return .none;
        };

        // One directory is one module, whichever route reached it.
        if (self.by_dir.get(dir)) |already| return already;

        const loaded = try self.load(dir, null, from);
        if (loaded == .none) {
            if (!self.in_library and self.graph_names.contains(first)) {
                try self.report(d, "cannot import it", "`{s}` is a library this root does not depend on; name it under `dependencies` in this root's {s} to import it", .{ first, manifest_name });
            } else {
                try self.report(d, "cannot import it", "no directory named `{s}` holds a `.lin` file", .{dir});
            }
        }
        return loaded;
    }

    /// Whether the manifest of root `from` names `name` under `dependencies`
    /// and the entry was refused, which was reported against the manifest.
    fn refusedBy(self: *const Loader, from: RootId, name: []const u8) bool {
        if (from.index() >= self.graph.items.len) return false;
        for (self.graph.items[from.index()].refused.items) |held| {
            if (std.mem.eql(u8, held, name)) return true;
        }
        return false;
    }

    /// The dependency of root `from` that imports name `name` by, if any.
    fn dependencyNamed(self: *const Loader, from: RootId, name: []const u8) ?RootId {
        if (from.index() >= self.graph.items.len) return null;
        for (self.graph.items[from.index()].dependencies.items) |held| {
            if (std.mem.eql(u8, self.graph.items[held.index()].name, name)) return held;
        }
        return null;
    }

    /// Resolves an import whose first element names `dependency`: the rest of
    /// the path is a directory beneath that library's source directory.
    fn followDependency(self: *Loader, d: DeclId, dependency: RootId, from: RootId) LoadError!ModuleId {
        const held = self.graph.items[dependency.index()];
        var joined: std.ArrayList(u8) = .empty;
        defer joined.deinit(self.gpa);
        try joined.appendSlice(self.gpa, held.source_dir);
        var written: std.ArrayList(u8) = .empty;
        defer written.deinit(self.gpa);
        {
            const ast = self.trees.view();
            var elements = ast.pathElements(d);
            _ = elements.next();
            while (elements.next()) |tok| {
                if (joined.items.len > 0) try joined.append(self.gpa, '/');
                try joined.appendSlice(self.gpa, ast.tokenText(tok));
                if (written.items.len > 0) try written.append(self.gpa, '.');
                try written.appendSlice(self.gpa, ast.tokenText(tok));
            }
        }
        const dir = joined.items;
        if (self.nestedRootAt(dir, held.source_dir)) |nested| {
            try self.reportNestedRoot(d, nested, held.source_dir, from);
            return .none;
        }
        if (self.by_dir.get(dir)) |already| return already;
        const loaded = try self.load(dir, null, dependency);
        if (loaded != .none) return loaded;

        if (written.items.len == 0) {
            try self.report(d, "cannot import it", "the library `{s}` holds no `.lin` file in `{s}`", .{ held.name, held.source_dir });
            return .none;
        }
        // A directory of the importing root spelled the same way is not what
        // the import reached, and saying so is the only way the programmer
        // learns why the file they can see was not found.
        var local: std.ArrayList(u8) = .empty;
        defer local.deinit(self.gpa);
        const from_dir = if (from.isDependency()) self.graph.items[from.index()].source_dir else self.primary_dir;
        try local.appendSlice(self.gpa, from_dir);
        {
            const ast = self.trees.view();
            var elements = ast.pathElements(d);
            while (elements.next()) |tok| {
                if (local.items.len > 0) try local.append(self.gpa, '/');
                try local.appendSlice(self.gpa, ast.tokenText(tok));
            }
        }
        try self.indexFiles();
        if (self.in_dir.contains(local.items)) {
            const shown = local.items[from_dir.len + @intFromBool(from_dir.len > 0) ..];
            try self.report(d, "cannot import it", "the library `{s}` holds no module named `{s}`; an import starting with `{s}` names it, so this root's `{s}` cannot be imported", .{ held.name, written.items, held.name, shown });
            return .none;
        }
        try self.report(d, "cannot import it", "the library `{s}` holds no module named `{s}`", .{ held.name, written.items });
        return .none;
    }

    /// The first directory from `dir` up to, but not including, `root_dir`
    /// that holds a manifest or is another root's source, or null where the
    /// path stays within the root.
    ///
    /// **Bound:** the depth of `dir` below `root_dir`.
    fn nestedRootAt(self: *const Loader, dir: []const u8, root_dir: []const u8) ?[]const u8 {
        var at = dir;
        var found: ?[]const u8 = null;
        while (!std.mem.eql(u8, at, root_dir) and at.len > 0) {
            if (self.manifest_dirs.contains(at) or self.source_roots.contains(at)) found = at;
            const parent = dirOf(at);
            if (parent.len == at.len) break;
            at = parent;
        }
        return found;
    }

    /// [M-Import] for an import reaching `nested`, a directory below
    /// `root_dir` that is another root. Where that root is a library the
    /// importing root depends on, the help names it.
    fn reportNestedRoot(self: *Loader, d: DeclId, nested: []const u8, root_dir: []const u8, from: RootId) LoadError!void {
        const shown = nested[root_dir.len + @intFromBool(root_dir.len > 0 and nested.len > root_dir.len) ..];
        for (self.graph.items, 0..) |held, i| {
            if (!std.mem.eql(u8, held.source_dir, nested) and !std.mem.eql(u8, held.manifest_dir, nested)) continue;
            if (self.dependencyNamed(from, held.name) != RootId.from(i)) break;
            try self.report(d, "cannot import it", "`{s}` is the library `{s}`, which this root depends on; import it as `{s}`", .{ shown, held.name, held.name });
            return;
        }
        try self.report(d, "cannot import it", "`{s}` holds its own {s}, so it is a library of its own rather than a module; name it under `dependencies` in this root's {s} to import it", .{ shown, manifest_name, manifest_name });
    }

    /// Whether a directory of the supplied files is a module of the primary
    /// root, and not of a dependency or of another directory holding a
    /// manifest.
    /// The import route of every directory of the root's own that holds
    /// sources and that nothing loaded, once each, in the order `files`
    /// names them: what an `import` written in the root could load besides
    /// what it does, for a help offering one.
    ///
    /// **Bound:** one pass over the files.
    fn unloadedRoutes(self: *Loader, files: []const InMemoryFile) LoadError![]const []const u8 {
        var routes: std.ArrayList([]const u8) = .empty;
        errdefer {
            for (routes.items) |route| self.gpa.free(route);
            routes.deinit(self.gpa);
        }
        var seen: std.StringHashMapUnmanaged(void) = .empty;
        const a = self.scratch.allocator();
        for (files) |f| {
            if (!std.mem.endsWith(u8, f.path, ".lin")) continue;
            const dir = dirOf(f.path);
            if (std.mem.eql(u8, dir, self.primary_dir) or self.by_dir.contains(dir)) continue;
            if (!self.ownedByPrimary(dir)) continue;
            if ((try seen.getOrPut(a, dir)).found_existing) continue;
            if (!try self.importableDir(dir, .primary)) continue;
            try routes.append(self.gpa, try self.routeTo(dir, .primary));
        }
        return routes.toOwnedSlice(self.gpa);
    }

    fn ownedByPrimary(self: *const Loader, dir: []const u8) bool {
        if (self.primary_dir.len > 0 and !within(dir, self.primary_dir)) return false;
        if (self.primary_dir.len == 0 and (std.mem.startsWith(u8, dir, "..") or std.mem.startsWith(u8, dir, "/"))) return false;
        return self.nestedRootAt(dir, self.primary_dir) == null;
    }

    /// Reads the manifests of every library the root depends on, and theirs,
    /// into `graph`.
    ///
    /// Before any module is loaded, because the first import followed may name
    /// one of them. A refused entry is reported against the manifest that
    /// writes it and left out of the graph, so an import naming it reports
    /// nothing more.
    fn readGraph(self: *Loader) LoadError!void {
        const a = self.scratch.allocator();
        for (self.files) |f| {
            if (!std.mem.eql(u8, std.fs.path.basename(f.path), manifest_name)) continue;
            try self.manifest_dirs.put(a, dirOf(f.path), {});
        }
        const shallowest = try rootManifestOf(a, self.files, self.primary_dir);
        const manifest = shallowest orelse InMemoryFile{ .path = "", .text = "" };
        const manifest_dir = if (manifest.path.len == 0) self.primary_dir else dirOf(manifest.path);
        try self.graph.append(a, .{
            .name = "",
            .manifest_dir = manifest_dir,
            .source_dir = self.primary_dir,
            .identity = try self.identityOf(manifest_dir),
            .source_identity = try self.sourceIdentityOf(manifest_dir, self.primary_dir),
        });
        try self.graph.append(a, .{ .name = standard_dependency, .manifest_dir = library.prelude_dir, .source_dir = library.prelude_dir });
        if (manifest.path.len == 0 or self.program_is_library) return;
        try self.graph_dirs.put(a, self.graph.items[0].identity, .primary);
        const text = (try self.manifestTextAt(manifest_dir)) orelse return;
        var stack: std.ArrayList(RootId) = .empty;
        try stack.append(a, .primary);
        try self.readDependencies(.primary, manifest.path, text, &stack);
        try self.refuseUnconsentedExterns(manifest.path, text);
    }

    /// Where a directory is, for telling one library from another: the
    /// filesystem's answer when loading from disk, so a path spelled
    /// absolutely, relatively or through a link names one library, and the
    /// spelling when loading from memory, where it is the only answer.
    fn identityOf(self: *Loader, dir: []const u8) LoadError![]const u8 {
        switch (self.input) {
            .memory => {
                const path = try std.fs.path.join(self.scratch.allocator(), &.{ dir, manifest_name });
                const supplied = self.suppliedAt(path) orelse return dir;
                return if (supplied.identity.len > 0) supplied.identity else dir;
            },
            .disk => |io| return std.Io.Dir.cwd().realPathFileAlloc(io, if (dir.len == 0) "." else dir, self.scratch.allocator()) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return dir,
            },
        }
    }

    /// Where a root's source directory is, for telling two roots' sources
    /// apart, for the program and every library alike. Where the load can
    /// read the disk it is the directory's own real path, so a `source` that
    /// is a symbolic link is the directory the link names, as the filesystem
    /// reads modules from it. A load from memory alone has only spellings:
    /// the identity of the directory holding the root's manifest
    /// (`identityOf`), with the path down from it to `source_dir` beneath. A
    /// root with no manifest has `manifest_dir` equal to `source_dir`.
    fn sourceIdentityOf(self: *Loader, manifest_dir: []const u8, source_dir: []const u8) LoadError![]const u8 {
        const a = self.scratch.allocator();
        if (self.diskReader()) |io| {
            if (std.Io.Dir.cwd().realPathFileAlloc(io, if (source_dir.len == 0) "." else source_dir, a)) |real| {
                return real;
            } else |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => {},
            }
        }
        const spelled = try canonical(a, manifest_dir);
        const base = if (std.mem.eql(u8, spelled, ".")) "" else spelled;
        const under = try canonical(a, source_dir);
        const identity = try self.identityOf(manifest_dir);
        if (std.mem.eql(u8, base, under)) return identity;
        if (!within(under, base)) return self.identityOf(source_dir);
        return manifest_source.directory(a, identity, under[base.len..]);
    }

    /// The disk this load may read, where it may read one: a load from disk,
    /// and a load from memory given a reader for what it was not supplied.
    fn diskReader(self: *const Loader) ?std.Io {
        return switch (self.input) {
            .disk => |io| io,
            .memory => |ownership| switch (ownership) {
                .copy_reading_disk, .borrow_reading_disk => |reading| reading.io,
                .borrow, .copy => null,
            },
        };
    }

    /// [M-Dependency] for a library whose manifest grants it `extern` and
    /// that the primary root's manifest does not name with `"extern": true`.
    /// The program links every root's `extern` declarations, so it consents
    /// to each however deep in the graph it sits, and every entry through
    /// which it reaches the library is refused.
    fn refuseUnconsentedExterns(self: *Loader, manifest_path: []const u8, text: []const u8) LoadError!void {
        const a = self.scratch.allocator();
        // Which libraries need the program's consent, decided once: those
        // whose manifest grants `extern` and that the program's manifest
        // neither names nor refused.
        var unconsented = try std.DynamicBitSetUnmanaged.initEmpty(a, self.graph.items.len);
        for (self.graph.items[RootId.first_dependency.index()..], RootId.first_dependency.index()..) |held, i| {
            if (held.externs.len == 0) continue;
            if (self.dependencyNamed(.primary, held.name) == RootId.from(i) or self.refusedBy(.primary, held.name)) continue;
            unconsented.set(i);
        }
        // One walk from each entry of the program's manifest, so every entry
        // through which an unconsented library is reached is refused and each
        // path a reader must fix is named.
        //
        // **Bound:** the graph's roots times the program's entries, for the
        // set above and the walks' starts, plus the entries times the graph's
        // roots and edges, each root visited once per entry with no scan.
        const entries = try a.dupe(RootId, self.graph.items[0].dependencies.items);
        var seen = try std.DynamicBitSetUnmanaged.initEmpty(a, self.graph.items.len);
        var pending: std.ArrayList(RootId) = .empty;
        for (entries) |via| {
            const through = self.graph.items[via.index()];
            if (self.refusedBy(.primary, through.name)) continue;
            seen.unsetAll();
            pending.clearRetainingCapacity();
            try pending.append(a, via);
            var refused = false;
            while (pending.pop()) |at| {
                if (seen.isSet(at.index())) continue;
                seen.set(at.index());
                try pending.appendSlice(a, self.graph.items[at.index()].dependencies.items);
                if (!unconsented.isSet(at.index())) continue;
                const held = self.graph.items[at.index()];
                try self.reportManifest(
                    manifest_path,
                    text,
                    through.primary_key.?,
                    try std.fmt.allocPrint(self.sink.arena, "name `{s}` under `dependencies` here with `\"extern\": true` to trust the signatures it declares", .{held.name}),
                    "`{s}` reaches `{s}`, whose manifest grants it `extern`, and this manifest does not consent to it",
                    .{ through.name, held.name },
                    &.{},
                );
                refused = true;
            }
            if (!refused) continue;
            const edges = &self.graph.items[0].dependencies;
            for (edges.items, 0..) |edge, k| if (edge == via) {
                _ = edges.orderedRemove(k);
                break;
            };
            try self.graph.items[0].refused.append(a, through.name);
        }
    }

    /// The text of the manifest in `dir`, or null where there is none.
    ///
    /// The text the load was given where it was given one: a load from
    /// memory holds nothing else, and a load from disk is given the text the
    /// walk that listed its files read (`pathsOfRoot`), so the graph reads
    /// that snapshot rather than the disk again. Disk is read only for a
    /// manifest no walk listed.
    fn manifestTextAt(self: *Loader, dir: []const u8) LoadError!?[]const u8 {
        const a = self.scratch.allocator();
        const path = try std.fs.path.join(a, &.{ dir, manifest_name });
        const supplied = self.suppliedAt(path);
        switch (self.input) {
            .memory => return if (supplied) |f| f.text else null,
            .disk => |io| {
                if (supplied) |f| if (f.text.len > 0) return f.text;
                return source_mod.readFileAlloc(io, a, path) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    else => return null,
                };
            },
        }
    }

    /// The file supplied at `path`, found by its place in the sorted list.
    fn suppliedAt(self: *const Loader, path: []const u8) ?InMemoryFile {
        const at = std.sort.binarySearch(InMemoryFile, self.files, path, struct {
            fn order(wanted: []const u8, file: InMemoryFile) std.math.Order {
                return std.mem.order(u8, wanted, file.path);
            }
        }.order) orelse return null;
        return self.files[at];
    }

    /// The entries one manifest writes under `dependencies`, each checked and
    /// either added to the graph as an edge from `consumer` or reported.
    fn readDependencies(self: *Loader, consumer: RootId, manifest_path: []const u8, text: []const u8, stack: *std.ArrayList(RootId)) LoadError!void {
        const a = self.scratch.allocator();
        const written = (try dependencies.read(a, text)) orelse return;
        if (written.problem) |problem| try self.reportManifest(manifest_path, text, problem.at, problem.label, "{s}", .{problem.message}, &.{});

        // Depth first over the names in order, so a library's identity does
        // not depend on the order its manifest happens to write them in.
        const entries = try a.dupe(dependencies.Entry, written.entries);
        std.mem.sort(dependencies.Entry, entries, {}, dependencies.Entry.lessByName);

        const consumer_dir = self.graph.items[consumer.index()].manifest_dir;
        for (entries, 0..) |entry, i| {
            if (i > 0 and std.mem.eql(u8, entries[i - 1].name, entry.name)) {
                try self.reportManifest(manifest_path, text, entry.key, "name each library once", "`{s}` is named twice under `dependencies`", .{entry.name}, &.{});
                continue;
            }
            if (try self.refusedEntry(consumer, consumer_dir, manifest_path, text, entry, stack)) {
                try self.graph.items[consumer.index()].refused.append(a, entry.name);
            }
        }
    }

    /// Checks one entry and adds it to the graph; true where it was refused.
    fn refusedEntry(
        self: *Loader,
        consumer: RootId,
        consumer_dir: []const u8,
        manifest_path: []const u8,
        text: []const u8,
        entry: dependencies.Entry,
        stack: *std.ArrayList(RootId),
    ) LoadError!bool {
        const a = self.scratch.allocator();
        if (entry.problem) |problem| {
            try self.reportManifest(manifest_path, text, problem.at, problem.label, "{s}", .{problem.message}, &.{});
            return true;
        }
        if (std.mem.eql(u8, entry.name, standard_dependency)) {
            try self.reportManifest(manifest_path, text, entry.key, "give the library another name", "`std` names the standard library, which every root depends on already", .{}, &.{});
            return true;
        }
        if (!try isIdentifier(self.gpa, entry.name)) {
            try self.reportManifest(manifest_path, text, entry.key, "an import starts with this name, so it is an identifier", "`{s}` is not a name an import can start with", .{entry.name}, &.{});
            return true;
        }
        const dir = try dependencyDir(a, self.diskReader(), consumer_dir, entry.path.?);
        const identity = try self.identityOf(dir);

        if (self.graph_dirs.get(identity)) |existing| {
            for (stack.items, 0..) |held, at| {
                if (held != existing) continue;
                var chain: std.ArrayList(u8) = .empty;
                for (stack.items[at..]) |link| {
                    try chain.appendSlice(a, self.rootLabel(link));
                    try chain.appendSlice(a, " -> ");
                }
                try chain.appendSlice(a, self.rootLabel(existing));
                const note = try std.fmt.allocPrint(self.sink.arena, "drop one dependency from the cycle {s}", .{chain.items});
                try self.reportManifest(manifest_path, text, entry.key, "a library cannot depend on itself, through others or directly", "`{s}` closes a cycle of dependencies", .{entry.name}, &.{note});
                return true;
            }
            const held = &self.graph.items[existing.index()];
            if (!std.mem.eql(u8, held.name, entry.name)) {
                try self.reportManifest(manifest_path, text, entry.key, "name the dependency by the name its manifest gives it", "the library at `{s}` is named `{s}`, not `{s}`", .{ entry.path.?, held.name, entry.name }, &.{});
                return true;
            }
            if (try self.refusedConsent(manifest_path, text, entry, held.externs.len != 0)) return true;
            if (consumer == .primary and held.primary_key == null) held.primary_key = entry.key;
            try self.graph.items[consumer.index()].dependencies.append(a, existing);
            return false;
        }

        const library_text = (try self.manifestTextAt(dir)) orelse {
            if (self.diskReader()) |io| if (linkLoops(io, dir)) {
                try self.reportManifest(manifest_path, text, entry.path_at, "name the directory that holds the library's linea.json", "`{s}` is a symbolic link that leads back to itself", .{entry.path.?}, &.{});
                return true;
            };
            try self.reportManifest(manifest_path, text, entry.path_at, "name the directory that holds the library's linea.json", "`{s}` holds no {s}", .{ entry.path.?, manifest_name }, &.{});
            return true;
        };
        const parsed = parseManifest(a, library_text) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.ManifestNotJson => {
                try self.reportManifest(manifest_path, text, entry.path_at, "correct the library's manifest", "the {s} in `{s}` is not JSON this compiler reads", .{ manifest_name, entry.path.? }, &.{});
                return true;
            },
            error.ManifestKindUnknown => {
                try self.reportManifest(manifest_path, text, entry.path_at, "correct the library's manifest", "the {s} in `{s}` names a kind that is not `program` or `library`", .{ manifest_name, entry.path.? }, &.{});
                return true;
            },
            error.ManifestExternNotModules => {
                try self.reportManifest(manifest_path, text, entry.path_at, "correct the library's manifest", "the {s} in `{s}` grants `extern` to something that is not a list of its modules", .{ manifest_name, entry.path.? }, &.{});
                return true;
            },
            error.ManifestNativeNotSource, error.ManifestLinkNotLibrary, error.ManifestHeaderNotHeader, error.ManifestLinksWithoutExtern => {
                try self.reportManifest(manifest_path, text, entry.path_at, "correct the library's manifest", "the {s} in `{s}` names C it cannot build or link", .{ manifest_name, entry.path.? }, &.{});
                return true;
            },
            error.ManifestNamesTheLibrary => Manifest{ .source = null, .declared = .{} },
            error.ManifestSourceLeavesRoot => {
                try self.reportManifest(manifest_path, text, entry.key, "a library's `source` names a directory inside the one holding its manifest, by a path down from it without `..`", "the source of `{s}` is not a path down from the directory that holds its manifest", .{entry.name}, &.{});
                return true;
            },
        };
        if (parsed.declared.kind != .library) {
            try self.reportManifest(manifest_path, text, entry.key, "a dependency is entered through what it publishes, so its manifest says `\"kind\": \"library\"`", "`{s}` is a program, not a library", .{entry.name}, &.{});
            return true;
        }
        const name = parsed.name orelse {
            try self.reportManifest(manifest_path, text, entry.key, "give the library's manifest `\"name\"`, the name its imports start with", "the library at `{s}` names itself nothing", .{entry.path.?}, &.{});
            return true;
        };
        if (!std.mem.eql(u8, name, entry.name)) {
            try self.reportManifest(manifest_path, text, entry.key, "name the dependency by the name its manifest gives it", "the library at `{s}` is named `{s}`, not `{s}`", .{ entry.path.?, name, entry.name }, &.{});
            return true;
        }
        if (self.graph_names.get(name)) |other| {
            const note = try std.fmt.allocPrint(self.sink.arena, "rename one of them: `{s}` is already the library at `{s}`", .{ name, self.graph.items[other.index()].manifest_dir });
            try self.reportManifest(manifest_path, text, entry.key, "one name names one library", "`{s}` names two libraries", .{name}, &.{note});
            return true;
        }
        if (try self.refusedConsent(manifest_path, text, entry, parsed.declared.externs.len != 0)) return true;

        // A library's modules are the ones beneath its own source directory,
        // which sits inside the directory holding its manifest and shares no
        // module with another root.
        const source_dir = try manifest_source.directory(a, dir, parsed.source);
        const source_identity = try self.sourceIdentityOf(dir, source_dir);
        if (self.sourceOverlapping(source_identity)) |other| {
            const note = try std.fmt.allocPrint(self.sink.arena, "keep each library's source apart; `{s}` reads modules from `{s}`", .{ self.rootLabel(other), self.graph.items[other.index()].source_dir });
            try self.reportManifest(manifest_path, text, entry.key, "two roots may not read the same modules", "the source of `{s}` overlaps the source of `{s}`", .{ name, self.rootLabel(other) }, &.{note});
            return true;
        }

        // A source the library names is built from its own directory, and one
        // that is not there is the library manifest's mistake, reported where
        // the consumer names the library.
        const native = try a.alloc([]const u8, parsed.declared.native.len);
        for (parsed.declared.native, native) |path, *out| out.* = try joinedDir(a, dir, path);
        if (self.input == .disk) for (parsed.declared.native, native) |written, path| {
            std.Io.Dir.cwd().access(self.input.disk, path, .{}) catch {
                try self.reportManifest(manifest_path, text, entry.path_at, "correct the library's manifest, or add the source it names", "the {s} in `{s}` names `{s}` under `native`, and `{s}` holds no such file", .{ manifest_name, entry.path.?, written, entry.path.? }, &.{});
                return true;
            };
        };

        const id: RootId = .from(self.graph.items.len);
        try self.graph.append(a, .{
            .name = name,
            .manifest_dir = dir,
            .source_dir = source_dir,
            .externs = parsed.declared.externs,
            .native = native,
            .link = parsed.declared.link,
            .headers = parsed.declared.headers,
            .identity = identity,
            .source_identity = source_identity,
            .primary_key = if (consumer == .primary) entry.key else null,
        });
        try self.graph_dirs.put(a, identity, id);
        try self.source_roots.put(a, source_dir, id);
        try self.graph_names.put(a, name, id);
        try self.graph.items[consumer.index()].dependencies.append(a, id);

        try stack.append(a, id);
        defer _ = stack.pop();
        const library_manifest = try std.fs.path.join(a, &.{ dir, manifest_name });
        try self.readDependencies(id, library_manifest, library_text, stack);
        return false;
    }

    /// The root whose source shares modules with a library whose source is
    /// `source_identity` and whose manifest sits at `manifest_identity`, in
    /// either direction, or null where none does.
    ///
    /// Two sources share modules when both roots would read one module
    /// file: they are one directory, or one holds the other and no directory
    /// below the outer source, down to the inner source itself, holds a
    /// manifest. The walk of a source stops at every directory holding a
    /// manifest, whichever root it marks, so beneath one the outer root reads
    /// nothing.
    ///
    /// **Bound:** the roots the graph holds, and for each one `stat` per
    /// directory between two nested sources.
    fn sourceOverlapping(self: *const Loader, source_identity: []const u8) ?RootId {
        for (self.graph.items, 0..) |held, i| {
            if (i == standard_root.index() or held.source_identity.len == 0) continue;
            if (swallows(held.source_identity, source_identity, self) or
                swallows(source_identity, held.source_identity, self)) return .from(i);
        }
        return null;
    }

    /// Whether the walk of the source `outer` reads modules of the source
    /// `inner`, where `manifests.holdsAManifest(dir)` says which directories
    /// hold a manifest.
    fn swallows(outer: []const u8, inner: []const u8, manifests: anytype) bool {
        if (std.mem.eql(u8, outer, inner)) return true;
        if (!within(inner, outer)) return false;
        var at = inner;
        while (at.len > outer.len) : (at = dirOf(at)) {
            if (manifests.holdsAManifest(at)) return false;
        }
        return true;
    }

    /// Whether the directory a source identity names holds a manifest: asked
    /// of the disk where the load can read it, since those identities are
    /// real paths, and of the files supplied otherwise.
    fn holdsAManifest(self: *const Loader, dir: []const u8) bool {
        if (self.diskReader()) |io| return holdsManifest(io, dir);
        return self.manifest_dirs.contains(dir);
    }

    /// [M-Dependency] where the library's own manifest and its consumer's
    /// entry disagree about `extern`: the manifest grants it and the entry
    /// does not consent, or the entry consents to a grant the manifest does
    /// not make.
    fn refusedConsent(self: *Loader, manifest_path: []const u8, text: []const u8, entry: dependencies.Entry, granted: bool) LoadError!bool {
        if (granted and !entry.consents_to_extern) {
            try self.reportManifest(manifest_path, text, entry.key, "write `\"extern\": true` in this entry to trust the signatures it declares", "the manifest of `{s}` grants it `extern`, and this entry does not consent to it", .{entry.name}, &.{});
            return true;
        }
        if (!granted and entry.consents_to_extern) {
            try self.reportManifest(manifest_path, text, entry.key, "drop `\"extern\": true` from this entry", "the manifest of `{s}` does not grant it `extern`, so there is nothing to consent to", .{entry.name}, &.{});
            return true;
        }
        return false;
    }

    /// How a root is named in a cycle's note.
    fn rootLabel(self: *const Loader, root: RootId) []const u8 {
        const name = self.graph.items[root.index()].name;
        return if (name.len == 0) "this root" else name;
    }

    /// Reports [M-Dependency] at a span of a manifest's text, entering the
    /// manifest in the file table the first time it is reported in.
    fn reportManifest(
        self: *Loader,
        manifest_path: []const u8,
        text: []const u8,
        at: Span,
        label: []const u8,
        comptime fmt: []const u8,
        args: anytype,
        notes: []const []const u8,
    ) LoadError!void {
        const file = self.manifest_files.get(manifest_path) orelse blk: {
            const storage = switch (self.input) {
                .memory => |ownership| switch (ownership) {
                    .borrow, .borrow_reading_disk => null,
                    .copy => |allocator| allocator,
                    .copy_reading_disk => |reading| reading.allocator,
                },
                .disk => self.gpa,
            };
            const source: Source = if (storage) |allocator|
                .{ .path = try allocator.dupe(u8, manifest_path), .text = try allocator.dupe(u8, text) }
            else
                .{ .path = manifest_path, .text = text };
            const id = try self.table.add(self.gpa, source);
            try self.manifest_files.put(self.scratch.allocator(), try self.scratch.allocator().dupe(u8, manifest_path), id);
            break :blk id;
        };
        const labels = try self.sink.arena.alloc(@import("../diagnostics/diagnostic.zig").Label, 1);
        labels[0] = .{ .file = file, .span = at, .message = label, .style = .primary };
        try self.sink.add(.{
            .severity = .err,
            .code = .m_dependency,
            .message = try std.fmt.allocPrint(self.sink.arena, fmt, args),
            .labels = labels,
            .notes = try self.sink.arena.dupe([]const u8, notes),
        });
    }

    /// The C the program builds and links: the primary root's, then each
    /// dependency's in the graph's order, for a dependency at least one of
    /// whose modules was loaded -- one its consumers consented to, since a
    /// refused one is never loaded. A source named twice is built once, where
    /// it was first named. Libraries keep each manifest's order and are named
    /// again wherever another manifest names them: a static archive resolves
    /// only what the objects and libraries before it need, and naming it at
    /// each place a manifest asks for it satisfies every order at once.
    /// The caller owns the lists.
    fn foreignOf(self: *Loader, primary: Declared, modules: []const Module) !struct { native: []const []const u8, link: []const []const u8 } {
        var loaded = try std.DynamicBitSetUnmanaged.initEmpty(self.gpa, self.graph.items.len);
        defer loaded.deinit(self.gpa);
        for (modules) |m| if (m.root.isDependency()) loaded.set(m.root.index());

        var native: std.ArrayList([]const u8) = .empty;
        var built: std.StringHashMapUnmanaged(void) = .empty;
        defer built.deinit(self.gpa);
        var link: std.ArrayList([]const u8) = .empty;
        errdefer {
            for (native.items) |path| self.gpa.free(path);
            native.deinit(self.gpa);
            for (link.items) |name| self.gpa.free(name);
            link.deinit(self.gpa);
        }
        try self.appendForeign(&native, &built, &link, primary.native, primary.link);
        for (self.graph.items[RootId.first_dependency.index()..], RootId.first_dependency.index()..) |held, i| {
            if (!loaded.isSet(i)) continue;
            try self.appendForeign(&native, &built, &link, held.native, held.link);
        }
        const owned_native = try native.toOwnedSlice(self.gpa);
        errdefer {
            for (owned_native) |path| self.gpa.free(path);
            self.gpa.free(owned_native);
        }
        return .{ .native = owned_native, .link = try link.toOwnedSlice(self.gpa) };
    }

    /// **Bound:** each source and library name once, the sources through a
    /// set of those already built.
    fn appendForeign(self: *Loader, native: *std.ArrayList([]const u8), built: *std.StringHashMapUnmanaged(void), link: *std.ArrayList([]const u8), sources: []const []const u8, names: []const []const u8) std.mem.Allocator.Error!void {
        for (sources) |path| {
            if (built.contains(path)) continue;
            try built.ensureUnusedCapacity(self.gpa, 1);
            const copy = try self.gpa.dupe(u8, path);
            errdefer self.gpa.free(copy);
            try native.append(self.gpa, copy);
            built.putAssumeCapacity(copy, {});
        }
        for (names) |name| {
            const copy = try self.gpa.dupe(u8, name);
            errdefer self.gpa.free(copy);
            try link.append(self.gpa, copy);
        }
    }

    /// One row per root for the program, from the graph read before loading.
    fn rootFacts(self: *Loader) std.mem.Allocator.Error![]const RootFacts {
        const out = try self.gpa.alloc(RootFacts, self.graph.items.len);
        var made: usize = 0;
        errdefer {
            for (out[0..made]) |r| r.deinit(self.gpa);
            self.gpa.free(out);
        }
        for (self.graph.items, 0..) |held, i| {
            var facts: RootFacts = .{
                .module = if (RootId.from(i).isDependency()) self.by_dir.get(held.source_dir) orelse .none else .none,
            };
            errdefer facts.deinit(self.gpa);
            facts.name = try self.gpa.dupe(u8, held.name);
            facts.dir = try self.gpa.dupe(u8, held.source_dir);
            facts.dependencies = try self.gpa.dupe(RootId, held.dependencies.items);
            facts.manifest_dir = try self.gpa.dupe(u8, held.manifest_dir);
            facts.native = try strings.dupe(self.gpa, held.native);
            facts.headers = try strings.dupe(self.gpa, held.headers);
            out[i] = facts;
            made += 1;
        }
        return out;
    }

    /// Reports at the path an import names, which is what a reader edits.
    fn report(
        self: *Loader,
        d: DeclId,
        label: []const u8,
        comptime fmt: []const u8,
        args: anytype,
    ) std.mem.Allocator.Error!void {
        const ast = self.trees.view();
        try self.sink.addErrorFmt(
            .m_import,
            ast.fileOfDecl(d),
            ast.rangeSpan(ast.declPath(d)),
            label,
            fmt,
            args,
        );
    }
};

test "copied memory sources release partial acquisition on allocation failure" {
    for (0..2) |fail_index| {
        var metadata = std.heap.ArenaAllocator.init(testing.allocator);
        defer metadata.deinit();
        const a = metadata.allocator();
        var storage = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = fail_index });
        var table: FileTable = .empty;
        var sink = Sink.init(a);
        var interner: Interner = .empty;
        try testing.expectError(error.OutOfMemory, loadFromMemory(a, &table, &sink, &interner, "app", &.{
            .{ .path = "app/main.lin", .text = "fn main() -> UInt8 { 0 }" },
        }, .program, false, .{ .copy = storage.allocator() }));
        try testing.expect(storage.has_induced_failure);
        try testing.expectEqual(storage.allocated_bytes, storage.freed_bytes);
        try testing.expectEqual(@as(usize, 0), table.count());
    }
}

test "borrowed memory sources retain the caller's buffers" {
    const input: InMemoryFile = .{ .path = "app/main.lin", .text = "fn main() -> UInt8 { 0 }" };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(a);
    var interner: Interner = .empty;
    const program = try loadFromMemory(a, &table, &sink, &interner, "app", &.{input}, .program, false, .borrow);
    const source = table.get(program.modules[0].files[0]);
    try testing.expect(source.path.ptr == input.path.ptr);
    try testing.expect(source.text.ptr == input.text.ptr);
}

test "the program's root is module zero, whatever else was loaded" {
    // The library is loaded after the program, and the order is the whole
    // reason: module zero is the root, and a program that read nothing would
    // otherwise leave that index to the library -- so every later question
    // about "the root" would be answered about the standard library.
    //
    // Reaching a library module from inside the program's own walk means
    // loading one at a moment the bootstrap has not run. This is what that must
    // not disturb.
    const gpa = testing.allocator;

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    var table: FileTable = .empty;
    defer table.deinit(gpa);
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(gpa);

    var program = try loadFromMemory(gpa, &table, &sink, &interner, "main.lin", &.{
        .{ .path = "main.lin", .text = "fn main() -> UInt8 {\n    0\n}\n" },
    }, .program, true, .borrow);
    defer program.deinit(gpa);

    try testing.expect(!program.modules[0].library);
    try testing.expectEqual(program_mod.RootId.primary, program.modules[0].root);
    try testing.expect(program.prelude != .none);
    try testing.expect(program.get(program.prelude).library);
    const library_root = program.get(program.prelude).root;
    try testing.expect(library_root != .primary);
    for (program.modules) |module| {
        try testing.expectEqual(if (module.library) library_root else program_mod.RootId.primary, module.root);
    }
}

test "slow: buffered I/O loads only through an explicit import" {
    try slow_tests.skipUnlessRun();
    const gpa = testing.allocator;
    for ([_]bool{ false, true }) |explicit_io| {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        var table: FileTable = .empty;
        defer table.deinit(gpa);
        var sink = Sink.init(arena.allocator());
        var interner: Interner = .empty;
        defer interner.deinit(gpa);
        const source = if (explicit_io)
            "import std.io\nfn main() -> UInt8 { 0 }\n"
        else
            "fn main() -> UInt8 { 0 }\n";
        var program = try loadFromMemory(gpa, &table, &sink, &interner, "main.lin", &.{
            .{ .path = "main.lin", .text = source },
        }, .program, true, .borrow);
        defer program.deinit(gpa);
        var core = false;
        var buffered = false;
        var json = false;
        for (program.modules) |module| {
            if (!module.library) continue;
            core = core or std.mem.eql(u8, module.dir, "std/io/core");
            buffered = buffered or std.mem.eql(u8, module.dir, "std/io");
            json = json or std.mem.eql(u8, module.dir, "std/json");
        }
        try testing.expect(core);
        try testing.expectEqual(explicit_io, buffered);
        try testing.expect(!json);
    }
}

test "the loader retains canonical routes through a same-root import ring" {
    const gpa = testing.allocator;

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    var table: FileTable = .empty;
    defer table.deinit(gpa);
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(gpa);

    var program = try loadFromMemory(gpa, &table, &sink, &interner, "app", &.{
        .{ .path = "app/main.lin", .text = "import a\nimport b\n" },
        .{ .path = "app/a/a.lin", .text = "import b\n" },
        .{ .path = "app/b/b.lin", .text = "import a\n" },
    }, .program, false, .borrow);
    defer program.deinit(gpa);

    try testing.expectEqual(@as(usize, 3), program.modules.len);
    try testing.expectEqual(ModuleId.from(2), program.get(.from(1)).imports[0].module);
    try testing.expectEqual(ModuleId.from(1), program.get(.from(2)).imports[0].module);
    try testing.expectEqualStrings("b", program.importRoute(.from(1), .from(2)).?.syntax);
    try testing.expectEqualStrings("a", program.importRoute(.from(2), .from(1)).?.syntax);
}

test "one file is spelled one way" {
    const gpa = testing.allocator;
    for ([_]struct { written: []const u8, canonically: []const u8 }{
        .{ .written = "p/.", .canonically = "p" },
        .{ .written = "/p/./main.lin", .canonically = "/p/main.lin" },
        .{ .written = "p/src/", .canonically = "p/src" },
        .{ .written = "p//src", .canonically = "p/src" },
        .{ .written = ".", .canonically = "." },
        .{ .written = "./", .canonically = "." },
        .{ .written = "/", .canonically = "/" },
        .{ .written = "", .canonically = "" },
        // Where a `..` leads is the filesystem's answer, not a spelling.
        .{ .written = "p/../q", .canonically = "p/../q" },
    }) |c| {
        const got = try canonical(gpa, c.written);
        defer gpa.free(got);
        try testing.expectEqualStrings(c.canonically, got);
    }
}

test "a file named on the command line is the program, and a file an editor opened is not" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linea.json", .data = "{\"source\": \"src\"}" });
    try tmp.dir.createDirPath(testing.io, "src");
    try tmp.dir.createDirPath(testing.io, "scratch");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "src/main.lin", .data = "fn main() -> UInt8 { 7 }\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "scratch/spare.lin", .data = "fn main() -> UInt8 { 42 }\n" });

    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);
    const spare = try std.fs.path.join(gpa, &.{ root, "scratch/spare.lin" });
    defer gpa.free(spare);

    const named = try entryOf(gpa, testing.io, spare, .as_named, "");
    defer gpa.free(named);
    try testing.expectEqualStrings(spare, named);

    const inside = try std.fs.path.join(gpa, &.{ root, "src/main.lin" });
    defer gpa.free(inside);
    const opened = try entryOf(gpa, testing.io, inside, .its_program, root);
    defer gpa.free(opened);
    const source_root = try std.fs.path.join(gpa, &.{ root, "src" });
    defer gpa.free(source_root);
    try testing.expectEqualStrings(source_root, opened);
}

test "a file a program's source root does not hold is a program on its own" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linea.json", .data = "{\"source\": \"src\"}" });
    try tmp.dir.createDirPath(testing.io, "src");
    try tmp.dir.createDirPath(testing.io, "scratch");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "src/main.lin", .data = "fn main() -> UInt8 { 7 }\n" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "scratch/spare.lin", .data = "fn main() -> UInt8 { 42 }\n" });

    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);
    const spare = try std.fs.path.join(gpa, &.{ root, "scratch/spare.lin" });
    defer gpa.free(spare);

    // The manifest marks the directory above it, and the source root it names
    // does not reach here. A file no program holds is a program on its own,
    // which is what a file under no manifest at all already resolves to.
    const opened = try entryOf(gpa, testing.io, spare, .its_program, root);
    defer gpa.free(opened);
    try testing.expectEqualStrings(spare, opened);
}

test "a manifest outside the workspace is not the opened file's program" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "ws");
    try tmp.dir.createDirPath(testing.io, "elsewhere");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "elsewhere/linea.json", .data = "{}" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "elsewhere/main.lin", .data = "fn main() -> UInt8 { 0 }\n" });

    const tmp_root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(tmp_root);
    const workspace = try std.fs.path.join(gpa, &.{ tmp_root, "ws" });
    defer gpa.free(workspace);
    const opened = try std.fs.path.join(gpa, &.{ tmp_root, "elsewhere/main.lin" });
    defer gpa.free(opened);

    // The file sits beside a manifest, and neither is under the workspace the
    // client opened. Nothing inside the workspace marks it, so the file is a
    // program on its own.
    const entry = try entryOf(gpa, testing.io, opened, .its_program, workspace);
    defer gpa.free(entry);
    try testing.expectEqualStrings(opened, entry);
}

test "a manifest's source key narrows the files a root reaches" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(testing.io, "src");
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linea.json", .data = "{\"source\": \"./src/\"}" });

    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);
    const found = try rootOf(gpa, testing.io, root, .as_named, "");
    defer found.deinit(gpa);
    const expected = try std.fmt.allocPrint(gpa, "{s}/src", .{root});
    defer gpa.free(expected);
    try testing.expectEqualStrings(expected, found.entry);
    try testing.expectEqualStrings("{\"source\": \"./src/\"}", found.manifest_text.?);
}

test "a source root written as this directory names the files the walk found" {
    const gpa = testing.allocator;

    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "linea.json", .data = "{\"source\": \".\"}" });
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "main.lin", .data = "fn main() -> UInt8 { 0 }\n" });

    const root = try std.fmt.allocPrint(gpa, ".zig-cache/tmp/{s}", .{tmp.sub_path});
    defer gpa.free(root);
    const opened = try std.fs.path.join(gpa, &.{ root, "main.lin" });
    defer gpa.free(opened);

    const entry = try entryOf(gpa, testing.io, opened, .its_program, root);
    defer gpa.free(entry);

    const paths = try pathsOfModule(gpa, testing.io, dirOfEntry(entry));
    defer {
        for (paths) |p| gpa.free(p);
        gpa.free(paths);
    }

    try testing.expectEqual(@as(usize, 1), paths.len);
    try testing.expectEqualStrings(opened, paths[0]);
}

test "a program in a directory called std does not displace the library" {
    // Imports resolve `std` to the library even when the program entry lives
    // in a directory with that name. Separate roots prevent program files
    // from satisfying a standard-library import.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "std", &.{
        .{ .path = "std/main.lin", .text = "fn main() -> UInt8 { 1 }" },
    }, .program, true, .borrow);
    defer p.deinit(testing.allocator);

    // The program and prelude share a directory spelling, but belong to
    // different roots. Library modules are loaded through imports, so unrelated
    // library directories need not appear in this program's module graph.
    try testing.expect(p.prelude != .none);
    const prelude = p.get(p.prelude);
    try testing.expect(prelude.library);
    try testing.expect(prelude.root != .primary);
    try testing.expectEqualStrings(standard_dependency, prelude.dir);

    // The entry point remains in the program root even though its directory
    // has the reserved library spelling.
    try testing.expect(!p.modules[0].library);
    try testing.expectEqual(program_mod.RootId.primary, p.modules[0].root);
    try testing.expectEqualStrings(standard_dependency, p.modules[0].dir);
    try testing.expectEqualStrings("std/main.lin", table.get(p.modules[0].files[0]).path);
}

test "an entry holding no source is still the root module" {
    // The library is loaded last so the program keeps index zero, and every
    // pass asks the program what it declares by asking index zero. An entry
    // that read nothing produced no module at all, so the library took the
    // index -- and the missing `main` was then reported against library
    // source, at a token the programmer has no way to change.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "app", &.{}, .program, true, .borrow);
    defer p.deinit(testing.allocator);

    try testing.expect(!p.root().library);
    try testing.expectEqualStrings("app", p.root().dir);
    try testing.expectEqual(@as(usize, 1), p.root().files.len);
    try testing.expectEqualStrings("app", table.get(p.root().files[0]).path);
}

test "a file entry is a one-file root module" {
    // Not an optimisation. tests/enums/ holds ~100 unrelated programs in one
    // directory, and a directory-only rule makes them one module declaring a
    // hundred `main`s.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "case.lin", &.{
        .{ .path = "case.lin", .text = "fn main() -> UInt8 { 1 }" },
        .{ .path = "other.lin", .text = "fn main() -> UInt8 { 2 }" },
    }, .program, false, .borrow);
    defer p.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 1), p.modules.len);
    try testing.expectEqual(@as(usize, 1), p.root().files.len);
    try testing.expectEqualStrings("case.lin", table.get(p.root().files[0]).path);
}

test "a directory entry takes every .lin file in it, and nothing else" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "app", &.{
        .{ .path = "app/main.lin", .text = "fn main() -> UInt8 { helper() }" },
        .{ .path = "app/helper.lin", .text = "fn helper() -> UInt8 { 3 }" },
        .{ .path = "app/notes.txt", .text = "ignored" },
    }, .program, false, .borrow);
    defer p.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 1), p.modules.len);
    try testing.expectEqual(@as(usize, 2), p.root().files.len);
    try testing.expectEqualStrings("app", p.root().name);
}

test "a subdirectory is a different module, not part of this one" {
    // `app/key/` is module `key`. Were it swept into `app`, sealing would have
    // nothing to seal: the two would share one namespace.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "app", &.{
        .{ .path = "app/main.lin", .text = "fn main() -> UInt8 { 1 }" },
        .{ .path = "app/key/key.lin", .text = "fn mint() -> UInt8 { 2 }" },
    }, .program, false, .borrow);
    defer p.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 1), p.root().files.len);
    try testing.expectEqualStrings("app/main.lin", table.get(p.root().files[0]).path);
}

test "files are ordered by name, not by the order they were found" {
    // A module's files have no order. Numbering them by discovery would let a
    // filesystem's listing decide which duplicate declaration is reported
    // first, and that is not the filesystem's decision to make.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "app", &.{
        .{ .path = "app/z.lin", .text = "fn z() -> UInt8 { 1 }" },
        .{ .path = "app/a.lin", .text = "fn a() -> UInt8 { 2 }" },
    }, .program, false, .borrow);
    defer p.deinit(testing.allocator);

    try testing.expectEqualStrings("app/a.lin", table.get(p.root().files[0]).path);
    try testing.expectEqualStrings("app/z.lin", table.get(p.root().files[1]).path);
}

test "a bare filename entry has an empty directory and still loads" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var p = try loadFromMemory(testing.allocator, &table, &sink, &interner, "t.lin", &.{
        .{ .path = "t.lin", .text = "fn main() -> UInt8 { 1 }" },
    }, .program, false, .borrow);
    defer p.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 1), p.root().files.len);
    try testing.expectEqualStrings("", p.root().dir);
}

test "the last element of a path is the module's name" {
    try testing.expectEqualStrings("hash", nameOf("app/util/hash"));
    try testing.expectEqualStrings("app", nameOf("app"));
    try testing.expectEqualStrings("", nameOf(""));
}

/// What the semantic passes settled about a program.
pub const Semantics = struct {
    expanded: ExpandedProgram,
    res: Resolution,
    typing: Typing,
    /// Ordered disposals that ownership permits at each exit.
    disposals: DisposalPlan,
    type_arena: ?std.heap.ArenaAllocator = null,
    reused_library: bool = false,

    /// Reverse of the order they were produced in, because a later pass may
    /// hold what an earlier one allocated.
    pub fn deinit(self: *Semantics, gpa: std.mem.Allocator) void {
        self.disposals.deinit(gpa);
        if (self.type_arena) |*arena| arena.deinit() else self.typing.deinit(gpa);
        self.res.deinit(gpa);
        self.expanded.deinit(gpa);
    }
};

/// Resolves, type-checks and ownership-checks a loaded program.
///
/// The order is a rule rather than a convenience -- ownership reads what the
/// checker settled -- and so is the one step that has no condition on it.
/// Ownership runs whether or not the checker was happy: a place whose type is
/// poison adds no settlement obligation, avoiding ownership cascades. A
/// program with an unrelated mistake would otherwise never be
/// told about the leak in it.
///
/// One routine, because the command line and the conformance suite compile the
/// same program and a second statement of the order is a second answer. A pass
/// one of them ran and the other did not is a rule the suite cannot see, and
/// the condition on ownership is exactly the kind of detail a second copy
/// keeps and then loses.
///
/// Retained semantic tables use `gpa`. Ownership's temporary graph and flow
/// buffers use a pass-scoped arena backed by `scratch`, so they cannot strand
/// storage in a longer-lived semantic arena. A caller with one compilation
/// lifetime may supply the same allocator for both.
pub fn checkProgram(
    gpa: std.mem.Allocator,
    scratch: std.mem.Allocator,
    program: *const Program,
    source_interner: *const Interner,
    sink: *Sink,
    purpose: Purpose,
) !Semantics {
    return checkProgramInternal(gpa, scratch, program, source_interner, sink, purpose, null, false);
}

fn checkProgramInternal(
    gpa: std.mem.Allocator,
    scratch: std.mem.Allocator,
    program: *const Program,
    source_interner: *const Interner,
    sink: *Sink,
    purpose: Purpose,
    library_prefix: ?*const CheckedLibrary,
    prepare_completions: bool,
) !Semantics {
    const retained = if (library_prefix) |prefix|
        if (try prefix.resolved.canResume(gpa, program, source_interner)) prefix else null
    else
        null;
    const z_resolve = tracy.beginZone(@src(), "resolve");
    const resolved = if (retained) |prefix|
        try @import("../sema/resolve.zig").resolveWithPrefix(gpa, program, source_interner, sink, purpose, &prefix.resolved)
    else
        try resolve(gpa, program, source_interner, sink, purpose);
    z_resolve.end();
    var expanded = resolved.expanded;
    errdefer expanded.deinit(gpa);
    var res = resolved.resolution;
    errdefer res.deinit(gpa);
    try expanded.collapseGeneratedDiagnostics(sink);
    // The one [S-Entry] resolution reported for several `main`s is the whole
    // report: what the later passes would say depends on which `main` and
    // which duplicate each name reached.
    var unread = Sink.init(sink.arena);
    const passes_sink = if (res.several_entry_points) &unread else sink;

    const z_typecheck = tracy.beginZone(@src(), "typecheck");
    const relocation_mod = @import("../syntax/relocation.zig");
    const relocation: ?relocation_mod.Relocation = if (retained) |prefix| .{
        .source = relocation_mod.Mark.of(&prefix.sources.program.ast),
        .destination = relocation_mod.Mark.of(&program.ast),
    } else null;
    var type_arena: ?std.heap.ArenaAllocator = null;
    var typing = if (retained) |prefix| blk: {
        const continued = try @import("../sema/typecheck.zig").typecheckWithPrefix(gpa, &expanded, &res, passes_sink, &prefix.checked, relocation.?, prepare_completions);
        type_arena = continued.arena;
        break :blk continued.typing;
    } else if (prepare_completions)
        try @import("../sema/typecheck.zig").typecheckForEditor(gpa, &expanded, &res, passes_sink)
    else
        try typecheck(gpa, &expanded, &res, passes_sink);
    z_typecheck.end();
    errdefer if (type_arena) |*arena| arena.deinit() else typing.deinit(gpa);
    try expanded.collapseGeneratedDiagnostics(sink);

    const z_ownership = tracy.beginZone(@src(), "ownership");
    var disposals = blk: {
        var temporary = std.heap.ArenaAllocator.init(scratch);
        defer temporary.deinit();
        if (retained) |prefix| {
            const temp = temporary.allocator();
            var declarations: std.AutoHashMapUnmanaged(DeclId, void) = .empty;
            for (0..prefix.resolved.result.expanded.ast.declCount()) |i| {
                try declarations.put(temp, relocation.?.id(DeclId, DeclId.at(@intCast(i))), {});
            }
            const expressions = try temp.alloc(node.ExprId, prefix.resolved.result.expanded.ast.exprCount());
            for (expressions, 0..) |*expression, i| expression.* = relocation.?.id(node.ExprId, node.ExprId.at(@intCast(i)));
            break :blk try @import("../ownership/check.zig").checkWithRetained(gpa, temp, &expanded, &res, &typing, passes_sink, .{
                .declarations = &declarations,
                .disposals = &prefix.disposals,
                .expressions = expressions,
                .relocation = relocation.?,
            });
        }
        break :blk try checkOwnership(gpa, temporary.allocator(), &expanded, &res, &typing, passes_sink);
    };
    z_ownership.end();
    errdefer disposals.deinit(gpa);
    try expanded.collapseGeneratedDiagnostics(sink);

    return .{ .expanded = expanded, .res = res, .typing = typing, .disposals = disposals, .type_arena = type_arena, .reused_library = retained != null };
}

/// Everything `linea check` reports about a loaded program: the passes
/// `checkProgram` runs, then the rules only instance discovery settles.
///
/// The one entry point for asking whether a program checks, so the command
/// line and anything that edits a program and asks again -- a help's fix
/// applied, a rename, a mutation -- are judged by the same passes. A copy
/// that stopped at ownership would accept an edit `check` refuses.
pub fn checkWhole(
    gpa: std.mem.Allocator,
    scratch: std.mem.Allocator,
    program: *const Program,
    source_interner: *const Interner,
    sink: *Sink,
    purpose: Purpose,
) !Semantics {
    return checkWholeInternal(gpa, scratch, program, source_interner, sink, purpose, null);
}

fn checkWholeInternal(
    gpa: std.mem.Allocator,
    scratch: std.mem.Allocator,
    program: *const Program,
    source_interner: *const Interner,
    sink: *Sink,
    purpose: Purpose,
    resumed_from: ?*const CheckedLibrary,
) !Semantics {
    var semantics = try checkProgramInternal(gpa, scratch, program, source_interner, sink, purpose, resumed_from, false);
    errdefer semantics.deinit(gpa);
    try checkInstantiations(gpa, &semantics, sink);
    return semantics;
}

/// The rules only instance discovery can settle, reported.
///
/// A body is checked once in terms of its parameters and discovered once per
/// instantiation, so a rule about a concrete instance -- how wide one is, how
/// deep the chain that produced it went -- has nothing to fire against until
/// discovery has run. Reporting without retaining generated code is still
/// reporting: a file that checks clean has to be a file that builds.
///
/// Only where the passes above were happy, because discovery walks a
/// program they approved and a tree they rejected has instantiations nobody
/// settled.
///
/// One routine, because a command line and an editor asking what is wrong
/// with a program is one question. A copy that stopped at the checker is
/// exactly what left the editor showing a clean file for a program that does
/// not compile.
///
pub fn checkInstantiations(
    gpa: std.mem.Allocator,
    semantics: *const Semantics,
    sink: *Sink,
) !void {
    if (sink.hasErrors()) return;
    var instances = try instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, sink, .program);
    defer instances.deinit();
    try semantics.expanded.collapseGeneratedDiagnostics(sink);
}

/// What a test asserts against, so a case reads as its claim rather than as
/// the pipeline that produced it.
pub const Checked = struct {
    errors: u32,
    /// `.s_entry` when there were none, so a test never reads a null.
    first_code: Code,
    /// Every rule that fired, so a test can say which one it is about rather
    /// than which one happened to be reported first.
    seen: std.EnumSet(Code),
    /// How many modules the entry reached.
    modules: u32,
    /// How many of the diagnostics were about loading rather than about what
    /// the modules say. A test about the graph asserts on this: until a name
    /// can be reached through an import, every import is also unused.
    import_errors: u32,

    pub fn has(self: Checked, code: Code) bool {
        return self.seen.contains(code);
    }
};

/// Loads, parses, resolves and type-checks files held in memory.
///
/// The entry is the directory of `files[0]`, so a case is its files and
/// nothing else; a single file with no `/` in its path is its own module.
pub fn checkModules(gpa: std.mem.Allocator, files: []const InMemoryFile) !Checked {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    var table: FileTable = .empty;
    defer table.deinit(gpa);

    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(gpa);

    var program = try loadFromMemory(gpa, &table, &sink, &interner, dirOf(files[0].path), files, .program, false, .borrow);
    defer program.deinit(gpa);

    // The passes allocate diagnostic text the sink then holds, so they are
    // given the arena the sink was built on rather than the allocator whose
    // leaks this test is watching.
    const scratch = arena.allocator();
    var settled = try checkProgram(scratch, gpa, &program, &interner, &sink, .program);
    defer settled.deinit(scratch);

    var import_errors: u32 = 0;
    var seen: std.EnumSet(Code) = .initEmpty();
    for (sink.items()) |d| {
        if (d.code) |c| seen.insert(c);
        if (d.code == .m_import) import_errors += 1;
    }

    return .{
        .errors = @intCast(sink.items().len),
        .first_code = if (sink.items().len == 0) .s_entry else sink.items()[0].code.?,
        .seen = seen,
        .modules = @intCast(program.modules.len),
        .import_errors = import_errors,
    };
}

test "files in one module see each other with no import" {
    // The whole claim of directory granularity. If this fails the resolver is
    // still per-file, and a module is a directory in name only.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "fn main() -> UInt8 { helper() }" },
        .{ .path = "app/helper.lin", .text = "fn helper() -> UInt8 { 3 }" },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a name declared twice in one module is duplicate, across files" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/a.lin", .text = "fn open() -> UInt8 { 1 }\nfn main() -> UInt8 { open() }" },
        .{ .path = "app/b.lin", .text = "fn open() -> UInt8 { 2 }" },
    });
    try testing.expectEqual(@as(u32, 1), got.errors);
    try testing.expectEqual(Code.n_duplicate, got.first_code);
}

test "one `main` across the module is enough, and two is too many" {
    const one = try checkModules(testing.allocator, &.{
        .{ .path = "app/a.lin", .text = "fn helper() -> UInt8 { 1 }" },
        .{ .path = "app/b.lin", .text = "fn main() -> UInt8 { helper() }" },
    });
    try testing.expectEqual(@as(u32, 0), one.errors);

    const two = try checkModules(testing.allocator, &.{
        .{ .path = "app/a.lin", .text = "fn main() -> UInt8 { 1 }" },
        .{ .path = "app/b.lin", .text = "fn main() -> UInt8 { 2 }" },
    });
    // Two `main`s in one module are two programs in one directory: one
    // [S-Entry], and no [N-Duplicate] for the name they share.
    try testing.expectEqual(@as(u32, 1), two.errors);
    try testing.expectEqual(Code.s_entry, two.first_code);
}

test "a diagnostic in the second file names the second file" {
    // The failure this exists for: ids run across a module's files, so a
    // second file's spans are offsets into a stream but not into the first
    // file's text. A label that kept the module's first file renders a caret
    // at a plausible position in the wrong source.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var program = try loadFromMemory(testing.allocator, &table, &sink, &interner, "app", &.{
        .{ .path = "app/a.lin", .text = "fn main() -> UInt8 { helper() }" },
        .{ .path = "app/b.lin", .text = "fn helper() -> UInt8 { nope }" },
    }, .program, false, .borrow);
    defer program.deinit(testing.allocator);

    var resolved = try resolve(testing.allocator, &program, &interner, &sink, .program);
    defer resolved.resolution.deinit(testing.allocator);
    defer resolved.expanded.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 1), sink.items().len);
    const label = sink.items()[0].primaryLabel().?;
    try testing.expectEqualStrings("app/b.lin", table.get(label.file).path);
    try testing.expectEqualStrings("nope", label.span.slice(table.get(label.file).text));
}

test "a module's tree reproduces each file's text from its own spans" {
    // The lossless property, which a module has to keep per file: spans are
    // offsets into the file that produced them, never into the concatenation.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    var table: FileTable = .empty;
    defer table.deinit(testing.allocator);

    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(testing.allocator);

    var program = try loadFromMemory(testing.allocator, &table, &sink, &interner, "app", &.{
        .{ .path = "app/a.lin", .text = "fn main() -> UInt8 { alpha() }" },
        .{ .path = "app/b.lin", .text = "fn alpha() -> UInt8 { 7 }" },
    }, .program, false, .borrow);
    defer program.deinit(testing.allocator);

    const ast = &program.ast;
    try testing.expectEqual(@as(usize, 2), ast.parts.len);
    for (0..ast.declCount()) |i| {
        const d = @import("../syntax/node.zig").DeclId.at(@intCast(i));
        const text = table.get(ast.fileOfDecl(d)).text;
        try testing.expect(std.mem.startsWith(u8, ast.declSpan(d).slice(text), "fn "));
    }
}

test "a dotted path names directories, not a namespace" {
    // Readers from Java or C# expect `util.hash` to be inside a package
    // `util`. It is not: `util` is not an enclosing anything, is not bound,
    // and is not loaded at all.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import util.hash;\nfn main() -> UInt8 { 1 }" },
        .{ .path = "app/util/hash/h.lin", .text = "fn d() -> UInt8 { 4 }" },
        .{ .path = "app/util/u.lin", .text = "fn other() -> UInt8 { 5 }" },
    });
    // The root and `util/hash`. `util` itself is never reached.
    try testing.expectEqual(@as(u32, 2), got.modules);
}

test "an import is relative to the source root" {
    // `app/a/a.lin` says `import b;` and gets `app/b/`, whichever module wrote
    // the route.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { 1 }" },
        .{ .path = "app/a/a.lin", .text = "import b;\nfn f() -> UInt8 { 1 }" },
        .{ .path = "app/a/b/b.lin", .text = "fn g() -> UInt8 { 6 }" },
        .{ .path = "app/b/wrong.lin", .text = "fn g() -> UInt8 { 9 }" },
    });
    try testing.expectEqual(@as(u32, 3), got.modules);
}

test "declarations of one extern symbol agree on its signature" {
    // Each module is outside the library, so every case also reports
    // [M-Extern]; the agreement rule is checked beside it. The symbol is
    // outside the runtime's `linea_` namespace, whose declarations answer to
    // the runtime's own signatures instead ([T-ExternRuntime]).
    const cases = [_]struct { other: []const u8, agrees: bool, refused: ?Code = null }{
        .{ .other = "extern fn close_descriptor(fd: Int32) -> Int64", .agrees = true },
        .{ .other = "extern fn close_descriptor(descriptor: Int32) -> Int64", .agrees = true },
        .{ .other = "extern fn close_descriptor(fd: Int64) -> Int64", .agrees = false },
        .{ .other = "extern fn close_descriptor(fd: Int32) -> Int32", .agrees = false },
        .{ .other = "extern fn close_descriptor(sink fd: Int32) -> Int64", .agrees = false },
        .{ .other = "extern fn close_descriptor(fd: Int32, flags: Int32) -> Int64", .agrees = false },
        // A signature that was already refused is not compared as well.
        .{ .other = "extern fn close_descriptor(fd: Missing) -> Int64", .agrees = true, .refused = .n_undefined },
        .{ .other = "extern fn close_descriptor(fd: Int32) -> Missing", .agrees = true, .refused = .n_undefined },
    };
    for (cases) |case| {
        const got = try checkModules(testing.allocator, &.{
            .{ .path = "app/main.lin", .text = "import a;\nimport b;\nfn main() -> UInt8 { UInt8(a.close() + b.close()) }" },
            .{ .path = "app/a/a.lin", .text = "extern fn close_descriptor(fd: Int32) -> Int64\npub fn close() -> Int64 { close_descriptor(3) }" },
            .{ .path = "app/b/b.lin", .text = case.other },
            .{ .path = "app/b/close.lin", .text = "pub fn close() -> Int64 { 0 }" },
        });
        try testing.expect(got.has(.m_extern));
        if (case.refused) |code| try testing.expect(got.has(code));
        try testing.expectEqual(!case.agrees, got.has(.t_extern_agreement));
    }
}

test "a root-relative import ring reuses loaded modules" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.f() }" },
        .{ .path = "app/a/a.lin", .text = "import b;\npub fn f() -> UInt8 { b.g() }\npub fn zero() -> UInt8 { 7 }" },
        .{ .path = "app/b/b.lin", .text = "import a;\npub fn g() -> UInt8 { a.zero() }" },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(u32, 3), got.modules);
}

test "a generated implementation preserves a qualified derive bound" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text =
        \\import protocol as p
        \\@derive(p.Mark)
        \\struct Box[T] { value: T }
        \\fn main() -> UInt8 { let _box: Box[UInt8] = .{ value = 1 }; 0 }
        },
        .{ .path = "app/protocol/protocol.lin", .text =
        \\pub trait Mark {}
        \\template impl Mark {}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "grouped generated implementations import every qualified bound module" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text =
        \\import first
        \\import second
        \\import protocol as p
        \\import formatting as f
        \\@derive(p.Render, f.Inspect where T: first.Mark + second.Tag)
        \\struct Box[T] { value: T }
        \\struct Value {}
        \\impl first.Mark for Value {}
        \\impl second.Tag for Value {}
        \\fn main() -> UInt8 { let _box: Box[Value] = .{ value = .{} }; 0 }
        },
        .{ .path = "app/first/first.lin", .text = "pub trait Mark {}\n" },
        .{ .path = "app/second/second.lin", .text = "pub trait Tag {}\n" },
        .{ .path = "app/protocol/protocol.lin", .text =
        \\pub trait Render {}
        \\template impl Render {}
        },
        .{ .path = "app/formatting/formatting.lin", .text =
        \\pub trait Inspect {}
        \\template impl Inspect {}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a generated generic member resolves a projected bound type" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text =
        \\import protocol
        \\@derive(protocol.Render)
        \\struct Mark {}
        \\fn main() -> UInt8 { let _mark: Mark = .{}; 0 }
        },
        .{ .path = "app/protocol/protocol.lin", .text =
        \\pub trait Sink { type Error }
        \\pub trait Render {
        \\    fn render[W: Sink](self: Self, sink value: W.Error) -> W.Error where carries(value)
        \\}
        \\template impl Render {
        \\    fn render[W: Sink](_self: Self, sink value: W.Error) -> W.Error where carries(value) { value }
        \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "an erased generated parameter is deliberately unused" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text =
        \\import protocol
        \\@derive(protocol.Render)
        \\enum Empty {}
        \\fn main() -> UInt8 { 0 }
        },
        .{ .path = "app/protocol/protocol.lin", .text =
        \\pub trait Render {
        \\    fn render(self: Self, value: UInt8) -> UInt8
        \\}
        \\template impl Render {
        \\    fn render(self: Self, value: UInt8) -> UInt8 {
        \\        match read self {
        \\            reflect.case => value,
        \\        }
        \\    }
        \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "one directory is one module, whichever route reaches it" {
    // `app/a/b` is named directly and through `a`. Loading it twice would give
    // one directory two module ids, and a name declared in it would collide
    // with itself.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a.b;\nimport a;\nfn main() -> UInt8 { b.g() + a.f() }" },
        .{ .path = "app/a/a.lin", .text = "import a.b;\npub fn f() -> UInt8 { b.g() }" },
        .{ .path = "app/a/b/b.lin", .text = "pub fn g() -> UInt8 { 7 }" },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(u32, 3), got.modules);
}

test "two modules importing one root-relative route reach one module" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import b;\nimport c;\nfn main() -> UInt8 { 1 }" },
        .{ .path = "app/b/b.lin", .text = "import d;\nfn f() -> UInt8 { 1 }" },
        .{ .path = "app/c/c.lin", .text = "import d;\nfn g() -> UInt8 { 1 }" },
        .{ .path = "app/d/d.lin", .text = "fn h() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(@as(u32, 0), got.import_errors);
    try testing.expectEqual(@as(u32, 4), got.modules);
}

test "`std` is reserved, and a local directory of that name says so" {
    // Otherwise what `std` means would depend on whether a directory of that
    // name happens to sit beside the importing module, which is a question a
    // reader cannot answer from the import.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import std;\nfn main() -> UInt8 { 1 }" },
        .{ .path = "app/std/s.lin", .text = "fn f() -> UInt8 { 8 }" },
    });
    try testing.expectEqual(Code.m_import, got.first_code);
}

test "an import of nothing is reported at the path" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import missing;\nfn main() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(Code.m_import, got.first_code);
    try testing.expectEqual(@as(u32, 1), got.modules);
}

test "a directory holding no .lin file is not a module" {
    // The directory exists in the listing, and holds nothing the compiler can
    // read. That is the same failure as naming a directory that is not there.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import notes;\nfn main() -> UInt8 { 1 }" },
        .{ .path = "app/notes/readme.txt", .text = "not a module" },
    });
    try testing.expectEqual(Code.m_import, got.first_code);
}

test "a name crosses a module boundary only through an import" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.open() }" },
        .{ .path = "app/a/a.lin", .text = "pub fn open() -> UInt8 { 5 }" },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a private declaration cannot be named from another module" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.hidden() }" },
        .{ .path = "app/a/a.lin", .text = "fn hidden() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(Code.m_vis, got.first_code);
}

test "a module name is resolvable, not evaluable" {
    // A module is a scope, not a value. There is no `type` and no compile-time
    // evaluation, so there is nothing for `let m = a;` to mean -- and the
    // qualifier position is the only place the name is visible at all.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { let m = a; a.f() }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(Code.n_undefined, got.first_code);
}

test "an exported declaration is used by being reachable" {
    // Without the exemption, `pub` would make exporting something a mistake
    // wherever the exporting module does not also use it.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.f() }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 }\npub fn unreferenced() -> UInt8 { 2 }" },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a private declaration is still checked for use" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.f() }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 }\nfn dead() -> UInt8 { 2 }" },
    });
    try testing.expectEqual(@as(u32, 1), got.errors);
    try testing.expectEqual(Code.n_unused, got.first_code);
}

test "an unused import is reported as an import" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { 1 }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(@as(u32, 1), got.errors);
    try testing.expectEqual(Code.m_unused, got.first_code);
}

test "two modules may declare the same name" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nimport b;\nfn main() -> UInt8 { a.open() + b.open() }" },
        .{ .path = "app/a/a.lin", .text = "pub fn open() -> UInt8 { 1 }" },
        .{ .path = "app/b/b.lin", .text = "pub fn open() -> UInt8 { 2 }" },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "two imports ending in the same element collide, and `as` resolves it" {
    const clash = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import util.hash;\nimport crypto.hash;\nfn main() -> UInt8 { hash.d() }" },
        .{ .path = "app/util/hash/a.lin", .text = "pub fn d() -> UInt8 { 1 }" },
        .{ .path = "app/crypto/hash/b.lin", .text = "pub fn d() -> UInt8 { 2 }" },
    });
    try testing.expectEqual(Code.n_duplicate, clash.first_code);

    const ok = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import util.hash;\nimport crypto.hash as ch;\nfn main() -> UInt8 { hash.d() + ch.d() }" },
        .{ .path = "app/util/hash/a.lin", .text = "pub fn d() -> UInt8 { 1 }" },
        .{ .path = "app/crypto/hash/b.lin", .text = "pub fn d() -> UInt8 { 2 }" },
    });
    try testing.expectEqual(@as(u32, 0), ok.errors);
}

test "a name the module does not declare is undefined, not private" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.missing() }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(Code.n_undefined, got.first_code);
}

test "a phase runs across every module before the next begins" {
    // The spec's phase ordering, and the only thing that tests it: a driver
    // that resolved and typed each module in turn would stop at the first
    // module's error, so the second module's would never appear. Both must.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.f() + true }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 + false }" },
    });
    try testing.expectEqual(@as(u32, 2), got.errors);
}

test "a name is resolved in every module before any module is typed" {
    // What the ordering buys: `main` is checked against `f`'s real signature,
    // so the mismatch is a type error rather than an undefined name.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import a;\nfn main() -> UInt8 { a.f(1) }" },
        .{ .path = "app/a/a.lin", .text = "pub fn f() -> UInt8 { 1 }" },
    });
    try testing.expectEqual(@as(u32, 1), got.errors);
    try testing.expectEqual(Code.t_arity, got.first_code);
}

/// A module whose type is sealed, and the two functions that are the only way
/// to get one or learn anything from one.
const vault_lin =
    \\@opaque enum Key { Forged(UInt8) }
    \\
    \\pub fn mint(id: UInt8) -> Key {
    \\    Key.Forged(id)
    \\}
    \\
    \\pub fn tag(k: Key) -> UInt8 {
    \\    match read k { Forged(n) => n }
    \\}
;

fn outsideVault(body: []const u8) !Checked {
    return checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = body },
        .{ .path = "app/vault/key.lin", .text = vault_lin },
    });
}

test "inside its own module a sealed type is an ordinary one" {
    // The seal is boundary-relative. If this fails, `opaque` has become
    // `no one may use this`, which is a different and useless feature.
    const got = try outsideVault("import vault;\nfn main() -> UInt8 { vault.tag(vault.mint(7)) }");
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a sealed variant cannot be named from context" {
    // The site an omission cannot close. `.Forged` resolves against the type
    // the parameter expects, not against a scope, so nothing was left out that
    // would have stopped it.
    const got = try outsideVault("import vault;\nfn main() -> UInt8 { vault.tag(.Forged(7)) }");
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

test "a sealed variant cannot be named through its type" {
    const got = try outsideVault("import vault;\nfn main() -> UInt8 { vault.tag(vault.Key.Forged(7)) }");
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

test "a sealed type cannot be matched" {
    const got = try outsideVault(
        "import vault;\nfn main() -> UInt8 { let k = vault.mint(7); match k { Forged(n) => n } }",
    );
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

test "a catch-all does not defeat the seal" {
    // The row that matters. `_` names no variant and so needs nothing from the
    // sealed type, which makes it the obvious exemption -- and the exemption
    // would defeat the whole point, since `match k { _ => 0 }` would be the
    // way to learn that `k` is a `k`. What is sealed is the scrutinee's type.
    const got = try outsideVault(
        "import vault;\nfn main() -> UInt8 { let k = vault.mint(7); match k { _ => 0 } }",
    );
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

const bank_lin =
    \\@opaque struct Account { id: UInt8, balance: UInt8 }
    \\
    \\pub fn open(id: UInt8) -> Account {
    \\    .{ id = id, balance = 0 }
    \\}
    \\
    \\pub fn total(a: Account) -> UInt8 {
    \\    a.balance
    \\}
;

fn outsideBank(body: []const u8) !Checked {
    return checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = body },
        .{ .path = "app/bank/b.lin", .text = bank_lin },
    });
}

test "a sealed struct cannot be built from a literal" {
    const got = try outsideBank(
        "import bank;\nfn main() -> UInt8 { bank.total(.{ id = 1, balance = 0 }) }",
    );
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

test "a sealed struct's field cannot be read" {
    const got = try outsideBank(
        "import bank;\nfn main() -> UInt8 { let a = bank.open(1); a.balance }",
    );
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

test "a sealed struct's field cannot be assigned" {
    const got = try outsideBank(
        "import bank;\nfn main() -> UInt8 { var a = bank.open(1); a.balance = 9; bank.total(a) }",
    );
    try testing.expectEqual(Code.m_opaque, got.first_code);
}

test "a bare type name does not reach across a module boundary" {
    // Types live in one tree with every other module's, so nothing but the
    // module's own range keeps `Account` from being nameable here.
    const got = try outsideBank(
        "import bank;\nfn open(id: Account) -> UInt8 { 1 }\nfn main() -> UInt8 { bank.total(bank.open(1)) }",
    );
    try testing.expect(got.errors > 0);
}

const account_with_open =
    \\struct Account { id: UInt8, balance: UInt8 }
    \\
    \\impl Account {
    \\    pub fn open(id: UInt8) -> Account {
    \\        .{ id = id, balance = 0 }
    \\    }
    \\}
    \\
    \\fn main() -> UInt8 {
    \\    Account.open(7).id
    \\}
;

test "a struct may declare a function beside its fields" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = account_with_open },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a declaration inside a type sees no instance" {
    // Namespace, not method. If `id` resolves here a receiver has been
    // invented, and every later feature has to say what it binds to.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8 }
        \\impl Account { pub fn bad() -> UInt8 { id } }
        \\fn main() -> UInt8 { Account.bad() }
        },
    });
    try testing.expectEqual(Code.n_undefined, got.first_code);
}

test "a member is not a name in the module that holds its type" {
    // Reached through the type or not at all. A member that leaked into the
    // module scope would collide with a function of the same name.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8 }
        \\impl Account { pub fn open(id: UInt8) -> Account { .{ id = id } } }
        \\fn open() -> UInt8 { 1 }
        \\fn main() -> UInt8 { Account.open(7).id + open() }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a private member does not cross a module boundary" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text = "import bank;\nfn main() -> UInt8 { bank.Account.secret() }" },
        .{ .path = "app/bank/b.lin", .text =
        \\pub struct Account { id: UInt8 }
        \\impl Account { fn secret() -> UInt8 { 1 } }
        },
    });
    try testing.expectEqual(Code.m_vis, got.first_code);
}

test "an unused private member is reported like any other declaration" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8 }
        \\impl Account { fn dead() -> UInt8 { 1 } }
        \\fn main() -> UInt8 { let a: Account = .{ id = 1 }; a.id }
        },
    });
    try testing.expectEqual(Code.n_unused, got.first_code);
}

test "a type's members are named once" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8 }
        \\impl Account {
        \\    pub fn open() -> UInt8 { 1 }
        \\    pub fn open() -> UInt8 { 2 }
        \\}
        \\fn main() -> UInt8 { Account.open() }
        },
    });
    try testing.expectEqual(Code.n_duplicate, got.first_code);
}

test "the order a module's files were found in cannot change the program" {
    // The claim directory granularity makes: a module's files have no order.
    // A loader that numbered them by discovery would pass every other test
    // here and fail this one, because a directory listing's order is the
    // filesystem's business and a program's meaning may not depend on it.
    const forward = try checkModules(testing.allocator, &.{
        .{ .path = "app/a.lin", .text = "fn helper() -> UInt8 { 3 }" },
        .{ .path = "app/b.lin", .text = "fn main() -> UInt8 { helper() }" },
    });
    const reversed = try checkModules(testing.allocator, &.{
        .{ .path = "app/b.lin", .text = "fn main() -> UInt8 { helper() }" },
        .{ .path = "app/a.lin", .text = "fn helper() -> UInt8 { 3 }" },
    });
    try testing.expectEqual(forward.errors, reversed.errors);
    try testing.expectEqual(forward.first_code, reversed.first_code);
    try testing.expectEqual(@as(u32, 0), forward.errors);
}

test "which file of a module reports a duplicate does not depend on the listing" {
    // The sharper form: a duplicate is reported at the second declaration, so
    // which one is second has to be decided by the sort and not by whoever
    // listed the directory.
    const forward = try checkModules(testing.allocator, &.{
        .{ .path = "app/a.lin", .text = "fn open() -> UInt8 { 1 }\nfn main() -> UInt8 { open() }" },
        .{ .path = "app/b.lin", .text = "fn open() -> UInt8 { 2 }" },
    });
    const reversed = try checkModules(testing.allocator, &.{
        .{ .path = "app/b.lin", .text = "fn open() -> UInt8 { 2 }" },
        .{ .path = "app/a.lin", .text = "fn open() -> UInt8 { 1 }\nfn main() -> UInt8 { open() }" },
    });
    try testing.expectEqual(forward.errors, reversed.errors);
    try testing.expectEqual(Code.n_duplicate, forward.first_code);
    try testing.expectEqual(Code.n_duplicate, reversed.first_code);
}

test "`@linear` declares a universe and rides on the type" {
    // The key is bound and then taken apart. Written as `tag(Key.Forged(3))`
    // it is a value no place names and only lent, which nothing can consume
    // afterwards -- a leak, and not what this test is about.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear enum Key { Forged(UInt8) }
        \\fn tag(k: Key) -> UInt8 { match read k { Forged(n) => n } }
        \\fn main() -> UInt8 {
        \\    let k = Key.Forged(3)
        \\    let t = tag(k)
        \\    match k { Forged(_n) => t }
        \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "an ordinary wrapper inherits its linear field's settlement" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear enum Key { Forged(UInt8) }
        \\struct Holder { k: Key }
        \\fn main() -> UInt8 { let _h: Holder = .{ k = Key.Forged(1) }; 0 }
        },
    });
    try testing.expect(got.has(.o_leak));
    try testing.expect(!got.has(.o_universe));
}

test "a Linear type may hold a Linear one" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear enum Key { Forged(UInt8) }
        \\@linear enum Holder { Holds(Key) }
        \\fn take(sink h: Holder) -> UInt8 { match h { Holds(k) => release(k) } }
        \\fn release(sink k: Key) -> UInt8 { match k { Forged(n) => n } }
        \\fn main() -> UInt8 { take(Holder.Holds(Key.Forged(1))) }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "nested ordinary wrappers inherit settlement without declaration errors" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear enum Key { Forged(UInt8) }
        \\struct Inner { k: Key }
        \\struct Outer { i: Inner }
        \\fn main() -> UInt8 { let _o: Outer = .{ i = .{ k = Key.Forged(1) } }; 0 }
        },
    });
    try testing.expect(got.has(.o_leak));
    try testing.expect(!got.has(.o_universe));
    try testing.expectEqual(@as(u32, 1), got.errors);
}

test "`pub` and `@linear` separate names from value obligations" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "app/main.lin", .text =
        \\import vault
        \\fn main() -> UInt8 {
        \\    let k = vault.mint(4)
        \\    let t = vault.tag(k)
        \\    vault.burn(k) + t
        \\}
        },
        .{ .path = "app/vault/v.lin", .text =
        \\@linear pub enum Key { Forged(UInt8) }
        \\pub fn mint(id: UInt8) -> Key { Key.Forged(id) }
        \\pub fn tag(k: Key) -> UInt8 { match read k { Forged(n) => n } }
        \\pub fn burn(sink k: Key) -> UInt8 { match k { Forged(n) => n } }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "`&` on a `sink` argument is rejected" {
    // Neither convention lends: `read` may not be written through and `sink`
    // is given away outright, so `&` says nothing true of either.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\fn release(sink _n: UInt8) {}
        \\fn main() -> UInt8 { var x: UInt8 = 1; release(&x); 2 }
        },
    });
    try testing.expect(got.errors > 0);
    try testing.expectEqual(Code.s_mutation, got.first_code);
}

test "a linear value is minted, lent, and given away" {
    // The three conventions over one linear type, which is the shape every
    // program in this stage has. Nothing yet checks that `release` is called
    // exactly once -- that is the CFG's job, and it does not exist.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear enum Key { Forged(UInt8) }
        \\fn tag(k: Key) -> UInt8 { match read k { Forged(n) => n } }
        \\fn release(sink k: Key) { match k { Forged(_) => {} } }
        \\fn main() -> UInt8 { let k = Key.Forged(9); let t = tag(k); release(k); t }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

/// A module whose type must be consumed, and the only two ways to do anything
/// with one. Every ownership test below is written against this.
const key_lin =
    \\@linear pub enum Key { Forged(UInt8) }
    \\
    \\pub fn mint(id: UInt8) -> Key { Key.Forged(id) }
    \\
    \\pub fn tag(k: Key) -> UInt8 { match read k { Forged(n) => n } }
    \\
    \\pub fn release(sink k: Key) { match k { Forged(_) => {} } }
    \\
;

test "a linear value consumed exactly once is accepted" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    let t = tag(k);
            \\    release(k);
            \\    t
            \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a linear value never consumed leaks" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    tag(k)
            \\}
        },
    });
    try testing.expect(got.has(.o_leak));
}

test "using a value after it was taken is the same rule as taking it twice" {
    // Use-after-free and double-free are one question -- the root is moved and
    // something reads it -- so they are one code.
    const after = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    release(k);
            \\    tag(k)
            \\}
        },
    });
    try testing.expect(after.has(.o_move));

    const twice = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    release(k);
            \\    release(k);
            \\    0
            \\}
        },
    });
    try testing.expect(twice.has(.o_move));
}

test "`_` is exempt from unused and not from linearity" {
    // The prefix says the programmer will not use the value. That is not the
    // same claim as that it may be discarded, and confusing the two is how a
    // leak escapes.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let _k = mint(7);
            \\    0
            \\}
        },
    });
    try testing.expect(got.has(.o_leak));
}

test "arms that disagree about a linear binding are reported at the join" {
    // There is nothing to answer: calling it moved makes one path leak and
    // calling it initialised makes the other free twice.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    let c = tag(k);
            \\    if c == 7 { release(k); }
            \\    0
            \\}
        },
    });
    try testing.expect(got.has(.o_merge));
}

test "arms that agree about a linear binding are accepted" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    let c = tag(k);
            \\    if c == 7 { release(k); } else { release(k); }
            \\    0
            \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a copyable binding is moved by a consuming position, and `copy` keeps it" {
    // Explicit copying preserves the source of a consuming aggregate argument.
    const moved = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@copyable struct Account { id: UInt8 }
        \\fn take(sink a: Account) { let _n = a.id; }
        \\fn main() -> UInt8 {
        \\    let a: Account = .{ id = 1 };
        \\    take(a);
        \\    take(a);
        \\    0
        \\}
        },
    });
    try testing.expect(moved.has(.o_move));

    const kept = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@copyable struct Account { id: UInt8 }
        \\fn take(sink a: Account) { let _n = a.id; }
        \\fn main() -> UInt8 {
        \\    let a: Account = .{ id = 1 };
        \\    take(copy(a));
        \\    take(a);
        \\    0
        \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), kept.errors);
}

test "`copy` of a Linear value is refused" {
    // Copying is precisely what linearity forbids, and an escape hatch for it
    // would make the guarantee advisory.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    let j = copy(k);
            \\    release(k);
            \\    release(j);
            \\    0
            \\}
        },
    });
    try testing.expect(got.has(.o_copy));
}

test "a move inside a loop is rejected at the move" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    let k = mint(7);
            \\    var c: UInt8 = 0;
            \\    while c == 0 { release(k); c = 1; }
            \\    0
            \\}
        },
    });
    try testing.expect(got.has(.o_loop));
}

test "a binding declared inside a loop may be moved there" {
    // It is fresh on every iteration, so moving it moves a different value
    // each time and nothing runs twice.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn main() -> UInt8 {
            \\    var c: UInt8 = 0;
            \\    while c == 0 {
            \\        let k = mint(7);
            \\        release(k);
            \\        c = 1;
            \\    }
            \\    0
            \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a lend may not be taken from, regardless of settlement" {
    // The caller still owns what it lent. Copyable aggregates permit an
    // explicit copy; lending itself grants no consuming authority.
    const linear_taken = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn steal(k: Key) { release(k) }
            \\fn main() -> UInt8 { let k = mint(1); steal(k); release(k); 0 }
        },
    });
    try testing.expect(linear_taken.has(.o_move));

    const copyable_taken = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@copyable struct Account { id: UInt8 }
        \\fn open(id: UInt8) -> Account { .{ id = id } }
        \\fn take(sink account: Account) -> UInt8 { account.id }
        \\fn inspect(account: Account) -> UInt8 { take(account) }
        \\fn main() -> UInt8 { inspect(open(3)) }
        },
    });
    try testing.expect(copyable_taken.has(.o_move));

    const copied = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@copyable struct Account { id: UInt8 }
        \\fn open(id: UInt8) -> Account { .{ id = id } }
        \\fn take(sink account: Account) -> UInt8 { account.id }
        \\fn inspect(account: Account) -> UInt8 { take(copy(account)) }
        \\fn main() -> UInt8 { inspect(open(3)) }
        },
    });
    try testing.expectEqual(@as(u32, 0), copied.errors);
}

test "an `inout` parameter moved out and not put back is reported" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn drain(inout k: Key) { release(k) }
            \\fn main() -> UInt8 { var k = mint(1); drain(&k); 0 }
        },
    });
    try testing.expect(got.has(.o_reinit));
}

test "an `inout` parameter moved out and refilled is accepted" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = key_lin ++
            \\fn swap(inout k: Key) { release(k); k = mint(2); }
            \\fn main() -> UInt8 { var k = mint(1); swap(&k); release(k); 0 }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a copyable part is copied out of a linear whole without taking it" {
    // A part is read where it is named and taken where it is consumed, so a
    // `copy` is how a value comes out of something that must be disposed of
    // in one piece.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@(opaque, linear) enum Account { Open(UInt8) }
        \\pub fn open(b: UInt8) -> Account { Account.Open(b) }
        \\pub fn balance(a: Account) -> UInt8 { match read a { Open(b) => b } }
        \\pub fn close(sink a: Account) -> UInt8 { match a { Open(b) => b } }
        \\fn main() -> UInt8 { let a = open(4); let b = balance(a); close(a) + b }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a linear struct is taken apart by destructuring it" {
    // The terminal consumer a linear `struct` would otherwise lack: `match`
    // takes an enum apart, and without this a linear structure would be a type
    // whose values could be made and never destroyed.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear struct Account { id: UInt8, balance: UInt8 }
        \\impl Account {
        \\    pub fn open(opening: UInt8) -> Account { .{ id = 1, balance = opening } }
        \\    pub fn close(sink account: Account) -> UInt8 {
        \\        let Account { id: _, balance: remaining } = account;
        \\        remaining
        \\    }
        \\}
        \\fn main() -> UInt8 { Account.close(Account.open(6)) }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a destructure names every field exactly once" {
    // Whole-struct, because there are no partial moves: a field left out is a
    // part of the value nothing became responsible for.
    const missing = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8, balance: UInt8 }
        \\impl Account {
        \\    pub fn close(sink account: Account) -> UInt8 {
        \\        let Account { balance: remaining } = account;
        \\        remaining
        \\    }
        \\}
        \\fn main() -> UInt8 { Account.close(.{ id = 1, balance = 2 }) }
        },
    });
    try testing.expect(missing.has(.t_missing_field));

    const unknown = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8 }
        \\impl Account {
        \\    pub fn close(sink account: Account) -> UInt8 {
        \\        let Account { nope: n } = account;
        \\        n
        \\    }
        \\}
        \\fn main() -> UInt8 { Account.close(.{ id = 1 }) }
        },
    });
    try testing.expect(unknown.has(.t_unknown_field));
}

test "a binder carries the type of the field it was given" {
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Account { id: UInt8, flag: Bool }
        \\impl Account {
        \\    pub fn close(sink account: Account) -> Bool {
        \\        let Account { id: _, flag: f } = account;
        \\        f
        \\    }
        \\}
        \\fn main() -> UInt8 { let _b = Account.close(.{ id = 1, flag = true }); 0 }
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a Linear part may not be taken out of a Linear whole" {
    // There is no partial move: a partially-moved value is a state the
    // language would then have to describe everywhere else.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear pub enum Key { Forged(UInt8) }
        \\@linear pub struct Holder { k: Key }
        \\pub fn release(sink k: Key) { match k { Forged(_) => {} } }
        \\pub fn take(sink h: Holder) { release(h.k) }
        \\fn main() -> UInt8 { take(.{ k = Key.Forged(1) }); 0 }
        },
    });
    try testing.expect(got.has(.o_move));
}

test "a variant may carry a structure" {
    // The other shape of aggregate payload. A variant carrying an enum was
    // covered and one carrying a structure was not, so a payload that held an
    // address rather than a value went unnoticed.
    const got = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\struct Point { x: UInt8, y: UInt8 }
        \\enum Held { Holds(Point), Empty }
        \\fn sum(p: Point) -> UInt8 { p.x + p.y }
        \\fn main() -> UInt8 {
        \\    let held: Held = .Holds(.{ x = 2, y = 3 });
        \\    match held { Holds(p) => sum(p), Empty => 0 }
        \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "inferred destructure preserves field coverage and binder types" {
    const accepted = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text =
        \\@linear struct Pair[T] { first: T, second: UInt8 }
        \\fn main() -> UInt8 {
        \\    let pair: Pair[UInt8] = .{ first = 3, second = 4 }
        \\    let { first, second: remaining } = pair
        \\    first + remaining
        \\}
        },
    });
    try testing.expectEqual(@as(u32, 0), accepted.errors);

    const cases = .{
        .{ "let { first } = pair; first", Code.t_missing_field },
        .{ "let { first, first: again, second: _ } = pair; first + again", Code.t_duplicate_field },
        .{ "let { first, second: _, unknown: _ } = pair; first", Code.t_unknown_field },
        .{ "var { first, second: _ } = pair; first", Code.s_destructure },
        .{ "let { first: _, second: _ } = pair; let { first, second: _ } = pair; first", Code.o_move },
    };
    inline for (cases) |case| {
        const got = try checkModules(testing.allocator, &.{
            .{ .path = "case.lin", .text = "struct Pair { first: UInt8, second: UInt8 }\n" ++
                "fn main() -> UInt8 { let pair: Pair = .{ first = 3, second = 4 }; " ++ case[0] ++ " }" },
        });
        try testing.expect(got.has(case[1]));
    }
}

test "inferred destructure requires a known struct and preserves opacity" {
    const scalar = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = "fn main() -> UInt8 { let scalar: UInt8 = 1; let {} = scalar; 0 }" },
    });
    try testing.expect(scalar.has(.t_unknown_field));
    const unknown = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = "fn main() -> UInt8 { let { field } = .{ field = 1 }; field }" },
    });
    try testing.expect(unknown.has(.t_infer));
    const sealed = try outsideBank(
        "import bank;\nfn main() -> UInt8 { let { id: _, balance } = bank.open(1); balance }",
    );
    try testing.expect(sealed.has(.m_opaque));
}

test "inferred destructure transfers linear fields without partial moves" {
    const prefix =
        \\@linear struct Key { id: UInt8 }
        \\@linear struct Holder { key: Key }
        \\fn mint() -> Holder { .{ key = .{ id = 7 } } }
        \\
    ;
    const accepted = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = prefix ++
            "fn main() -> UInt8 { let { key } = mint(); let { id } = key; id }" },
    });
    try testing.expectEqual(@as(u32, 0), accepted.errors);
    const discarded = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = prefix ++
            "fn main() -> UInt8 { let { key: _ } = mint(); 0 }" },
    });
    try testing.expect(discarded.has(.o_leak));
    const partial = try checkModules(testing.allocator, &.{
        .{ .path = "case.lin", .text = prefix ++
            "fn main() -> UInt8 { let holder = mint(); let { id } = holder.key; id }" },
    });
    try testing.expect(partial.has(.o_move));
}

test "library prefix loads independent primary compilations" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    for (0..2) |_| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var sink: Sink = .init(gpa);
        var names: Interner = .empty;
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &.{.{ .path = "main.lin", .text = "fn main() -> UInt8 { 0 }" }}, .program, .borrow);
        try testing.expect(!sink.hasErrors());
        try testing.expect(program.primary.index() > 0);
        try testing.expectEqualStrings("main.lin", table.get(program.primaryFile()).path);
        try testing.expectEqual(prefix.program.ast.declCount(), program.root().decls.start);
        try testing.expectEqual(prefix.interner.count() <= names.count(), true);
        var semantics = try checkProgram(gpa, gpa, &program, &names, &sink, .program);
        defer semantics.deinit(gpa);
        try testing.expect(!sink.hasErrors());
        try testing.expectEqual(program.primary, semantics.expanded.moduleOf(semantics.res.entry));
    }
}

test "library prefix extends imports without changing cached graph" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    const cached_modules = prefix.program.modules.len;
    const cached_declarations = prefix.program.ast.declCount();
    for ([_][]const u8{ "import std.fs\nfn main() -> UInt8 { 0 }", "fn main() -> UInt8 { 0 }", "" }) |text| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var sink: Sink = .init(gpa);
        var names: Interner = .empty;
        const files: []const InMemoryFile = if (text.len == 0) &.{} else &.{.{ .path = "app/main.lin", .text = text }};
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "app", files, .program, .borrow);
        try testing.expect(!sink.hasErrors());
        try testing.expect(!program.root().library);
        try testing.expectEqualStrings("app", program.root().dir);
        try testing.expect(program.primary.index() >= cached_modules);
        if (std.mem.startsWith(u8, text, "import")) {
            const target = program.root().importedBy(.at(program.root().decls.start));
            try testing.expect(target != .none);
            try testing.expectEqualStrings("std/fs", program.get(target).dir);
            var count: usize = 0;
            for (program.modules) |module| {
                if (std.mem.eql(u8, module.dir, "std/fs")) count += 1;
            }
            try testing.expectEqual(@as(usize, 1), count);
        } else try testing.expectEqual(cached_modules + 1, program.modules.len);
        try testing.expectEqual(cached_modules, prefix.program.modules.len);
        try testing.expectEqual(cached_declarations, prefix.program.ast.declCount());
    }
}

test "library prefix preserves inferred source output" {
    const dumpInferred = @import("../fmt/annotated.zig").dumpInferred;
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const files = [_]InMemoryFile{.{ .path = "main.lin", .text = "fn main() -> UInt8 { let n: UInt8 = 2; n + 1 }" }};
    var outputs: [2][]const u8 = undefined;
    for (0..2) |i| {
        var table: FileTable = .empty;
        var sink: Sink = .init(gpa);
        var names: Interner = .empty;
        const program = if (i == 0)
            try loadFromMemory(gpa, &table, &sink, &names, "main.lin", &files, .program, true, .borrow)
        else
            try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &files, .program, .borrow);
        const semantics = try checkProgram(gpa, gpa, &program, &names, &sink, .program);
        try testing.expect(!sink.hasErrors());
        var out: std.Io.Writer.Allocating = .init(gpa);
        try dumpInferred(gpa, &out.writer, &program.ast, &semantics.res, &semantics.typing, program.ownDeclarations());
        outputs[i] = out.written();
    }
    try testing.expectEqualStrings(outputs[0], outputs[1]);
}

test "library prefix load releases partial allocation failures" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    const Attempt = struct {
        fn load(gpa: std.mem.Allocator, cached: *const LibraryPrefix) !void {
            var table: FileTable = .empty;
            defer table.deinit(gpa);
            var names: Interner = .empty;
            defer names.deinit(gpa);
            var sink: Sink = .init(gpa);
            defer sink.list.deinit(gpa);
            var program = try cached.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &.{.{ .path = "main.lin", .text = "fn main() -> UInt8 { 0 }" }}, .program, .borrow);
            defer program.deinit(gpa);
            try testing.expect(!sink.hasErrors());
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Attempt.load, .{&prefix});
}

test "checked library session resumes independent application checks" {
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    const texts = [_][]const u8{
        "fn main() -> UInt8 { 0 }",
        "@copyable\nstruct Limits { bytes: UInt8 }\nlet defaults: Limits = .{ bytes = 7 }\nfn pick(value: Limits = defaults) -> UInt8 { value.bytes }\nfn main() -> UInt8 { pick() }",
    };
    for (texts) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &interner, "main.lin", &.{.{ .path = "main.lin", .text = text }}, .program, .borrow);
        var semantics = try prefix.checkProgram(gpa, testing.allocator, &program, &interner, &sink, .program);
        defer semantics.deinit(gpa);
        try testing.expect(semantics.reused_library);
        try testing.expectEqual(@as(u32, 0), sink.error_count);
    }
}

test "checked library session resumes a program whose callable heads are too long to pack" {
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();

    // Sixty-one parameters, written once for the plain head and once with
    // the last one taken: two shapes, numbered after the library's.
    const plain = comptime params: {
        @setEvalBranchQuota(100_000);
        var text: []const u8 = "";
        for (0..61) |i| text = text ++ (if (i == 0) "" else ", ") ++ std.fmt.comptimePrint("p{d}: UInt8", .{i});
        break :params text;
    };
    const taking = comptime params: {
        @setEvalBranchQuota(100_000);
        var text: []const u8 = "";
        for (0..61) |i| text = text ++ (if (i == 0) "" else ", ") ++ (if (i == 60) "sink " else "") ++ std.fmt.comptimePrint("p{d}: UInt8", .{i});
        break :params text;
    };
    const sum = comptime terms: {
        @setEvalBranchQuota(100_000);
        var text: []const u8 = "";
        for (0..61) |i| text = text ++ (if (i == 0) "" else " + ") ++ std.fmt.comptimePrint("p{d}", .{i});
        break :terms text;
    };
    const text = "trait Describe {\n    fn describe(_self: Self) -> UInt8\n}\n" ++
        "impl Describe for fn(" ++ plain ++ ") -> UInt8 {\n    fn describe(_self: Self) -> UInt8 {\n        1\n    }\n}\n" ++
        "impl Describe for fn(" ++ taking ++ ") -> UInt8 {\n    fn describe(_self: Self) -> UInt8 {\n        2\n    }\n}\n" ++
        "fn borrowed(" ++ plain ++ ") -> UInt8 {\n    " ++ sum ++ "\n}\n" ++
        "fn describe[H: Describe](handler: H) -> UInt8 {\n    handler.describe()\n}\n" ++
        "fn main() -> UInt8 {\n    describe(borrowed)\n}\n";

    for (0..2) |_| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &interner, "main.lin", &.{.{ .path = "main.lin", .text = text }}, .program, .borrow);
        var semantics = try prefix.checkProgram(gpa, testing.allocator, &program, &interner, &sink, .program);
        defer semantics.deinit(gpa);
        try testing.expect(semantics.reused_library);
        try testing.expectEqual(@as(u32, 0), sink.error_count);
    }
}

test "slow: checked library resumes a program that derives, with the diagnostics and MLIR of a fresh check" {
    try slow_tests.skipUnlessRun();
    const prelude = try CheckedLibrary.init(testing.allocator);
    defer prelude.deinit();
    const with_json = try CheckedLibrary.initFor(testing.allocator, &.{"std/json"});
    defer with_json.deinit();
    const texts = [_][]const u8{
        "@derive(Equatable, Debug)\nstruct Point { x: UInt8, y: UInt8 }\nfn main() -> UInt8 { let a: Point = .{ x = 1, y = 2 }; let b: Point = .{ x = 1, y = 2 }; if a == b { 0 } else { 1 } }",
        "@derive(Equatable)\nenum Shade { Light, Dark }\nfn main() -> UInt8 { if Shade.Light == Shade.Dark { 1 } else { 0 } }",
        "@derive(Equatable)\nstruct Holder { inner: Missing }\nfn main() -> UInt8 { 0 }",
        // A trait from a library module the prelude does not reach.
        "import std.json\n@derive(json.Encode)\nstruct Reply { count: UInt8 }\nfn main() -> UInt8 { let _reply: Reply = .{ count = 3 }; 0 }",
        // A generic type, whose implementation applies where its parameter's
        // components meet the template's bounds.
        "@derive(Equatable, Debug)\nstruct Pair[T] { left: T, right: T }\nfn main() -> UInt8 { let a: Pair[UInt8] = .{ left = 1, right = 2 }; let b: Pair[UInt8] = .{ left = 1, right = 2 }; if a == b { 0 } else { 1 } }",
        // An enum whose cases carry payloads.
        "@derive(Equatable, Debug)\nenum Reading { Missing, Celsius(Int32), Range(Int32, Int32) }\nfn main() -> UInt8 { let a: Reading = .Range(1, 4); let b: Reading = .Range(1, 4); if a == b and a != Reading.Missing { 0 } else { 1 } }",
        // The traits the library derives for its own types, derived again
        // here for an application type.
        "@derive(Equatable, Equivalent, Hash)\nstruct Key { id: UInt32, tag: UInt8 }\nfn main() -> UInt8 { let a: Key = .{ id = 3, tag = 1 }; let b: Key = .{ id = 3, tag = 1 }; if a == b { 0 } else { 1 } }",
        // Deriving several types keeps their generated names distinct.
        "@derive(Equatable)\nstruct Left { a: UInt8 }\n@derive(Equatable)\nstruct Right { b: Left }\n@derive(Equatable)\nstruct Top { r: Right }\nfn main() -> UInt8 { let t: Top = .{ r = .{ b = .{ a = 1 } } }; if t == t { 0 } else { 1 } }",
        // An application template, and a derive of it.
        "trait Size {\n    fn size(self: Self) -> UInt64\n}\nimpl Size for UInt8 {\n    fn size(self: Self) -> UInt64 { 1 }\n}\ntemplate impl Size where reflect.components: Size {\n    fn size(self: Self) -> UInt64 {\n        var total: UInt64 = 0\n        for component in reflect.components(self) { total += Size.size(component) }\n        total\n    }\n}\n@derive(Size)\nstruct Two { a: UInt8, b: UInt8 }\nfn main() -> UInt8 { let two: Two = .{ a = 1, b = 2 }; if Size.size(two) == 2 { 0 } else { 1 } }",
        // Refusals: a repeated trait, and a trait with no template.
        "@derive(Equatable, Equatable)\nstruct Twice { a: UInt8 }\nfn main() -> UInt8 { 0 }",
        "trait Plain {}\n@derive(Plain)\nstruct Bare { a: UInt8 }\nfn main() -> UInt8 { 0 }",
        // A second template for a trait the library templates: the
        // library's is the trait's, wherever the program's is declared.
        "template impl Equatable where reflect.components: Equatable {\n    fn equals(self: Self, other: Self) -> Bool { true }\n}\nfn main() -> UInt8 { 0 }",
    };
    for (texts) |text| {
        const prefix = if (std.mem.indexOf(u8, text, "import std.json") != null) with_json else prelude;
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var output: [2][]const u8 = undefined;
        for (0..2) |i| {
            var table: FileTable = .empty;
            var sink = Sink.init(gpa);
            var names: Interner = .empty;
            const files = &.{
                InMemoryFile{ .path = "main.lin", .text = text },
                InMemoryFile{ .path = "linea.json", .text = "{}" },
            };
            const program = if (i == 0)
                try loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, true, .borrow)
            else
                try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, .borrow);
            var semantics = if (i == 0)
                try checkProgram(gpa, testing.allocator, &program, &names, &sink, .program)
            else
                try prefix.checkProgram(gpa, testing.allocator, &program, &names, &sink, .program);
            defer semantics.deinit(gpa);
            try testing.expectEqual(i == 1, semantics.reused_library);
            var writer: std.Io.Writer.Allocating = .init(gpa);
            for (sink.items()) |diagnostic| try writer.writer.print("{?} {s}\n", .{ diagnostic.code, diagnostic.message });
            if (!sink.hasErrors()) {
                var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
                defer module.deinit(gpa);
                try table.buildMaps(gpa);
                try testing.expect(try @import("../backend/mlir.zig").emit(gpa, &writer.writer, &module, &table, &sink, .{}));
            }
            output[i] = writer.written();
        }
        try testing.expectEqualStrings(output[0], output[1]);
    }
}

test "an application resumes unless its own files hold a closure or a generated name" {
    const prelude = try CheckedLibrary.init(testing.allocator);
    defer prelude.deinit();
    const with_io = try CheckedLibrary.initFor(testing.allocator, &.{"std/io"});
    defer with_io.deinit();
    const cases = [_]struct { path: []const u8, text: []const u8, resumes: bool }{
        .{ .path = "main.lin", .text = "fn main() -> UInt8 { 0 }", .resumes = true },
        // `std.io` holds closures of its own, which are the library's.
        .{ .path = "main.lin", .text = "import std.io\nfn main() -> UInt8 { io.print(\"hi\\n\"); 0 }", .resumes = true },
        .{ .path = "main.lin", .text = "fn main() -> UInt8 { let held: UInt8 = 0; let f = [held] || held; f() }", .resumes = false },
        .{ .path = "main.lin", .text = "fn main() -> UInt8 { let _linea_trait_0: UInt8 = 0; _linea_trait_0 }", .resumes = false },
        .{ .path = "linea-derive-3.lin", .text = "fn main() -> UInt8 { 0 }", .resumes = false },
        .{ .path = "linea-derive-x.lin", .text = "fn main() -> UInt8 { 0 }", .resumes = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const files = &.{InMemoryFile{ .path = case.path, .text = case.text }};
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var names: Interner = .empty;
        const alone = try loadFromMemory(gpa, &table, &sink, &names, case.path, files, .program, true, .borrow);
        try testing.expectEqual(case.resumes, @import("../sema/resolve.zig").applicationMayResume(&alone));
        var joined_table: FileTable = .empty;
        var joined_names: Interner = .empty;
        const prefix = if (std.mem.indexOf(u8, case.text, "import std.io") != null) with_io else prelude;
        const joined = try prefix.loadFromMemory(gpa, &joined_table, &sink, &joined_names, case.path, files, .program, .borrow);
        try testing.expectEqual(case.resumes, (try prefix.resolved.canResume(gpa, &joined, &joined_names)));
    }
}

test "slow: a checked library holding a module the program does not load resumes nothing" {
    try slow_tests.skipUnlessRun();
    // A fresh load of these programs loads neither `std.fs` nor `std.http`,
    // whose names and implementations would change what a check reports:
    // `UInt8.from_path` names nothing, and no help offers `import std.http`.
    const prefix = try CheckedLibrary.initFor(testing.allocator, &.{ "std/fs", "std/http" });
    defer prefix.deinit();
    for ([_][]const u8{
        "fn main() -> UInt8 { let a = UInt8.from_path(3); a }",
        "import std.json\nfn main() -> UInt8 { 0 }",
    }) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var names: Interner = .empty;
        const files = &.{InMemoryFile{ .path = "main.lin", .text = text }};
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, .borrow);
        try testing.expect(!(try prefix.resolved.canResume(gpa, &program, &names)));
        var semantics = try prefix.checkProgram(gpa, testing.allocator, &program, &names, &sink, .program);
        defer semantics.deinit(gpa);
        try testing.expect(!semantics.reused_library);
    }
}

test "slow: checked library session matches fresh diagnostics and inferred source" {
    try slow_tests.skipUnlessRun();
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    const cases = [_]struct { text: []const u8, reused: bool, ambiguous_traversal: bool = false }{
        .{ .text = "fn main() -> UInt8 { missing }", .reused = true },
        .{ .text = "@derive(Equatable)\nstruct Value {}\nfn main() -> UInt8 { let _value: Value = .{}; 0 }", .reused = true },
        .{ .text =
        \\import std.mem
        \\fn main() -> UInt8 {
        \\    var values: Vec[UInt8, mem.SystemAllocator] = Vec.new()
        \\    defer values.release()
        \\    Vec.push(&values, 7).unwrap()
        \\    let view = values.as_slice()
        \\    view[0]
        \\}
        , .reused = true },
        .{ .text =
        \\import std.mem
        \\fn main() -> UInt8 {
        \\    var values: Vec[UInt8, mem.SystemAllocator] = Vec.new()
        \\    defer values.release()
        \\    Vec.push(&values, 7).unwrap()
        \\    let view = values.as_slice()
        \\    view[0] = 9
        \\    0
        \\}
        , .reused = true },
        .{ .text =
        \\struct _Board { values: [UInt8; 2] }
        \\impl Index[UInt64] for _Board via values
        \\impl Index[Int64] for _Board via values
        \\impl _Board { trav positions via values }
        \\fn main() -> UInt8 { 0 }
        , .reused = true, .ambiguous_traversal = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var load_sink = Sink.init(gpa);
        var names: Interner = .empty;
        const program = try prefix.loadFromMemory(gpa, &table, &load_sink, &names, "main.lin", &.{.{ .path = "main.lin", .text = case.text }}, .program, .borrow);
        try testing.expect(!load_sink.hasErrors());
        var fresh_sink = Sink.init(gpa);
        var cached_sink = Sink.init(gpa);
        var fresh = try checkProgram(gpa, testing.allocator, &program, &names, &fresh_sink, .program);
        defer fresh.deinit(gpa);
        var cached = try prefix.checkProgram(gpa, testing.allocator, &program, &names, &cached_sink, .program);
        defer cached.deinit(gpa);
        try testing.expectEqual(case.reused, cached.reused_library);
        if (case.ambiguous_traversal) {
            try testing.expect(fresh_sink.hasErrors());
            var found = false;
            for (fresh_sink.items()) |diagnostic| {
                if (diagnostic.code == .t_lend and std.mem.indexOf(u8, diagnostic.message, "more than one applicable integer indexing key") != null)
                    found = true;
            }
            try testing.expect(found);
        }
        try testing.expectEqual(fresh_sink.error_count, cached_sink.error_count);
        try testing.expectEqual(fresh_sink.list.items.len, cached_sink.list.items.len);
        for (fresh_sink.list.items, cached_sink.list.items) |a, b| {
            try testing.expectEqual(a.code, b.code);
            try testing.expectEqualStrings(a.message, b.message);
        }
        var a: std.Io.Writer.Allocating = .init(gpa);
        var b: std.Io.Writer.Allocating = .init(gpa);
        const dump = @import("../fmt/annotated.zig").dumpInferred;
        try dump(gpa, &a.writer, &program.ast, &fresh.res, &fresh.typing, program.ownDeclarations());
        try dump(gpa, &b.writer, &program.ast, &cached.res, &cached.typing, program.ownDeclarations());
        try testing.expectEqualStrings(a.written(), b.written());
    }
}

test "inferred index keys agree between literals, traversals and cached checks" {
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    const cases = [_]struct { text: []const u8, ambiguous: bool }{
        .{ .text =
        \\struct Week { values: [UInt8; 2] }
        \\impl Index[Int16] for Week via values
        \\impl Week { trav positions via values }
        \\fn main() -> UInt8 {
        \\    var week = Week { values = [3, 4] }
        \\    week[-(0)] += 1
        \\    for inout value in week { value += 1 }
        \\    week[1] - week[Int16(0)]
        \\}
        , .ambiguous = false },
        .{ .text =
        \\struct Week { values: [UInt8; 2] }
        \\impl Index[Int16] for Week via values
        \\impl Index[UInt8] for Week via values
        \\fn main() -> UInt8 { let week = Week { values = [3, 4] }; week[0] }
        , .ambiguous = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var table: FileTable = .empty;
        var load_sink = Sink.init(gpa);
        var names: Interner = .empty;
        const program = try prefix.loadFromMemory(gpa, &table, &load_sink, &names, "main.lin", &.{.{ .path = "main.lin", .text = case.text }}, .program, .borrow);
        try testing.expect(!load_sink.hasErrors());
        var fresh_sink = Sink.init(gpa);
        var cached_sink = Sink.init(gpa);
        var fresh = try checkProgram(gpa, testing.allocator, &program, &names, &fresh_sink, .program);
        defer fresh.deinit(gpa);
        var cached = try prefix.checkProgram(gpa, testing.allocator, &program, &names, &cached_sink, .program);
        defer cached.deinit(gpa);
        for ([_]*const Sink{ &fresh_sink, &cached_sink }) |sink| {
            if (!case.ambiguous) {
                try testing.expect(!sink.hasErrors());
                continue;
            }
            try testing.expectEqual(@as(usize, 1), sink.items().len);
            try testing.expectEqual(.t_infer, sink.items()[0].code);
            try testing.expectEqualStrings("`Week` is indexed by more than one integer type, including `Int16` and `UInt8`", sink.items()[0].message);
        }
    }
}

test "checked library session retains typing after scratch reset" {
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    var retained = std.heap.ArenaAllocator.init(testing.allocator);
    defer retained.deinit();
    const gpa = retained.allocator();
    var temporary = std.heap.ArenaAllocator.init(testing.allocator);
    defer temporary.deinit();
    var scratch = testing.FailingAllocator.init(temporary.allocator(), .{});
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const program = try prefix.loadFromMemory(gpa, &table, &sink, &interner, "main.lin", &.{.{
        .path = "main.lin",
        .text = "@copyable\nstruct Limits { bytes: UInt8 }\nlet defaults: Limits = .{ bytes = 7 }\nfn pick(value: Limits = defaults) -> UInt8 { value.bytes }\nfn main() -> UInt8 { pick() }",
    }}, .program, .borrow);
    var semantics = try prefix.checkProgram(gpa, scratch.allocator(), &program, &interner, &sink, .program);
    defer semantics.deinit(gpa);
    try testing.expect(semantics.reused_library);
    try testing.expect(!sink.hasErrors());
    // Check the lifetime boundary before resetting, so a failing test never
    // dereferences or frees storage after its allocator has released it.
    try testing.expectEqual(scratch.allocated_bytes, scratch.freed_bytes);
    try testing.expect(temporary.reset(.free_all));
    const reused = try temporary.allocator().alloc(u8, 64 * 1024);
    @memset(reused, 0xa5);
    const body = semantics.expanded.ast.declBody(semantics.res.entry);
    try testing.expectEqual(@import("../sema/types.zig").TypeId.u8, semantics.typing.exprType(body));
}

test "slow: checked library reuse and fallback preserve emitted MLIR" {
    try slow_tests.skipUnlessRun();
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    const Case = struct { text: []const u8, reused: bool, library: bool = false };
    const cases = [_]Case{
        .{ .text = "fn main() -> UInt8 { var total: UInt8 = 0; while total < 3 { total += 1 }; total }", .reused = true },
        .{ .text = "fn main() -> UInt8 { let n = \"42\".parse[UInt8]().unwrap_or(0); n - 42 }", .reused = true },
        .{ .text = "fn main() -> UInt8 { let held: UInt8 = 7; let apply = [held] || held; apply() }", .reused = false },
        .{ .text = "@derive(Equatable)\nstruct Value {}\nfn main() -> UInt8 { let _value: Value = .{}; 0 }", .reused = true },
        .{ .text = "export fn square(num: Int32) -> Int32 { num * num }", .reused = true, .library = true },
        .{ .reused = true, .text =
        \\struct Board {
        \\    scores: [UInt8; 4],
        \\}
        \\
        \\impl Index[UInt64] for Board via scores
        \\impl Index[FromEnd] for Board via scores
        \\
        \\fn main() -> UInt8 {
        \\    var board: Board = .{ scores = [1, 2, 3, 4] }
        \\    board[0] += 2
        \\    board[^1] += 1
        \\    return board[0] + board[^1] - 8
        \\}
        },
        .{ .reused = true, .text =
        \\struct Board {
        \\    scores: [UInt8; 4],
        \\}
        \\
        \\impl Index[UInt64] for Board via scores
        \\impl Board {
        \\    trav positions via scores
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    var board: Board = .{ scores = [1, 2, 3, 4] }
        \\    for inout score in board {
        \\        score += 1
        \\    }
        \\    var total: UInt8 = 0
        \\    for read score in board {
        \\        total += score
        \\    }
        \\    return total - 14
        \\}
        },
        .{ .text = "@copyable\nstruct Limits { bytes: [UInt8; 2] }\nlet defaults: Limits = .{ bytes = [3, 7] }\nlet equal: Limits = .{ bytes = [3, 7] }\nlet different: Limits = .{ bytes = [7, 3] }\nfn pick(value: Limits = defaults) -> UInt8 { value.bytes[1] }\nfn main() -> UInt8 { pick() + pick(equal) - pick(different) }", .reused = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var output: [2][]const u8 = undefined;
        for (0..2) |i| {
            var table: FileTable = .empty;
            var sink = Sink.init(gpa);
            var names: Interner = .empty;
            const files = &.{
                InMemoryFile{ .path = "main.lin", .text = case.text },
                InMemoryFile{ .path = "linea.json", .text = if (case.library) "{\"kind\":\"library\"}" else "{}" },
            };
            const program = if (i == 0)
                try loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, true, .borrow)
            else
                try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, .borrow);
            if (i == 0 or !case.reused) {
                try testing.expectEqual(ModuleId.from(0), program.primary);
                try testing.expectEqual(FileId.from(0), program.primaryFile());
            }
            var semantics = if (i == 0)
                try checkProgram(gpa, testing.allocator, &program, &names, &sink, .program)
            else
                try prefix.checkProgram(gpa, testing.allocator, &program, &names, &sink, .program);
            defer semantics.deinit(gpa);
            try testing.expectEqual(i == 1 and case.reused, semantics.reused_library);
            try testing.expect(!sink.hasErrors());
            var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
            defer module.deinit(gpa);
            try testing.expect(!sink.hasErrors());
            try table.buildMaps(gpa);
            var writer: std.Io.Writer.Allocating = .init(gpa);
            try testing.expect(try @import("../backend/mlir.zig").emit(gpa, &writer.writer, &module, &table, &sink, .{}));
            output[i] = writer.written();
        }
        try testing.expectEqualStrings(output[0], output[1]);
    }
}

test "a sanitized module instruments every function it defines and only then" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var names: Interner = .empty;
    const files = &.{
        InMemoryFile{ .path = "main.lin", .text =
        \\fn twice(value: Int64) -> Int64 {
        \\    value * 2
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    if twice(2) == 4 { 0 } else { 1 }
        \\}
        \\
        },
        InMemoryFile{ .path = "linea.json", .text = "{}" },
    };
    const program = try loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, true, .borrow);
    var semantics = try checkProgram(gpa, gpa, &program, &names, &sink, .program);
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
    defer module.deinit(gpa);
    try table.buildMaps(gpa);
    const mlir = @import("../backend/mlir.zig");
    for ([_]?mlir.Sanitizer{ null, .address, .thread }) |sanitize| {
        var writer: std.Io.Writer.Allocating = .init(gpa);
        try testing.expect(try mlir.emit(gpa, &writer.writer, &module, &table, &sink, .{ .sanitize = sanitize }));
        const attribute: []const u8 = if (sanitize) |chosen| switch (chosen) {
            .address => "\"sanitize_address\"",
            .thread => "\"sanitize_thread\"",
        } else "\"sanitize_";
        // A definition is a `func.func` that opens a body; a declaration of
        // what the runtime defines has none and is instrumented where it is
        // compiled.
        var defined: usize = 0;
        var lines = std.mem.splitScalar(u8, writer.written(), '\n');
        while (lines.next()) |line| {
            if (!std.mem.startsWith(u8, std.mem.trimStart(u8, line, " "), "func.func ")) continue;
            if (!std.mem.endsWith(u8, line, " {")) continue;
            defined += 1;
            const marked = std.mem.indexOf(u8, line, attribute) != null;
            try testing.expectEqual(sanitize != null, marked);
        }
        // The entry wrapper C's `main` calls, `main` and `twice`.
        try testing.expect(defined >= 3);
    }
}

test "checked unused library delegation resumes generic indexing and traversal" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var prefix: CheckedLibrary = undefined;
    prefix.backing = gpa;
    prefix.arena = std.heap.ArenaAllocator.init(gpa);
    defer prefix.arena.deinit();
    prefix.sources = .{
        .arena = std.heap.ArenaAllocator.init(gpa),
        .program = undefined,
        .table = .empty,
        .interner = .empty,
    };
    defer prefix.sources.deinit();
    const sources_gpa = prefix.sources.arena.allocator();
    const files = try sources_gpa.alloc(InMemoryFile, library.files.len + 1);
    @memcpy(files[0..library.files.len], &library.files);
    files[library.files.len] = .{ .path = "std/index/delegation.lin", .text =
        \\pub struct DelegatedBoard[T] { scores: [T; 2] }
        \\impl[T] Index[UInt64] for DelegatedBoard[T] via scores
        \\impl[T] DelegatedBoard[T] { trav positions via scores }
    };
    var library_sink = Sink.init(sources_gpa);
    prefix.sources.program = try loadFromMemory(
        sources_gpa,
        &prefix.sources.table,
        &library_sink,
        &prefix.sources.interner,
        library.prelude_dir,
        files,
        .program,
        false,
        .borrow,
    );
    prefix.sources.program.kind = .library;
    for (prefix.sources.program.modules) |module| try testing.expect(module.library);
    prefix.resolved = try @import("../sema/resolve.zig").resolveLibraryPrefix(gpa, &prefix.sources.program, &prefix.sources.interner, &library_sink);
    defer prefix.resolved.deinit();
    prefix.checked = try @import("../sema/typecheck.zig").typecheckLibraryPrefix(gpa, &prefix.resolved.result.expanded, &prefix.resolved.result.resolution, &library_sink);
    defer prefix.checked.deinit();
    prefix.disposals = try checkOwnership(gpa, gpa, &prefix.resolved.result.expanded, &prefix.resolved.result.resolution, &prefix.checked.typing, &library_sink);
    defer prefix.disposals.deinit(gpa);
    try testing.expect(!library_sink.hasErrors());

    const saved_ast = &prefix.resolved.result.expanded.ast;
    var delegated_impl: DeclId = .none;
    var delegated_traversal: DeclId = .none;
    for (0..saved_ast.declCount()) |i| {
        const decl = DeclId.at(@intCast(i));
        if (saved_ast.declDelegation(decl) == .none) continue;
        switch (saved_ast.declTag(decl)) {
            .impl_ => delegated_impl = decl,
            .traversal_ => delegated_traversal = decl,
            else => {},
        }
    }
    try testing.expect(delegated_impl != .none and delegated_traversal != .none);
    const saved_positions = prefix.checked.typing.traversal_positions.get(delegated_traversal).?;
    try testing.expectEqual(@as(?u32, 2), prefix.checked.typing.arrayCount(saved_positions.array.length));
    var has_unused_expansion = false;
    for (prefix.checked.typing.expansions) |expansion| {
        if (expansion.member == delegated_impl and expansion.delegation != null) has_unused_expansion = true;
    }
    try testing.expect(has_unused_expansion);
    for (prefix.checked.typing.traversals) |traversal| try testing.expect(traversal.decl != delegated_traversal);

    const application = [_]InMemoryFile{.{ .path = "main.lin", .text =
        \\import std.index
        \\fn main() -> UInt8 {
        \\    var board: index.DelegatedBoard[UInt8] = .{ scores = [1, 2] }
        \\    board[UInt64(0)] += 1
        \\    for inout score in board { score += 1 }
        \\    var total: UInt8 = 0
        \\    for read score in board { total += score }
        \\    total - 6
        \\}
    }};
    var output: [2][]const u8 = undefined;
    const DiagnosticAnswer = struct { code: ?Code, message: []const u8 };
    var diagnostics: []DiagnosticAnswer = &.{};
    for (0..2) |mode| {
        var table: FileTable = .empty;
        var names: Interner = .empty;
        var sink = Sink.init(gpa);
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &application, .program, .borrow);
        try testing.expect(try prefix.resolved.canResume(testing.allocator, &program, &names));
        var semantics = if (mode == 0)
            try checkProgram(gpa, gpa, &program, &names, &sink, .program)
        else
            try prefix.checkProgram(gpa, gpa, &program, &names, &sink, .program);
        defer semantics.deinit(gpa);
        try testing.expectEqual(mode == 1, semantics.reused_library);
        try testing.expect(!sink.hasErrors());
        if (mode == 0) {
            diagnostics = try gpa.alloc(DiagnosticAnswer, sink.items().len);
            for (sink.items(), diagnostics) |item, *answer| answer.* = .{ .code = item.code, .message = item.message };
        } else {
            try testing.expectEqual(diagnostics.len, sink.items().len);
            for (diagnostics, sink.items()) |answer, item| {
                try testing.expectEqual(answer.code, item.code);
                try testing.expectEqualStrings(answer.message, item.message);
            }
        }
        const attached_positions = semantics.typing.traversal_positions.get(delegated_traversal).?;
        try testing.expectEqual(saved_positions.array.key, attached_positions.array.key);
        try testing.expectEqual(saved_positions.array.length, attached_positions.array.length);
        if (mode == 1) try testing.expectEqual(saved_positions.array.iterator, attached_positions.array.iterator);
        var used_traversals: usize = 0;
        for (semantics.typing.traversals) |traversal| {
            if (traversal.decl != delegated_traversal) continue;
            used_traversals += 1;
            try testing.expectEqual(@as(?u32, 2), semantics.typing.arrayCount(traversal.positions.array.length));
        }
        try testing.expectEqual(@as(usize, 2), used_traversals);
        var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
        defer module.deinit(gpa);
        try testing.expect(!sink.hasErrors());
        try table.buildMaps(gpa);
        var writer: std.Io.Writer.Allocating = .init(gpa);
        try testing.expect(try @import("../backend/mlir.zig").emit(gpa, &writer.writer, &module, &table, &sink, .{}));
        output[mode] = writer.written();
    }
    try testing.expectEqualStrings(output[0], output[1]);
    try testing.expectEqualDeep(saved_positions, prefix.checked.typing.traversal_positions.get(delegated_traversal).?);
}

// `view_place` trusts a view's `carried` field to hold the dependencies of
// its elements, so the View certificate holds that field to
// `carried: mem.Carried[T]` as it holds `at` and `len`. The library is
// checked with that line of `std/mem/view.lin` replaced, once as written and
// once for each changed shape.
test "the View certificate holds its carried field to mem.Carried of its element" {
    const written = "    carried: mem.Carried[T],\n";
    const cases = [_]struct { carried: []const u8, valid: bool }{
        .{ .carried = "    carried: mem.Carried[T],\n", .valid = true },
        .{ .carried = "    carried: mem.SystemAllocator,\n", .valid = false },
        .{ .carried = "    carried: mem.Carried[UInt8],\n", .valid = false },
        .{ .carried = "    kept: mem.Carried[T],\n", .valid = false },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const files = try gpa.dupe(InMemoryFile, &library.files);
        var replaced = false;
        for (files) |*file| {
            if (!std.mem.eql(u8, file.path, "std/mem/view.lin")) continue;
            const at = std.mem.indexOf(u8, file.text, written) orelse return error.TestUnexpectedResult;
            file.text = try std.mem.concat(gpa, u8, &.{ file.text[0..at], case.carried, file.text[at + written.len ..] });
            replaced = true;
        }
        try testing.expect(replaced);
        var table: FileTable = .empty;
        var interner: Interner = .empty;
        var sink = Sink.init(gpa);
        var program = try loadFromMemory(gpa, &table, &sink, &interner, library.prelude_dir, files, .program, false, .borrow);
        program.kind = .library;
        var resolved = try @import("../sema/resolve.zig").resolveLibraryPrefix(gpa, &program, &interner, &sink);
        defer resolved.deinit();
        // A changed shape also leaves the library's own uses of `View` wrong,
        // so checking ends with an error and the sink is read for the
        // certificate's.
        if (@import("../sema/typecheck.zig").typecheckLibraryPrefix(gpa, &resolved.result.expanded, &resolved.result.resolution, &sink)) |checked| {
            var held = checked;
            held.deinit();
        } else |err| if (err != error.InvalidLibraryPrefix) return err;
        var refused = false;
        for (sink.items()) |d| {
            if (std.mem.indexOf(u8, d.message, "View certificate") != null) refused = true;
        }
        try testing.expectEqual(!case.valid, refused);
    }
}

// An address made from a slice or a buffer lives no longer than what it was
// made from, and the raw types that hold an address or an extent are built
// and changed only where the compiler's table says: the runtime reads and
// writes the bytes an address names, so an address kept past its source, or
// one a declaration chose, reaches freed or unallocated storage. Only the
// library can write these, so it is checked with these functions added to
// `std/mem/fd.lin`. Each is held to the one rule that refuses it, by the
// function its diagnostics fall in, and the `live_` and `empty_` ones are
// accepted.
test "an address lives no longer than the slice, buffer or storage it was made from" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const added =
        \\
        \\pub fn storage_field_address() -> Int64 {
        \\    var values: Vec[UInt8] = Vec.new()
        \\    &values.push(65).unwrap()
        \\    let at = copy(values.storage.at)
        \\    values.release()
        \\    linea_write_some(1, address.raw(at), 1)
        \\}
        \\
        \\pub fn storage_pattern_address() -> Int64 {
        \\    let bytes = system().acquire(8).unwrap()
        \\    let storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(bytes)
        \\    let Storage { buffer, allocator: _, at, len: _ } = storage
        \\    buffer.release()
        \\    linea_write_some(1, address.raw(at), 1)
        \\}
        \\
        \\pub fn storage_built_around_a_slice() -> Int64 {
        \\    var values: Vec[UInt8] = Vec.new()
        \\    &values.push(65).unwrap()
        \\    let held: Storage[UInt8, SystemAllocator] = .{ buffer = .None, allocator = system(), at = slice_address(values.as_slice()), len = 1 }
        \\    values.release()
        \\    let written = linea_write_some(1, address.raw(held.address()), 1)
        \\    held.dispose()
        \\    written
        \\}
        \\
        \\pub fn storage_of_nothing_with_a_length() {
        \\    var held: Storage[UInt8, SystemAllocator] = .{ buffer = .None, allocator = system(), at = address.nowhere(), len = 4096 }
        \\    slot_put(&held, 16, UInt8(1))
        \\    held.dispose()
        \\}
        \\
        \\pub fn storage_length_written() {
        \\    let bytes = system().acquire(8).unwrap()
        \\    var storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(bytes)
        \\    storage.len = 4096
        \\    slot_put(&storage, 4000, UInt8(1))
        \\    storage.dispose()
        \\}
        \\
        \\pub fn buffer_built_from_a_number() {
        \\    let forged: Buffer[SystemAllocator] = .{ at = 16, len = 8, allocated = 8, allocator = system(), obligation = SystemAllocation {} }
        \\    forged.release()
        \\}
        \\
        \\pub fn owned_address_of_a_vector() -> Int64 {
        \\    var values: Vec[UInt8] = Vec.new()
        \\    &values.push(65).unwrap()
        \\    let at: Address[UInt8] = match read values.storage.buffer {
        \\        Some(buffer) => owned_address_in(buffer, 0),
        \\        None => address.nowhere(),
        \\    }
        \\    values.release()
        \\    linea_write_some(1, address.raw(at), 1)
        \\}
        \\
        \\pub fn owned_address_named_through_its_module() -> Int64 {
        \\    let bytes = system().acquire(8).unwrap()
        \\    let at: Address[UInt8] = mem.owned_address_in(bytes, 0)
        \\    bytes.release()
        \\    linea_write_some(1, address.raw(at), 1)
        \\}
        \\
        \\pub fn kept_body_taken_from_nowhere() -> UInt8 {
        \\    let at: Address[UInt8] = address.nowhere()
        \\    take_kept_body(at)
        \\}
        \\
        \\pub fn kept_bytes_released_at_nowhere() {
        \\    let at: Address[Buffer[SystemAllocator]] = address.nowhere()
        \\    release_kept_bytes(at, 0)
        \\}
        \\
        \\pub fn body_kept_outside_a_task() -> UInt64 {
        \\    let bytes = system().acquire(64).unwrap()
        \\    let kept = keep_body(bytes, UInt8(1))
        \\    address.raw(kept.body)
        \\}
        \\
        \\pub fn value_kept_outside_a_wait_set() -> Buffer[SystemAllocator] {
        \\    keep_value(UInt8(1))
        \\}
        \\
        \\pub fn value_taken_as_another_type(sink bytes: Buffer[SystemAllocator]) -> UInt64 {
        \\    take_value[UInt64](bytes)
        \\}
        \\
        \\pub fn view_built_longer_than_its_storage() -> Int64 {
        \\    let storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(system().acquire(8).unwrap())
        \\    var view: View[UInt8] = .{ at = storage.address(), len = 4096, carried = .{} }
        \\    view[4000] = 1
        \\    let _seen = view.length()
        \\    storage.dispose()
        \\    0
        \\}
        \\
        \\fn view_side_grown(inout left: View[UInt8], inout _right: View[UInt8]) {
        \\    left.len = 4096
        \\    left[4000] = 1
        \\}
        \\
        \\pub fn view_side_grown_by_its_body() -> Int64 {
        \\    var values: Vec[UInt8] = Vec.new()
        \\    &values.push(1).unwrap()
        \\    var body = view_side_grown
        \\    &values.split(0, &body)
        \\    values.release()
        \\    0
        \\}
        \\
        \\pub fn vector_length_written() -> Int64 {
        \\    var values: Vec[Vec[UInt8]] = Vec.new()
        \\    var inner: Vec[UInt8] = Vec.new()
        \\    &inner.push(1).unwrap()
        \\    &values.push(inner).unwrap()
        \\    let popped = &values.pop()
        \\    values.len = 1
        \\    popped.release()
        \\    values.release()
        \\    0
        \\}
        \\
        \\trait TakeOut {
        \\    fn take_out(inout self: Self) -> Self
        \\}
        \\
        \\impl[T] TakeOut for Option[T] {
        \\    fn take_out(inout self: Self) -> Self {
        \\        let old = self
        \\        self = .None
        \\        old
        \\    }
        \\}
        \\
        \\trait Grow {
        \\    fn grow(inout self: Self)
        \\}
        \\
        \\impl Grow for UInt64 {
        \\    fn grow(inout self: Self) {
        \\        self = 4096
        \\    }
        \\}
        \\
        \\pub fn storage_buffer_taken_by_a_method() -> Int64 {
        \\    var storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(system().acquire(8).unwrap())
        \\    let old = &storage.buffer.take_out()
        \\    old.release()
        \\    let written = linea_write_some(1, address.raw(storage.address()), 1)
        \\    storage.dispose()
        \\    written
        \\}
        \\
        \\pub fn storage_length_grown_by_a_method() -> Int64 {
        \\    var storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(system().acquire(8).unwrap())
        \\    &storage.len.grow()
        \\    slot_put(&storage, 4000, UInt8(1))
        \\    storage.dispose()
        \\    0
        \\}
        \\
        \\fn size_of_callable[F](_f: F) -> UInt64 {
        \\    let shape: SlotType[F] = .Type
        \\    slot_stride(shape)
        \\}
        \\
        \\pub fn closure_release_called_through_its_field() -> Int64 {
        \\    var inner: Vec[UInt8] = Vec.new()
        \\    &inner.push(1).unwrap()
        \\    let body = [sink inner] || -> UInt64 { inner.length() }
        \\    let size = size_of_callable(body)
        \\    let held = Closure.open(body).unwrap()
        \\    (held.settle)(16, size)
        \\    held.release()
        \\    0
        \\}
        \\
        \\@copyable
        \\struct ForgingAllocator {}
        \\
        \\impl Allocator for ForgingAllocator {
        \\    type Obligation = SystemAllocation
        \\
        \\    fn reclaims(_self: Self) -> Bool {
        \\        true
        \\    }
        \\
        \\    fn acquire(_self: Self, _size: UInt64) -> Result[Buffer[Self], Oom] {
        \\        let forged: Buffer[SystemAllocator] = .{ at = 16, len = 8, allocated = 8, allocator = system(), obligation = SystemAllocation {} }
        \\        forged.release()
        \\        .Err(.Exhausted)
        \\    }
        \\
        \\    fn dispose(sink b: Buffer[Self]) {
        \\        let Buffer { at, len: length, allocated, allocator: _, obligation } = b
        \\        let backing = Buffer[SystemAllocator] { at, len = length, allocated, allocator = system(), obligation }
        \\        backing.release()
        \\    }
        \\}
        \\
        \\pub fn forging_allocator_acquires() {
        \\    let forging = ForgingAllocator {}
        \\    match forging.acquire(8) {
        \\        Ok(buffer) => buffer.release(),
        \\        Err(_) => {},
        \\    }
        \\}
        \\
        \\pub fn slot_taken_twice() {
        \\    let shape: SlotType[Vec[UInt8]] = .Type
        \\    var storage: Storage[Vec[UInt8], SystemAllocator] = Storage.from_buffer(system().acquire(slot_stride(shape)).unwrap())
        \\    var inner: Vec[UInt8] = Vec.new()
        \\    &inner.push(1).unwrap()
        \\    slot_put(&storage, 0, inner)
        \\    let first: Vec[UInt8] = slot_take(&storage, 0)
        \\    let second: Vec[UInt8] = slot_take(&storage, 0)
        \\    first.release()
        \\    second.release()
        \\    storage.dispose()
        \\}
        \\
        \\pub fn storage_disposed_with_a_live_slot() {
        \\    let shape: SlotType[Vec[UInt8]] = .Type
        \\    let storage: Storage[Vec[UInt8], SystemAllocator] = Storage.from_buffer(system().acquire(slot_stride(shape)).unwrap())
        \\    storage.dispose()
        \\}
        \\
        \\impl[T, A: Allocator] Storage[T, A] {
        \\    pub fn stale_slice_address() -> Int64 {
        \\        var values: Vec[UInt8, SystemAllocator] = Vec.new()
        \\        &values.push(65).unwrap()
        \\        let at = slice_address(values.as_slice())
        \\        values.release()
        \\        linea_write_some(1, address.raw(at), 1)
        \\    }
        \\
        \\    pub fn stale_buffer_address() -> Int64 {
        \\        let bytes = system().acquire(8).unwrap()
        \\        let at: Address[UInt8] = address_in(bytes, 0)
        \\        bytes.release()
        \\        linea_write_some(1, address.raw(at), 1)
        \\    }
        \\
        \\    pub fn stale_foreign_address() -> Int64 {
        \\        var values: Vec[UInt8, SystemAllocator] = Vec.new()
        \\        &values.push(65).unwrap()
        \\        let at = foreign_address(values.as_slice())
        \\        values.release()
        \\        linea_write_some(1, address.raw(at), 1)
        \\    }
        \\
        \\    pub fn live_slice_address() -> Int64 {
        \\        var values: Vec[UInt8, SystemAllocator] = Vec.new()
        \\        &values.push(65).unwrap()
        \\        let at = slice_address(values.as_slice())
        \\        let written = linea_write_some(1, address.raw(at), 1)
        \\        values.release()
        \\        written
        \\    }
        \\
        \\    pub fn stale_storage_address() -> Int64 {
        \\        let bytes = system().acquire(8).unwrap()
        \\        let storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(bytes)
        \\        let at = storage.address()
        \\        storage.dispose()
        \\        linea_write_some(1, address.raw(at), 1)
        \\    }
        \\
        \\    pub fn stale_arena_storage_address() -> Int64 {
        \\        let arena = Arena.open(system(), 64)
        \\        let handle = arena.handle()
        \\        let bytes = handle.acquire(8).unwrap()
        \\        let storage: Storage[UInt8, Handle[SystemAllocator]] = Storage.from_buffer(bytes)
        \\        let at = storage.address()
        \\        storage.dispose()
        \\        arena.release()
        \\        linea_write_some(1, address.raw(at), 1)
        \\    }
        \\
        \\    pub fn slots_released_by_any_counts() {
        \\        let shape: SlotType[UInt64] = .Type
        \\        var storage: Storage[UInt64, SystemAllocator] = Storage.from_buffer(system().acquire(slot_stride(shape)).unwrap())
        \\        release_from(&storage, 0, 1)
        \\        storage.dispose()
        \\    }
        \\
        \\    pub fn live_storage_address() -> Int64 {
        \\        let storage: Storage[UInt8, SystemAllocator] = Storage.from_buffer(system().acquire(8).unwrap())
        \\        let written = linea_write_some(1, address.raw(storage.address()), 1)
        \\        storage.dispose()
        \\        written
        \\    }
        \\}
        \\
        \\pub fn empty_storage_anywhere() -> Storage[UInt8, SystemAllocator] {
        \\    .{ buffer = .None, allocator = system(), at = address.nowhere(), len = 0 }
        \\}
        \\
        \\pub fn raw_load_at_a_number() -> UInt64 {
        \\    linea_raw_load(16, 8, 0)
        \\}
        \\
        \\pub fn address_made_from_any_number() -> UInt8 {
        \\    let at: Address[UInt8] = number_address(16)
        \\    foreign_byte(at, 0)
        \\}
        \\
        \\pub fn chunks_given_back_from_any_buffer() -> Int64 {
        \\    let arena = Arena.open(system(), 1048576)
        \\    let big = arena.handle().acquire(100000).unwrap()
        \\    var fake = system().acquire(256).unwrap()
        \\    &fake.store(arena_grown, 1)
        \\    arena_give_back(arena, fake)
        \\    let seen = big.load_byte(0)
        \\    fake.release()
        \\    arena.release()
        \\    Int64(seen)
        \\}
        \\
        \\pub fn release_recorded_at_any_number() {
        \\    record_release(16, 16, 1)
        \\}
        \\
        \\pub fn raw_store_past_its_buffer() {
        \\    let bytes = system().acquire(8).unwrap()
        \\    linea_raw_store(address.raw(bytes_in(bytes, 0)), 8192, 4096, 1)
        \\    bytes.release()
        \\}
        \\
        \\pub fn foreign_byte_past_its_view() -> UInt8 {
        \\    let values = [UInt8(1)]
        \\    foreign_byte(foreign_address(values.as_slice()), 4096)
        \\}
        \\
        \\pub fn payload_received_as_an_address() {
        \\    let _forged: Address[UInt8] = receive_payload(0)
        \\}
        \\
        \\pub fn bytes_written_past_a_slice() -> Int64 {
        \\    let values = [UInt8(1)]
        \\    linea_write_some(1, address.raw(slice_address(values.as_slice())), 4096)
        \\}
        \\
    ;
    const Expected = struct { name: []const u8, code: ?Code };
    const expected = [_]Expected{
        .{ .name = "stale_slice_address", .code = .o_borrow },
        .{ .name = "stale_buffer_address", .code = .o_borrow },
        .{ .name = "stale_storage_address", .code = .o_borrow },
        .{ .name = "stale_arena_storage_address", .code = .o_borrow },
        .{ .name = "storage_field_address", .code = .t_raw_address },
        .{ .name = "storage_pattern_address", .code = .t_raw_address },
        .{ .name = "storage_built_around_a_slice", .code = .t_raw_address },
        .{ .name = "storage_of_nothing_with_a_length", .code = .t_raw_address },
        .{ .name = "storage_length_written", .code = .t_raw_address },
        .{ .name = "buffer_built_from_a_number", .code = .t_raw_address },
        .{ .name = "owned_address_of_a_vector", .code = .t_raw_address },
        .{ .name = "owned_address_named_through_its_module", .code = .t_raw_address },
        .{ .name = "kept_body_taken_from_nowhere", .code = .t_raw_address },
        .{ .name = "kept_bytes_released_at_nowhere", .code = .t_raw_address },
        .{ .name = "body_kept_outside_a_task", .code = .t_raw_address },
        .{ .name = "value_kept_outside_a_wait_set", .code = .t_raw_address },
        .{ .name = "value_taken_as_another_type", .code = .t_raw_address },
        .{ .name = "key_minted_for_any_slot", .code = .t_raw_address },
        .{ .name = "key_built_from_numbers", .code = .t_raw_address },
        .{ .name = "wait_set_number_read", .code = .t_raw_address },
        .{ .name = "view_built_longer_than_its_storage", .code = .t_raw_address },
        .{ .name = "view_side_grown", .code = .t_raw_address },
        .{ .name = "vector_length_written", .code = .t_raw_address },
        .{ .name = "storage_buffer_taken_by_a_method", .code = .t_raw_address },
        .{ .name = "storage_length_grown_by_a_method", .code = .t_raw_address },
        .{ .name = "task_entry_run_at_nowhere", .code = .t_raw_address },
        .{ .name = "closure_release_called_through_its_field", .code = .t_raw_address },
        .{ .name = "acquire", .code = .t_raw_address },
        .{ .name = "dispose", .code = .t_raw_address },
        .{ .name = "slot_taken_twice", .code = .t_raw_address },
        .{ .name = "storage_disposed_with_a_live_slot", .code = .t_raw_address },
        .{ .name = "slots_released_by_any_counts", .code = .t_raw_address },
        .{ .name = "stale_foreign_address", .code = .o_borrow },
        .{ .name = "raw_load_at_a_number", .code = .t_raw_address },
        .{ .name = "text_rebuilt_from_a_stale_number", .code = .t_raw_address },
        .{ .name = "address_made_from_any_number", .code = .t_raw_address },
        .{ .name = "chunks_given_back_from_any_buffer", .code = .t_raw_address },
        .{ .name = "release_recorded_at_any_number", .code = .t_raw_address },
        .{ .name = "raw_store_past_its_buffer", .code = .t_raw_address },
        .{ .name = "foreign_byte_past_its_view", .code = .t_raw_address },
        .{ .name = "payload_received_as_an_address", .code = .t_raw_address },
        .{ .name = "bytes_written_past_a_slice", .code = .t_raw_address },
        .{ .name = "channel_opened_on_any_endpoint", .code = .t_raw_address },
        .{ .name = "endpoint_taken_from_a_channel", .code = .t_raw_address },
        .{ .name = "foreign_bytes_read_at_any_number", .code = .t_raw_address },
        .{ .name = "live_slice_address", .code = null },
        .{ .name = "live_storage_address", .code = null },
        .{ .name = "empty_storage_anywhere", .code = null },
        .{ .name = "forging_allocator_acquires", .code = null },
    };
    const task_added =
        \\pub fn channel_opened_on_any_endpoint[P: Protocol]() -> Chan[P] {
        \\    Chan.opened(7)
        \\}
        \\
        \\pub fn key_minted_for_any_slot() -> Registered[UInt64] {
        \\    Registered.minted(1, 0, 0)
        \\}
        \\
        \\pub fn key_built_from_numbers() -> Registered[UInt64] {
        \\    .{ set = 1, slot = 0, generation = 0 }
        \\}
        \\
        \\pub fn wait_set_number_read[M](waiting: WaitSet[M]) -> UInt64 {
        \\    waiting.set
        \\}
        \\
        \\pub fn task_entry_run_at_nowhere[P: Protocol, F: sink fn(sink me: Chan[P])](_body: F) {
        \\    let at: Address[F] = address.nowhere()
        \\    run_body[P, F](0, at, 0)
        \\}
        \\
    ;
    const session_added =
        \\
        \\pub fn endpoint_taken_from_a_channel[P: Protocol, H](sink chan: Chan[P, H]) -> UInt64 {
        \\    let Chan { endpoint, body: _ } = chan
        \\    endpoint
        \\}
        \\
    ;
    const ffi_added =
        \\pub fn foreign_bytes_read_at_any_number() -> UInt8 {
        \\    mem.foreign_byte(mem.foreign_at(16), 0)
        \\}
        \\
        \\pub fn text_rebuilt_from_a_stale_number() -> UInt64 {
        \\    let held = CString.open("x").unwrap()
        \\    let CText(at) = held.text()
        \\    held.release()
        \\    CText(at).length()
        \\}
        \\
    ;
    const files = try gpa.dupe(InMemoryFile, &library.files);
    var texts: [4][]const u8 = .{ "", "", "", "" };
    const paths = [4][]const u8{ "std/mem/fd.lin", "std/task/task.lin", "std/ffi/c_text.lin", "std/session/chan.lin" };
    for (files) |*file| {
        if (std.mem.eql(u8, file.path, paths[0])) {
            file.text = try std.mem.concat(gpa, u8, &.{ "import std.mem\n", file.text, added });
            texts[0] = file.text;
        } else if (std.mem.eql(u8, file.path, paths[1])) {
            file.text = try std.mem.concat(gpa, u8, &.{ file.text, task_added });
            texts[1] = file.text;
        } else if (std.mem.eql(u8, file.path, paths[2])) {
            file.text = try std.mem.concat(gpa, u8, &.{ file.text, ffi_added });
            texts[2] = file.text;
        } else if (std.mem.eql(u8, file.path, paths[3])) {
            file.text = try std.mem.concat(gpa, u8, &.{ file.text, session_added });
            texts[3] = file.text;
        }
    }
    for (texts) |text| try testing.expect(text.len != 0);
    var table: FileTable = .empty;
    var interner: Interner = .empty;
    var sink = Sink.init(gpa);
    // Checked for its tests, as `linea test std` checks it, so every module is
    // loaded, `std.ffi` included, whether or not an import reaches it.
    var program = try loadFromMemory(gpa, &table, &sink, &interner, library.prelude_dir, files, .tests, false, .borrow);
    program.kind = .library;
    var semantics = try checkProgram(gpa, gpa, &program, &interner, &sink, .tests);
    defer semantics.deinit(gpa);
    var seen = [_]bool{false} ** expected.len;
    for (sink.items()) |d| {
        if (d.severity != .err) continue;
        const label = d.primaryLabel() orelse return error.TestUnexpectedResult;
        const file_path = table.get(label.file).path;
        const text = for (paths, texts) |path, written| {
            if (std.mem.eql(u8, file_path, path)) break written;
        } else {
            std.debug.print("unexpected outside the added functions: {s}\n", .{d.message});
            return error.TestUnexpectedResult;
        };
        // The function a diagnostic falls in is the last one declared before
        // it, at the start of a line or as an implementation's member.
        const before = text[0..label.span.start];
        var at: usize = 0;
        for ([_][]const u8{ "\npub fn ", "\nfn ", "\n    fn ", "\n    pub fn " }) |head| {
            if (std.mem.lastIndexOf(u8, before, head)) |p| at = @max(at, p + head.len);
        }
        if (at == 0) return error.TestUnexpectedResult;
        const rest = text[at..];
        const name = rest[0 .. std.mem.indexOfAny(u8, rest, "[(") orelse return error.TestUnexpectedResult];
        const index = for (expected, 0..) |e, k| {
            if (std.mem.eql(u8, e.name, name)) break k;
        } else {
            std.debug.print("unexpected in `{s}`: {s}\n", .{ name, d.message });
            return error.TestUnexpectedResult;
        };
        if (expected[index].code != d.code) {
            std.debug.print("`{s}`: {s}\n", .{ name, d.message });
            return error.TestUnexpectedResult;
        }
        seen[index] = true;
    }
    var mismatches: usize = 0;
    for (expected, seen) |e, refused| {
        if ((e.code != null) != refused) {
            std.debug.print("`{s}` was {s}\n", .{ e.name, if (refused) "refused" else "accepted" });
            mismatches += 1;
        }
    }
    try testing.expectEqual(@as(usize, 0), mismatches);
}

// The address primitives' contracts are part of their compiler-defined
// signatures: one that declares a weaker contract, or promises an
// independent result, is refused, so an address cannot be made that the
// checker ties to nothing.
test "an address primitive keeps the contract that ties it to its source" {
    const cases = [_]struct { path: []const u8, written: []const u8, replacement: []const u8 }{
        .{ .path = "std/mem/slice.lin", .written = "-> Address[T] where carries(view)\n", .replacement = "-> Address[T] where carries()\n" },
        .{ .path = "std/mem/slots.lin", .written = "offset: UInt64) -> Address[T] where borrows(buffer)\n", .replacement = "offset: UInt64) -> Address[T] where carries(buffer)\n" },
        .{ .path = "std/mem/slots.lin", .written = "offset: UInt64) -> Address[T] where carries(buffer)\n", .replacement = "offset: UInt64) -> Address[T] where carries()\n" },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const files = try gpa.dupe(InMemoryFile, &library.files);
        var replaced = false;
        for (files) |*file| {
            if (!std.mem.eql(u8, file.path, case.path)) continue;
            const at = std.mem.indexOf(u8, file.text, case.written) orelse return error.TestUnexpectedResult;
            file.text = try std.mem.concat(gpa, u8, &.{ file.text[0..at], case.replacement, file.text[at + case.written.len ..] });
            replaced = true;
        }
        try testing.expect(replaced);
        var table: FileTable = .empty;
        var interner: Interner = .empty;
        var sink = Sink.init(gpa);
        var program = try loadFromMemory(gpa, &table, &sink, &interner, library.prelude_dir, files, .program, false, .borrow);
        program.kind = .library;
        var resolved = try @import("../sema/resolve.zig").resolveLibraryPrefix(gpa, &program, &interner, &sink);
        defer resolved.deinit();
        if (@import("../sema/typecheck.zig").typecheckLibraryPrefix(gpa, &resolved.result.expanded, &resolved.result.resolution, &sink)) |checked| {
            var held = checked;
            held.deinit();
        } else |err| if (err != error.InvalidLibraryPrefix) return err;
        var refused = false;
        for (sink.items()) |d| {
            if (d.code == .t_extern and std.mem.indexOf(u8, d.message, "typed storage primitive") != null) refused = true;
        }
        try testing.expect(refused);
    }
}

test "slow: checked construction derives survive library reuse and fallback" {
    try slow_tests.skipUnlessRun();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var prefix: CheckedLibrary = undefined;
    prefix.backing = gpa;
    prefix.arena = std.heap.ArenaAllocator.init(gpa);
    defer prefix.arena.deinit();
    prefix.sources = .{
        .arena = std.heap.ArenaAllocator.init(gpa),
        .program = undefined,
        .table = .empty,
        .interner = .empty,
    };
    defer prefix.sources.deinit();
    const sources_gpa = prefix.sources.arena.allocator();
    const files = try sources_gpa.alloc(InMemoryFile, library.files.len + 1);
    @memcpy(files[0..library.files.len], &library.files);
    files[library.files.len] = .{ .path = "std/index/construction.lin", .text =
        \\pub trait ConstructSeed { fn seed(value: UInt8) -> Self }
        \\impl ConstructSeed for UInt8 { fn seed(value: UInt8) -> Self { value } }
        \\impl ConstructSeed for UInt64 { fn seed(value: UInt8) -> Self { UInt64(value) } }
        \\template impl ConstructSeed where reflect.target: struct, reflect.components: ConstructSeed {
        \\    fn seed(value: UInt8) -> Self {
        \\        reflect.construct(reflect.product, |component| {
        \\            let field: component.Type = ConstructSeed.seed(value)
        \\            field
        \\        }, {})
        \\    }
        \\}
        \\@derive(ConstructSeed)
        \\pub struct Constructed[T] { first: T, second: T }
        \\
    };
    var library_sink = Sink.init(sources_gpa);
    prefix.sources.program = try loadFromMemory(
        sources_gpa,
        &prefix.sources.table,
        &library_sink,
        &prefix.sources.interner,
        library.prelude_dir,
        files,
        .program,
        false,
        .borrow,
    );
    prefix.sources.program.kind = .library;
    for (prefix.sources.program.modules) |module| try testing.expect(module.library);
    prefix.resolved = try @import("../sema/resolve.zig").resolveLibraryPrefix(gpa, &prefix.sources.program, &prefix.sources.interner, &library_sink);
    defer prefix.resolved.deinit();
    prefix.checked = try @import("../sema/typecheck.zig").typecheckLibraryPrefix(gpa, &prefix.resolved.result.expanded, &prefix.resolved.result.resolution, &library_sink);
    defer prefix.checked.deinit();
    prefix.disposals = try checkOwnership(gpa, gpa, &prefix.resolved.result.expanded, &prefix.resolved.result.resolution, &prefix.checked.typing, &library_sink);
    defer prefix.disposals.deinit(gpa);
    try testing.expect(!library_sink.hasErrors());

    const cases = [_]struct { text: []const u8, reused: bool }{
        .{ .text =
        \\import std.index
        \\fn main() -> UInt8 {
        \\    let pair: index.Constructed[UInt8] = index.ConstructSeed.seed(3)
        \\    pair.first + pair.second - 6
        \\}
        , .reused = true },
        .{ .text = try std.mem.concat(gpa, u8, &.{
            files[library.files.len].text,
            \\
            \\@derive(ConstructSeed)
            \\struct Local { first: UInt64, second: UInt8 }
            \\fn main() -> UInt8 {
            \\    let pair: Constructed[UInt64] = ConstructSeed.seed(7)
            \\    let local: Local = ConstructSeed.seed(3)
            \\    if pair.first + pair.second == 14 && local.first == 3 && local.second == 3 { 0 } else { 1 }
            \\}
        }), .reused = false },
    };
    for (cases) |case| {
        var output: [2][]const u8 = undefined;
        const application = [_]InMemoryFile{.{ .path = "main.lin", .text = case.text }};
        for (0..2) |mode| {
            var table: FileTable = .empty;
            var names: Interner = .empty;
            var sink = Sink.init(gpa);
            const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &application, .program, .borrow);
            var scratch = std.heap.ArenaAllocator.init(gpa);
            defer scratch.deinit();
            var measured = testing.FailingAllocator.init(scratch.allocator(), .{});
            var semantics = if (mode == 0)
                try checkProgram(gpa, measured.allocator(), &program, &names, &sink, .program)
            else
                try prefix.checkProgram(gpa, measured.allocator(), &program, &names, &sink, .program);
            defer semantics.deinit(gpa);
            try testing.expectEqual(mode == 1 and case.reused, semantics.reused_library);
            try testing.expect(!sink.hasErrors());
            try testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
            try testing.expect(scratch.reset(.free_all));
            const overwrite = try scratch.allocator().alloc(u8, 64 * 1024);
            @memset(overwrite, 0xa5);
            var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
            defer module.deinit(gpa);
            try testing.expect(!sink.hasErrors());
            try table.buildMaps(gpa);
            var writer: std.Io.Writer.Allocating = .init(gpa);
            try testing.expect(try @import("../backend/mlir.zig").emit(gpa, &writer.writer, &module, &table, &sink, .{}));
            output[mode] = writer.written();
        }
        try testing.expectEqualStrings(output[0], output[1]);
    }
}

/// Checks one in-memory program against the library prefix and hands back its
/// semantics, for tests that read what checking settled.
/// The program, its file table and names live in `gpa`, which must be an
/// arena the caller keeps while it reads the result.
fn checkedWithLibrary(prefix: *LibraryPrefix, gpa: std.mem.Allocator, sink: *Sink, text: []const u8) !Semantics {
    return checkedWithLibraryInputs(prefix, gpa, sink, "main.lin", &.{.{ .path = "main.lin", .text = text }});
}

fn checkedWithLibraryInputs(prefix: *LibraryPrefix, gpa: std.mem.Allocator, sink: *Sink, entry: []const u8, files: []const InMemoryFile) !Semantics {
    const table = try gpa.create(FileTable);
    table.* = .empty;
    const names = try gpa.create(Interner);
    names.* = .empty;
    const program = try gpa.create(Program);
    program.* = try prefix.loadFromMemory(gpa, table, sink, names, entry, files, .program, .borrow);
    return checkProgram(gpa, gpa, program, names, sink, .program);
}

test "empty and singleton numerical outputs have no zero-trip remainder loop" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.num
        \\fn factor(inout n: UInt8) -> UInt8 { n += 1; n }
        \\fn main() -> UInt8 {
        \\    var n = UInt8(0)
        \\    let a: [UInt8; 0] = []
        \\    let _empty_array = a * factor(&n)
        \\    let _one_array = [UInt8(2)] * factor(&n)
        \\    let empty: num.Matrix[UInt8, 1, 0] = num.matrix([[]])
        \\    let one = num.matrix([[UInt8(2)]])
        \\    let _empty_matrix = empty * factor(&n)
        \\    let _one_matrix = one + one
        \\    let _empty_product = one * empty
        \\    let _one_product = one * one
        \\    n - 3
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
    defer module.deinit(gpa);
    const main = module.functionOf(module.entry);
    var calls: usize = 0;
    for (main.insts.items(.tag), 0..) |tag, i| {
        const id = @import("../mir/mir.zig").InstId.at(@intCast(i));
        if (tag == .call and std.mem.endsWith(u8, module.nameOf(main.callOf(id).func), ";factor")) calls += 1;
        if (tag == .div or tag == .rem) {
            const divisor = main.binaryOf(id).rhs;
            try testing.expect(main.tagOf(divisor) != .constant or main.constantOf(divisor) != 0);
        }
    }
    try testing.expectEqual(@as(usize, 3), calls);
    for (main.index_loops) |loop| try testing.expect(main.constantOf(loop.limit) > 0);
}

test "an array's comparison selects the library's implementation for arrays" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    // Calling `same` with two arrays discharges its `Equatable` bound for
    // `[UInt8; 2]`, which selects the implementation the comparison runs.
    const semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn same[T: Equatable](a: T, b: T) -> Bool { a == b }
        \\
        \\fn main() -> UInt8 { if same([UInt8(1), 2], [UInt8(1), 2]) { 0 } else { 1 } }
    );
    try testing.expect(!sink.hasErrors());
    const typing = &semantics.typing;
    var compared = false;
    var rows = typing.implementation_selections.rows.iterator();
    while (rows.next()) |row| {
        const choice = row.value_ptr.* orelse continue;
        const array = switch (typing.get(row.key_ptr.receiver)) {
            .array => |array| array,
            else => continue,
        };
        const id = choice.declaredImplementation() orelse continue;
        const implementation = typing.implementations[id.index()];
        if (implementation.isAmbient()) continue;
        if (array.element == .u8 and typing.arrayCount(array.length) == 2) compared = true;
        // The row is the one `std.cmp` writes for `[T; n]`, and it runs for
        // the array itself.
        try testing.expectEqual(row.key_ptr.receiver, choice.receiver);
        try testing.expectEqual(@import("../sema/types.zig").Head.array, implementation.head);
    }
    try testing.expect(compared);
}

test "the answer a fix adds after a body's last statement takes that statement's indentation and follows its comment" {
    const cases = [_]struct { code: Code, text: []const u8, after: []const u8, inserts: []const u8 }{
        // A body on one line: the answer goes on the next line, indented as
        // that line is, and nothing that precedes the statement on its line
        // is written again.
        .{
            .code = .t_try_answer,
            .text =
            \\fn parse() -> Result[UInt8, Str] {
            \\    .Ok(1)
            \\}
            \\
            \\fn record() { let _ = parse()? }
            \\
            \\fn main() -> UInt8 {
            \\    record()
            \\    0
            \\}
            ,
            .after = "parse()?",
            .inserts = "\n.Ok(())",
        },
        // A comment on the statement's line stays on it, ahead of the answer.
        .{
            .code = .t_try_answer,
            .text =
            \\fn parse() -> Result[UInt8, Str] {
            \\    .Ok(1)
            \\}
            \\
            \\fn record() {
            \\    let count = parse()?
            \\    let _ = count // recorded
            \\    // a comment on the line after
            \\}
            \\
            \\fn main() -> UInt8 {
            \\    record()
            \\    0
            \\}
            ,
            .after = "// recorded",
            .inserts = "\n    .Ok(())",
        },
    };
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink: Sink = .init(gpa);
        _ = try checkedWithLibrary(&prefix, gpa, &sink, case.text);
        const at: u32 = @intCast(std.mem.indexOf(u8, case.text, case.after).? + case.after.len);
        var found = false;
        for (sink.items()) |d| {
            if (d.code != case.code) continue;
            for (d.fixes) |fix| for (fix.edits) |edit| {
                if (edit.span.start == at and edit.span.end == at and std.mem.eql(u8, edit.text, case.inserts)) found = true;
            };
        }
        try testing.expect(found);
    }
}

// Mutate the carried library itself: a program cannot redeclare these confined
// primitives, and malformed library declarations must fail before MIR exists.
test "slow: GPU selector declarations have their certified signatures" {
    try slow_tests.skipUnlessRun();
    const cases = [_]struct { before: []const u8, after: []const u8, refusal: ?Code = .t_extern }{
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .refusal = null },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(body: fn(value: Float32 = 0.0) -> Float32)", .refusal = .t_default },
        .{ .before = "linea_gpu_reduce_function(body: fn(left: Float32, right: Float32) -> Float32)", .after = "linea_gpu_reduce_function(body: fn(left: Float32, right: Float32 = 0.0) -> Float32)", .refusal = .t_default },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(body: fn(value: Float32) -> Float32 = |value| value)", .refusal = .t_default },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(sink body: fn(value: Float32) -> Float32)" },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(body: fn(inout value: Float32) -> Float32)" },
        .{ .before = "linea_gpu_reduce_function(body: fn(left: Float32, right: Float32) -> Float32)", .after = "linea_gpu_reduce_function(body: fn(left: Float32, sink right: Float32) -> Float32)" },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(body: inout fn(value: Float32) -> Float32)" },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32)", .after = "linea_gpu_function(body: fn(value: Float32) -> Float32 where carries(value))", .refusal = null },
        .{ .before = "linea_gpu_function(body: fn(value: Float32) -> Float32) -> UInt64", .after = "linea_gpu_function(body: fn(value: Float32) -> Float32) -> UInt64 where carries(body)", .refusal = null },
        .{ .before = "linea_gpu_matmul_function() -> UInt64", .after = "linea_gpu_matmul_function(count: UInt64 = 0) -> UInt64", .refusal = .t_extern_runtime },
        .{ .before = "linea_gpu_matmul_function() -> UInt64", .after = "linea_gpu_matmul_function() -> UInt32" },
    };
    for (cases) |case| {
        var arena: std.heap.ArenaAllocator = .init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const files = try gpa.dupe(InMemoryFile, &library.files);
        var replaced = false;
        for (files) |*file| {
            if (!std.mem.eql(u8, file.path, "std/mem/gpu.lin")) continue;
            const at = std.mem.indexOf(u8, file.text, case.before) orelse return error.TestUnexpectedResult;
            file.text = try std.mem.concat(gpa, u8, &.{ file.text[0..at], case.after, file.text[at + case.before.len ..] });
            replaced = true;
        }
        try testing.expect(replaced);
        var table: FileTable = .empty;
        var interner: Interner = .empty;
        var sink = Sink.init(gpa);
        var program = try loadFromMemory(gpa, &table, &sink, &interner, library.prelude_dir, files, .program, false, .borrow);
        program.kind = .library;
        var resolved = try @import("../sema/resolve.zig").resolveLibraryPrefix(gpa, &program, &interner, &sink);
        defer resolved.deinit();
        if (@import("../sema/typecheck.zig").typecheckLibraryPrefix(gpa, &resolved.result.expanded, &resolved.result.resolution, &sink)) |checked| {
            var held = checked;
            defer held.deinit();
            try testing.expect(case.refusal == null);
            const raw = held.typing.raw_accesses;
            for ([_]struct { decl: DeclId, arity: ?u32 }{
                .{ .decl = raw.gpu_function, .arity = 1 },
                .{ .decl = raw.gpu_reduce_function, .arity = 2 },
                .{ .decl = raw.gpu_matmul_function, .arity = null },
            }) |selector| {
                try testing.expect(selector.decl != .none);
                const signature = held.typing.get(held.typing.declSignature(selector.decl)).callable;
                try testing.expect(held.typing.validGpuSelectorSignature(signature, selector.arity));
            }
        } else |err| if (err != error.InvalidLibraryPrefix) return err;
        if (case.refusal) |code| {
            var refused = false;
            for (sink.items()) |diagnostic| if (diagnostic.code == code) {
                refused = true;
            };
            if (!refused) std.debug.print("GPU selector mutation was not refused: {s}\n", .{case.after});
            try testing.expect(refused);
        } else try testing.expect(!sink.hasErrors());
    }
}

test "the library's erased closure declarations are found and certified" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    const semantics = try checkedWithLibrary(&prefix, gpa, &sink, "fn main() -> UInt8 { 0 }");
    try testing.expect(!sink.hasErrors());
    const raw = semantics.typing.raw_accesses;
    for ([_]DeclId{ raw.closure, raw.closure_entry_type, raw.closure_open_in, raw.closure_open, raw.closure_entry, raw.closure_settle, raw.closure_size }) |d| {
        try testing.expect(d != DeclId.none);
    }
    // `open_in` and `open` are the ones `Closure` declares, not another type's
    // of those names.
    const ast = &semantics.expanded.ast;
    try testing.expectEqualStrings("Closure", ast.tokenText(ast.memberOwner(raw.closure_open_in)));
    try testing.expectEqualStrings("Closure", ast.tokenText(ast.memberOwner(raw.closure_open)));
    try testing.expect(raw.erasure(raw.closure_size) and !raw.erasure(raw.closure_open_in) and !raw.erasure(raw.closure_open));
}

test "every declaration the raw-access table names is one the library declares" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    // Load the modules declaring every privileged entry. Only a root the
    // manifest grants `extern` imports `std.ffi`.
    const table = try gpa.create(FileTable);
    table.* = .empty;
    const names = try gpa.create(Interner);
    names.* = .empty;
    const program = try gpa.create(Program);
    program.* = try prefix.loadFromMemory(gpa, table, &sink, names, "main.lin", &.{
        .{ .path = "linea.json", .text = "{ \"extern\": [\".\"] }" },
        .{ .path = "main.lin", .text = "import std.ffi\nimport std.http\nimport std.bench\nfn _views(_bytes: ffi.Bytes, _status: http.Status, _schedule: bench.Schedule) {}\nfn main() -> UInt8 { 0 }" },
    }, .program, .borrow);
    const semantics = try checkProgram(gpa, gpa, program, names, &sink, .program);
    try testing.expect(!sink.hasErrors());
    // A field the library no longer answers would leave the confinement or
    // the intrinsic it names with nothing to hold.
    const raw = semantics.typing.raw_accesses;
    var missing: usize = 0;
    inline for (@typeInfo(@TypeOf(raw)).@"struct".fields) |field| {
        const held = @field(raw, field.name);
        const all: []const DeclId = if (@TypeOf(held) == DeclId) &.{held} else &held;
        for (all) |d| if (d == DeclId.none) {
            std.debug.print("RawAccesses.{s} names no library declaration\n", .{field.name});
            missing += 1;
        };
    }
    try testing.expectEqual(@as(usize, 0), missing);
}

test "generatedComponentName and subjectAt spell struct fields, enum payloads and newtype bases" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    const semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\@derive(Equatable)
        \\struct Pair { first: UInt8, second: UInt8 }
        \\@derive(Equatable)
        \\enum Slot { Empty, Held(UInt8) }
        \\@derive(Equatable)
        \\type Meters = UInt8
        \\fn main() -> UInt8 {
        \\    let pair: Pair = .{ first = 1, second = 2 }
        \\    let slot: Slot = .Held(3)
        \\    if pair == pair && slot == slot && Meters(4) == Meters(4) { 0 } else { 1 }
        \\}
    );
    try testing.expect(!sink.hasErrors());
    const expanded = &semantics.expanded;
    var names: std.StringHashMapUnmanaged(void) = .empty;
    for (0..expanded.generatedSourceCount()) |index| {
        const part = expanded.ast.parts[expanded.source.ast.parts.len + index];
        for (part.token_start..part.token_end) |at| {
            const token = @import("../lexer/token.zig").TokenId.at(@intCast(at));
            if (!std.mem.startsWith(u8, expanded.ast.tokenText(token), "_linea_derive_")) continue;
            const spelled = try expanded.generatedComponentName(gpa, part.file, expanded.ast.tokenSpan(token)) orelse continue;
            try names.put(gpa, spelled, {});
        }
    }
    for ([_][]const u8{ "Pair.first", "Pair.second", "Slot.Held.0", "Meters.0" }) |expected| {
        try testing.expect(names.contains(expected));
    }
    // A report names a generated binding by its component and a written
    // binding by its name.
    var subjects: std.StringHashMapUnmanaged(void) = .empty;
    for (0..expanded.ast.tokens.len) |at| {
        const token = @import("../lexer/token.zig").TokenId.at(@intCast(at));
        const text = expanded.ast.tokenText(token);
        if (!std.mem.startsWith(u8, text, "_linea_derive_") and !std.mem.eql(u8, text, "slot")) continue;
        try subjects.put(gpa, try expanded.subjectAt(gpa, token), {});
    }
    try testing.expect(subjects.contains("`Pair.first`"));
    try testing.expect(subjects.contains("`slot`"));
    // A span no generated binding covers has no component name.
    try testing.expectEqual(@as(?[]const u8, null), try expanded.generatedComponentName(gpa, expanded.source.ast.parts[0].file, .{ .start = 0, .end = 1 }));
}

test "unmetRequirement explains through the requirement that fails on its own" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    _ = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Mark {}
        \\struct Wrap[T] { value: T }
        \\struct Pair[T] { value: T }
        \\struct Plain {}
        \\impl[T: Mark] Mark for Wrap[T] {}
        \\impl[T] Mark for Pair[T] where Wrap[Pair[T]]: Mark, T: Mark {}
        \\fn need[T: Mark](_value: T) -> UInt8 { 0 }
        \\fn main() -> UInt8 { need(Pair[Plain] { value = .{} }) }
    );
    var found = false;
    for (sink.items()) |diagnostic| {
        if (diagnostic.code != .t_bound) continue;
        try testing.expect(diagnostic.notes.len > 0);
        // `Wrap[Pair[Plain]]` fails only because `Pair[Plain]` does, so the
        // note names the requirement on `T` instead.
        try testing.expectEqualStrings("`Pair[T]` implements `Mark` when `T` implements `Mark`, and `Plain` does not", diagnostic.notes[0]);
        found = true;
    }
    try testing.expect(found);
}

// A module nested in another library module, such as `std.io.core` in
// `std.io`, has every public trait passed on by the module enclosing it.
// A diagnostic that asks for a `use` names such a trait through the
// enclosing module, whether or not a program loads that module, so the
// enclosing module must offer it.
test "a nested library module's public traits are passed on by the module enclosing it" {
    for (library.files) |nested| {
        if (!std.mem.endsWith(u8, nested.path, ".lin")) continue;
        const dir = std.fs.path.dirnamePosix(nested.path) orelse continue;
        const outer = std.fs.path.dirnamePosix(dir) orelse continue;
        // A module directly under the library root is not nested.
        if (std.mem.indexOfScalar(u8, outer, '/') == null) continue;
        const inner = std.fs.path.basenamePosix(dir);
        var lines = std.mem.splitScalar(u8, nested.text, '\n');
        while (lines.next()) |line| {
            if (!std.mem.startsWith(u8, line, "pub trait ")) continue;
            const rest = line["pub trait ".len..];
            var end: usize = 0;
            while (end < rest.len and (std.ascii.isAlphanumeric(rest[end]) or rest[end] == '_')) end += 1;
            const name = rest[0..end];
            var wanted: [256]u8 = undefined;
            const written = try std.fmt.bufPrint(&wanted, "pub use {s}.{s}", .{ inner, name });
            var passed_on = false;
            for (library.files) |enclosing| {
                if (!std.mem.eql(u8, std.fs.path.dirnamePosix(enclosing.path) orelse "", outer)) continue;
                var enclosing_lines = std.mem.splitScalar(u8, enclosing.text, '\n');
                while (enclosing_lines.next()) |held| {
                    if (std.mem.eql(u8, std.mem.trim(u8, held, " \r"), written)) passed_on = true;
                }
            }
            if (!passed_on) {
                std.debug.print("{s} declares `{s}`, and nothing in `{s}` writes `{s}`\n", .{ nested.path, name, outer, written });
                return error.NestedTraitNotPassedOn;
            }
        }
    }
}

test "simd MIR verifier independently refuses corrupted lane facts and destination roles" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn main() -> UInt8 {
        \\    let left: @simd [Float32; 3] = [1.0, 2.0, 3.0]
        \\    let right: [Float32; 3] = [4.0, 5.0, 6.0]
        \\    let result = left + right
        \\    UInt8(result[0])
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)) orelse return error.TestUnexpectedResult;
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    var found = false;
    for (module.functions) |*function| {
        for (function.insts.items(.tag), 0..) |tag, i| {
            if (tag != .simd_arithmetic) continue;
            const id: @import("../mir/mir.zig").InstId = @enumFromInt(@as(u32, @intCast(i)));
            const at = function.insts.items(.data)[i].simd.index();
            const saved = function.simdOf(id);
            const extra = @constCast(function.extra);
            for (0..6) |mutation| {
                var corrupted = saved;
                switch (mutation) {
                    0 => corrupted.element = .bool_,
                    1 => corrupted.lanes += 1,
                    2 => corrupted.destination = saved.lhs,
                    3 => corrupted.lhs_scalar = true,
                    4 => corrupted.rhs = .none,
                    5 => corrupted.operation = .rem,
                    else => unreachable,
                }
                @memcpy(extra[at..][0..@TypeOf(saved).extra_len], &corrupted.encode());
                var refused: Sink = .init(gpa);
                try testing.expect(!try @import("../mir/verify.zig").verify(gpa, &module, &refused));
                try testing.expect(refused.hasErrors());
                @memcpy(extra[at..][0..@TypeOf(saved).extra_len], &saved.encode());
            }
            for ([_]usize{ 5, 6 }) |field| {
                extra[at + field] = @enumFromInt(99);
                var refused: Sink = .init(gpa);
                try testing.expect(!try @import("../mir/verify.zig").verify(gpa, &module, &refused));
                try testing.expect(refused.hasErrors());
                @memcpy(extra[at..][0..@TypeOf(saved).extra_len], &saved.encode());
            }
            const saved_index = function.insts.items(.data)[i].simd;
            function.insts.items(.data)[i].simd = @enumFromInt(@as(u32, @intCast(function.extra.len)));
            var refused: Sink = .init(gpa);
            try testing.expect(!try @import("../mir/verify.zig").verify(gpa, &module, &refused));
            try testing.expect(refused.hasErrors());
            function.insts.items(.data)[i].simd = saved_index;
            found = true;
        }
    }
    try testing.expect(found);
}

test "simd qualifiers preserve unchanged ordinary arithmetic bodies" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn qualification_double(values: [Float32; 4]) -> [Float32; 4] {
        \\    values + values
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let qualified: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    let a = qualification_double(plain)
        \\    let b = qualification_double(qualified)
        \\    UInt8(a[0] + b[0])
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var declaration: @import("../syntax/node.zig").DeclId = .none;
    for (0..ast.declCount()) |i| {
        const d: @import("../syntax/node.zig").DeclId = .at(@intCast(i));
        if (std.mem.eql(u8, ast.tokenText(ast.declName(d)), "qualification_double")) declaration = d;
    }
    try testing.expect(declaration != .none);
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var count: usize = 0;
    var first_name: ?[]const u8 = null;
    for (instances.table().instances) |instance| {
        if (instance.key.body != .declaration or instance.key.body.declaration != declaration) continue;
        if (first_name) |name| try testing.expect(!std.mem.eql(u8, name, instance.name)) else first_name = instance.name;
        count += 1;
    }
    try testing.expectEqual(@as(usize, 2), count);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var modes: [2]bool = @splat(false);
    for (module.functions, module.origins) |function, origin| {
        if (origin.decl != declaration) continue;
        const signature = module.types.get(function.signature).callable;
        const parameter = module.types.callableParams(signature)[0].ty;
        try testing.expect(module.types.get(parameter) == .array);
        var vector_arithmetic = false;
        for (function.insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector_arithmetic = true;
        };
        try testing.expectEqual(parameter, function.return_type);
        try testing.expect(!modes[@intFromBool(vector_arithmetic)]);
        modes[@intFromBool(vector_arithmetic)] = true;
    }
    try testing.expect(modes[0] and modes[1]);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd requests preserve one logical array type" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn main() -> UInt8 {
        \\    let _ordinary: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let _requested: @simd [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    0
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const statements = ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)));
    try testing.expectEqual(@as(usize, 2), statements.len);
    const ordinary = semantics.typing.bindingType(semantics.res.bindingOf(statements[0]));
    const requested = semantics.typing.bindingType(semantics.res.bindingOf(statements[1]));
    try testing.expectEqual(ordinary, requested);
    try testing.expect(!ast.stmtData(statements[0]).annotation.simd);
    try testing.expect(ast.stmtData(statements[1]).annotation.simd);
}

test "simd flow joins definitions and loop backedges without tainting a strong overwrite" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn flow(flag: Bool, plain: [Float32; 4], requested: [Float32; 4]) -> Float32 {
        \\    var working = copy(plain)
        \\    if flag { working = copy(requested) } else { working = copy(plain) }
        \\    let joined = working + working
        \\    working = copy(plain)
        \\    let overwritten = working + working
        \\    var repeated = copy(plain)
        \\    var index: UInt64 = 0
        \\    var sum = Float32(0.0)
        \\    while index < 2 {
        \\        let prior = repeated + repeated
        \\        sum += prior[0]
        \\        repeated = copy(requested)
        \\        index += 1
        \\    }
        \\    let loop_result = repeated + repeated
        \\    joined[0] + overwritten[0] + loop_result[0] + sum
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    UInt8(flow(true, plain, requested))
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const table = instances.table();
    const ast = &semantics.expanded.ast;
    var found = false;
    var selected: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body != .declaration or instance.key.representations.len == 0) continue;
        const decl = instance.key.body.declaration;
        if (!std.mem.eql(u8, ast.tokenText(ast.declName(decl)), "flow")) continue;
        selected = .at(@intCast(ordinal));
        var pending: std.ArrayList(node.ExprId) = .empty;
        defer pending.deinit(gpa);
        try pending.append(gpa, ast.declBody(decl));
        const names = [_][]const u8{ "joined", "overwritten", "prior", "loop_result" };
        const expected = [_]bool{ true, false, true, true };
        var seen: [names.len]bool = @splat(false);
        while (pending.pop()) |expression| switch (ast.exprTag(expression)) {
            .block => for (ast.blockStmts(ast.blockOf(expression))) |statement| {
                const data = ast.stmtData(statement);
                if (data.init == .none) continue;
                try pending.append(gpa, data.init);
                if (ast.stmtTag(statement) != .let_decl) continue;
                const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
                for (names, expected, 0..) |want, mode, index| {
                    if (!std.mem.eql(u8, name, want)) continue;
                    const actual = table.modeFor(selected, data.init);
                    if (mode != actual) std.debug.print("{s}: expected mode {any}, found {any}\n", .{ name, mode, actual });
                    try testing.expectEqual(mode, actual);
                    seen[index] = true;
                }
            },
            .conditional => {
                const conditional = ast.conditional(expression);
                try pending.append(gpa, conditional.then);
                if (conditional.otherwise != .none) try pending.append(gpa, conditional.otherwise);
            },
            .while_ => try pending.append(gpa, ast.binary(expression).rhs),
            else => {},
        };
        for (seen) |present| try testing.expect(present);
        found = true;
    }
    try testing.expect(found);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var vectors: usize = 0;
    for (module.functions[selected.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 3), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd requests survive unchanged generic black box transport" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\fn transport(values: [Float32; 4]) -> [Float32; 4] {
        \\    bench.black_box(copy(values))
        \\}
        \\fn main() -> UInt8 {
        \\    let requested: @simd [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let through = transport(requested)
        \\    let answer = through + through
        \\    UInt8(answer[0])
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry)
            main_instance = .at(@intCast(ordinal));
    }
    try testing.expect(main_instance != .none);
    var found = false;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        if (!std.mem.eql(u8, name, "answer")) continue;
        try testing.expect(table.modeFor(main_instance, ast.stmtData(statement).init));
        found = true;
    }
    try testing.expect(found);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var vectors: usize = 0;
    for (module.functions[main_instance.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 1), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd returned components preserve independent generic argument positions" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn independent[V: Owned + Copyable](left: V, right: V) -> (V, V) {
        \\    (copy(left), copy(right))
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    let forward = independent(requested, plain)
        \\    let reverse = independent(plain, requested)
        \\    let forward_first = forward._0 + forward._0
        \\    let forward_second = forward._1 + forward._1
        \\    let reverse_first = reverse._0 + reverse._0
        \\    let reverse_second = reverse._1 + reverse._1
        \\    UInt8(forward_first[0] + forward_second[0] + reverse_first[0] + reverse_second[0])
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry)
            main_instance = .at(@intCast(ordinal));
    }
    try testing.expect(main_instance != .none);
    const wanted = [_][]const u8{ "forward_first", "forward_second", "reverse_first", "reverse_second" };
    const modes = [_]bool{ true, false, false, true };
    var seen: [wanted.len]bool = @splat(false);
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        for (wanted, modes, 0..) |expected, mode, ordinal| {
            if (!std.mem.eql(u8, name, expected)) continue;
            const actual = table.modeFor(main_instance, ast.stmtData(statement).init);
            if (mode != actual) std.debug.print("{s}: expected mode {any}, found {any}\n", .{ name, mode, actual });
            try testing.expectEqual(mode, actual);
            seen[ordinal] = true;
        }
    }
    for (seen) |present| try testing.expect(present);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var vectors: usize = 0;
    for (module.functions[main_instance.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 2), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd component inputs specialize unchanged ordinary tuple parameters independently" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn components(pair: ([Float32; 4], [Float32; 4])) -> Float32 {
        \\    let first = pair._0 + pair._0
        \\    let second = pair._1 + pair._1
        \\    first[0] + second[0]
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    let left = components((copy(requested), copy(plain)))
        \\    let right = components((copy(plain), copy(requested)))
        \\    let ordinary = components((copy(plain), copy(plain)))
        \\    UInt8(left + right + ordinary + plain[0] + requested[0])
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry)
            main_instance = .at(@intCast(ordinal));
    }
    const wanted = [_][]const u8{ "left", "right", "ordinary" };
    const expected = [_][2]bool{ .{ true, false }, .{ false, true }, .{ false, false } };
    var targets: [3]@import("../sema/instantiate.zig").InstanceId = @splat(.none);
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        for (wanted, 0..) |item, ordinal| {
            if (!std.mem.eql(u8, name, item)) continue;
            const target = table.factsFor(main_instance).?.calls.get(ast.stmtData(statement).init).?;
            targets[ordinal] = target;
            const decl = table.instances[target.index()].key.body.declaration;
            var component: usize = 0;
            for (ast.blockStmts(ast.blockOf(ast.declBody(decl)))) |local| {
                if (ast.stmtTag(local) != .let_decl) continue;
                try testing.expect(component < 2);
                const actual = table.modeFor(target, ast.stmtData(local).init);
                if (expected[ordinal][component] != actual)
                    std.debug.print("{s} component{d}: expected {any}, found {any}\n", .{ item, component, expected[ordinal][component], actual });
                try testing.expectEqual(expected[ordinal][component], actual);
                component += 1;
            }
            try testing.expectEqual(@as(usize, 2), component);
        }
    }
    for (targets) |target| try testing.expect(target != .none);
    try testing.expect(targets[0] != targets[1] and targets[0] != targets[2] and targets[1] != targets[2]);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    for (targets, 0..) |target, ordinal| {
        var vectors: usize = 0;
        for (module.functions[target.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vectors += 1;
        };
        try testing.expectEqual(@as(usize, if (ordinal == 2) 0 else 1), vectors);
    }
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd canonical mask summaries preserve mask-only selection requests" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.simd
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    let requested_mask = simd.less(requested, plain)
        \\    let ordinary_mask = simd.less(plain, plain)
        \\    let requested_selection = simd.select(requested_mask, plain, plain)
        \\    let ordinary_selection = simd.select(ordinary_mask, plain, plain)
        \\    let requested_sum = requested_selection + requested_selection
        \\    let ordinary_sum = ordinary_selection + ordinary_selection
        \\    UInt8(requested_sum[0] + ordinary_sum[0])
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry)
            main_instance = .at(@intCast(ordinal));
    }
    const wanted = [_][]const u8{ "requested_mask", "ordinary_mask", "requested_selection", "ordinary_selection", "requested_sum", "ordinary_sum" };
    const modes = [_]bool{ true, false, true, false, true, false };
    var seen: [wanted.len]bool = @splat(false);
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        for (wanted, modes, 0..) |expected, mode, ordinal| {
            if (!std.mem.eql(u8, name, expected)) continue;
            const actual = table.modeFor(main_instance, ast.stmtData(statement).init);
            if (mode != actual) std.debug.print("{s}: expected mode {any}, found {any}\n", .{ name, mode, actual });
            try testing.expectEqual(mode, actual);
            seen[ordinal] = true;
        }
    }
    for (seen) |present| try testing.expect(present);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var vectors: usize = 0;
    for (module.functions[main_instance.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 1), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd logical call discovery is shared across representation contexts" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn inner(values: [Float32; 4]) -> [Float32; 4] { values + values }
        \\fn outer(values: [Float32; 4]) -> [Float32; 4] { inner(values) }
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    let ordinary = outer(plain)
        \\    let vector = outer(requested)
        \\    UInt8(ordinary[0] + vector[0])
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var logical: usize = 0;
    var requested: usize = 0;
    for (instances.table().instances) |instance| {
        if (instance.key.representations.len == 0 and instance.key.component_requests.len == 0) logical += 1 else requested += 1;
    }
    try testing.expect(requested >= 2);
    try testing.expectEqual(logical, instances.builder.discovery_visits);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd record field versions preserve construction and strong overwrite independently" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Holder { left: [Float32; 4], right: [Float32; 4] }
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    var holder = Holder { left = copy(requested), right = copy(plain) }
        \\    let before = holder.left + holder.left
        \\    holder.left = copy(plain)
        \\    let after = holder.left + holder.left
        \\    holder.right = copy(requested)
        \\    let sibling = holder.right + holder.right
        \\    let retained = holder.left + holder.left
        \\    UInt8(before[0] + after[0] + sibling[0] + retained[0] + plain[0] + requested[0])
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry) {
        main_instance = .at(@intCast(ordinal));
    };
    const wanted = [_][]const u8{ "before", "after", "sibling", "retained" };
    const modes = [_]bool{ true, false, true, false };
    var seen: [wanted.len]bool = @splat(false);
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        for (wanted, modes, 0..) |expected, mode, ordinal| {
            if (!std.mem.eql(u8, name, expected)) continue;
            const actual = table.modeFor(main_instance, ast.stmtData(statement).init);
            if (mode != actual) std.debug.print("{s}: expected mode {any}, found {any}\n", .{ name, mode, actual });
            try testing.expectEqual(mode, actual);
            seen[ordinal] = true;
        }
    }
    for (seen) |present| try testing.expect(present);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var vectors: usize = 0;
    for (module.functions[main_instance.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 2), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd request discovery reads only runtime callee operands" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn generic[T, let n: UInt64](_values: [T; n]) -> UInt8 { 0 }
        \\fn main() -> UInt8 { generic[UInt8, 4]([1, 2, 3, 4]) }
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)).?;
    defer module.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd inout record and projected field effects preserve strong versions" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Holder { left: [Float32; 4], right: [Float32; 4] }
        \\fn write_record(inout target: Holder, source: [Float32; 4]) { target.left = copy(source) }
        \\fn write_array(inout target: [Float32; 4], source: [Float32; 4]) { target = copy(source) }
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    var holder = Holder { left = copy(plain), right = copy(requested) }
        \\    write_record(&holder, requested)
        \\    let from_record = holder.left + holder.left
        \\    write_record(&holder, plain)
        \\    let cleared_record = holder.left + holder.left
        \\    write_array(&holder.left, requested)
        \\    let from_field = holder.left + holder.left
        \\    write_array(&holder.left, plain)
        \\    let cleared_field = holder.left + holder.left
        \\    let sibling = holder.right + holder.right
        \\    UInt8(from_record[0] + cleared_record[0] + from_field[0] + cleared_field[0] + sibling[0] + plain[0] + requested[0])
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry) {
        main_instance = .at(@intCast(ordinal));
    };
    const wanted = [_][]const u8{ "from_record", "cleared_record", "from_field", "cleared_field", "sibling" };
    const modes = [_]bool{ true, false, true, false, true };
    var seen: [wanted.len]bool = @splat(false);
    var correct = true;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        for (wanted, modes, 0..) |expected, mode, ordinal| {
            if (!std.mem.eql(u8, name, expected)) continue;
            const actual = table.modeFor(main_instance, ast.stmtData(statement).init);
            if (mode != actual) {
                std.debug.print("{s}: expected mode {any}, found {any}\n", .{ name, mode, actual });
                correct = false;
            }
            seen[ordinal] = true;
        }
    }
    for (seen) |present| try testing.expect(present);
    try testing.expect(correct);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var vectors: usize = 0;
    for (module.functions[main_instance.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 3), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd request discovery reads checked function values without type argument syntax" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn ignore[T, U](_first: T, _second: U) -> UInt8 { 0 }
        \\fn main() -> UInt8 {
        \\    let picked = ignore[UInt8, Bool]
        \\    picked(1, false)
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var module = (try @import("../mir/lower.zig").lowerProgram(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program)).?;
    defer module.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd final publication keeps only reachable selected call contexts" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn publication_double(values: [Float32; 4]) -> [Float32; 4] { values + values }
        \\fn main() -> UInt8 {
        \\    let requested: @simd [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let answer = publication_double(requested)
        \\    UInt8(answer[0])
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    var declaration: @import("../syntax/node.zig").DeclId = .none;
    var published: usize = 0;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body != .declaration) continue;
        const decl = instance.key.body.declaration;
        if (decl == semantics.res.entry) main_instance = .at(@intCast(ordinal));
        if (std.mem.eql(u8, ast.tokenText(ast.declName(decl)), "publication_double")) {
            declaration = decl;
            published += 1;
        }
    }
    try testing.expect(main_instance != .none and declaration != .none);
    var written: @import("../syntax/node.zig").ExprId = .none;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const binding = semantics.res.bindingOf(statement);
        if (std.mem.eql(u8, ast.tokenText(semantics.res.declaringToken(binding)), "answer")) written = ast.stmtData(statement).init;
    }
    try testing.expect(written != .none);
    const selected = table.factsFor(main_instance).?.calls.get(written).?;
    try testing.expectEqual(declaration, table.instances[selected.index()].key.body.declaration);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var seen_call = false;
    for (module.functions[main_instance.index()].call_sites) |site| {
        if (site.expr != written) continue;
        const actual = module.functions[main_instance.index()].insts.items(.data)[site.call.index()].call.func;
        try testing.expectEqual(selected.index(), actual.index());
        seen_call = true;
    }
    try testing.expect(seen_call);
    var vectors: usize = 0;
    for (module.functions[selected.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 1), vectors);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    try testing.expectEqual(@as(usize, 1), published);
}

test "simd publication retains function addresses and foreign callbacks" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink: Sink = .init(gpa);
    const text =
        \\extern fn publication_invoke(callback: fn(value: UInt8) -> UInt8, value: UInt8) -> UInt8
        \\fn publication_callback(value: UInt8) -> UInt8 { value }
        \\fn publication_address(values: [Float32; 4]) -> [Float32; 4] { values + values }
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    let indirect = publication_address
        \\    let first = publication_address(requested)
        \\    let second = indirect(plain)
        \\    let via_c = publication_invoke(publication_callback, 1)
        \\    UInt8(first[0] + second[0]) + via_c
        \\}
    ;
    var semantics = try checkedWithLibraryInputs(&prefix, gpa, &sink, "publication", &.{
        .{ .path = "publication/linea.json", .text = "{ \"extern\": [\".\"] }" },
        .{ .path = "publication/main.lin", .text = text },
    });
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    var callback_decl: @import("../syntax/node.zig").DeclId = .none;
    var array_bodies: usize = 0;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body != .declaration) continue;
        const decl = instance.key.body.declaration;
        if (decl == semantics.res.entry) main_instance = .at(@intCast(ordinal));
        const name = ast.tokenText(ast.declName(decl));
        if (std.mem.eql(u8, name, "publication_address")) array_bodies += 1;
        if (std.mem.eql(u8, name, "publication_callback")) callback_decl = decl;
    }
    try testing.expect(main_instance != .none and callback_decl != .none);
    try testing.expectEqual(@as(usize, 2), array_bodies);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var ordinary_address = false;
    var foreign_address = false;
    for (module.functions[main_instance.index()].insts.items(.tag), module.functions[main_instance.index()].insts.items(.data)) |tag, data| {
        if (tag == .function_addr) {
            const target = data.function;
            if (!std.mem.eql(u8, ast.tokenText(ast.declName(module.origins[target.index()].decl)), "publication_address")) continue;
            var vectors: usize = 0;
            for (module.functions[target.index()].insts.items(.tag)) |operation| if (operation == .simd_arithmetic) {
                vectors += 1;
            };
            try testing.expectEqual(@as(usize, 0), vectors);
            ordinary_address = true;
        }
        if (tag == .foreign_function_addr) {
            try testing.expectEqual(callback_decl, module.origins[data.function.index()].decl);
            foreign_address = true;
        }
    }
    try testing.expect(ordinary_address and foreign_address);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd final demand avoids pending return context signatures" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn early(values: [Float32; 4]) -> [Float32; 4] { copy(values) }
        \\fn late(values: [Float32; 4]) -> [Float32; 4] { early(early(values)) }
        \\fn merge(left: [Float32; 4], right: [Float32; 4]) -> [Float32; 4] { left + right }
        \\fn main() -> UInt8 {
        \\    let values: @simd [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let short = early(values)
        \\    let long = late(values)
        \\    let result = merge(short, long)
        \\    UInt8(result[0])
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var requested: usize = 0;
    var merge_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.representations.len != 0) requested += 1;
        if (instance.key.body == .declaration and std.mem.eql(u8, ast.tokenText(ast.declName(instance.key.body.declaration)), "merge")) {
            try testing.expectEqualSlices(bool, &.{ true, true }, instance.key.representations);
            try testing.expect(merge_instance == .none);
            merge_instance = .at(@intCast(ordinal));
        }
    }
    try testing.expectEqual(@as(usize, 3), requested);
    try testing.expect(merge_instance != .none);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    var vector_ops: usize = 0;
    for (module.functions[merge_instance.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vector_ops += 1;
    };
    try testing.expectEqual(@as(usize, 1), vector_ops);
    // Three real signatures: early(Q), late(Q), merge(Q,Q). A pending late
    // result must not create merge(Q,P) before the same dependency settles.
    try testing.expectEqual(requested, instances.builder.request_contexts_created);
}

test "simd recursive request context keys preserve parameter order under source permutations" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    const left =
        \\fn rotate_left(first: [Float32; 4], second: [Float32; 4], remaining: UInt8) -> [Float32; 4] {
        \\    if remaining == 0 { first + first } else { rotate_right(second, first, remaining - 1) }
        \\}
    ;
    const right =
        \\fn rotate_right(first: [Float32; 4], second: [Float32; 4], remaining: UInt8) -> [Float32; 4] {
        \\    if remaining == 0 { second + second } else { rotate_left(second, first, remaining - 1) }
        \\}
    ;
    const before_calls =
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
    ;
    const plain_call = "    let ordinary = rotate_left(plain, plain, 2)\n";
    const first_call = "    let first = rotate_left(requested, plain, 2)\n";
    const second_call = "    let second = rotate_left(plain, requested, 2)\n";
    const after_calls = "    UInt8(ordinary[0] + first[0] + second[0])\n}\n";
    for ([_]bool{ false, true }) |reverse_declarations| {
        for ([_]bool{ false, true }) |reverse_calls| {
            var arena = std.heap.ArenaAllocator.init(testing.allocator);
            defer arena.deinit();
            const gpa = arena.allocator();
            var sink = Sink.init(gpa);
            const text = try std.fmt.allocPrint(gpa, "{s}\n{s}\n{s}\n{s}{s}{s}{s}", .{
                if (reverse_declarations) right else left,
                if (reverse_declarations) left else right,
                before_calls,
                if (reverse_calls) second_call else plain_call,
                first_call,
                if (reverse_calls) plain_call else second_call,
                after_calls,
            });
            var semantics = try checkedWithLibrary(&prefix, gpa, &sink, text);
            defer semantics.deinit(gpa);
            try testing.expect(!sink.hasErrors());
            var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
            defer instances.deinit();
            try testing.expect(!sink.hasErrors());
            var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
            defer module.deinit(gpa);
            try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
            const table = instances.table();
            const ast = &semantics.expanded.ast;
            var signatures: [2][3]bool = @splat(@splat(false));
            for (table.instances, 0..) |instance, ordinal| {
                if (instance.key.body != .declaration) continue;
                const name = ast.tokenText(ast.declName(instance.key.body.declaration));
                const side: usize = if (std.mem.eql(u8, name, "rotate_left")) 0 else if (std.mem.eql(u8, name, "rotate_right")) 1 else continue;
                const modes = instance.key.representations;
                const first_mode = modes.len != 0 and modes[0];
                const second_mode = modes.len != 0 and modes[1];
                try testing.expect(!(first_mode and second_mode));
                const signature: usize = if (first_mode) 1 else if (second_mode) 2 else 0;
                try testing.expect(!signatures[side][signature]);
                signatures[side][signature] = true;
                var vectors: usize = 0;
                for (module.functions[ordinal].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
                    vectors += 1;
                };
                try testing.expectEqual(@as(usize, @intFromBool(if (side == 0) first_mode else second_mode)), vectors);
                var calls = table.factsFor(.at(@intCast(ordinal))).?.calls.valueIterator();
                var recursive_calls: usize = 0;
                while (calls.next()) |target| {
                    const callee = table.instances[target.index()];
                    if (callee.key.body != .declaration) continue;
                    const target_name = ast.tokenText(ast.declName(callee.key.body.declaration));
                    if (!std.mem.eql(u8, target_name, if (side == 0) "rotate_right" else "rotate_left")) continue;
                    const selected = callee.key.representations;
                    try testing.expectEqual(second_mode, selected.len != 0 and selected[0]);
                    try testing.expectEqual(first_mode, selected.len != 0 and selected[1]);
                    recursive_calls += 1;
                }
                try testing.expectEqual(@as(usize, 1), recursive_calls);
            }
            try testing.expectEqual(@as([2][3]bool, @splat(@splat(true))), signatures);
            try testing.expectEqual(@as(usize, 4), instances.builder.request_contexts_created);
        }
    }
}

test "simd written binding requests survive plain overwrite while inherited requests end" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\    let requested: @simd [Float32; 4] = [5.0, 6.0, 7.0, 8.0]
        \\    var pinned: @simd [Float32; 4] = copy(plain)
        \\    var inherited = requested
        \\    let pinned_before = pinned + pinned
        \\    let inherited_before = inherited + inherited
        \\    pinned = copy(plain)
        \\    inherited = plain
        \\    let pinned_after = pinned + pinned
        \\    let inherited_after = inherited + inherited
        \\    UInt8(pinned_before[0] + inherited_before[0] + pinned_after[0] + inherited_after[0])
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const table = instances.table();
    var selected: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry)
            selected = .at(@intCast(ordinal));
    }
    try testing.expect(selected != .none);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    var vectors: usize = 0;
    for (module.functions[selected.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
        vectors += 1;
    };
    try testing.expectEqual(@as(usize, 3), vectors);
    const ast = &semantics.expanded.ast;
    const names = [_][]const u8{ "pinned_before", "inherited_before", "pinned_after", "inherited_after" };
    const modes = [_]bool{ true, true, true, false };
    var found: [names.len]bool = @splat(false);
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const name = ast.tokenText(semantics.res.declaringToken(semantics.res.bindingOf(statement)));
        for (names, modes, 0..) |want, mode, ordinal| {
            if (!std.mem.eql(u8, name, want)) continue;
            try testing.expectEqual(mode, table.modeFor(selected, ast.stmtData(statement).init));
            found[ordinal] = true;
        }
    }
    for (found) |seen| try testing.expect(seen);
}

test "simd executed defer placements select their own reaching request contexts" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
        \\fn exits(flag: Bool, plain: [Float32; 4], requested: @simd [Float32; 4]) -> UInt8 {
        \\    var current: [Float32; 4] = copy(plain)
        \\    defer { let _observed = observe(current) }
        \\    if flag { return 0 }
        \\    current = copy(requested)
        \\    0
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [Float32; 4] = bench.black_box([1.0, 2.0, 3.0, 4.0])
        \\    exits(bench.black_box(true), plain, plain) + exits(bench.black_box(false), plain, plain)
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    const table = instances.table();
    var observer_bodies: usize = 0;
    for (table.instances) |instance| {
        if (instance.key.body == .declaration and std.mem.eql(u8, ast.tokenText(ast.declName(instance.key.body.declaration)), "observe")) observer_bodies += 1;
    }
    try testing.expectEqual(@as(usize, 2), observer_bodies);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    var scalar_calls: usize = 0;
    var vector_calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const instruction = function.insts.items(.data)[site.call.index()];
        const callee = instruction.call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        if (vector) vector_calls += 1 else scalar_calls += 1;
    };
    try testing.expectEqual(@as(usize, 1), scalar_calls);
    try testing.expectEqual(@as(usize, 1), vector_calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd generated constructors do not replay enclosing execution templates" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\enum Wrapped[T] { Value(T) }
        \\fn main() -> UInt8 {
        \\    let make: fn(sink payload: UInt8) -> Wrapped[UInt8] = Wrapped.Value
        \\    let wrapped = make(11)
        \\    match wrapped { Value(code) => if code == 11 { 0 } else { 1 } }
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const table = instances.table();
    var constructors: usize = 0;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body != .constructor) continue;
        constructors += 1;
        const facts = table.factsFor(.at(@intCast(ordinal))).?;
        // The enclosing declaration supplies generic scope, never executable
        // source for this generated body. Replaying it per constructor would
        // multiply template work by the number of addresses in that body.
        try testing.expectEqual(@as(u32, 0), facts.expressions.count());
        try testing.expectEqual(@as(u32, 0), facts.placed_expressions.count());
    }
    try testing.expect(constructors != 0);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd request effects reuse checked closure call origin routes" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn main() -> UInt8 {
        \\    var current: [UInt8; 2] = [1, 2]
        \\    let replacement: @simd [UInt8; 2] = [3, 4]
        \\    var promote = inout [inout current, replacement] || { current = copy(replacement) }
        \\    &promote()
        \\    current[0]
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var owner: @import("../sema/resolve.zig").BindingId = .none;
    var call: @import("../syntax/node.zig").ExprId = .none;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        const data = ast.stmtData(statement);
        if (ast.stmtTag(statement) == .let_decl) {
            const binding = semantics.res.bindingOf(statement);
            if (std.mem.eql(u8, ast.tokenText(semantics.res.declaringToken(binding)), "current")) owner = binding;
        }
        if (data.init != .none and ast.exprTag(data.init) == .call and ast.callMarked(data.init)) call = data.init;
    }
    try testing.expect(owner != .none and call != .none);
    const flow = &semantics.disposals.value_flow;
    const aliases = &flow.aliases;
    var found = false;
    for (0..flow.operations.len) |ordinal| {
        const operation = flow.operations.get(ordinal);
        if (operation.tag != .committed or operation.expression != call) continue;
        for (aliases.callInput(operation.alias_inputs, .callee)) |route| {
            if (route.origin.root != owner or route.origin.lent == .none) continue;
            try testing.expect(!route.origin.external);
            try testing.expectEqual(@TypeOf(route.origin.path).root, route.origin.path);
            const carrier = aliases.pathAt(route.carrier);
            try testing.expect(carrier.step == .field);
            try testing.expectEqual(ast.tokenName(semantics.res.declaringToken(owner)), carrier.step.field);
            found = true;
        }
    }
    try testing.expect(found);
}

test "simd closure summaries retain checked capture input positions" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn main() -> UInt8 {
        \\    var current: [UInt8; 2] = [1, 2]
        \\    let replacement: @simd [UInt8; 2] = [3, 4]
        \\    var promote = inout [inout current, replacement] || { current = copy(replacement) }
        \\    &promote()
        \\    current[0]
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const table = instances.table();
    var closures: usize = 0;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body != .closure) continue;
        closures += 1;
        const captures = semantics.res.closureCaptures(instance.key.body.closure);
        try testing.expectEqual(@as(usize, 2), captures.len);
        const facts = table.factsFor(.at(@intCast(ordinal))).?;
        try testing.expectEqual(captures.len, facts.parameters.items.len);
        var writable: usize = 0;
        for (captures, 0..) |capture, position| {
            if (capture.convention != .inout) continue;
            try testing.expect(facts.writebacks.contains(.{ .parameter = @intCast(position), .component = .root }));
            writable += 1;
        }
        try testing.expectEqual(@as(usize, 1), writable);
    }
    try testing.expect(closures != 0);
}

test "simd checked capture effects preserve strong writeback modes" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\fn main() -> UInt8 {
        \\    var current: [UInt8; 2] = [1, 2]
        \\    let replacement: @simd [UInt8; 2] = [3, 4]
        \\    let before = observe(current)
        \\    var promote = inout [inout current, replacement] || { current = copy(replacement) }
        \\    &promote()
        \\    let after = observe(current)
        \\    let plain: [UInt8; 2] = [5, 6]
        \\    var overwrite = inout [inout current, plain] || { current = copy(plain) }
        \\    &overwrite()
        \\    let reset = observe(current)
        \\    if before == 2 && after == 6 && reset == 10 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd nested generic type uses retain independent requested fields" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Pair[A, B] { first: A, second: B }
        \\alias Swapped[A, B] = Pair[B, A]
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\fn main() -> UInt8 {
        \\    let ordinary: Pair[[UInt8; 2], [UInt8; 2]] = .{ first = [1, 2], second = [3, 4] }
        \\    let forward: Pair[@simd [UInt8; 2], [UInt8; 2]] = .{ first = [5, 6], second = [7, 8] }
        \\    let reverse: Swapped[@simd [UInt8; 2], [UInt8; 2]] = .{ first = [9, 10], second = [11, 12] }
        \\    let baseline = observe(ordinary.first)
        \\    let requested_first = observe(forward.first)
        \\    let ordinary_second = observe(forward.second)
        \\    let ordinary_first = observe(reverse.first)
        \\    let requested_second = observe(reverse.second)
        \\    if baseline == 2 && requested_first == 10 && ordinary_second == 14 && ordinary_first == 18 && requested_second == 22 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true, false, false, true };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd checked type application recipes preserve argument and default provenance" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Pair[A, B] { first: A, second: B }
        \\alias Swapped[A, B] = Pair[B, A]
        \\alias Defaulted[A = @simd [UInt8; 2], B = [UInt8; 2]] = Pair[A, B]
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\fn main() -> UInt8 {
        \\    let ordinary: Pair[[UInt8; 2], [UInt8; 2]] = .{ first = [1, 2], second = [3, 4] }
        \\    let forward: Pair[@simd [UInt8; 2], [UInt8; 2]] = .{ first = [5, 6], second = [7, 8] }
        \\    let reverse: Swapped[@simd [UInt8; 2], [UInt8; 2]] = .{ first = [9, 10], second = [11, 12] }
        \\    let _defaulted: Defaulted = .{ first = [13, 14], second = [15, 16] }
        \\    let baseline = observe(ordinary.first)
        \\    let requested_first = observe(forward.first)
        \\    let ordinary_second = observe(forward.second)
        \\    let ordinary_first = observe(reverse.first)
        \\    let requested_second = observe(reverse.second)
        \\    if baseline == 2 && requested_first == 10 && ordinary_second == 14 && ordinary_first == 18 && requested_second == 22 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var applications: usize = 0;
    var logical: ?@import("../sema/types.zig").TypeId = null;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        const written = ast.stmtData(statement).annotation;
        if (!written.wasWritten()) continue;
        const recipe = semantics.typing.typeApplicationAt(written.name) orelse continue;
        try testing.expectEqual(@as(u32, 2), recipe.parameter_count);
        const binding = semantics.res.bindingOf(statement);
        const ty = semantics.typing.bindingType(binding);
        if (logical) |previous| try testing.expectEqual(previous, ty) else logical = ty;
        const first = recipe.argumentAt(ast, 0);
        const second = recipe.argumentAt(ast, 1);
        const defaulted = std.mem.eql(u8, ast.tokenText(ast.declName(recipe.declaration)), "Defaulted");
        try testing.expectEqual(defaulted, first.origin == .defaulted);
        try testing.expectEqual(defaulted, second.origin == .defaulted);
        try testing.expectEqual(if (defaulted) recipe.declaration else semantics.res.entry, first.within);
        try testing.expectEqual(applications != 0, first.reference.simd);
        try testing.expect(!second.reference.simd);
        applications += 1;
    }
    try testing.expectEqual(@as(usize, 4), applications);
    var aliases: usize = 0;
    for (0..ast.declCount()) |ordinal| {
        const declaration: @import("../syntax/node.zig").DeclId = @enumFromInt(ordinal);
        if (!std.mem.eql(u8, ast.tokenText(ast.declName(declaration)), "Swapped")) continue;
        const body = ast.declReturnRef(declaration);
        const recipe = semantics.typing.typeApplicationAt(body.name).?;
        try testing.expectEqual(declaration, recipe.within);
        const first = recipe.argumentAt(ast, 0);
        const second = recipe.argumentAt(ast, 1);
        try testing.expectEqual(@as(u32, 1), semantics.res.paramIndexOf(semantics.res.writtenAt(first.reference.name)));
        try testing.expectEqual(@as(u32, 0), semantics.res.paramIndexOf(semantics.res.writtenAt(second.reference.name)));
        aliases += 1;
    }
    try testing.expectEqual(@as(usize, 1), aliases);
}

test "simd explicit generic calls and constructors retain type use requests" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Pair[A, B] { first: A, second: B }
        \\fn identity[V: Owned + Copyable](values: V) -> V { copy(values) }
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [UInt8; 2] = [1, 2]
        \\    let baseline = observe(plain)
        \\    let through = identity[@simd [UInt8; 2]](plain)
        \\    let generic = observe(through)
        \\    let holder = Pair[@simd [UInt8; 2], [UInt8; 2]] { first = copy(plain), second = plain }
        \\    let first = observe(holder.first)
        \\    let second = observe(holder.second)
        \\    if baseline == 2 && generic == 2 && first == 2 && second == 2 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd call type defaults retain every canonical owner association" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Wrapper[T = @simd [UInt8; 2]] { values: [T; 0] }
        \\impl[T] Wrapper[T] {
        \\    fn create() -> Self { .{ values = [] } }
        \\}
        \\fn both[A = @simd [UInt8; 2], B = UInt16]() -> ([A; 0], [B; 0]) { ([], []) }
        \\fn inferred[V: Owned + Copyable = @simd [UInt8; 2]](values: V) -> V { copy(values) }
        \\fn main() -> UInt8 {
        \\    let _pair = both()
        \\    let _wrapped = Wrapper.create()
        \\    let _plain = inferred([UInt8(1), UInt8(2)])
        \\    0
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var checked: usize = 0;
    var qualified_default_type: ?@import("../sema/types.zig").TypeId = null;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        const call = ast.stmtData(statement).init;
        const normal = semantics.typing.call_index.callOf(&semantics.typing, call) orelse continue;
        if (normal.target != .declared) continue;
        const declaration = normal.target.declared;
        const name = ast.tokenText(ast.declName(declaration));
        if (std.mem.eql(u8, name, "both")) {
            for (0..2) |ordinal| {
                const found = semantics.typing.callTypeDefault(call, declaration, @intCast(ordinal));
                try testing.expect(found != null);
                const source = found.?;
                try testing.expectEqual(declaration, source.declaration);
                try testing.expectEqual(@as(u32, @intCast(ordinal)), source.ordinal);
            }
            const result = semantics.typing.get(normal.signature).callable.result;
            qualified_default_type = semantics.typing.get(semantics.typing.fieldType(result, 0)).array.element;
            checked += 1;
        } else if (std.mem.eql(u8, name, "create")) {
            const implementation = semantics.typing.implementationOf(declaration).?;
            const found = semantics.typing.callTypeDefault(call, implementation.decl, 0);
            try testing.expect(found != null);
            const source = found.?;
            try testing.expectEqualStrings("Wrapper", ast.tokenText(ast.declName(source.declaration)));
            try testing.expectEqual(@as(u32, 0), source.ordinal);
            checked += 1;
        } else if (std.mem.eql(u8, name, "inferred")) {
            try testing.expect(semantics.typing.callTypeDefault(call, declaration, 0) == null);
            const signature = semantics.typing.get(normal.signature).callable;
            try testing.expectEqual(qualified_default_type.?, semantics.typing.callableParams(signature)[0].ty);
            checked += 1;
        }
    }
    try testing.expectEqual(@as(usize, 3), checked);
}

test "simd call type defaults exclude a refused outer call" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Only {}
        \\fn outer[A: Only = UInt8]() -> [A; 0] { [] }
        \\fn main() -> UInt8 { let _bad = outer(); 0 }
    );
    defer semantics.deinit(gpa);
    try testing.expect(sink.hasErrors());
    var bound_errors: usize = 0;
    for (sink.items()) |diagnostic| if (diagnostic.code == .t_bound) {
        bound_errors += 1;
    };
    try testing.expectEqual(@as(usize, 1), bound_errors);
    const ast = &semantics.expanded.ast;
    const statement = ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))[0];
    const outer = ast.stmtData(statement).init;
    try testing.expect(semantics.typing.call_index.callOf(&semantics.typing, outer) == null);
    const declaration = semantics.res.declaredBy(semantics.res.targetOf(ast.call(outer).callee));
    try testing.expect(semantics.typing.callTypeDefault(outer, declaration, 0) == null);
}

test "simd call type defaults retain accepted inner calls when outer refuses" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Only {}
        \\fn inner[A = UInt16, B = UInt8]() -> ([A; 0], [B; 0]) { ([], []) }
        \\fn outer[V, A: Only = UInt8](_value: V) -> [A; 0] { [] }
        \\fn main() -> UInt8 { let _bad = outer(inner()); 0 }
    );
    defer semantics.deinit(gpa);
    try testing.expect(sink.hasErrors());
    var bound_errors: usize = 0;
    for (sink.items()) |diagnostic| if (diagnostic.code == .t_bound) {
        bound_errors += 1;
    };
    try testing.expectEqual(@as(usize, 1), bound_errors);
    const ast = &semantics.expanded.ast;
    const statement = ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))[0];
    const outer = ast.stmtData(statement).init;
    try testing.expect(semantics.typing.call_index.callOf(&semantics.typing, outer) == null);
    const declaration = semantics.res.declaredBy(semantics.res.targetOf(ast.call(outer).callee));
    const inner = ast.call(outer).args[0];
    const accepted = semantics.typing.call_index.callOf(&semantics.typing, inner);
    try testing.expect(accepted != null);
    for (0..2) |ordinal| {
        const source = semantics.typing.callTypeDefault(inner, accepted.?.target.declared, @intCast(ordinal));
        try testing.expect(source != null);
        try testing.expectEqual(accepted.?.target.declared, source.?.declaration);
        try testing.expectEqual(@as(u32, @intCast(ordinal)), source.?.ordinal);
    }
    try testing.expect(semantics.typing.callTypeDefault(outer, declaration, 1) == null);
}

test "simd managed element type uses retain selected contexts and original storage" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.mem
        \\
        \\fn double_and_observe(inout values: [Float32; 4]) -> borrow [Float32; 4] where borrows(values) {
        \\    values = values + values
        \\    borrow values
        \\}
        \\
        \\fn discard_rows(sink rows: mem.Vec[[Float32; 4]]) {
        \\    var pending = rows.drain()
        \\    for _row in &pending {}
        \\    pending.finish().unwrap()
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    var ordinary: mem.Vec[[Float32; 4]] = mem.Vec.new()
        \\    defer discard_rows(ordinary)
        \\    var requested: mem.Vec[@simd [Float32; 4]] = mem.Vec.new()
        \\    defer discard_rows(requested)
        \\    let plain: [Float32; 4] = bench.black_box([1.0, 2.0, 3.0, 4.0])
        \\    let packed: @simd [Float32; 4] = bench.black_box([5.0, 6.0, 7.0, 8.0])
        \\    &ordinary.push(plain).unwrap()
        \\    &requested.push(packed).unwrap()
        \\    let ordinary_view = double_and_observe(&ordinary[0])
        \\    let requested_view = double_and_observe(&requested[0])
        \\    for lane in UInt64(0)..4 {
        \\        if (*ordinary_view)[lane].to_bits() != (Float32(lane + 1) * 2.0).to_bits() {
        \\            return 1
        \\        }
        \\        if (*requested_view)[lane].to_bits() != (Float32(lane + 5) * 2.0).to_bits() {
        \\            return 2
        \\        }
        \\    }
        \\    // Both observations end above. Growing each owner is now permitted.
        \\    &ordinary.reserve(64).unwrap()
        \\    &requested.reserve(64).unwrap()
        \\    for lane in UInt64(0)..4 {
        \\        if ordinary[0][lane].to_bits() != (Float32(lane + 1) * 2.0).to_bits() {
        \\            return 3
        \\        }
        \\        if requested[0][lane].to_bits() != (Float32(lane + 5) * 2.0).to_bits() {
        \\            return 4
        \\        }
        \\    }
        \\    0
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "double_and_observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd defaulted type arguments request results without a runtime actual" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Produce {
        \\    fn make() -> Self
        \\}
        \\
        \\impl Produce for [UInt8; 2] {
        \\    fn make() -> [UInt8; 2] { [1, 2] }
        \\}
        \\
        \\fn fresh[T: Produce = @simd [UInt8; 2]]() -> T { T.make() }
        \\
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let plain = fresh[[UInt8; 2]]()
        \\    let requested = fresh()
        \\    let ordinary = observe(plain)
        \\    let packed = observe(requested)
        \\    if ordinary == 2 && packed == 2 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd selected trait bodies retain authored type argument owner mapping" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [UInt8; 2] { fn make() -> [UInt8; 2] { [1, 2] } }
        \\
        \\trait Exchange {
        \\    fn take[V: Owned + Copyable](values: V) -> V
        \\    fn fresh[V: Produce = @simd [UInt8; 2]]() -> V
        \\}
        \\
        \\impl Exchange for UInt8 {
        \\    fn take[V: Owned + Copyable](values: V) -> V { copy(values) }
        \\    fn fresh[V: Produce]() -> V { V.make() }
        \\}
        \\
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\
        \\fn invoke[S: Exchange](_dispatch: S, plain: [UInt8; 2]) -> UInt8 {
        \\    let ordinary = observe(S.take[[UInt8; 2]](plain))
        \\    let requested = observe(S.take[@simd [UInt8; 2]](plain))
        \\    let produced = S.fresh()
        \\    let defaulted = observe(produced)
        \\    if ordinary == 2 && requested == 2 && defaulted == 2 { 0 } else { 1 }
        \\}
        \\
        \\fn main() -> UInt8 { invoke[UInt8](0, [1, 2]) }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var defaults: usize = 0;
    for (semantics.typing.calls) |call| {
        if (call.target != .declared or !std.mem.eql(u8, semantics.expanded.ast.tokenText(semantics.expanded.ast.declName(call.target.declared)), "fresh")) continue;
        try testing.expect(semantics.typing.callTypeDefault(call.at, call.target.declared, 0) != null);
        defaults += 1;
    }
    try testing.expectEqual(@as(usize, 1), defaults);
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true, true };
    var actual: [expected.len]bool = @splat(false);
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        actual[calls] = vector;
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expectEqualSlices(bool, &expected, &actual);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd recursive erased types retain distinct request environments on one path" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Node[A, B] {
        \\    value: A,
        \\    next: borrow Node[B, @simd [UInt8; 2]],
        \\}
        \\
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\
        \\pub fn inspect(node: borrow Node[[UInt8; 2], [UInt8; 2]]) -> UInt8 {
        \\    let first = observe(node.next.value)
        \\    let second = observe(node.next.next.value)
        \\    if first == second { 0 } else { 1 }
        \\}
        \\
        \\fn main() -> UInt8 { let _consumer = inspect; 0 }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd recursive places preserve independent value origins under identical type uses" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Node[T] {
        \\    value: T,
        \\    next: borrow Node[T],
        \\}
        \\
        \\fn observe(values: [UInt8; 2]) -> UInt8 {
        \\    let doubled = values + values
        \\    doubled[0]
        \\}
        \\
        \\pub fn inspect(next: borrow Node[[UInt8; 2]]) -> UInt8 {
        \\    let packed: @simd [UInt8; 2] = [3, 4]
        \\    let tail: Node[[UInt8; 2]] = .{ value = packed, next = copy(next) }
        \\    let head: Node[[UInt8; 2]] = .{ value = [1, 2], next = borrow tail }
        \\    let first = observe(head.value)
        \\    let second = observe(head.next.value)
        \\    let third = observe(head.next.next.value)
        \\    if first == second && second == third { 0 } else { 1 }
        \\}
        \\
        \\fn main() -> UInt8 { let _consumer = inspect; 0 }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    const ast = &semantics.expanded.ast;
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd indexed ancestry has output sized work on ordinary source" {
    const Observation = struct { bytes: usize, values: usize, queries: usize };
    const measure = struct {
        fn run(prefix: *const CheckedLibrary, count: usize) !Observation {
            var arena = std.heap.ArenaAllocator.init(testing.allocator);
            defer arena.deinit();
            const gpa = arena.allocator();
            var text: std.ArrayList(u8) = .empty;
            for (0..count) |i| try text.print(gpa,
                \\struct Holder{d} {{ values: [UInt8; 2] }}
                \\fn inspect{d}(holder: borrow Holder{d}) -> UInt8 {{
                \\    let doubled = holder.values + holder.values
                \\    doubled[0]
                \\}}
                \\
            , .{ i, i, i });
            try text.appendSlice(gpa, "fn main() -> UInt8 {\n");
            for (0..count) |i| try text.print(gpa,
                \\    let holder{d} = Holder{d} {{ values = [0, 1] }}
                \\    let _answer{d} = inspect{d}(borrow holder{d})
                \\
            , .{ i, i, i, i, i });
            try text.appendSlice(gpa, "    0\n}\n");
            var sink = Sink.init(gpa);
            var table: FileTable = .empty;
            var names: Interner = .empty;
            const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &.{.{ .path = "main.lin", .text = text.items }}, .program, .borrow);
            var semantics = try prefix.checkProgram(gpa, gpa, &program, &names, &sink, .program);
            defer semantics.deinit(gpa);
            try testing.expect(!sink.hasErrors());
            try testing.expect(semantics.reused_library);
            // Count the instance pass alone. Declining in-place resizing makes
            // repeated large scratch tables visible even with an arena below.
            var counted = testing.FailingAllocator.init(gpa, .{ .resize_fail_index = 0 });
            var instances = try @import("../sema/instantiate.zig").instantiate(counted.allocator(), &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
            defer instances.deinit();
            try testing.expect(!sink.hasErrors());
            const work = instances.builder.request_work;
            try testing.expect(work.ancestry_work <= 68 * work.ancestry_queries);
            try testing.expect(work.ancestry_keys <= work.ancestry_queries);
            try testing.expect(work.ancestry_nodes <= 34 * work.ancestry_queries);
            try testing.expectEqual(@as(usize, 0), instances.builder.request_contexts_created);
            var authored: usize = 0;
            for (instances.builder.instances.items) |instance| {
                const name = if (instance.key.body == .declaration)
                    semantics.expanded.ast.tokenText(semantics.expanded.ast.declName(instance.key.body.declaration))
                else
                    continue;
                if (std.mem.startsWith(u8, name, "inspect")) authored += 1;
            }
            try testing.expectEqual(count, authored);
            const observed: Observation = .{ .bytes = counted.allocated_bytes, .values = work.values, .queries = work.ancestry_queries };
            var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
            defer module.deinit(gpa);
            for (module.functions) |function| for (function.insts.items(.tag)) |tag| try testing.expect(tag != .simd_arithmetic);
            try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
            return observed;
        }
    }.run;
    const prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    var observations: [3]Observation = undefined;
    for ([_]usize{ 32, 64, 128 }, &observations) |count, *observation| observation.* = try measure(prefix, count);
    errdefer std.debug.print("ordinary source request costs: {any}\n", .{observations});
    // Compare increments to remove the fixed library cost. Doubling the
    // authored bodies should double work; a per-body program-sized table
    // would quadruple the increment instead. This is an allocation/work gate,
    // independent of machine speed, rather than a wall-clock budget.
    inline for (.{ "bytes", "values", "queries" }) |field| {
        const first = @field(observations[0], field);
        const second = @field(observations[1], field);
        const third = @field(observations[2], field);
        try testing.expect(first <= second and second <= third);
        try testing.expect(third - second <= 3 * (second - first));
    }
}

test "simd requests preserve shared recursive argument growth refusal" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    for ([_][]const u8{ "", "@simd " }) |qualifier| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        const source = try std.fmt.allocPrint(gpa,
            \\struct Chain[T] {{ value: T, next: borrow Chain[{s}[T; 1]] }}
            \\fn inspect_chain(node: borrow Chain[UInt8]) -> UInt8 {{ node.next.next.value[0][0] }}
            \\fn main() -> UInt8 {{ let _consumer = inspect_chain; 0 }}
        , .{qualifier});
        var semantics = try checkedWithLibrary(&prefix, gpa, &sink, source);
        defer semantics.deinit(gpa);
        try testing.expectEqual(@as(u32, 1), sink.error_count);
        try testing.expectEqual(@as(usize, 1), sink.items().len);
        try testing.expectEqual(@import("../diagnostics/diagnostic.zig").Code.t_poly_rec, sink.items()[0].code);
    }
}

test "simd recursive constructor profiles discard unobserved growing suffixes" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Node[T] { value: T, next: borrow Node[T] }
        \\fn chase(node: borrow Node[[UInt8; 2]], remaining: UInt8) -> UInt8 {
        \\    let doubled = node.value + node.value
        \\    if remaining == 0 { doubled[0] } else {
        \\        let wrapper: Node[[UInt8; 2]] = .{ value = [9, 10], next = copy(node) }
        \\        doubled[0] + chase(borrow wrapper, remaining - 1)
        \\    }
        \\}
        \\pub fn inspect(next: borrow Node[[UInt8; 2]]) -> UInt8 {
        \\    let requested: @simd [UInt8; 2] = [3, 4]
        \\    let head: Node[[UInt8; 2]] = .{ value = requested, next = copy(next) }
        \\    chase(borrow head, 2)
        \\}
        \\pub fn ordinary(node: borrow Node[[UInt8; 2]]) -> UInt8 { chase(node, 2) }
        \\fn main() -> UInt8 { let _consumer = inspect; let _plain_consumer = ordinary; 0 }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    var entry: ?usize = null;
    var ordinary_entry: ?usize = null;
    for (module.functions, 0..) |function, ordinal| {
        const origin = module.origins[ordinal];
        if (origin.decl == .none) continue;
        const name = ast.tokenText(ast.declName(origin.decl));
        const is_inspect = std.mem.eql(u8, name, "inspect");
        const is_ordinary = std.mem.eql(u8, name, "ordinary");
        if (!is_inspect and !is_ordinary) continue;
        for (function.call_sites) |site| {
            const callee = function.insts.items(.data)[site.call.index()].call.func;
            const target = module.origins[callee.index()];
            if (target.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(target.decl)), "chase")) continue;
            const destination = if (is_inspect) &entry else &ordinary_entry;
            try testing.expect(destination.* == null);
            destination.* = callee.index();
        }
    }
    try testing.expect(entry != null and ordinary_entry != null);
    var selected = entry.?;
    const expected = [_]bool{ true, false, false };
    var opaque_entry: ?usize = null;
    for (expected, 0..) |mode, step| {
        if (step == 2) opaque_entry = selected;
        const function = module.functions[selected];
        var vector = false;
        for (function.insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expectEqual(mode, vector);
        var successor: ?usize = null;
        for (function.call_sites) |site| {
            const callee = function.insts.items(.data)[site.call.index()].call.func;
            const origin = module.origins[callee.index()];
            if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "chase")) continue;
            try testing.expect(successor == null);
            successor = callee.index();
        }
        try testing.expect(successor != null);
        selected = successor.?;
    }
    // Added heads are ordinary. The retained Q suffix is not observed by
    // this recursive body, so it cannot create an unbounded key family.
    try testing.expectEqual(opaque_entry.?, selected);
    try testing.expectEqual(opaque_entry.?, ordinary_entry.?);
    var contexts: usize = 0;
    for (module.origins) |origin| {
        if (origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "chase")) contexts += 1;
    }
    try testing.expectEqual(@as(usize, 2), contexts);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated source results preserve canonical selected provenance" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\alias Packed = @simd [Float32; 4]
        \\trait Provider { type Values
        \\ fn values(input: [Float32; 4]) -> Self.Values
        \\}
        \\struct Plain {}
        \\struct Requested {}
        \\impl Provider for Plain {
        \\ type Values = [Float32; 4]
        \\ fn values(input: [Float32; 4]) -> Self.Values { copy(input) }
        \\}
        \\impl Provider for Requested {
        \\ type Values = Packed
        \\ fn values(input: [Float32; 4]) -> Self.Values { copy(input) }
        \\}
        \\fn dispatch[P: Provider](input: [Float32; 4]) -> P.Values { P.values(input) }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let input: [Float32; 4] = [1.0, 2.0, 3.0, 4.0]
        \\ let before = observe(dispatch[Plain](input))
        \\ let requested = observe(dispatch[Requested](input))
        \\ let after = observe(dispatch[Plain](input))
        \\ if before == 2.0 && requested == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated phantom implementation arguments preserve type provenance" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Wrapper[phantom T] {}
        \\trait Provider { type Values: Produce }
        \\impl[T: Produce] Provider for Wrapper[T] { type Values = T }
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [Float32; 4] { fn make() -> [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }
        \\fn fabricate[T: Produce]() -> T { T.make() }
        \\fn dispatch[P: Provider]() -> P.Values { fabricate[P.Values]() }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let before = observe(dispatch[Wrapper[[Float32; 4]]]())
        \\ let requested = observe(dispatch[Wrapper[@simd [Float32; 4]]]())
        \\ let after = observe(dispatch[Wrapper[[Float32; 4]]]())
        \\ if before == 2.0 && requested == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated equal erased swapped implementation arguments stay positional" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Wrapper[phantom A, phantom B] {}
        \\trait Provider { type Values: Produce }
        \\impl[A: Produce, B: Produce] Provider for Wrapper[A, B] { type Values = B }
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [Float32; 4] { fn make() -> [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }
        \\fn fabricate[T: Produce]() -> T { T.make() }
        \\fn dispatch[P: Provider]() -> P.Values { fabricate[P.Values]() }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let before = observe(dispatch[Wrapper[@simd [Float32; 4], [Float32; 4]]]())
        \\ let requested = observe(dispatch[Wrapper[[Float32; 4], @simd [Float32; 4]]]())
        \\ let after = observe(dispatch[Wrapper[@simd [Float32; 4], [Float32; 4]]]())
        \\ if before == 2.0 && requested == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated generic trait argument keys stay positional" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [Float32; 4] { fn make() -> [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }
        \\trait Provider[phantom A, phantom B] { type Values: Produce }
        \\struct Receiver {}
        \\impl[A: Produce, B: Produce] Provider[A, B] for Receiver { type Values = B }
        \\fn fabricate[T: Produce]() -> T { T.make() }
        \\fn dispatch[A: Produce, B: Produce, P: Provider[A, B]]() -> P.Values { fabricate[P.Values]() }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let before = observe(dispatch[@simd [Float32; 4], [Float32; 4], Receiver]())
        \\ let requested = observe(dispatch[[Float32; 4], @simd [Float32; 4], Receiver]())
        \\ let after = observe(dispatch[@simd [Float32; 4], [Float32; 4], Receiver]())
        \\ if before == 2.0 && requested == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated receiver source requests reach trait Self results" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Provider { type Values: Produce
        \\ fn make(input: [Float32; 4]) -> Self.Values
        \\}
        \\struct Wrapper[phantom T] {}
        \\impl[T: Produce] Provider for Wrapper[T] { type Values = T
        \\ fn make(input: [Float32; 4]) -> Self.Values { fabricate[T](input) }
        \\}
        \\fn fabricate[T: Produce](input: [Float32; 4]) -> T { T.make(input) }
        \\alias Plain = Wrapper[[Float32; 4]]
        \\alias Requested = Wrapper[@simd [Float32; 4]]
        \\
        \\fn main() -> UInt8 {
        \\    let seed = Float32(env.args().count())
        \\    let input: [Float32; 4] = bench.black_box([seed, seed + 1.0, -0.0, Float32.from_bits(1)])
        \\    let before = observe(Plain.make(input))
        \\    let requested = observe(Requested.make(input))
        \\    let after = observe(Plain.make(input))
        \\    for lane in UInt64(0)..4 {
        \\        let expected = input[lane] + input[lane]
        \\        if before[lane].to_bits() != expected.to_bits() || requested[lane].to_bits() != expected.to_bits() || after[lane].to_bits() != expected.to_bits() {
        \\            return 1
        \\        }
        \\    }
        \\    0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated postfix receiver requests reach trait Self results" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Provider { type Values: Produce
        \\ fn make(_self: Self, input: [Float32; 4]) -> Self.Values
        \\}
        \\struct Wrapper[phantom T] {}
        \\impl[T: Produce] Provider for Wrapper[T] { type Values = T
        \\ fn make(_self: Self, input: [Float32; 4]) -> Self.Values { fabricate[T](input) }
        \\}
        \\fn fabricate[T: Produce](input: [Float32; 4]) -> T { T.make(input) }
        \\alias Plain = Wrapper[[Float32; 4]]
        \\alias Requested = Wrapper[@simd [Float32; 4]]
        \\
        \\fn main() -> UInt8 {
        \\    let seed = Float32(env.args().count())
        \\    let input: [Float32; 4] = bench.black_box([seed, seed + 1.0, -0.0, Float32.from_bits(1)])
        \\    let plain = Plain {}
        \\    let packed = Requested {}
        \\    let before = observe(plain.make(input))
        \\    let requested = observe(packed.make(input))
        \\    let after = observe(plain.make(input))
        \\    for lane in UInt64(0)..4 {
        \\        let expected = input[lane] + input[lane]
        \\        if before[lane].to_bits() != expected.to_bits() || requested[lane].to_bits() != expected.to_bits() || after[lane].to_bits() != expected.to_bits() {
        \\            return 1
        \\        }
        \\    }
        \\    0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated generic receiver aliases compose accepted argument recipes" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Provider { type Values: Produce
        \\ fn make(input: [Float32; 4]) -> Self.Values
        \\}
        \\struct Wrapper[phantom T] {}
        \\impl[T: Produce] Provider for Wrapper[T] { type Values = T
        \\ fn make(input: [Float32; 4]) -> Self.Values { fabricate[T](input) }
        \\}
        \\fn fabricate[T: Produce](input: [Float32; 4]) -> T { T.make(input) }
        \\alias Wrapped[T] = Wrapper[T]
        \\alias Plain = Wrapped[[Float32; 4]]
        \\alias Requested = Wrapped[@simd [Float32; 4]]
        \\
        \\fn main() -> UInt8 {
        \\    let seed = Float32(env.args().count())
        \\    let input: [Float32; 4] = bench.black_box([seed, seed + 1.0, -0.0, Float32.from_bits(1)])
        \\    let before = observe(Plain.make(input))
        \\    let requested = observe(Requested.make(input))
        \\    let after = observe(Plain.make(input))
        \\    for lane in UInt64(0)..4 {
        \\        let expected = input[lane] + input[lane]
        \\        if before[lane].to_bits() != expected.to_bits() || requested[lane].to_bits() != expected.to_bits() || after[lane].to_bits() != expected.to_bits() {
        \\            return 1
        \\        }
        \\    }
        \\    0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

const ClosedBehaviorCount = struct { name: []const u8, bodies: usize, vector_bodies: usize };
const ClosedBehaviorMode = struct { binding: []const u8, requested: bool };

fn expectClosedBehaviorFixture(text: []const u8, counts: []const ClosedBehaviorCount, modes: []const ClosedBehaviorMode) !void {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink, text);
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    const ast = &semantics.expanded.ast;
    const source_file = ast.fileOf(ast.declName(semantics.res.entry));
    for (counts) |expected| {
        var bodies: usize = 0;
        var vector_bodies: usize = 0;
        for (module.functions, module.origins) |function, origin| {
            if (origin.decl == .none or ast.fileOf(ast.declName(origin.decl)) != source_file) continue;
            if (!std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), expected.name)) continue;
            bodies += 1;
            for (function.insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
                vector_bodies += 1;
                break;
            };
        }
        if (bodies != expected.bodies or vector_bodies != expected.vector_bodies) std.debug.print("{s}: bodies={d}, vector_bodies={d}\n", .{ expected.name, bodies, vector_bodies });
        try testing.expectEqual(expected.bodies, bodies);
        try testing.expectEqual(expected.vector_bodies, vector_bodies);
    }
    const table = instances.table();
    var main_instance: @import("../sema/instantiate.zig").InstanceId = .none;
    for (table.instances, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == semantics.res.entry) main_instance = .at(@intCast(ordinal));
    }
    try testing.expect(main_instance != .none);
    var checked: usize = 0;
    for (ast.blockStmts(ast.blockOf(ast.declBody(semantics.res.entry)))) |statement| {
        if (ast.stmtTag(statement) != .let_decl) continue;
        const data = ast.stmtData(statement);
        if (data.name == .none) continue;
        const spelling = ast.tokenText(data.name);
        for (modes) |expected| if (std.mem.eql(u8, spelling, expected.binding)) {
            try testing.expectEqual(expected.requested, table.modeFor(main_instance, data.init));
            checked += 1;
        };
    }
    try testing.expectEqual(modes.len, checked);
}

test "simd closed behaviors retain placed targets from independent helper results" {
    try expectClosedBehaviorFixture(
        \\struct Holder { values: [UInt8; 2] }
        \\fn wrap(values: [UInt8; 2]) -> Holder { .{ values = copy(values) } }
        \\fn observe(holder: Holder) -> UInt8 { let doubled = holder.values + holder.values; doubled[0] }
        \\fn scheduled(holder: Holder) -> UInt8 {
        \\    defer { let _observed = observe(holder) }
        \\    0
        \\}
        \\fn main() -> UInt8 {
        \\    let plain: [UInt8; 2] = [1, 2]
        \\    let requested: @simd [UInt8; 2] = [3, 4]
        \\    let first = wrap(plain)
        \\    let second = wrap(requested)
        \\    scheduled(first) + scheduled(second)
        \\}
    , &.{
        .{ .name = "wrap", .bodies = 2, .vector_bodies = 0 },
        .{ .name = "scheduled", .bodies = 2, .vector_bodies = 0 },
        .{ .name = "observe", .bodies = 2, .vector_bodies = 1 },
    }, &.{});
}

test "simd closed behaviors retain nested return and writeback request profiles" {
    try expectClosedBehaviorFixture(
        \\@copyable
        \\struct Pair { left: [UInt8; 2], right: [UInt8; 2] }
        \\fn transfer(value: Pair) -> Pair { copy(value) }
        \\fn overwrite(inout target: Pair, value: Pair) { target = copy(value) }
        \\fn main() -> UInt8 {
        \\    let plain: [UInt8; 2] = [1, 2]
        \\    let requested: @simd [UInt8; 2] = [3, 4]
        \\    let first = transfer(Pair { left = copy(requested), right = copy(plain) })
        \\    let second = transfer(Pair { left = plain, right = requested })
        \\    var left_target = Pair { left = [0, 0], right = [0, 0] }
        \\    var right_target = Pair { left = [0, 0], right = [0, 0] }
        \\    overwrite(&left_target, first)
        \\    overwrite(&right_target, second)
        \\    let requested_left = left_target.left + left_target.left
        \\    let plain_right = left_target.right + left_target.right
        \\    let plain_left = right_target.left + right_target.left
        \\    let requested_right = right_target.right + right_target.right
        \\    let _total = requested_left[0] + plain_right[0] + plain_left[0] + requested_right[0]
        \\    0
        \\}
    , &.{
        .{ .name = "transfer", .bodies = 2, .vector_bodies = 0 },
        .{ .name = "overwrite", .bodies = 2, .vector_bodies = 0 },
        .{ .name = "main", .bodies = 1, .vector_bodies = 1 },
    }, &.{
        .{ .binding = "requested_left", .requested = true },
        .{ .binding = "plain_right", .requested = false },
        .{ .binding = "plain_left", .requested = false },
        .{ .binding = "requested_right", .requested = true },
    });
}

test "simd associated inherited admissions preserve argument recipes" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [Float32; 4] { fn make() -> [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }
        \\struct Wrapper[phantom T] {}
        \\trait Parent[phantom X] { type Values: Produce }
        \\trait Child[X]: Parent[Wrapper[X]] {}
        \\struct Receiver {}
        \\impl[T: Produce] Parent[Wrapper[T]] for Receiver { type Values = T }
        \\impl[T: Produce] Child[T] for Receiver {}
        \\fn fabricate[T: Produce]() -> T { T.make() }
        \\fn dispatch[X: Produce, P: Child[X]]() -> P.Values { fabricate[P.Values]() }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let before = observe(dispatch[[Float32; 4], Receiver]())
        \\ let requested = observe(dispatch[@simd [Float32; 4], Receiver]())
        \\ let after = observe(dispatch[[Float32; 4], Receiver]())
        \\ if before == 2.0 && requested == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated inherited diamonds preserve equal erased swapped arguments" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [Float32; 4] { fn make() -> [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }
        \\struct Wrapper[phantom A, phantom B] {}
        \\trait Parent[phantom X] { type Values: Produce }
        \\trait Left[A, B]: Parent[Wrapper[B, A]] {}
        \\trait Right[A, B]: Parent[Wrapper[B, A]] {}
        \\trait Child[A, B]: Left[A, B] + Right[A, B] {}
        \\struct Receiver {}
        \\impl[A: Produce, B: Produce] Parent[Wrapper[A, B]] for Receiver { type Values = B }
        \\impl[A: Produce, B: Produce] Left[A, B] for Receiver {}
        \\impl[A: Produce, B: Produce] Right[A, B] for Receiver {}
        \\impl[A: Produce, B: Produce] Child[A, B] for Receiver {}
        \\fn fabricate[T: Produce]() -> T { T.make() }
        \\fn dispatch[A: Produce, B: Produce, P: Child[A, B]]() -> P.Values { fabricate[P.Values]() }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let before = observe(dispatch[[Float32; 4], @simd [Float32; 4], Receiver]())
        \\ let requested = observe(dispatch[@simd [Float32; 4], [Float32; 4], Receiver]())
        \\ let after = observe(dispatch[[Float32; 4], @simd [Float32; 4], Receiver]())
        \\ if before == 2.0 && requested == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated inherited equal keys retain a requested alternate contribution" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\trait Produce { fn make() -> Self }
        \\impl Produce for [Float32; 4] { fn make() -> [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }
        \\struct Wrapper[phantom T] {}
        \\trait Parent[phantom X] { type Values: Produce }
        \\trait Left[X]: Parent[Wrapper[X]] {}
        \\trait Right[X]: Parent[Wrapper[X]] {}
        \\trait Ordinary[X]: Left[X] + Right[X] {}
        \\trait Requested[X]: Left[X] + Right[@simd [Float32; 4]] {}
        \\struct Receiver {}
        \\impl[T: Produce] Parent[Wrapper[T]] for Receiver { type Values = T }
        \\impl[T: Produce] Left[T] for Receiver {}
        \\impl[T: Produce] Right[T] for Receiver {}
        \\impl[T: Produce] Ordinary[T] for Receiver {}
        \\impl[T: Produce] Requested[T] for Receiver {}
        \\fn fabricate[T: Produce]() -> T { T.make() }
        \\fn ordinary[P: Ordinary[[Float32; 4]]]() -> P.Values { fabricate[P.Values]() }
        \\fn requested[P: Requested[[Float32; 4]]]() -> P.Values { fabricate[P.Values]() }
        \\fn observe(values: [Float32; 4]) -> Float32 { let doubled = values + values; doubled[0] }
        \\fn main() -> UInt8 {
        \\ let before = observe(ordinary[Receiver]())
        \\ let packed = observe(requested[Receiver]())
        \\ let after = observe(ordinary[Receiver]())
        \\ if before == 2.0 && packed == 2.0 && after == 2.0 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated inherited lexical owner resolves nested type selections" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Element { type Item: Produce }
        \\struct PlainElement {}
        \\struct RequestedElement {}
        \\impl Element for PlainElement { type Item = [Float32; 4] }
        \\impl Element for RequestedElement { type Item = @simd [Float32; 4] }
        \\trait Parent[phantom X] { type Values: Produce }
        \\trait Child[T: Element]: Parent[T.Item] {}
        \\struct Receiver {}
        \\impl[T: Produce] Parent[T] for Receiver { type Values = T }
        \\impl[T: Element] Child[T] for Receiver {}
        \\fn fabricate[T: Produce](input:[Float32;4]) -> T { T.make(input) }
        \\fn dispatch[X: Element,P: Child[X]](input:[Float32;4]) -> P.Values { fabricate[P.Values](input) }
        \\
        \\fn main() -> UInt8 {
        \\ let seed=Float32(env.args().count())
        \\ let input:[Float32;4]=bench.black_box([seed,Float32.from_bits(2139095041),-0.0,Float32.from_bits(1)])
        \\ let before=observe(dispatch[PlainElement,Receiver](input))
        \\ let requested=observe(dispatch[RequestedElement,Receiver](input))
        \\ let after=observe(dispatch[PlainElement,Receiver](input))
        \\ for lane in UInt64(0)..4 {
        \\  let expected=input[lane]+input[lane]
        \\  if before[lane].to_bits()!=expected.to_bits() || requested[lane].to_bits()!=expected.to_bits() || after[lane].to_bits()!=expected.to_bits() { return 1 }
        \\ }
        \\ 0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated selected implementation resolves nested type selections" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Element { type Item: Produce }
        \\struct PlainElement {}
        \\struct RequestedElement {}
        \\impl Element for PlainElement { type Item = [Float32; 4] }
        \\impl Element for RequestedElement { type Item = @simd [Float32; 4] }
        \\struct Wrapper[phantom T] {}
        \\trait Provider { type Values: Produce }
        \\impl[T: Element] Provider for Wrapper[T] { type Values = T.Item }
        \\fn fabricate[T: Produce](input:[Float32;4]) -> T { T.make(input) }
        \\fn dispatch[P: Provider](input:[Float32;4]) -> P.Values { fabricate[P.Values](input) }
        \\
        \\fn main() -> UInt8 {
        \\ let seed=Float32(env.args().count())
        \\ let input:[Float32;4]=bench.black_box([seed,Float32.from_bits(2139095041),-0.0,Float32.from_bits(1)])
        \\ let before=observe(dispatch[Wrapper[PlainElement]](input))
        \\ let requested=observe(dispatch[Wrapper[RequestedElement]](input))
        \\ let after=observe(dispatch[Wrapper[PlainElement]](input))
        \\ for lane in UInt64(0)..4 {
        \\  let expected=input[lane]+input[lane]
        \\  if before[lane].to_bits()!=expected.to_bits() || requested[lane].to_bits()!=expected.to_bits() || after[lane].to_bits()!=expected.to_bits() { return 1 }
        \\ }
        \\ 0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated generic alias resolves its own logical parameters" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Element { type Item: Produce }
        \\struct PlainElement {}
        \\struct RequestedElement {}
        \\impl Element for PlainElement { type Item = [Float32; 4] }
        \\impl Element for RequestedElement { type Item = @simd [Float32; 4] }
        \\alias Via[T: Element] = T.Item
        \\struct Wrapper[phantom T] {}
        \\trait Provider { type Values: Produce }
        \\impl[T: Element] Provider for Wrapper[T] { type Values = Via[T] }
        \\fn fabricate[T: Produce](input:[Float32;4]) -> T { T.make(input) }
        \\fn dispatch[P: Provider](input:[Float32;4]) -> P.Values { fabricate[P.Values](input) }
        \\
        \\fn main() -> UInt8 {
        \\ let seed=Float32(env.args().count())
        \\ let input:[Float32;4]=bench.black_box([seed,Float32.from_bits(2139095041),-0.0,Float32.from_bits(1)])
        \\ let before=observe(dispatch[Wrapper[PlainElement]](input))
        \\ let requested=observe(dispatch[Wrapper[RequestedElement]](input))
        \\ let after=observe(dispatch[Wrapper[PlainElement]](input))
        \\ for lane in UInt64(0)..4 {
        \\  let expected=input[lane]+input[lane]
        \\  if before[lane].to_bits()!=expected.to_bits() || requested[lane].to_bits()!=expected.to_bits() || after[lane].to_bits()!=expected.to_bits() { return 1 }
        \\ }
        \\ 0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd associated aliases retain canonical array arguments without reconstruction" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\trait Produce { fn make(input: [Float32; 4]) -> Self }
        \\impl Produce for [Float32; 4] { fn make(input: [Float32; 4]) -> [Float32; 4] { copy(input) } }
        \\trait Element { type Item: Produce }
        \\impl Element for [UInt8; 4] { type Item = [Float32; 4] }
        \\impl Element for [Float32; 4] { type Item = @simd [Float32; 4] }
        \\alias Via[E: Element] = E.Item
        \\struct PlainCarrier {}
        \\struct RequestedCarrier {}
        \\trait Provider { type Values: Produce }
        \\impl Provider for PlainCarrier { type Values = Via[[UInt8; 4]] }
        \\impl Provider for RequestedCarrier { type Values = Via[[Float32; 4]] }
        \\fn fabricate[T: Produce](input: [Float32; 4]) -> T { T.make(input) }
        \\fn dispatch[P: Provider](input: [Float32; 4]) -> P.Values { fabricate[P.Values](input) }
        \\fn main() -> UInt8 {
        \\ let seed=Float32(env.args().count())
        \\ let input:[Float32;4]=bench.black_box([seed,Float32.from_bits(2139095041),-0.0,Float32.from_bits(1)])
        \\ let before=observe(dispatch[PlainCarrier](input))
        \\ let requested=observe(dispatch[RequestedCarrier](input))
        \\ let after=observe(dispatch[PlainCarrier](input))
        \\ for lane in UInt64(0)..4 {
        \\  let expected=input[lane]+input[lane]
        \\  if before[lane].to_bits()!=expected.to_bits() || requested[lane].to_bits()!=expected.to_bits() || after[lane].to_bits()!=expected.to_bits() { return 1 }
        \\ }
        \\ 0
        \\}
        \\
        \\fn observe(values: [Float32; 4]) -> [Float32; 4] { values + values }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const expected = [_]bool{ false, true, false };
    var calls: usize = 0;
    for (module.functions) |function| for (function.call_sites) |site| {
        const callee = function.insts.items(.data)[site.call.index()].call.func;
        const origin = module.origins[callee.index()];
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "observe")) continue;
        var vector = false;
        for (module.functions[callee.index()].insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expect(calls < expected.len);
        try testing.expectEqual(expected[calls], vector);
        calls += 1;
    };
    try testing.expectEqual(expected.len, calls);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

// Test-only accounting for the successful run; the same resize-refusing
// policy is used by every subsequent allocation-failure iteration.
const AssociatedAllocationPeak = struct {
    backing: std.mem.Allocator,
    live: usize = 0,
    peak: usize = 0,
    allocations: usize = 0,
    bytes: usize = 0,

    fn allocator(self: *@This()) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }
    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ra: usize) ?[*]u8 {
        const self: *@This() = @ptrCast(@alignCast(ctx));
        const result = self.backing.rawAlloc(len, alignment, ra) orelse return null;
        self.live += len;
        self.peak = @max(self.peak, self.live);
        self.allocations += 1;
        self.bytes += len;
        return result;
    }
    fn resize(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) bool {
        return false;
    }
    fn remap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
        return null;
    }
    fn free(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ra: usize) void {
        const self: *@This() = @ptrCast(@alignCast(ctx));
        self.live -= memory.len;
        self.backing.rawFree(memory, alignment, ra);
    }
};

const AssociatedAdmissionFailureTest = struct {
    semantics: *const Semantics,
    sink: *Sink,

    fn run(backing: std.mem.Allocator, context: @This()) !void {
        // Force every resize/shrink fallback through an observable allocation.
        var refusing_resize = testing.FailingAllocator.init(backing, .{ .resize_fail_index = 0 });
        var instances = try @import("../sema/instantiate.zig").instantiate(refusing_resize.allocator(), &context.semantics.expanded, &context.semantics.res, &context.semantics.typing, &context.semantics.disposals, context.sink, .program);
        defer instances.deinit();
        try testing.expect(!context.sink.hasErrors());
        var requested = false;
        var method_requested = false;
        for (instances.table().instances) |entry| {
            for (entry.key.representations) |mode| requested = requested or mode;
            requested = requested or entry.key.type_requests.len != 0;
            if (entry.key.body == .declaration and entry.key.type_requests.len != 0) {
                const ast = &context.semantics.expanded.ast;
                if (std.mem.eql(u8, ast.tokenText(ast.declName(entry.key.body.declaration)), "method_dispatch")) method_requested = true;
            }
        }
        try testing.expect(requested);
        try testing.expect(method_requested);
    }
};

test "slow: simd associated nested read and admission closure release every failed allocation" {
    try slow_tests.skipUnlessRun();
    var kept = std.heap.ArenaAllocator.init(testing.allocator);
    defer kept.deinit();
    const gpa = kept.allocator();
    var table: FileTable = .empty;
    var names: Interner = .empty;
    var sink = Sink.init(gpa);
    const files = [_]InMemoryFile{.{ .path = "main.lin", .text =
        \\trait Produce {
        \\ fn make(input: [UInt8; 2]) -> Self
        \\ fn into_array(sink self: Self) -> [UInt8; 2]
        \\}
        \\impl Produce for [UInt8; 2] {
        \\ fn make(input: [UInt8; 2]) -> [UInt8; 2] { copy(input) }
        \\ fn into_array(sink self: [UInt8; 2]) -> [UInt8; 2] { self }
        \\}
        \\trait Element { type Item: Produce }
        \\struct Plain {}
        \\struct Requested {}
        \\impl Element for Plain { type Item = [UInt8; 2] }
        \\impl Element for Requested { type Item = @simd [UInt8; 2] }
        \\trait Parent[phantom T] { type Value: Produce }
        \\trait Child[T: Element]: Parent[T.Item] {}
        \\struct Receiver {}
        \\impl[T: Produce] Parent[T] for Receiver { type Value = T }
        \\impl[T: Element] Child[T] for Receiver {}
        \\fn fresh[T: Produce](input: [UInt8; 2]) -> T { T.make(input) }
        \\fn dispatch[E: Element, P: Child[E]](input: [UInt8; 2]) -> P.Value { fresh[P.Value](input) }
        \\fn observe(values: [UInt8; 2]) -> [UInt8; 2] { values + values }
        \\trait MethodParent[phantom U] { type MethodValue: Produce }
        \\trait MethodChild[U: Produce]: MethodParent[U] { fn made(input: [UInt8; 2]) -> [UInt8; 2] }
        \\impl[U: Produce] MethodParent[U] for Receiver { type MethodValue = U }
        \\impl[U: Produce] MethodChild[U] for Receiver {
        \\ fn made(input: [UInt8; 2]) -> [UInt8; 2] { fresh[Self.MethodValue](input).into_array() }
        \\}
        \\fn method_dispatch[U: Produce, _P: MethodChild[U]](input: [UInt8; 2]) -> [UInt8; 2] { _P.made(input) }
        \\fn main() -> UInt8 {
        \\ let input: [UInt8; 2] = [1, 2]
        \\ defer {
        \\  let selected_at_exit = fresh[@simd [UInt8; 2]]
        \\  let _deferred_result = selected_at_exit(input)
        \\ }
        \\ let before = observe(dispatch[Plain, Receiver](input))
        \\ let packed = observe(dispatch[Requested, Receiver](input))
        \\ let after = observe(dispatch[Plain, Receiver](input))
        \\ let selected = fresh[@simd [UInt8; 2]]
        \\ let through_value = selected(input)
        \\ let method_before = method_dispatch[[UInt8; 2], Receiver](input)
        \\ let method_requested = method_dispatch[@simd [UInt8; 2], Receiver](input)
        \\ let method_after = method_dispatch[[UInt8; 2], Receiver](input)
        \\ if before[0] == 2 && packed[0] == 2 && after[0] == 2 && through_value[0] == 1 && method_before[0] == 1 && method_requested[0] == 1 && method_after[0] == 1 { 0 } else { 1 }
        \\}
    }};
    var program = try loadFromMemory(gpa, &table, &sink, &names, "", &files, .program, false, .borrow);
    defer program.deinit(gpa);
    var semantics = try checkProgram(gpa, gpa, &program, &names, &sink, .program);
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    try testing.expect(semantics.typing.bound_admissions.len != 0);
    const context: AssociatedAdmissionFailureTest = .{ .semantics = &semantics, .sink = &sink };
    var measured: AssociatedAllocationPeak = .{ .backing = testing.allocator };
    try AssociatedAdmissionFailureTest.run(measured.allocator(), context);
    try testing.expectEqual(@as(usize, 0), measured.live);
    std.debug.print("associated consumer successful run: allocations={d}, allocated_bytes={d}, peak_live_bytes={d}, live_after_deinit={d}\n", .{ measured.allocations, measured.bytes, measured.peak, measured.live });
    try testing.checkAllAllocationFailures(testing.allocator, AssociatedAdmissionFailureTest.run, .{context});
}

test "simd explicit generic function values preserve their already selected type requests" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.bench
        \\import std.env
        \\
        \\trait Compute {
        \\    fn twice(values: Self) -> Self
        \\}
        \\impl Compute for [Float32; 4] {
        \\    fn twice(values: [Float32; 4]) -> [Float32; 4] { values + values }
        \\}
        \\fn generic_twice[V: Compute](values: V) -> V { V.twice(values) }
        \\
        \\fn main() -> UInt8 {
        \\    let seed = Float32(env.args().count())
        \\    let input: [Float32; 4] = bench.black_box([seed, Float32.from_bits(2139095041), -0.0, Float32.from_bits(1)])
        \\    let before = generic_twice[[Float32; 4]]
        \\    let requested = generic_twice[@simd [Float32; 4]]
        \\    let after = generic_twice[[Float32; 4]]
        \\    let a = before(input)
        \\    let b = requested(input)
        \\    let c = after(input)
        \\    for lane in UInt64(0)..4 {
        \\        let expected = input[lane] + input[lane]
        \\        if a[lane].to_bits() != expected.to_bits() || b[lane].to_bits() != expected.to_bits() || c[lane].to_bits() != expected.to_bits() { return 1 }
        \\    }
        \\    0
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    const ast = &semantics.expanded.ast;
    const FunctionId = @import("../mir/mir.zig").FunctionId;
    var targets: std.ArrayList(FunctionId) = .empty;
    defer targets.deinit(gpa);
    for (module.functions) |function| for (function.insts.items(.tag), function.insts.items(.data)) |tag, data| {
        if (tag != .function_addr) continue;
        const origin = module.origins[data.function.index()];
        if (origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "generic_twice")) try targets.append(gpa, data.function);
    };
    try testing.expectEqual(@as(usize, 3), targets.items.len);
    try testing.expectEqual(targets.items[0], targets.items[2]);
    try testing.expect(targets.items[0] != targets.items[1]);
    const expected = [_]bool{ false, true, false };
    for (targets.items, expected) |target, wanted| {
        var vector = false;
        var operations: usize = 0;
        for (module.functions[target.index()].call_sites) |site| {
            const callee = module.functions[target.index()].insts.items(.data)[site.call.index()].call.func;
            const origin = module.origins[callee.index()];
            if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "twice")) continue;
            operations += 1;
            for (module.functions[callee.index()].insts.items(.tag)) |tag| vector = vector or tag == .simd_arithmetic;
        }
        try testing.expectEqual(@as(usize, 1), operations);
        try testing.expectEqual(wanted, vector);
    }
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}

test "simd checked origins preserve requests on copied observation handles" {
    try expectClosedBehaviorFixture(
        \\fn main() -> UInt8 {
        \\    let owner: [UInt8; 2] = [1, 2]
        \\    let explicit: borrow @simd [UInt8; 2] = borrow owner
        \\    let repeated = copy(explicit)
        \\    let first = *explicit + *explicit
        \\    let second = *repeated + *repeated
        \\    let control = owner + owner
        \\    let _total = first[0] + second[0] + control[0]
        \\    0
        \\}
    , &.{.{ .name = "main", .bodies = 1, .vector_bodies = 1 }}, &.{
        .{ .binding = "first", .requested = true },
        .{ .binding = "second", .requested = true },
        .{ .binding = "control", .requested = false },
    });
}

test "simd dynamic constructor cycles keep external entry request profiles distinct" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\struct Node[T] { value: T, next: borrow Node[T] }
        \\fn chase(node: borrow Node[[UInt8; 2]], remaining: UInt8) -> UInt8 {
        \\    let doubled = node.value + node.value
        \\    if remaining == 0 { doubled[0] } else {
        \\        let wrapper: Node[[UInt8; 2]] = .{ value = [9, 10], next = copy(node) }
        \\        doubled[0] + chase(borrow wrapper, remaining - 1)
        \\    }
        \\}
        \\pub fn inspect(next: borrow Node[[UInt8; 2]], remaining: UInt8) -> UInt8 {
        \\    let requested: @simd [UInt8; 2] = [3, 4]
        \\    let head: Node[[UInt8; 2]] = .{ value = requested, next = copy(next) }
        \\    chase(borrow head, remaining)
        \\}
        \\pub fn ordinary(node: borrow Node[[UInt8; 2]], remaining: UInt8) -> UInt8 { chase(node, remaining) }
        \\fn main() -> UInt8 { let _consumer = inspect; let _plain_consumer = ordinary; 0 }
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    const ast = &semantics.expanded.ast;
    var entry: ?usize = null;
    var ordinary_entry: ?usize = null;
    for (module.functions, 0..) |function, ordinal| {
        const origin = module.origins[ordinal];
        if (origin.decl == .none) continue;
        const name = ast.tokenText(ast.declName(origin.decl));
        const is_inspect = std.mem.eql(u8, name, "inspect");
        const is_ordinary = std.mem.eql(u8, name, "ordinary");
        if (!is_inspect and !is_ordinary) continue;
        for (function.call_sites) |site| {
            const callee = function.insts.items(.data)[site.call.index()].call.func;
            const target = module.origins[callee.index()];
            if (target.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(target.decl)), "chase")) continue;
            const destination = if (is_inspect) &entry else &ordinary_entry;
            try testing.expect(destination.* == null);
            destination.* = callee.index();
        }
    }
    try testing.expect(entry != null and ordinary_entry != null);
    var selected = entry.?;
    const expected = [_]bool{ true, false, false };
    var opaque_entry: ?usize = null;
    for (expected, 0..) |mode, step| {
        if (step == 2) opaque_entry = selected;
        const function = module.functions[selected];
        var vector = false;
        for (function.insts.items(.tag)) |tag| if (tag == .simd_arithmetic) {
            vector = true;
        };
        try testing.expectEqual(mode, vector);
        var successor: ?usize = null;
        for (function.call_sites) |site| {
            const callee = function.insts.items(.data)[site.call.index()].call.func;
            const origin = module.origins[callee.index()];
            if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "chase")) continue;
            try testing.expect(successor == null);
            successor = callee.index();
        }
        try testing.expect(successor != null);
        selected = successor.?;
    }
    // Added heads are ordinary. The retained Q suffix is not observed by
    // this recursive body, so it cannot create an unbounded key family.
    try testing.expectEqual(opaque_entry.?, selected);
    try testing.expectEqual(opaque_entry.?, ordinary_entry.?);
    var contexts: usize = 0;
    for (module.origins) |origin| {
        if (origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "chase")) contexts += 1;
    }
    try testing.expectEqual(@as(usize, 2), contexts);
}

test "simd implementing method inherited Self retains bound trait argument requests" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    const files = [_]InMemoryFile{
        .{ .path = "main.lin", .text =
        \\import array_kernel
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce {
        \\ fn make(input:[Float32;4]) -> Self
        \\ fn doubled(sink self:Self) -> [Float32;4]
        \\}
        \\impl Produce for [Float32;4] {
        \\ fn make(input:[Float32;4]) -> [Float32;4] { copy(input) }
        \\ fn doubled(sink self:[Float32;4]) -> [Float32;4] { array_kernel.twice(self) }
        \\}
        \\trait Parent[phantom T] { type Values: Produce }
        \\trait Child[T: Produce]: Parent[T] { fn make(input:[Float32;4]) -> [Float32;4] }
        \\struct Receiver {}
        \\impl[T: Produce] Parent[T] for Receiver { type Values = T }
        \\impl[T: Produce] Child[T] for Receiver {
        \\ fn make(input:[Float32;4]) -> [Float32;4] { fresh[Self.Values](input).doubled() }
        \\}
        \\fn fresh[T: Produce](input:[Float32;4]) -> T { T.make(input) }
        \\fn dispatch[T:Produce,_P:Child[T]](input:[Float32;4]) -> [Float32;4] { _P.make(input) }
        \\
        \\fn main() -> UInt8 {
        \\ let seed=Float32(env.args().count())
        \\ let input:[Float32;4]=bench.black_box([seed,Float32.from_bits(2139095041),-0.0,Float32.from_bits(1)])
        \\ let before=dispatch[[Float32;4],Receiver](input)
        \\ let requested=dispatch[@simd [Float32;4],Receiver](input)
        \\ let after=dispatch[[Float32;4],Receiver](input)
        \\ for lane in UInt64(0)..4 {
        \\  let expected=input[lane]+input[lane]
        \\  if before[lane].to_bits()!=expected.to_bits() || requested[lane].to_bits()!=expected.to_bits() || after[lane].to_bits()!=expected.to_bits() { return 1 }
        \\ }
        \\ 0
        \\}
        },
        .{ .path = "array_kernel/library.lin", .text =
        \\pub fn twice(values: [Float32; 4]) -> [Float32; 4] {
        \\    values + values
        \\}
        },
    };
    var semantics = try checkedWithLibraryInputs(&prefix, gpa, &sink, "main.lin", &files);
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    const ast = &semantics.expanded.ast;
    const FunctionId = @import("../mir/mir.zig").FunctionId;
    var targets: std.ArrayList(FunctionId) = .empty;
    defer targets.deinit(gpa);
    for (module.functions, module.origins) |function, origin| {
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "main")) continue;
        for (function.call_sites) |site| {
            const target = function.insts.items(.data)[site.call.index()].call.func;
            const target_origin = module.origins[target.index()];
            if (target_origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(target_origin.decl)), "dispatch")) try targets.append(gpa, target);
        }
    }
    try testing.expectEqual(@as(usize, 3), targets.items.len);
    try testing.expectEqual(targets.items[0], targets.items[2]);
    try testing.expect(targets.items[0] != targets.items[1]);
    const expected = [_]bool{ false, true, false };
    for (targets.items, expected) |dispatch, wanted| {
        var at = dispatch;
        for ([_][]const u8{ "make", "doubled", "twice" }) |name| {
            var found: ?FunctionId = null;
            for (module.functions[at.index()].call_sites) |site| {
                const target = module.functions[at.index()].insts.items(.data)[site.call.index()].call.func;
                const origin = module.origins[target.index()];
                if (origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), name)) {
                    try testing.expectEqual(@as(?FunctionId, null), found);
                    found = target;
                }
            }
            at = found orelse return error.ExpectedCanonicalMethodChain;
        }
        var vector = false;
        for (module.functions[at.index()].insts.items(.tag)) |tag| vector = vector or tag == .simd_arithmetic;
        try testing.expectEqual(wanted, vector);
    }
}

test "deferred compiler provided function values keep their selected targets" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\fn main() -> UInt8 {
        \\    defer {
        \\        let same: fn(left: UInt8, right: UInt8) -> Bool = Equatable.equals
        \\        if !same(1, 1) { panic("equality changed") }
        \\    }
        \\    0
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    var addresses: usize = 0;
    const ast = &semantics.expanded.ast;
    for (module.functions, module.origins) |function, origin| {
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "main")) continue;
        for (function.insts.items(.tag), function.insts.items(.data)) |tag, data| {
            if (tag == .function_addr) {
                addresses += 1;
                try testing.expect(data.function.index() < module.functions.len);
            }
        }
    }
    try testing.expectEqual(@as(usize, 1), addresses);
}

test "method bound provenance retains accepted receiver admissions" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\
        \\trait Produce {
        \\ fn make(input:[Float32;4]) -> Self
        \\ fn doubled(sink self:Self) -> [Float32;4]
        \\}
        \\impl Produce for [Float32;4] {
        \\ fn make(input:[Float32;4]) -> [Float32;4] { copy(input) }
        \\ fn doubled(sink self:[Float32;4]) -> [Float32;4] { self + self }
        \\}
        \\trait Parent[phantom T] { type Values: Produce }
        \\trait Child[T: Produce]: Parent[T] { fn make(input:[Float32;4]) -> [Float32;4] }
        \\struct Receiver {}
        \\impl[T: Produce] Parent[T] for Receiver { type Values = T }
        \\impl[T: Produce] Child[T] for Receiver {
        \\ fn make(input:[Float32;4]) -> [Float32;4] { fresh[Self.Values](input).doubled() }
        \\}
        \\fn fresh[T: Produce](input:[Float32;4]) -> T { T.make(input) }
        \\fn dispatch[T:Produce,_P:Child[T]](input:[Float32;4]) -> [Float32;4] { _P.make(input) }
        \\
        \\fn main() -> UInt8 {
        \\    let _answer = dispatch[@simd [Float32; 4], Receiver]([1.0, 2.0, 3.0, 4.0])
        \\    0
        \\}
    );
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var found: usize = 0;
    for (semantics.typing.calls) |call| {
        const selected = call.selection.implementation orelse continue;
        if (selected.args.len == 0) continue;
        const ast = &semantics.expanded.ast;
        if (call.target != .declared or !std.mem.eql(u8, ast.tokenText(ast.declName(call.target.declared)), "make")) continue;
        found += 1;
        try testing.expect(call.trait_bound_admissions.len > 0);
        for (call.trait_bound_admissions) |id| {
            const row = semantics.typing.admission(id);
            try testing.expectEqual(selected.trait, @as(u32, @intCast(row.trait.index())));
            try testing.expectEqualSlices(@import("../sema/types.zig").TypeId, selected.args, row.args);
            try testing.expect(semantics.typing.admissionInputs(id).len > 0);
        }
    }
    try testing.expectEqual(@as(usize, 1), found);
}

test "method bound provenance keeps equal logical contributions and rejects ambiguity" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    for ([_]bool{ false, true }) |ambiguous| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        const text = if (ambiguous)
            \\trait Make[phantom T] { fn make() -> UInt8 }
            \\fn _pass[_P: Make[UInt16] + Make[UInt32]]() -> UInt8 { _P.make() }
            \\fn main() -> UInt8 { 0 }
        else
            \\alias Plain = [UInt8; 2]
            \\alias Requested = @simd [UInt8; 2]
            \\trait Make[phantom T] { fn make() -> UInt8 }
            \\trait Child[T]: Make[T] {}
            \\fn _pass[_P: Child[Plain] + Make[Requested]]() -> UInt8 { _P.make() }
            \\fn main() -> UInt8 { 0 }
        ;
        var semantics = try checkedWithLibrary(&prefix, gpa, &sink, text);
        defer semantics.deinit(gpa);
        try testing.expectEqual(ambiguous, sink.hasErrors());
        if (ambiguous) {
            try testing.expectEqual(@as(usize, 1), sink.items().len);
            try testing.expectEqual(Code.t_bound, sink.items()[0].code);
        }
        var found = false;
        for (semantics.typing.calls) |call| {
            const selected = call.selection.implementation orelse continue;
            if (!selected.ofATrait()) continue;
            const ast = &semantics.expanded.ast;
            if (!std.mem.eql(u8, ast.tokenText(ast.declName(DeclId.at(selected.trait))), "Make")) continue;
            if (call.trait_bound_admissions.len == 0) continue;
            try testing.expect(!ambiguous);
            var roots: usize = 0;
            var inherited: usize = 0;
            for (call.trait_bound_admissions) |id| for (semantics.typing.admissionInputs(id)) |edge| switch (edge.source) {
                .root => roots += 1,
                .inherited => inherited += 1,
            };
            try testing.expect(roots > 0 and inherited > 0);
            found = true;
        }
        try testing.expectEqual(!ambiguous, found);
    }
}

test "simd provided method inherited Self retains bound trait argument requests" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    const files = [_]InMemoryFile{
        .{ .path = "main.lin", .text =
        \\import array_kernel
        \\import std.bench
        \\import std.env
        \\
        \\trait Produce {
        \\ fn make(input:[Float32;4]) -> Self
        \\ fn doubled(sink self:Self) -> [Float32;4]
        \\}
        \\impl Produce for [Float32;4] {
        \\ fn make(input:[Float32;4]) -> [Float32;4] { copy(input) }
        \\ fn doubled(sink self:[Float32;4]) -> [Float32;4] { array_kernel.twice(self) }
        \\}
        \\trait Parent[phantom T] { type Values: Produce }
        \\trait Child[T: Produce]: Parent[T] { fn make(input:[Float32;4]) -> [Float32;4] { fresh[Self.Values](input).doubled() } }
        \\struct Receiver {}
        \\impl[T: Produce] Parent[T] for Receiver { type Values = T }
        \\impl[T: Produce] Child[T] for Receiver {}
        \\fn fresh[T: Produce](input:[Float32;4]) -> T { T.make(input) }
        \\fn dispatch[T:Produce,_P:Child[T]](input:[Float32;4]) -> [Float32;4] { _P.make(input) }
        \\
        \\fn main() -> UInt8 {
        \\ let seed=Float32(env.args().count())
        \\ let input:[Float32;4]=bench.black_box([seed,Float32.from_bits(2139095041),-0.0,Float32.from_bits(1)])
        \\ let before=dispatch[[Float32;4],Receiver](input)
        \\ let requested=dispatch[@simd [Float32;4],Receiver](input)
        \\ let after=dispatch[[Float32;4],Receiver](input)
        \\ for lane in UInt64(0)..4 {
        \\  let expected=input[lane]+input[lane]
        \\  if before[lane].to_bits()!=expected.to_bits() || requested[lane].to_bits()!=expected.to_bits() || after[lane].to_bits()!=expected.to_bits() { return 1 }
        \\ }
        \\ 0
        \\}
        },
        .{ .path = "array_kernel/library.lin", .text =
        \\pub fn twice(values: [Float32; 4]) -> [Float32; 4] {
        \\    values + values
        \\}
        },
    };
    var semantics = try checkedWithLibraryInputs(&prefix, gpa, &sink, "main.lin", &files);
    defer semantics.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    const ast = &semantics.expanded.ast;
    const FunctionId = @import("../mir/mir.zig").FunctionId;
    var targets: std.ArrayList(FunctionId) = .empty;
    defer targets.deinit(gpa);
    for (module.functions, module.origins) |function, origin| {
        if (origin.decl == .none or !std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), "main")) continue;
        for (function.call_sites) |site| {
            const target = function.insts.items(.data)[site.call.index()].call.func;
            const target_origin = module.origins[target.index()];
            if (target_origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(target_origin.decl)), "dispatch")) try targets.append(gpa, target);
        }
    }
    try testing.expectEqual(@as(usize, 3), targets.items.len);
    try testing.expectEqual(targets.items[0], targets.items[2]);
    try testing.expect(targets.items[0] != targets.items[1]);
    const expected = [_]bool{ false, true, false };
    for (targets.items, expected) |dispatch, wanted| {
        var at = dispatch;
        for ([_][]const u8{ "make", "doubled", "twice" }) |name| {
            var found: ?FunctionId = null;
            for (module.functions[at.index()].call_sites) |site| {
                const target = module.functions[at.index()].insts.items(.data)[site.call.index()].call.func;
                const origin = module.origins[target.index()];
                if (origin.decl != .none and std.mem.eql(u8, ast.tokenText(ast.declName(origin.decl)), name)) {
                    try testing.expectEqual(@as(?FunctionId, null), found);
                    found = target;
                }
            }
            at = found orelse return error.ExpectedCanonicalMethodChain;
        }
        var vector = false;
        for (module.functions[at.index()].insts.items(.tag)) |tag| vector = vector or tag == .simd_arithmetic;
        try testing.expectEqual(wanted, vector);
    }
}

test "simd request symbol owners are identical after a checked prefix" {
    var prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const files = &.{InMemoryFile{ .path = "main.lin", .text =
        \\trait Compute { fn twice(input: Self) -> Self }
        \\impl Compute for [UInt8; 2] {
        \\    fn twice(input: [UInt8; 2]) -> [UInt8; 2] { input + input }
        \\}
        \\fn transform[V: Compute](input: V) -> V { V.twice(input) }
        \\fn main() -> UInt8 {
        \\    let input: [UInt8; 2] = [1, 2]
        \\    let plain = transform[[UInt8; 2]](input)
        \\    let packed = transform[@simd [UInt8; 2]](input)
        \\    if plain[0] == 2 && packed[0] == 2 { 0 } else { 1 }
        \\}
    }};
    var output: [2][]const u8 = undefined;
    for (0..2) |mode| {
        var table: FileTable = .empty;
        var sink = Sink.init(gpa);
        var names: Interner = .empty;
        const program = if (mode == 0)
            try loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, true, .borrow)
        else
            try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", files, .program, .borrow);
        var semantics = if (mode == 0)
            try checkProgram(gpa, testing.allocator, &program, &names, &sink, .program)
        else
            try prefix.checkProgram(gpa, testing.allocator, &program, &names, &sink, .program);
        defer semantics.deinit(gpa);
        try testing.expectEqual(mode == 1, semantics.reused_library);
        try testing.expect(!sink.hasErrors());
        var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
        defer instances.deinit();
        try testing.expect(instances.builder.request_owner_names == null);
        var requested = false;
        for (instances.table().instances) |instance| requested = requested or instance.key.type_requests.len > 0;
        try testing.expect(requested);
        var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
        defer module.deinit(gpa);
        try table.buildMaps(gpa);
        var writer: std.Io.Writer.Allocating = .init(gpa);
        try testing.expect(try @import("../backend/mlir.zig").emit(gpa, &writer.writer, &module, &table, &sink, .{}));
        output[mode] = writer.written();
        try testing.expect(std.mem.indexOf(u8, output[mode], "$21types[") != null);
    }
    try testing.expectEqualStrings(output[0], output[1]);
}

test "slow: simd fixed schema suffix work is indexed across independent owners" {
    try slow_tests.skipUnlessRun();
    const prefix = try CheckedLibrary.init(testing.allocator);
    defer prefix.deinit();
    var observed: [3]usize = undefined;
    for ([_]usize{ 16, 32, 64 }, &observed) |count, *steps| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(gpa,
            \\struct Node[T] { value: T, next: borrow Node[T] }
            \\pub fn inspect(input: borrow Node[[UInt8; 2]]) -> UInt8 {
            \\    let n0: Node[[UInt8; 2]] = .{ value = [0, 1], next = copy(input) }
            \\
        );
        for (1..count) |i| try text.print(gpa,
            \\    let n{d}: Node[[UInt8; 2]] = .{{ value = [0, 1], next = borrow n{d} }}
            \\
        , .{ i, i - 1 });
        try text.print(gpa, "    let doubled = n{d}", .{count - 1});
        for (0..count) |_| try text.appendSlice(gpa, ".next");
        try text.print(gpa, ".value + n{d}", .{count - 1});
        for (0..count) |_| try text.appendSlice(gpa, ".next");
        try text.appendSlice(gpa,
            \\.value
            \\    if doubled[0] == 0 { 0 } else { 1 }
            \\}
            \\fn main() -> UInt8 { let _inspect = inspect; 0 }
            \\
        );
        var sink = Sink.init(gpa);
        var table: FileTable = .empty;
        var names: Interner = .empty;
        const program = try prefix.loadFromMemory(gpa, &table, &sink, &names, "main.lin", &.{.{ .path = "main.lin", .text = text.items }}, .program, .borrow);
        var semantics = try prefix.checkProgram(gpa, gpa, &program, &names, &sink, .program);
        defer semantics.deinit(gpa);
        if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
        try testing.expect(!sink.hasErrors());
        try testing.expect(semantics.reused_library);
        var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
        defer instances.deinit();
        try testing.expect(!sink.hasErrors());
        const work = instances.builder.request_work;
        steps.* = work.view_seed_steps;
        try testing.expectEqual(@as(usize, 0), instances.builder.request_contexts_created);
        var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
        defer module.deinit(gpa);
        for (module.functions) |function| for (function.insts.items(.tag)) |tag| try testing.expect(tag != .simd_arithmetic);
        try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
    }
    errdefer std.debug.print("fixed-schema source seed steps: {any}\n", .{observed});
    try testing.expect(observed[0] != 0);
    try testing.expect(observed[0] <= observed[1] and observed[1] <= observed[2]);
    try testing.expect(observed[2] - observed[1] <= 3 * (observed[1] - observed[0]));
}

test "simd request discovery reads checked view elements in ordinary callbacks" {
    var prefix = try LibraryPrefix.init(testing.allocator);
    defer prefix.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var semantics = try checkedWithLibrary(&prefix, gpa, &sink,
        \\import std.mem
        \\fn main() -> UInt8 {
        \\    defer var values: mem.Vec[UInt64] = mem.Vec.new()
        \\    &values.push(1).unwrap()
        \\    &values.push(2).unwrap()
        \\    var mark = inout [] |inout left: mem.View[UInt64], inout right: mem.View[UInt64]| {
        \\        left[0] = right[0]
        \\    }
        \\    &values.split(1, &mark)
        \\    if values[0] == 2 { 0 } else { 1 }
        \\}
    );
    defer semantics.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    try testing.expect(semantics.typing.raw_accesses.view != .none);
    var instances = try @import("../sema/instantiate.zig").instantiate(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &semantics.disposals, &sink, .program);
    defer instances.deinit();
    try testing.expect(!sink.hasErrors());
    var closures: usize = 0;
    for (instances.builder.instances.items) |instance| if (instance.key.body == .closure) {
        closures += 1;
    };
    try testing.expect(closures != 0);
    var module = try @import("../mir/lower.zig").lower(gpa, &semantics.expanded, &semantics.res, &semantics.typing, &instances, &semantics.disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expect(!sink.hasErrors());
    try testing.expect(try @import("../mir/verify.zig").verify(gpa, &module, &sink));
}
