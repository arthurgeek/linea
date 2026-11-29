const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const runtime_symbols = @import("../support/runtime_symbols.zig");
const slow_tests = @import("../support/slow_tests.zig");

/// The programs a build runs, in the order it runs them.
///
/// All are found on `PATH`. Naming them here rather than at each call site is
/// what lets a failure say which one failed without the caller repeating it,
/// and it is also what the outcome cache stamps: the salt walks the tools
/// enabled in this compiler configuration, so a tool a build runs and this
/// enum does not name is a tool a recorded outcome cannot notice moving.
pub const Tool = enum {
    mlir_opt,
    mlir_translate,
    llvm_opt,
    spirv_val,
    cc,

    /// Only tools this compiler configuration may execute belong in its
    /// outcome-cache salt. CPU lowering still uses both MLIR tools.
    pub fn enabled(self: Tool) bool {
        return self != .spirv_val or @import("build_options").gpu;
    }

    /// What to spell on the command line. Not `@tagName`, because several of these
    /// are spelled with a hyphen and an enum member cannot be. Every argv
    /// below is built from this, so the name the outcome cache stamps and the
    /// name the process runs cannot drift apart.
    pub fn command(self: Tool) []const u8 {
        return switch (self) {
            .mlir_opt => "mlir-opt",
            .mlir_translate => "mlir-translate",
            .llvm_opt => "opt",
            .spirv_val => "spirv-val",
            .cc => "cc",
        };
    }

    /// The file a run of this tool by its bare name executes, read from
    /// `search_path` as the spawn in `runTool` reads `PATH`: entries split at
    /// `:` with empty ones skipped, the platform's default where no `PATH` is
    /// set, and the first entry holding a regular file of this name that the
    /// process may execute. A file it may not execute, or a directory of the
    /// name, is passed over, as the spawn passes over the `EACCES` its
    /// `execve` gets for one. Null where no entry holds one, which is where a
    /// run reports the tool missing.
    ///
    /// The outcome cache stamps this file, so what a recorded outcome is keyed
    /// by is the program that produced it rather than the first file of the
    /// name on the path.
    pub fn resolve(self: Tool, gpa: std.mem.Allocator, io: std.Io, search_path: ?[]const u8) !?[]u8 {
        var it = std.mem.tokenizeScalar(u8, search_path orelse std.Io.Threaded.default_PATH, ':');
        while (it.next()) |dir| {
            const path = try std.fs.path.join(gpa, &.{ dir, self.command() });
            const runnable = runnable: {
                const stat = std.Io.Dir.cwd().statFile(io, path, .{}) catch break :runnable false;
                if (stat.kind != .file) break :runnable false;
                std.Io.Dir.cwd().access(io, path, .{ .execute = true }) catch break :runnable false;
                break :runnable true;
            };
            if (runnable) return path;
            gpa.free(path);
        }
        return null;
    }
};

/// Why a build stopped. Held rather than printed so the driver decides how a
/// failure is rendered, the same as every other diagnostic.
pub const Failure = struct {
    tool: Tool,
    /// What the tool wrote, or an empty string when it wrote nothing. A user
    /// should not have to run the tool again to find out why it refused.
    output: []const u8,
    /// True when the program could not be started at all, which almost always
    /// means it is not installed.
    missing: bool = false,
};

/// Which allocator a program links.
///
/// The checking allocator gives every allocation pages of its own and never
/// reuses an address, so a use of freed storage, a second disposal or a store
/// outside an allocation aborts where the ordinary allocator would let it
/// through. It changes nothing else a program can observe, and it costs a
/// system call per allocation and per disposal and a page per live allocation.
pub const Storage = enum {
    unchecked,
    checked,

    /// The archive holding this allocator.
    pub fn archive(self: Storage) []const u8 {
        return switch (self) {
            .unchecked => runtime_symbols.archive_name,
            .checked => runtime_symbols.checked_archive_name,
        };
    }
};

test "each allocator is its own archive" {
    try testing.expectEqualStrings("liblinea_rt.a", Storage.unchecked.archive());
    try testing.expectEqualStrings("liblinea_rt_checked.a", Storage.checked.archive());
}

/// The variable naming a runtime to use instead of the one beside the
/// compiler. A packager splitting the two, or a test exercising a runtime it
/// just built, needs to say where it is.
pub const runtime_override = "LINEA_RUNTIME";

/// The variable naming the sanitizer the runtime was built with.
///
/// One fact with the runtime path rather than two. A static library and the
/// instrumentation compiled into it are a single choice, and a link naming the
/// first without the second leaves every sanitizer routine unresolved -- so a
/// compiler told where a sanitized runtime is has to be told what it is. The
/// alternative, reading the archive to find out, would answer from the artefact
/// a question its builder already knew.
pub const sanitize_override = "LINEA_SANITIZE";

/// The sanitizer to name at the link, or null for an ordinary build.
///
/// Empty is absent, the same as it is for the runtime path: a variable set to
/// nothing is how a shell spells "not set" when it cannot unset one.
pub fn findSanitize(environ: std.process.Environ) ?[]const u8 {
    const named = environ.getPosix(sanitize_override) orelse return null;
    return if (named.len > 0) named else null;
}

/// The environment variable that tells a spawned compiler which sanitizer its
/// runtime archive was built with, or null for an ordinary build.
pub fn sanitizeVariable(sanitize: ?[]const u8) ?struct { name: []const u8, value: []const u8 } {
    const value = sanitize orelse return null;
    return .{ .name = sanitize_override, .value = value };
}

test "a sanitized build tells the spawned compiler its sanitizer" {
    try testing.expect(sanitizeVariable(null) == null);
    const variable = sanitizeVariable("address").?;
    try testing.expectEqualStrings("LINEA_SANITIZE", variable.name);
    try testing.expectEqualStrings("address", variable.value);
}

/// Finds the runtime library holding `storage`'s allocator, or null when there
/// is none to find. An override names the runtime every build links, whichever
/// allocator it holds. Otherwise the archive is looked for in the install
/// tree's `lib/` and then beside the compiler, so the binary works from an
/// install tree and from the build output alike.
pub fn findRuntime(gpa: std.mem.Allocator, io: std.Io, environ: std.process.Environ, storage: Storage) !?[]const u8 {
    if (environ.getPosix(runtime_override)) |named| {
        if (named.len > 0) return try gpa.dupe(u8, named);
    }

    const dir = try std.process.executableDirPathAlloc(io, gpa);
    defer gpa.free(dir);

    for ([_][]const u8{ "../lib", "." }) |rel| {
        const path = try std.fs.path.join(gpa, &.{ dir, rel, storage.archive() });
        if (std.Io.Dir.cwd().access(io, path, .{})) |_| return path else |_| gpa.free(path);
    }
    return null;
}

/// A directory for one `run` invocation's executable and intermediates.
///
/// It is made under the host's scratch directory, never beside the source: a
/// source directory is one somebody wrote, and for a corpus case one whose
/// contents are compared against goldens. A random name and atomic creation
/// keep overlapping runs of one source apart.
///
/// Nothing a run builds outlives it, however it ends. `remove` deletes the
/// directory on every path the driver returns through, and a janitor process
/// deletes it when this process ends any other way: a signal, including one
/// that cannot be caught, or the program replacing this process. The janitor
/// reads its standard input, a pipe only this process holds the other end of
/// and which closes when this process exits or executes the program. It then
/// waits until this process id is gone, because the program runs under it
/// and on Darwin the kernel kills a signed program whose file is deleted
/// while it runs. It sits in a process group of its own and ignores the
/// signals a terminal sends, so the interrupt that stops the run does not
/// stop it too.
pub const RunOutput = struct {
    directory: []const u8,
    path: []const u8,
    janitor: std.process.Child,

    /// Exits at once when told the directory is removed. Otherwise, once its
    /// input ends and the process named by its second argument is gone,
    /// deletes the directory named by its first, retrying while a tool the run
    /// started may still be writing into it.
    const janitor_script =
        \\trap '' HUP INT TERM
        \\while read -r line; do [ "$line" = removed ] && exit 0; done
        \\while kill -0 "$2" 2>/dev/null; do sleep 1; done
        \\for attempt in 1 2 3 4 5 6 7 8 9 10; do
        \\    rm -rf "$1"
        \\    [ -e "$1" ] || exit 0
        \\    sleep 1
        \\done
    ;

    pub fn create(gpa: std.mem.Allocator, io: std.Io, scratch_root: []const u8) !RunOutput {
        const this_process: std.posix.pid_t = if (builtin.os.tag == .linux) std.os.linux.getpid() else std.c.getpid();
        return createWatching(gpa, io, scratch_root, this_process);
    }

    /// `create`, with the janitor waiting on `watched` rather than on this
    /// process, which is what lets a test stand in for this process ending.
    fn createWatching(gpa: std.mem.Allocator, io: std.Io, scratch_root: []const u8, watched: std.posix.pid_t) !RunOutput {
        var pid_text: [24]u8 = undefined;
        const pid_arg = try std.fmt.bufPrint(&pid_text, "{d}", .{watched});
        while (true) {
            var random: u64 = undefined;
            io.random(@ptrCast(&random));
            const directory = try std.fmt.allocPrint(gpa, "{s}/linea-run-{s}", .{ scratch_root, std.fmt.hex(random) });
            errdefer gpa.free(directory);
            std.Io.Dir.cwd().createDir(io, directory, .default_dir) catch |err| switch (err) {
                error.PathAlreadyExists => {
                    gpa.free(directory);
                    continue;
                },
                else => return err,
            };
            errdefer std.Io.Dir.cwd().deleteTree(io, directory) catch {};
            const path = try std.fs.path.join(gpa, &.{ directory, "program" });
            errdefer gpa.free(path);
            const janitor = try std.process.spawn(io, .{
                .argv = &.{ "/bin/sh", "-c", janitor_script, "linea-run-janitor", directory, pid_arg },
                .stdin = .pipe,
                .stdout = .ignore,
                .stderr = .ignore,
                .pgid = 0,
            });
            return .{ .directory = directory, .path = path, .janitor = janitor };
        }
    }

    /// Deletes the directory and everything built in it, and lets the janitor
    /// go.
    pub fn remove(self: *RunOutput, io: std.Io) void {
        std.Io.Dir.cwd().deleteTree(io, self.directory) catch {};
        if (self.janitor.stdin) |stdin| {
            stdin.writeStreamingAll(io, "removed\n") catch {};
            stdin.close(io);
            self.janitor.stdin = null;
            _ = self.janitor.wait(io) catch {};
        }
    }

    pub fn deinit(self: RunOutput, gpa: std.mem.Allocator) void {
        gpa.free(self.path);
        gpa.free(self.directory);
    }
};

/// A path under `scratch_root` that no other build names: `prefix`, a dash and
/// sixty-four random bits in hex. A clock reading is not unique, since two
/// builds that start in the same tick would write and then delete each other's
/// intermediates, and a sharded CI job or a watch loop starts builds together.
pub fn uniqueTarget(gpa: std.mem.Allocator, io: std.Io, scratch_root: []const u8, prefix: []const u8) std.mem.Allocator.Error![]const u8 {
    var random: u64 = undefined;
    io.random(@ptrCast(&random));
    return std.fmt.allocPrint(gpa, "{s}/{s}-{s}", .{ scratch_root, prefix, std.fmt.hex(random) });
}

/// The files a build writes between the module and the executable, named in
/// one place from the executable's own name. One routine, because whoever
/// removes them must spell them the way the build did -- a cleanup keeping an
/// extension list of its own is a cleanup that misses the file whose name
/// moved.
pub const Intermediates = struct {
    /// The emitted MLIR.
    ir: []const u8,
    /// MLIR bytecode exchanged by conversion and translation.
    lowered: []const u8,
    /// The translated LLVM IR. Kept as a real file rather than a pipe so a
    /// failing build leaves something to look at.
    assembly: []const u8,

    pub fn of(gpa: std.mem.Allocator, out_path: []const u8) std.mem.Allocator.Error!Intermediates {
        const ir = try std.fmt.allocPrint(gpa, "{s}.mlir", .{out_path});
        errdefer gpa.free(ir);
        const lowered = try std.fmt.allocPrint(gpa, "{s}.llvm", .{ir});
        errdefer gpa.free(lowered);
        const assembly = try std.fmt.allocPrint(gpa, "{s}.ll", .{out_path});
        return .{ .ir = ir, .lowered = lowered, .assembly = assembly };
    }

    pub fn deinit(self: Intermediates, gpa: std.mem.Allocator) void {
        gpa.free(self.ir);
        gpa.free(self.lowered);
        gpa.free(self.assembly);
    }

    /// Removes whatever of the three exists, quietly: a caller cleans up on
    /// paths where some of them were never written.
    pub fn remove(self: Intermediates, io: std.Io) void {
        std.Io.Dir.cwd().deleteFile(io, self.ir) catch {};
        std.Io.Dir.cwd().deleteFile(io, self.lowered) catch {};
        std.Io.Dir.cwd().deleteFile(io, self.assembly) catch {};
    }
};

/// What a build produces.
pub const Artifact = enum { executable, object };

/// The optimisation levels a build offers, which are the ones `cc` takes: a
/// level is passed through as `-O<level>`.
///
/// Every level preserves the language contracts. The emitted module carries no
/// wrap flags, no aliasing metadata and no fast-math, so an optimiser has no
/// premise that could make two levels disagree about what a program does.
pub const levels = [_][]const u8{ "0", "1", "2", "3", "s", "z" };

/// The level `build` compiles at when none is named. `build` makes the
/// program that ships, so it pays for the optimiser once.
pub const build_level = "2";

/// The level `run` and `test` compile at when none is named. Both rebuild on
/// every edit, and `cc` optimising the emitted IR is most of what a build
/// costs: `-O0` compiles a large program in about half the time `-O2` takes,
/// while `-O1` saves a tenth. The program runs slower, which a loop of edits
/// and short runs rarely notices; `-O` names a level where it does.
pub const run_level = "0";

test "each default optimisation level is one of the levels a build offers" {
    for ([_][]const u8{ build_level, run_level }) |default| {
        var found = false;
        for (levels) |level| found = found or std.mem.eql(u8, level, default);
        try testing.expect(found);
    }
}

const Preparation = @import("../backend/loops.zig").Preparation;

pub const Options = struct {
    /// The between-stages files, `mid.ir` already written with the emitted
    /// module. Composed by `Intermediates.of`, so the caller that deletes
    /// them and the build that writes them cannot disagree about a name.
    mid: Intermediates,
    /// The file to produce.
    out_path: []const u8,
    /// The runtime a program is linked against. An object links nothing and
    /// names none.
    runtime_path: ?[]const u8,
    /// What to produce, and so whether anything is linked.
    ///
    /// A library has no entry point, so there is nothing for a linker to start
    /// from and nothing it could produce. What it leaves is the object, which
    /// is what a library is until something decides how to reach into one.
    artifact: Artifact = .executable,
    /// The `-O` level `cc` compiles the generated IR at, one of `levels`.
    /// Every level preserves the language contracts, including the permitted
    /// platform-dependent precision of transcendental operations.
    opt: []const u8,
    /// A sanitizer the runtime was built with, which the link has to name too
    /// so its support library is pulled in. Null for an ordinary build.
    sanitize: ?[]const u8 = null,
    /// C sources compiled at the same level and linked into the executable.
    native: []const []const u8 = &.{},
    /// C libraries linked into the executable, each passed as `-l<name>`.
    link: []const []const u8 = &.{},
};

/// The conversion pipeline the emitter is written against, confirmed by
/// driving a hand-written module through it before any of it was emitted.
///
/// Order matters between the first three passes: each lowers its own dialect
/// and leaves the others alone, so a pass that runs before the dialect it feeds
/// has nothing to do. `--reconcile-unrealized-casts` is last and is not
/// optional -- the conversions leave casts between the type systems they
/// straddle, and a module still holding one is refused by translation rather
/// than by this step.
///
/// `--allow-unregistered-dialect` is absent and must stay absent. It is what
/// makes an operation no dialect defines an error rather than something carried
/// through untouched: with the flag such a module is accepted, the operation
/// lowers to nothing, and the program is missing the work rather than refusing
/// to build.
///
/// Turns emitted MLIR into an executable, returning what failed if anything
/// did: `mlir-opt` lowers the printed dialects to the LLVM dialect,
/// `mlir-translate` writes LLVM IR, and `cc` compiles and links it directly --
/// no assembler step of this compiler's own, because `cc` takes the IR as an
/// input language. The steps are separate processes rather than a library call,
/// which is what keeps emission a function producing a value.
pub fn build(
    gpa: std.mem.Allocator,
    io: std.Io,
    opts: Options,
) !?Failure {
    return buildWithVectorization(gpa, io, opts, .production);
}

const AutomaticVectorization = enum {
    production,
    disabled,

    fn appendCc(self: AutomaticVectorization, gpa: std.mem.Allocator, argv: *std.ArrayList([]const u8)) !void {
        if (self == .disabled) try argv.appendSlice(gpa, &.{ "-fno-vectorize", "-fno-slp-vectorize" });
    }
};

fn buildWithVectorization(gpa: std.mem.Allocator, io: std.Io, opts: Options, vectorization: AutomaticVectorization) !?Failure {
    if (try lowerToLlvmWithVectorization(gpa, io, opts.mid, opts.opt, vectorization)) |f| return f;

    // Each C source becomes an object beside the IR, compiled by the same `cc`
    // at the same level, and instrumented when the runtime is.
    const objects = try gpa.alloc([]const u8, opts.native.len);
    defer gpa.free(objects);
    // Every object made so far is removed whichever way the build ends, so a
    // source that fails to compile leaves none of the earlier ones behind.
    var made: usize = 0;
    defer for (objects[0..made]) |object| std.Io.Dir.cwd().deleteFile(io, object) catch {};
    for (opts.native, 0..) |source, i| {
        objects[i] = try std.fmt.allocPrint(gpa, "{s}.{d}.o", .{ opts.mid.assembly, i });
        made = i + 1;
        var compile: std.ArrayList([]const u8) = .empty;
        defer compile.deinit(gpa);
        try compile.appendSlice(gpa, &.{
            Tool.cc.command(),
            try std.fmt.allocPrint(gpa, "-O{s}", .{opts.opt}),
            "-c",
            "-o",
            objects[i],
            source,
        });
        try vectorization.appendCc(gpa, &compile);
        try appendSanitizeLink(gpa, &compile, opts.sanitize);
        if (try runTool(gpa, io, .cc, compile.items)) |f| return f;
    }

    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(gpa);
    // `-x ir` rather than trusting the extension, and `-Wno-override-module`
    // because the emitted module names no target while `cc` supplies the
    // host's -- which is the arrangement, not an accident to warn about.
    //
    // The level is stated because it is this invocation's decision, not
    // whatever a host's wrapper injects: the wrapper in the pinned shell
    // already added `-O2` silently, so every golden and every differential
    // ran over optimised output, and a host without that wrapper would
    // otherwise build the one binary no test has ever exercised. The
    // optimiser is safe over this module by construction -- the emitted IR
    // carries no wrap flags, no aliasing metadata and no fast-math, so there
    // is no premise for it to exploit, only the proofs that are absent.
    try argv.appendSlice(gpa, &.{
        Tool.cc.command(),
        try std.fmt.allocPrint(gpa, "-O{s}", .{opts.opt}),
        "-Wno-override-module",
    });
    try vectorization.appendCc(gpa, &argv);

    // `-c` stops after the object, which is the whole of the difference. The
    // runtime is not named either: it is what a program starts through, and
    // nothing here starts.
    if (opts.artifact == .object) try argv.append(gpa, "-c");

    // An object built with C of its own is the module's object and the C's
    // joined into one by a relocatable link, so whoever links the library's
    // object finds every symbol its `extern` declarations name.
    const joins = opts.artifact == .object and objects.len > 0;
    const module_object = if (joins) try std.fmt.allocPrint(gpa, "{s}.module.o", .{opts.mid.assembly}) else opts.out_path;
    defer if (joins) {
        std.Io.Dir.cwd().deleteFile(io, module_object) catch {};
        gpa.free(module_object);
    };

    try argv.appendSlice(gpa, &.{
        "-o",
        module_object,
        "-x",
        "ir",
        opts.mid.assembly,
    });

    if (opts.artifact == .executable) {
        try argv.appendSlice(gpa, &.{ "-x", "none" });
        try argv.appendSlice(gpa, objects);
        try argv.append(gpa, opts.runtime_path.?);
        // After the runtime and the objects that reference them, which is the
        // order a static archive among the libraries needs.
        for (opts.link) |name| try argv.append(gpa, try std.fmt.allocPrint(gpa, "-l{s}", .{name}));
        try appendSystemLink(gpa, &argv);
    }

    try appendSanitizeLink(gpa, &argv, opts.sanitize);

    if (try runTool(gpa, io, .cc, argv.items)) |f| return f;
    if (!joins) return null;

    var join: std.ArrayList([]const u8) = .empty;
    defer join.deinit(gpa);
    try join.appendSlice(gpa, &.{ Tool.cc.command(), "-r", "-o", opts.out_path, module_object });
    try join.appendSlice(gpa, objects);
    return runTool(gpa, io, .cc, join.items);
}

/// Internal qualification control: explicit vector lowering must work without
/// either automatic vectorizer, including the requested-loop preparation pass.
/// This does not add a public compilation mode or alter production defaults.
pub fn buildWithoutAutomaticVectorizers(gpa: std.mem.Allocator, io: std.Io, opts: Options) !?Failure {
    return buildWithVectorization(gpa, io, opts, .disabled);
}

/// Links a C driver against a module already compiled to an object.
///
/// What a person linking against a published library does, spelled once: the
/// object, the source that calls into it, and the runtime the object reaches
/// for are one link, and the driver is what holds the entry point.
///
/// Here rather than at the caller because this file is what the outcome cache
/// stamps -- the salt reads this module's source, so a change to how any build
/// command is assembled invalidates every recorded outcome. An argv built
/// beside the runner would be a build command the cache could not see change.
pub fn linkDriver(
    gpa: std.mem.Allocator,
    io: std.Io,
    out_path: []const u8,
    driver_path: []const u8,
    object_path: []const u8,
    runtime_path: []const u8,
    sanitize: ?[]const u8,
    /// The libraries the object's manifests name under `link`.
    link: []const []const u8,
) !?Failure {
    var argv: std.ArrayList([]const u8) = .empty;
    defer argv.deinit(gpa);

    try argv.appendSlice(gpa, &.{
        Tool.cc.command(),
        "-o",
        out_path,
        driver_path,
        object_path,
    });
    try argv.append(gpa, runtime_path);
    for (link) |name| try argv.append(gpa, try std.fmt.allocPrint(gpa, "-l{s}", .{name}));
    try appendSystemLink(gpa, &argv);

    try appendSanitizeLink(gpa, &argv, sanitize);

    return runTool(gpa, io, .cc, argv.items);
}

/// Names at the link the sanitizer the runtime archive was compiled with.
///
/// Both link commands call this, so an executable and a driver cannot disagree
/// about which support library a sanitized archive needs. Address checking
/// keeps bookkeeping while the program runs, so its support library is linked
/// here. Selecting one also stops the undefined-behaviour checks
/// trapping in place, so they need the routines they report through; naming
/// only the selected sanitizer leaves those unresolved.
fn appendSanitizeLink(
    gpa: std.mem.Allocator,
    argv: *std.ArrayList([]const u8),
    sanitize: ?[]const u8,
) !void {
    const name = sanitize orelse return;
    try argv.append(gpa, try std.fmt.allocPrint(gpa, "-fsanitize={s}", .{name}));
    try argv.append(gpa, "-fsanitize=undefined");
}

test "a sanitized runtime is linked with its sanitizer and the undefined-behaviour runtime" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var argv: std.ArrayList([]const u8) = .empty;
    try appendSanitizeLink(arena.allocator(), &argv, null);
    try testing.expectEqual(@as(usize, 0), argv.items.len);
    try appendSanitizeLink(arena.allocator(), &argv, "address");
    try testing.expectEqual(@as(usize, 2), argv.items.len);
    try testing.expectEqualStrings("-fsanitize=address", argv.items[0]);
    try testing.expectEqualStrings("-fsanitize=undefined", argv.items[1]);
}

/// The system libraries the runtime archive references, which follow it:
/// the math library and the threads a task runs on, and what the archive's
/// rustls members call. macOS supplies the first two in libSystem, which the
/// host C compiler already links; rustls's platform verifier calls the
/// Security and CoreFoundation frameworks there, and Rust's standard library
/// calls iconv. On Linux Rust's standard library calls the unwinder, the
/// dynamic loader and the clock libraries. A program that never calls `tls`
/// links no rustls member, so each such library is dropped again: on macOS by
/// `-dead_strip_dylibs`, and on Linux by `--as-needed`.
fn appendSystemLink(gpa: std.mem.Allocator, argv: *std.ArrayList([]const u8)) !void {
    switch (builtin.os.tag) {
        .linux => try argv.appendSlice(gpa, &.{ "-lm", "-lpthread", "-Wl,--as-needed", "-lgcc_s", "-lutil", "-lrt", "-ldl", "-Wl,--no-as-needed" }),
        .macos => try argv.appendSlice(gpa, &.{ "-Wl,-dead_strip_dylibs", "-framework", "Security", "-framework", "CoreFoundation", "-liconv" }),
        else => {},
    }
}

/// Holds an emitted module to MLIR's own verifier, without lowering it.
///
/// The suite calls this over every module it records, so an emitter defect
/// that prints an invalid operation is a red case naming the module, rather
/// than a build failure discovered by whoever compiles that program next --
/// `emit-mlir` claims its output is MLIR, and a claim the suite cannot fail
/// is a claim.
pub fn verifyEmitted(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !?Failure {
    return runTool(gpa, io, .mlir_opt, &.{ Tool.mlir_opt.command(), "-o", "/dev/null", path });
}

/// Removes unreachable private helpers and serializes an emitted SPIR-V module,
/// then validates the image
/// against the Vulkan 1.1 environment the runtime requests. Emission itself
/// performs no I/O; this is the driver-owned boundary that runs every tool.
/// The caller owns intermediate paths and retains failed inputs for diagnosis.
pub fn gpuImage(
    gpa: std.mem.Allocator,
    io: std.Io,
    source_path: []const u8,
    checked_path: []const u8,
    image_path: []const u8,
) !?Failure {
    if (try checkGpuSource(gpa, io, source_path, checked_path)) |failure| return failure;
    return serializeGpuImage(gpa, io, checked_path, image_path);
}

/// The exact production SPIR-V preparation boundary, before serialization.
pub fn checkGpuSource(gpa: std.mem.Allocator, io: std.Io, source_path: []const u8, checked_path: []const u8) !?Failure {
    if (try runTool(gpa, io, .mlir_opt, &.{
        Tool.mlir_opt.command(), "--no-implicit-module", "--pass-pipeline=spirv.module(symbol-dce)", source_path, "-o", checked_path,
    })) |failure| return failure;
    return null;
}

/// Lift checked scalar CFG into structured SPIR-V and remove unreachable private
/// helpers before serializing. The anchored snapshot
/// writes exactly the converted module to stdout, which avoids interpolating
/// a filesystem path into MLIR's pass-option grammar.
pub fn gpuStructuredImage(
    gpa: std.mem.Allocator,
    io: std.Io,
    source_path: []const u8,
    checked_path: []const u8,
    image_path: []const u8,
) !?Failure {
    if (try lowerStructuredGpuSource(gpa, io, source_path, checked_path)) |failure| return failure;
    return serializeGpuImage(gpa, io, checked_path, image_path);
}

/// Shared by inspection and production; never serializes or validates bytes.
pub fn lowerStructuredGpuSource(gpa: std.mem.Allocator, io: std.Io, source_path: []const u8, checked_path: []const u8) !?Failure {
    const pipeline = "--pass-pipeline=builtin.module(gpu.module(func.func(lift-cf-to-scf),canonicalize,convert-func-to-spirv,convert-scf-to-spirv,convert-memref-to-spirv,convert-arith-to-spirv,reconcile-unrealized-casts,convert-ub-to-spirv),convert-gpu-to-spirv,spirv.module(spirv-lower-abi-attrs,spirv-update-vce,symbol-dce,snapshot-op-locations{filename=-}),symbol-dce)";
    switch (try captureTool(gpa, io, .mlir_opt, &.{ Tool.mlir_opt.command(), "--no-implicit-module", source_path, pipeline, "-o", "/dev/null" })) {
        .failure => |failure| return failure,
        .output => |module| {
            defer gpa.free(module);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = checked_path, .data = module });
        },
    }
    return null;
}

fn serializeGpuImage(gpa: std.mem.Allocator, io: std.Io, checked_path: []const u8, image_path: []const u8) !?Failure {
    if (try runTool(gpa, io, .mlir_translate, &.{
        Tool.mlir_translate.command(), "--no-implicit-module", "--serialize-spirv", checked_path, "-o", image_path,
    })) |failure| return failure;
    return runTool(gpa, io, .spirv_val, &.{
        Tool.spirv_val.command(), "--target-env", "vulkan1.1", image_path,
    });
}

test "GPU images are serialized and checked against Vulkan" {
    if (!@import("build_options").gpu) return error.SkipZigTest;
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const source = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(source);
    const input = try std.fs.path.join(gpa, &.{ source, "kernel.mlir" });
    defer gpa.free(input);
    const checked = try std.fs.path.join(gpa, &.{ source, "kernel.checked.mlir" });
    defer gpa.free(checked);
    const image = try std.fs.path.join(gpa, &.{ source, "kernel.spv" });
    defer gpa.free(image);
    const body =
        \\  spirv.func @orphan() "None" attributes {sym_visibility = "private"} { spirv.Return }
        \\  spirv.func @leaf() "None" attributes {sym_visibility = "private"} { spirv.Return }
        \\  spirv.func @linea_map() "None" {
        \\    spirv.FunctionCall @leaf() : () -> ()
        \\    spirv.Return
        \\  }
        \\  spirv.EntryPoint "GLCompute" @linea_map
        \\  spirv.ExecutionMode @linea_map "LocalSize", 64, 1, 1
    ;
    const kernel = "spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {\n" ++ body ++ "\n}\n";
    const staged = "module {\n gpu.module @device attributes {sym_visibility = \"private\", spirv.target_env = #spirv.target_env<#spirv.vce<v1.3, [Shader], []>, #spirv.resource_limits<>>} {\n" ++ body ++ "\n}\n}\n";
    const aggregate = @embedFile("testdata/gpu_aggregate_call.mlir");
    for ([_][]const u8{ kernel, staged, aggregate }, 0..) |program, index| {
        try tmp.dir.writeFile(io, .{ .sub_path = "kernel.mlir", .data = program });
        const failure = if (index == 0)
            try gpuImage(gpa, io, input, checked, image)
        else
            try gpuStructuredImage(gpa, io, input, checked, image);
        if (failure) |failed| {
            defer gpa.free(failed.output);
            std.debug.print("{s}: {s}\n", .{ failed.tool.command(), failed.output });
            return error.UnexpectedGpuToolFailure;
        }
        const prepared = try tmp.dir.readFileAlloc(io, "kernel.checked.mlir", gpa, .unlimited);
        defer gpa.free(prepared);
        try testing.expect(std.mem.indexOf(u8, prepared, "@orphan") == null);
        try testing.expect(std.mem.indexOf(u8, prepared, if (index == 2) "@copy_pair" else "@leaf") != null);
        try testing.expect(std.mem.indexOf(u8, prepared, "unrealized_conversion_cast") == null);
        const bytes = try tmp.dir.readFileAlloc(io, "kernel.spv", gpa, .unlimited);
        defer gpa.free(bytes);
        try testing.expect(bytes.len >= 20);
        try testing.expectEqual(@as(u32, 0x07230203), std.mem.readInt(u32, bytes[0..4], .little));
    }

    // MLIR can describe and serialize this module, but Shader without an
    // entry point is refused by SPIR-V validation. Checking only parsing or
    // serialization would incorrectly answer success for it.
    const no_entry =
        \\spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {
        \\  spirv.func @unused() "None" { spirv.Return }
        \\}
    ;
    try tmp.dir.writeFile(io, .{ .sub_path = "kernel.mlir", .data = no_entry });
    const refused = (try gpuImage(gpa, io, input, checked, image)) orelse return error.ExpectedGpuValidationFailure;
    defer gpa.free(refused.output);
    try testing.expectEqual(Tool.spirv_val, refused.tool);
    try testing.expect(!refused.missing);
    try testing.expect(refused.output.len > 0);
}

/// Lowers the emitted module to LLVM IR: the conversion pipeline, then the
/// translation. The converted module uses MLIR's bytecode transport; the
/// emitted module and translated LLVM IR remain text. The front half of a
/// build and assembly dump share this routine.
fn lowerToLlvm(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates, opt: []const u8) !?Failure {
    return lowerToLlvmWithVectorization(gpa, io, mid, opt, .production);
}

fn lowerToLlvmWithVectorization(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates, opt: []const u8, vectorization: AutomaticVectorization) !?Failure {
    const preparation = readPreparation(io, mid.ir) catch |err| switch (err) {
        error.InvalidPreparationMetadata => return .{ .tool = .mlir_opt, .output = try gpa.dupe(u8, "unsupported emitted CPU pipeline metadata") },
        else => return err,
    };
    if (preparation == .source_loops and @import("../backend/loops.zig").optimizeOrdinaryCalls(opt)) {
        if (try lowerWithOrdinaryCallPolicy(gpa, io, mid)) |failure| return failure;
    } else {
        if (try runTool(gpa, io, .mlir_opt, &.{
            Tool.mlir_opt.command(),
            "--convert-scf-to-cf",
            "--convert-vector-to-llvm",
            "--convert-arith-to-llvm",
            "--convert-cf-to-llvm",
            "--convert-func-to-llvm",
            "--reconcile-unrealized-casts",
            "--emit-bytecode",
            "-o",
            mid.lowered,
            mid.ir,
        })) |f| return f;
    }

    if (try runTool(gpa, io, .mlir_translate, &.{
        Tool.mlir_translate.command(), "--mlir-to-llvmir", "-o", mid.assembly, mid.lowered,
    })) |failure| return failure;
    if (vectorization == .disabled) return null;
    return vectorizeRequested(gpa, io, mid, preparation, opt);
}

/// MLIR's list-valued pass option splits commas even inside quotes. Feed the
/// library through an already-open regular stdin file: no user path enters
/// that grammar, and the child keeps the caller's PATH/cwd tool identity.
fn lowerWithOrdinaryCallPolicy(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates) !?Failure {
    const input = try ToolInput.init(io, mid.ir, @import("../backend/loops.zig").ordinary_call_policy);
    defer input.deinit(io);
    switch (try captureToolInput(gpa, io, .mlir_opt, &.{
        Tool.mlir_opt.command(), "--transform-preload-library=transform-library-paths=/dev/stdin", "--transform-interpreter",
        "--convert-scf-to-cf",   "--convert-vector-to-llvm",                                       "--convert-arith-to-llvm",
        "--convert-cf-to-llvm",  "--convert-func-to-llvm",                                         "--reconcile-unrealized-casts",
        "--emit-bytecode",       "-o",                                                             mid.lowered,
        mid.ir,
    }, input.file)) {
        .failure => |failure| return failure,
        .output => |text| {
            gpa.free(text);
            return null;
        },
    }
}

/// An exclusively created input file borrowed by one child as regular stdin.
/// Only the owned random name is removed; unrelated output siblings are never
/// reserved implicitly. Positional writes leave its cursor at the initial zero.
const ToolInput = struct {
    directory: std.Io.Dir,
    file: std.Io.File,
    name: [64]u8,
    name_len: u8,

    fn init(io: std.Io, prefix: []const u8, text: []const u8) !ToolInput {
        var directory = try std.Io.Dir.cwd().openDir(io, std.fs.path.dirname(prefix) orelse ".", .{});
        errdefer directory.close(io);
        var random: u64 = undefined;
        io.random(@ptrCast(&random));
        var name_buffer: [64]u8 = undefined;
        const name = try std.fmt.bufPrint(&name_buffer, "linea-tool-input-{s}", .{std.fmt.hex(random)});
        const file = try directory.createFile(io, name, .{ .read = true, .exclusive = true });
        errdefer directory.deleteFile(io, name) catch {};
        errdefer file.close(io);
        try file.writePositionalAll(io, text, 0);
        return .{ .directory = directory, .file = file, .name = name_buffer, .name_len = @intCast(name.len) };
    }

    fn deinit(self: ToolInput, io: std.Io) void {
        self.file.close(io);
        self.directory.deleteFile(io, self.name[0..self.name_len]) catch {};
        self.directory.close(io);
    }
};

pub const DescribedTarget = union(enum) {
    target: @import("target_info.zig").TargetInfo,
    failure: Failure,
};

/// Read the same fixed CC probe for execution and outcome-cache identity.
/// The resolved command is supplied by the caller's existing PATH selection.
pub fn describeTarget(gpa: std.mem.Allocator, io: std.Io, prefix: []const u8, cc: []const u8) !DescribedTarget {
    const input = try ToolInput.init(io, prefix, "void __linea_target_probe(void) {}\n");
    defer input.deinit(io);
    const captured = try captureToolInput(gpa, io, .cc, &.{ cc, "-O0", "-S", "-emit-llvm", "-x", "c", "-o", "-", "-" }, input.file);
    const text = switch (captured) {
        .failure => |failure| return .{ .failure = failure },
        .output => |output| output,
    };
    defer gpa.free(text);
    const TargetInfo = @import("target_info.zig").TargetInfo;
    const target = TargetInfo.parse(gpa, text) catch |err| switch (err) {
        error.InvalidTargetProbe => return .{ .failure = .{ .tool = .cc, .output = try gpa.dupe(u8, "cc target probe did not describe its known function and target") } },
        else => return err,
    };
    return .{ .target = target };
}

test "CC target probing preserves unrelated files beside the output" {
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);
    const prefix = try std.fs.path.join(gpa, &.{ root, "program.ll" });
    defer gpa.free(prefix);
    const cc = try std.fs.path.join(gpa, &.{ root, "cc" });
    defer gpa.free(cc);
    try tmp.dir.writeFile(io, .{ .sub_path = "cc", .flags = .{ .permissions = .executable_file }, .data =
        \\#!/bin/sh
        \\printf '%s\n' 'target datalayout = "e"' 'target triple = "aarch64-unknown-linux-gnu"' 'define void @__linea_target_probe() { ret void }'
        \\
    });
    try tmp.dir.writeFile(io, .{ .sub_path = "program.ll.target.c", .data = "unrelated source file\n" });
    switch (try describeTarget(gpa, io, prefix, cc)) {
        .target => |target| target.deinit(gpa),
        .failure => |failure| {
            defer gpa.free(failure.output);
            return error.TargetProbeFailed;
        },
    }
    const retained = try tmp.dir.readFileAlloc(io, "program.ll.target.c", gpa, .unlimited);
    defer gpa.free(retained);
    try testing.expectEqualStrings("unrelated source file\n", retained);
}

/// An explicit backend stage, independent of the later user-selected -O level.
/// Only loops carrying the emitter's LLVM request participate; both width and
/// interleave count are left to LLVM's target cost model. No host detector or
/// target-sized vector type is introduced by Linea.
fn vectorizeRequested(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates, preparation: Preparation, opt: []const u8) !?Failure {
    if (!try hasRequestedVectorization(io, mid.assembly) and
        !(preparation == .source_loops and @import("../backend/loops.zig").optimizeOrdinaryCalls(opt))) return null;
    const target = switch (try describeTarget(gpa, io, mid.assembly, Tool.cc.command())) {
        .failure => |failure| return failure,
        .target => |target| target,
    };
    defer target.deinit(gpa);
    const output = try std.fmt.allocPrint(gpa, "{s}.vectorized", .{mid.assembly});
    defer gpa.free(output);
    defer std.Io.Dir.cwd().deleteFile(io, output) catch {};
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(gpa);
    // Reserve before creating owned strings, so their handoff cannot fail.
    try args.ensureTotalCapacity(gpa, 10);
    args.appendAssumeCapacity(Tool.llvm_opt.command());
    defer for (args.items[1..]) |arg| gpa.free(arg);
    // LLVM 21's textual `instcombine` parser enables an optimizer-test
    // convergence assertion. Normal production InstCombineOptions instead run
    // one bounded iteration without requiring a global fixpoint. Keep that
    // policy; ordinary LLVM IR verification remains enabled.
    // Keep debug/size compilation from forcing unrelated ordinary callees.
    // Requested call-site attributes still participate through AlwaysInliner.
    const source_prefix = "-passes=function(sroa,mem2reg,early-cse,instcombine<no-verify-fixpoint>,simplifycfg),ipsccp<func-spec>,";
    const source_suffix = "function(sroa,mem2reg,early-cse,instcombine<no-verify-fixpoint>,simplifycfg,jump-threading,correlated-propagation,sroa,mem2reg,instcombine<no-verify-fixpoint>,simplifycfg,loop-simplify,lcssa,loop(loop-rotate),indvars,instcombine<no-verify-fixpoint>,simplifycfg,loop-vectorize<vectorize-forced-only;no-interleave-forced-only>,instcombine<no-verify-fixpoint>,simplifycfg,loop(loop-deletion),instcombine<no-verify-fixpoint>,simplifycfg)";
    const passes = switch (preparation) {
        .recipe_only => "-passes=mem2reg,loop-simplify,lcssa,loop-vectorize<vectorize-forced-only;no-interleave-forced-only>,instcombine<no-verify-fixpoint>,simplifycfg,loop(loop-deletion),instcombine<no-verify-fixpoint>,simplifycfg",
        .source_loops => if (@import("../backend/loops.zig").optimizeOrdinaryCalls(opt))
            source_prefix ++ "cgscc(inline)," ++ source_suffix
        else
            source_prefix ++ "always-inline," ++ source_suffix,
    };
    for ([_][]const u8{ "-S", passes }) |arg|
        args.appendAssumeCapacity(try gpa.dupe(u8, arg));
    args.appendAssumeCapacity(try std.fmt.allocPrint(gpa, "-mtriple={s}", .{target.triple}));
    args.appendAssumeCapacity(try std.fmt.allocPrint(gpa, "-data-layout={s}", .{target.layout}));
    if (target.cpu) |cpu| args.appendAssumeCapacity(try std.fmt.allocPrint(gpa, "-mcpu={s}", .{cpu}));
    if (target.features) |features| args.appendAssumeCapacity(try std.fmt.allocPrint(gpa, "-mattr={s}", .{features}));
    for ([_][]const u8{ mid.assembly, "-o", output }) |arg| args.appendAssumeCapacity(try gpa.dupe(u8, arg));
    if (try runTool(gpa, io, .llvm_opt, args.items)) |failure| return failure;
    try std.Io.Dir.cwd().rename(output, std.Io.Dir.cwd(), mid.assembly, io);
    return null;
}

/// Emission serializes its canonical client fact in the module header. Read it
/// before dialect conversion drops unknown attributes; no source-name matcher
/// or driver-only state is involved. Prefix aliases and comments are allowed.
fn readPreparation(io: std.Io, path: []const u8) !Preparation {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var buffer: [4096]u8 = undefined;
    var reader = file.reader(io, &buffer);
    while (true) {
        const first = reader.interface.peekByte() catch |err| switch (err) {
            error.EndOfStream => return .recipe_only,
            else => return err,
        };
        if (std.ascii.isWhitespace(first)) {
            reader.interface.toss(1);
            continue;
        }
        // Emitted aliases and comments can be much longer than this buffer.
        // Only a module header needs retained text; discard prefix lines as a
        // stream rather than sizing scratch by an unrelated static aggregate.
        if (first != 'm') {
            _ = reader.interface.discardDelimiterInclusive('\n') catch |err| switch (err) {
                error.EndOfStream => return .recipe_only,
                else => return err,
            };
            continue;
        }
        const line = (reader.interface.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => return error.InvalidPreparationMetadata,
            else => return err,
        }) orelse return .recipe_only;
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (std.mem.startsWith(u8, trimmed, "module ")) return Preparation.fromHeader(trimmed);
    }
}

fn hasRequestedVectorization(io: std.Io, path: []const u8) !bool {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var input_buffer: [4096]u8 = undefined;
    var file_reader = file.reader(io, &input_buffer);
    var chunk: [8192]u8 = undefined;
    var scanner: RequestMarker = .{};
    while (true) {
        const count = try file_reader.interface.readSliceShort(&chunk);
        if (count == 0) return false;
        if (scanner.feed(chunk[0..count])) return true;
    }
}

/// The production lowering and Clang optimizer, stopped at native assembly.
pub fn assemble(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates, asm_path: []const u8, opt: []const u8) !?Failure {
    return nativeText(gpa, io, mid, asm_path, opt, false);
}

/// The production Clang optimizer's LLVM output. The translated .ll retained
/// by --keep is its input, not this optimized stopping point.
pub fn optimizedLlvm(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates, output: []const u8, opt: []const u8) !?Failure {
    return nativeText(gpa, io, mid, output, opt, true);
}

fn nativeText(gpa: std.mem.Allocator, io: std.Io, mid: Intermediates, output: []const u8, opt: []const u8, llvm: bool) !?Failure {
    if (try lowerToLlvm(gpa, io, mid, opt)) |failure| return failure;
    const level = try std.fmt.allocPrint(gpa, "-O{s}", .{opt});
    defer gpa.free(level);
    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(gpa);
    try args.appendSlice(gpa, &.{ Tool.cc.command(), level, "-Wno-override-module", "-S" });
    if (llvm) try args.append(gpa, "-emit-llvm");
    try args.appendSlice(gpa, &.{ "-o", output, "-x", "ir", mid.assembly });
    return runTool(gpa, io, .cc, args.items);
}

/// Compiles one C file for its diagnostics alone, answering with what `cc`
/// said where it refused.
///
/// Here with every other invocation of a tool, so the name this runs and the
/// name the outcome cache stamps cannot drift apart. Nothing is produced:
/// the caller's file carries its own assertions, so a refusal *is* the answer
/// and there is no artefact to read back.
pub fn checkC(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !?Failure {
    return runTool(gpa, io, .cc, &.{ Tool.cc.command(), "-fsyntax-only", path });
}

/// What `cc` printed while reading one C file for the type of every probe
/// declaration in it.
pub const Described = struct {
    /// The type trees of the declarations whose names begin `prefix`.
    dump: []const u8,
    /// What `cc` reported, one diagnostic per line.
    reports: []const u8,
};

/// The flags every reading of a root's own C declarations passes `cc`: no
/// warning, reports one per line without colour or the source under them,
/// and `include_dir` searched first for an `#include`.
fn declarationFlags(include_dir: []const u8) [5][]const u8 {
    return .{ "-Wno-everything", "-fno-color-diagnostics", "-fno-caret-diagnostics", "-I", include_dir };
}

/// Reads the C file at `path` with `cc` and answers the type tree of every
/// declaration whose name begins with `prefix`, or null where `cc` could not
/// be started. Nothing is produced. `include_dir` is searched first for an
/// `#include`. A refusal is not a failure here: a probe naming a function no
/// header declares is refused while the others are described, and the caller
/// reads both streams, so this spawns `cc` itself rather than through
/// `runTool`, which keeps only one.
pub fn describeC(gpa: std.mem.Allocator, io: std.Io, include_dir: []const u8, path: []const u8, prefix: []const u8) !?Described {
    const filter = try std.fmt.allocPrint(gpa, "-ast-dump-filter={s}", .{prefix});
    defer gpa.free(filter);
    const argv = [_][]const u8{ Tool.cc.command(), "-fsyntax-only" } ++ declarationFlags(include_dir) ++ [_][]const u8{
        // No warning is read, apart from the one that says a function the
        // probe refers to from an inline function of external linkage is
        // `static`.
        "-Werror=static-in-inline",
        // A name nothing declares is not read as a similar one that is.
        "-fno-spell-checking",
        // Every probe naming something no included file declares is an
        // error, and a root may hold any number of them.
        "-ferror-limit=0",
        "-Xclang",
        "-ast-dump",
        "-Xclang",
        "-ast-dump-decl-types",
        "-Xclang",
        filter,
        path,
    };
    const result = std.process.run(gpa, io, .{ .argv = &argv }) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return .{ .dump = result.stdout, .reports = result.stderr };
}

/// What compiling a C file to LLVM IR gave.
pub const Lowered = union(enum) {
    /// The IR.
    ir: []const u8,
    /// What `cc` reported where it refused the file.
    refused: []const u8,
};

/// Compiles the C file at `path` to LLVM IR at `out`, unoptimised, and
/// answers the IR, or null where `cc` could not be started. `include_dir`
/// is searched first for an `#include`.
pub fn lowerC(gpa: std.mem.Allocator, io: std.Io, include_dir: []const u8, path: []const u8, out: []const u8) !?Lowered {
    const argv = [_][]const u8{ Tool.cc.command(), "-S", "-emit-llvm", "-O0" } ++ declarationFlags(include_dir) ++ [_][]const u8{ "-o", out, path };
    if (try runTool(gpa, io, .cc, &argv)) |failure| {
        if (failure.missing) return null;
        return .{ .refused = failure.output };
    }
    return .{ .ir = try std.Io.Dir.cwd().readFileAlloc(io, out, gpa, .unlimited) };
}

const CapturedTool = union(enum) { output: []const u8, failure: Failure };

fn captureTool(gpa: std.mem.Allocator, io: std.Io, tool: Tool, argv: []const []const u8) !CapturedTool {
    return captureToolInput(gpa, io, tool, argv, null);
}

fn captureToolInput(gpa: std.mem.Allocator, io: std.Io, tool: Tool, argv: []const []const u8, input: ?std.Io.File) !CapturedTool {
    const result = (if (input) |file| runWithInput(gpa, io, argv, file) else std.process.run(gpa, io, .{ .argv = argv })) catch |err| switch (err) {
        error.FileNotFound => return .{ .failure = .{ .tool = tool, .output = "", .missing = true } },
        else => return err,
    };
    switch (result.term) {
        .exited => |code| if (code == 0) {
            gpa.free(result.stderr);
            return .{ .output = result.stdout };
        },
        else => {},
    }
    if (result.stderr.len > 0) {
        gpa.free(result.stdout);
        return .{ .failure = .{ .tool = tool, .output = result.stderr } };
    }
    gpa.free(result.stderr);
    return .{ .failure = .{ .tool = tool, .output = result.stdout } };
}

/// std.process.run fixes stdin to .ignore. This is the same streaming output
/// collection with an explicit borrowed input file; tool selection and exit
/// interpretation remain shared with every other command.
fn runWithInput(gpa: std.mem.Allocator, io: std.Io, argv: []const []const u8, input: std.Io.File) !std.process.RunResult {
    var child = try std.process.spawn(io, .{ .argv = argv, .stdin = .{ .file = input }, .stdout = .pipe, .stderr = .pipe });
    defer child.kill(io);
    var buffers: std.Io.File.MultiReader.Buffer(2) = undefined;
    var reader: std.Io.File.MultiReader = undefined;
    reader.init(gpa, io, buffers.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer reader.deinit();
    while (reader.fill(64, .none)) |_| {} else |err| switch (err) {
        error.EndOfStream => {},
        else => return err,
    }
    try reader.checkAnyError();
    const term = try child.wait(io);
    const stdout = try reader.toOwnedSlice(0);
    errdefer gpa.free(stdout);
    const stderr = try reader.toOwnedSlice(1);
    return .{ .term = term, .stdout = stdout, .stderr = stderr };
}

fn runTool(gpa: std.mem.Allocator, io: std.Io, tool: Tool, argv: []const []const u8) !?Failure {
    switch (try captureTool(gpa, io, tool, argv)) {
        .failure => |failure| return failure,
        .output => |output| {
            gpa.free(output);
            return null;
        },
    }
}

/// How a built program is named to the thing that will spawn it.
///
/// A bare name is searched for on PATH, so a program built into the current
/// directory would not be found where it was just written. Saying where it is
/// makes the lookup a path rather than a search.
///
/// Here rather than at each spawn, because there are two -- a program `run`
/// executes and a test binary the runner does -- and a second answer is a
/// second chance to get it wrong in only one of them.
pub fn spawnName(gpa: std.mem.Allocator, path: []const u8) ![]u8 {
    if (std.fs.path.isAbsolute(path) or std.mem.indexOfScalar(u8, path, '/') != null) {
        return gpa.dupe(u8, path);
    }
    return std.fmt.allocPrint(gpa, "./{s}", .{path});
}

/// The argument list a built program is started with: its own name first,
/// because that is where a program looks for it, then what the caller hands
/// over. One place decides both how a program is named and where its
/// arguments start.
pub fn programArgv(gpa: std.mem.Allocator, path: []const u8, args: []const []const u8) ![]const []const u8 {
    const argv = try gpa.alloc([]const u8, args.len + 1);
    errdefer gpa.free(argv);
    argv[0] = try spawnName(gpa, path);
    @memcpy(argv[1..], args);
    return argv;
}

/// Replaces this process with the built program. It keeps this process id,
/// terminal and process group, so a signal sent to `linea run` or typed at the
/// terminal reaches the program alone, once, with the disposition the run was
/// started with, and the shell sees how the program ended. Returns only when
/// the program cannot be executed.
pub fn replaceWith(gpa: std.mem.Allocator, io: std.Io, path: []const u8, args: []const []const u8) !noreturn {
    const argv = try programArgv(gpa, path, args);
    defer {
        gpa.free(argv[0]);
        gpa.free(argv);
    }
    return std.process.replace(io, .{ .argv = argv });
}

test "a tool names the program it runs" {
    try testing.expectEqualStrings("cc", Tool.cc.command());
    // Spelled rather than derived: `@tagName` would answer `mlir_opt`, and a
    // program by that name exists nowhere.
    try testing.expectEqualStrings("mlir-opt", Tool.mlir_opt.command());
    try testing.expectEqualStrings("mlir-translate", Tool.mlir_translate.command());
    try testing.expectEqualStrings("spirv-val", Tool.spirv_val.command());
}

test "an override names the runtime instead of searching" {
    if (std.process.Environ.Block != std.process.Environ.PosixBlock) return error.SkipZigTest;
    const named = [_:null]?[*:0]const u8{"LINEA_RUNTIME=/packaged/liblinea_rt.a"};
    for (std.enums.values(Storage)) |storage| {
        const path = (try findRuntime(testing.allocator, testing.io, .{ .block = .{ .slice = &named } }, storage)).?;
        defer testing.allocator.free(path);
        try testing.expectEqualStrings("/packaged/liblinea_rt.a", path);
    }
}

test "a bare output name is executed from where it was written" {
    const cases = .{
        .{ "a.out", "./a.out" },
        .{ "example.lin.run", "./example.lin.run" },
        .{ "/tmp/a.out", "/tmp/a.out" },
        .{ "./a.out", "./a.out" },
        .{ "build/a.out", "build/a.out" },
    };
    inline for (cases) |case| {
        const argv0 = try spawnName(testing.allocator, case[0]);
        defer testing.allocator.free(argv0);
        try testing.expectEqualStrings(case[1], argv0);
    }
}

test "a program's arguments follow its own name" {
    const gpa = testing.allocator;
    const argv = try programArgv(gpa, "program", &.{ "serve", "--port", "0" });
    defer {
        gpa.free(argv[0]);
        gpa.free(argv);
    }
    try testing.expectEqual(@as(usize, 4), argv.len);
    try testing.expectEqualStrings("./program", argv[0]);
    try testing.expectEqualStrings("serve", argv[1]);
    try testing.expectEqualStrings("0", argv[3]);
}

test "the sanitizer a link names is read from the environment" {
    // A sanitized runtime is instrumented, and the routines that
    // instrumentation calls live in the sanitizer's own library. So a link that
    // names the library without naming the sanitizer resolves none of them, and
    // fails -- which is what this reads, one step before the link.
    //
    // Emptiness is absence, because a shell that cannot unset a variable spells
    // it that way, and the runtime path is read the same. Two answers to "is
    // this set" is exactly the drift that gets found here.
    if (std.process.Environ.Block != std.process.Environ.PosixBlock) return error.SkipZigTest;

    const named = [_:null]?[*:0]const u8{"LINEA_SANITIZE=address"};
    try testing.expectEqualStrings("address", findSanitize(.{ .block = .{ .slice = &named } }).?);

    const emptied = [_:null]?[*:0]const u8{"LINEA_SANITIZE="};
    try testing.expectEqual(@as(?[]const u8, null), findSanitize(.{ .block = .{ .slice = &emptied } }));

    const absent = [_:null]?[*:0]const u8{"PATH=/usr/bin"};
    try testing.expectEqual(@as(?[]const u8, null), findSanitize(.{ .block = .{ .slice = &absent } }));
}

test "a missing tool is distinguished from one that refused" {
    const gpa = testing.allocator;
    const missing = (try runTool(gpa, testing.io, .cc, &.{"/no-such-linea-tool/cc"})).?;
    try testing.expect(missing.missing);
    try testing.expectEqualStrings("", missing.output);

    const refused = (try runTool(gpa, testing.io, .cc, &.{ "/bin/sh", "-c", "printf 'undefined symbol' >&2; exit 1" })).?;
    defer gpa.free(refused.output);
    try testing.expect(!refused.missing);
    try testing.expectEqualStrings("undefined symbol", refused.output);
}

test "overlapping runs keep their own directories under the scratch root" {
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);

    var first = try RunOutput.create(gpa, io, root);
    defer first.deinit(gpa);
    defer first.remove(io);
    var second = try RunOutput.create(gpa, io, root);
    defer second.deinit(gpa);
    defer second.remove(io);
    try testing.expect(std.mem.startsWith(u8, first.directory, root));
    try testing.expect(!std.mem.eql(u8, first.directory, second.directory));
    const second_mid = try Intermediates.of(gpa, second.path);
    defer second_mid.deinit(gpa);

    // Pause the second run before linking while the first finishes cleanup.
    for ([_][]const u8{ first.path, second.path, second_mid.ir, second_mid.lowered, second_mid.assembly }) |path| {
        const file = try std.Io.Dir.cwd().createFile(io, path, .{});
        file.close(io);
    }
    first.remove(io);
    try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, first.directory, .{}));
    for ([_][]const u8{ second.path, second_mid.ir, second_mid.lowered, second_mid.assembly }) |path| {
        try std.Io.Dir.cwd().access(io, path, .{});
    }
}

test "a target name ends in sixteen hex digits, and a thousand of them are all distinct" {
    const gpa = testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var seen: std.StringHashMapUnmanaged(void) = .empty;
    defer seen.deinit(gpa);
    for (0..1000) |_| {
        const name = try uniqueTarget(arena.allocator(), testing.io, "/tmp", "linea-test");
        try testing.expect(std.mem.startsWith(u8, name, "/tmp/linea-test-"));
        const digits = name["/tmp/linea-test-".len..];
        try testing.expectEqual(@as(usize, 16), digits.len);
        for (digits) |c| try testing.expect(std.ascii.isHex(c));
        try testing.expect(!(try seen.getOrPut(gpa, name)).found_existing);
    }
}

test "a run's directory is deleted when the process that made it ends" {
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);

    // A process that has already ended stands in for this one having ended.
    var ended = try std.process.spawn(io, .{ .argv = &.{ "/bin/sh", "-c", "exit 0" } });
    const ended_pid = ended.id.?;
    _ = try ended.wait(io);

    var output = try RunOutput.createWatching(gpa, io, root, ended_pid);
    defer output.deinit(gpa);
    const file = try std.Io.Dir.cwd().createFile(io, output.path, .{});
    file.close(io);
    // A process that ends for any reason closes its end of the janitor's
    // input; closing it here without deleting anything stands in for that.
    output.janitor.stdin.?.close(io);
    output.janitor.stdin = null;
    _ = try output.janitor.wait(io);
    try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, output.directory, .{}));
}

test "simd mask native execution matches scalar comparisons and selected raw bits" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    const module = try @import("../mir/mask_test.zig").nativeProgram(gpa);
    var table: @import("../support/source.zig").FileTable = .{};
    _ = try table.add(gpa, .{ .path = "mask-native.lin", .text = "mask native proof" });
    var sink = @import("../diagnostics/sink.zig").Sink.init(gpa);
    var emitted: std.Io.Writer.Allocating = .init(gpa);
    const accepted = try @import("../backend/mlir.zig").emit(gpa, &emitted.writer, &module, &table, &sink, .{ .locations = false, .sanitize = @import("../backend/mlir.zig").Sanitizer.named(@import("runtime_test_options").sanitize) });
    if (!accepted) for (sink.items()) |said| std.debug.print("{s}\n", .{said.message});
    try testing.expect(accepted);
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    const output = try std.fs.path.join(gpa, &.{ directory, "mask-native" });
    const mid = try Intermediates.of(gpa, output);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = emitted.written() });
    for ([_][]const u8{ "0", "3" }) |opt| {
        if (try build(gpa, io, .{ .mid = mid, .out_path = output, .runtime_path = @import("runtime_test_options").checked_runtime, .opt = opt, .sanitize = @import("runtime_test_options").sanitize })) |failure| {
            std.debug.print("native mask O{s}: {s}: {s}\n", .{ opt, failure.tool.command(), failure.output });
            return error.NativeMaskBuildFailed;
        }
        const result = try std.process.run(gpa, io, .{ .argv = &.{output} });
        switch (result.term) {
            .exited => |code| {
                if (code != 0) std.debug.print("native mask O{s} case/status{d}: {s}\n", .{ opt, code, result.stderr });
                try testing.expectEqual(@as(u8, 0), code);
            },
            else => {
                std.debug.print("native mask O{s} terminated: {any}: {s}\n", .{ opt, result.term, result.stderr });
                return error.NativeMaskExecutionFailed;
            },
        }
        try testing.expectEqual(@as(usize, 0), result.stdout.len);
        try testing.expectEqual(@as(usize, 0), result.stderr.len);
    }
}

test "simd mask exact guard tails preserve Bool bytes and selected NaN bits" {
    const gpa = testing.allocator;
    const io = testing.io;
    for ([_]@import("../sema/types.zig").TypeId{ .f32, .f64 }) |element| {
        for ([_]u32{ 3, 9 }) |lanes| {
            var arena = std.heap.ArenaAllocator.init(gpa);
            defer arena.deinit();
            const a = arena.allocator();
            const module = try @import("../mir/mask_test.zig").guardProgram(a, element, lanes);
            var table: @import("../support/source.zig").FileTable = .{};
            _ = try table.add(a, .{ .path = "mask-guard.lin", .text = "mask guard proof" });
            var sink = @import("../diagnostics/sink.zig").Sink.init(a);
            var emitted: std.Io.Writer.Allocating = .init(a);
            const accepted = try @import("../backend/mlir.zig").emit(a, &emitted.writer, &module, &table, &sink, .{ .locations = false, .sanitize = @import("../backend/mlir.zig").Sanitizer.named(@import("runtime_test_options").sanitize) });
            if (!accepted) for (sink.items()) |said| std.debug.print("{s}\n", .{said.message});
            try testing.expect(accepted);
            try testing.expect(std.mem.endsWith(u8, emitted.written(), "}\n"));
            emitted.writer.end -= 2;
            // These wrappers are test scaffolding, not exported source or a
            // canonical library ABI. All pointers are initialized mmap regions.
            for ([_][]const u8{ "eq", "lt", "le", "select" }) |operation| {
                try emitted.writer.print("  func.func @test_{s}(%dst: !llvm.ptr, %a: !llvm.ptr, %b: !llvm.ptr, %mask: !llvm.ptr) {{\n    func.call @\"lin.guard_{s}\"(%dst, %a, %b, %mask) : (!llvm.ptr, !llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }}\n", .{ operation, operation });
            }
            try emitted.writer.writeAll("}\n");
            var tmp = testing.tmpDir(.{});
            defer tmp.cleanup();
            const directory = try tmp.dir.realPathFileAlloc(io, ".", a);
            const output = try std.fs.path.join(a, &.{ directory, "mask-guard" });
            const native = try std.fs.path.join(a, &.{ directory, "guard.c" });
            const mid = try Intermediates.of(a, output);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = emitted.written() });
            const c = try std.fmt.allocPrint(a, "#define LANES {d}\n#define WORD_BITS {d}\n{s}", .{ lanes, element.floatBits().?, @embedFile("testdata/simd_mask_guard.c") });
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = native, .data = c });
            for ([_][]const u8{ "0", "3" }) |opt| {
                if (try build(a, io, .{ .mid = mid, .out_path = output, .runtime_path = @import("runtime_test_options").checked_runtime, .opt = opt, .sanitize = @import("runtime_test_options").sanitize, .native = &.{native} })) |failure| {
                    std.debug.print("mask guard {s}x{d} O{s}: {s}: {s}\n", .{ @tagName(element), lanes, opt, failure.tool.command(), failure.output });
                    return error.MaskGuardBuildFailed;
                }
                const result = try std.process.run(a, io, .{ .argv = &.{output} });
                switch (result.term) {
                    .exited => |code| {
                        if (code != 0) std.debug.print("mask guard {s}x{d} O{s}: status{d}: {s}\n", .{ @tagName(element), lanes, opt, code, result.stderr });
                        try testing.expectEqual(@as(u8, 0), code);
                    },
                    else => {
                        std.debug.print("mask guard {s}x{d} O{s}: {any}: {s}\n", .{ @tagName(element), lanes, opt, result.term, result.stderr });
                        return error.MaskGuardExecutionFailed;
                    },
                }
                try testing.expectEqual(@as(usize, 0), result.stdout.len);
                try testing.expectEqual(@as(usize, 0), result.stderr.len);
            }
        }
    }
}

test "width-free requested loops vectorize before O0 while ordinary loops stay scalar" {
    if (builtin.cpu.arch != .aarch64 and builtin.cpu.arch != .x86_64) return error.UnsupportedNativeQualificationTarget;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    const output = try std.fs.path.join(gpa, &.{ directory, "width-free" });
    const mid = try Intermediates.of(gpa, output);
    var text: std.Io.Writer.Allocating = .init(gpa);
    try text.writer.writeAll("module {\n");
    for ([_][]const u8{ "ordinary", "requested" }) |name| {
        try text.writer.print("func.func @{s}(%out: !llvm.ptr, %left: !llvm.ptr) {{\n", .{name});
        try text.writer.writeAll(
            \\  %zero = arith.constant 0 : index
            \\  %limit = arith.constant 64 : index
            \\  %one = arith.constant 1 : index
            \\  scf.for %i = %zero to %limit step %one {
            \\    %at = arith.index_cast %i : index to i64
            \\    %p = llvm.getelementptr %left[%at] : (!llvm.ptr, i64) -> !llvm.ptr, f32
            \\    %v = llvm.load %p {alignment = 4 : i64} : !llvm.ptr -> f32
            \\    %answer = arith.addf %v, %v : f32
            \\    %q = llvm.getelementptr %out[%at] : (!llvm.ptr, i64) -> !llvm.ptr, f32
            \\    llvm.store %answer, %q {alignment = 4 : i64} : f32, !llvm.ptr
            \\    scf.yield
            \\  }
        );
        if (std.mem.eql(u8, name, "requested")) try text.writer.writeAll(" {loop_annotation = #llvm.loop_annotation<vectorize = <disable = false>>}");
        try text.writer.writeAll("\n  return\n}\n");
    }
    try text.writer.writeAll("}\n");
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = text.written() });
    const native = try std.fmt.allocPrint(gpa, "{s}.optimized.ll", .{output});
    if (try optimizedLlvm(gpa, io, mid, native, "0")) |failure| {
        std.debug.print("selective vectorization: {s}: {s}\n", .{ failure.tool.command(), failure.output });
        return error.TargetVectorizationFailed;
    }
    const llvm = try std.Io.Dir.cwd().readFileAlloc(io, native, gpa, .unlimited);
    const ordinary = std.mem.indexOf(u8, llvm, "@ordinary(") orelse return error.MissingOrdinaryControl;
    const requested = std.mem.indexOf(u8, llvm, "@requested(") orelse return error.MissingRequestedControl;
    try testing.expect(ordinary < requested);
    try testing.expect(std.mem.indexOf(u8, llvm[ordinary..requested], "fadd <") == null);
    const end = std.mem.indexOf(u8, llvm[requested..], "\n}") orelse return error.UnboundedRequestedBody;
    try testing.expect(std.mem.indexOf(u8, llvm[requested..][0 .. end + 2], "fadd <") != null);
}

const RequestMarker = struct {
    line_start: bool = true,
    metadata: bool = false,
    matched: usize = 0,
    found: bool = false,
    const marker = " = !{!\"llvm.loop.vectorize.enable\", i1 true}";

    fn feed(self: *@This(), chunk: []const u8) bool {
        if (self.found) return true;
        var at: usize = 0;
        while (at < chunk.len) {
            if (self.line_start) {
                self.metadata = chunk[at] == '!';
                self.line_start = false;
            }
            const end = std.mem.indexOfScalarPos(u8, chunk, at, '\n') orelse chunk.len;
            if (self.metadata) for (chunk[at..end]) |byte| {
                if (byte == marker[self.matched]) {
                    self.matched += 1;
                    if (self.matched == marker.len) {
                        self.found = true;
                        return true;
                    }
                } else self.matched = if (byte == marker[0]) 1 else 0;
            };
            if (end == chunk.len) break;
            self.line_start = true;
            self.metadata = false;
            self.matched = 0;
            at = end + 1;
        }
        return false;
    }
};

test "width-free request scanner retains metadata identity across every chunk boundary" {
    const text = "; comment\n!7 = !{!\"llvm.loop.vectorize.enable\", i1 true}\n";
    for (0..text.len + 1) |split| {
        var scanner: RequestMarker = .{};
        const a = scanner.feed(text[0..split]);
        const b = scanner.feed(text[split..]);
        try testing.expect(a or b);
    }
    var nonmetadata: RequestMarker = .{};
    try testing.expect(!nonmetadata.feed("; !7 = !{!\"llvm.loop.vectorize.enable\", i1 true}\n"));
    try testing.expect(!nonmetadata.feed("!7 = !{!\"llvm.loop.vectorize.enable\", i1 false}\n"));
}

test "source loop preparation follows serialized artifact provenance" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const gpa = testing.allocator;
    const io = testing.io;
    const path = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(path);
    const file = try std.fs.path.join(gpa, &.{ path, "module.mlir" });
    defer gpa.free(file);
    const cases = [_]struct { text: []const u8, expected: ?Preparation }{
        .{ .text = Preparation.source_header ++ "\n}\n", .expected = .source_loops },
        .{ .text = Preparation.source_header, .expected = .source_loops },
        .{ .text = "// no module\n", .expected = .recipe_only },
        .{ .text = "// source prefix\n!alias = !llvm.struct<(i64)>\n" ++ Preparation.source_header ++ "\n}\n", .expected = .source_loops },
        .{ .text = "// " ++ Preparation.source_header ++ "\nmodule {\n}\n", .expected = .recipe_only },
        .{ .text = "module attributes {linea.cpu_pipeline = \"future-unsupported\"} {\n}\n", .expected = null },
    };
    for (cases) |case| {
        try tmp.dir.writeFile(io, .{ .sub_path = "module.mlir", .data = case.text });
        if (case.expected) |expected| {
            try testing.expectEqual(expected, try readPreparation(io, file));
        } else try testing.expectError(error.InvalidPreparationMetadata, readPreparation(io, file));
    }
}

test "source loop preparation streams long alias and comment lines before the module" {
    const gpa = testing.allocator;
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    defer gpa.free(root);
    const path = try std.fs.path.join(gpa, &.{ root, "long-prefix.mlir" });
    defer gpa.free(path);
    var text: std.Io.Writer.Allocating = .init(gpa);
    defer text.deinit();
    try text.writer.writeAll("!linea_static0 = !llvm.struct<packed(");
    for (0..8192) |i| try text.writer.writeAll(if (i == 0) "i8" else ",i8");
    try text.writer.writeAll(")>\n// ");
    for (0..8192) |_| try text.writer.writeAll("comment ");
    try text.writer.writeAll("\n");
    const prefix_length = text.written().len;
    for ([_]Preparation{ .recipe_only, .source_loops }) |expected| {
        text.writer.end = prefix_length;
        try expected.writeHeader(&text.writer);
        try text.writer.writeAll("}\n");
        try tmp.dir.writeFile(io, .{ .sub_path = "long-prefix.mlir", .data = text.written() });
        try testing.expectEqual(expected, try readPreparation(io, path));
    }
}

test "ordinary callsite policy follows artifact facts and speed optimization only" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    // A user directory must not enter comma-separated pass-option grammar.
    try tmp.dir.createDir(io, "ordinary, calls", .default_dir);
    const root = try tmp.dir.realPathFileAlloc(io, "ordinary, calls", gpa);
    const output = try std.fs.path.join(gpa, &.{ root, "policy" });
    const mid = try Intermediates.of(gpa, output);
    const program = Preparation.source_header ++ "\n" ++
        \\  func.func private @external_scalar(f32) -> f32
        \\  func.func @entry(%x: f32) -> f32 {
        \\    %first = func.call @external_scalar(%x) {linea.inline_optimized} : (f32) -> f32
        \\    %second = func.call @external_scalar(%first) : (f32) -> f32
        \\    return %second : f32
        \\  }
        \\}
    ;
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = program });
    for ([_][]const u8{ "0", "1", "2", "3", "s", "z" }) |level| {
        const native = try std.fmt.allocPrint(gpa, "{s}.{s}.ll", .{ output, level });
        if (try optimizedLlvm(gpa, io, mid, native, level)) |failure| {
            std.debug.print("ordinary call policy: {s}: {s}\n", .{ failure.tool.command(), failure.output });
            return error.OrdinaryCallPolicyFailed;
        }
        const llvm = try std.Io.Dir.cwd().readFileAlloc(io, native, gpa, .unlimited);
        // The external body cannot inline; inspect exact callsite policy.
        const forced = std.mem.indexOf(u8, llvm, "alwaysinline") != null;
        try testing.expectEqual(std.mem.eql(u8, level, "2") or std.mem.eql(u8, level, "3"), forced);
        try testing.expectEqual(@as(usize, 2), std.mem.count(u8, llvm, "call float @external_scalar("));
        if (forced) {
            const call = "call float @external_scalar(";
            const first = std.mem.indexOf(u8, llvm, call).?;
            const first_end = first + std.mem.indexOfScalar(u8, llvm[first..], '\n').?;
            const first_line = llvm[first..first_end];
            const attribute_at = std.mem.lastIndexOfScalar(u8, first_line, '#') orelse return error.MissingCallsiteAttributes;
            const group = std.mem.trim(u8, first_line[attribute_at..], " \r");
            const definition = try std.fmt.allocPrint(gpa, "attributes {s} = {{", .{group});
            const definition_at = std.mem.indexOf(u8, llvm, definition).?;
            const definition_end = definition_at + std.mem.indexOfScalar(u8, llvm[definition_at..], '\n').?;
            try testing.expect(std.mem.indexOf(u8, llvm[definition_at..definition_end], "alwaysinline") != null);
            const second = first_end + std.mem.indexOf(u8, llvm[first_end..], call).?;
            const second_end = second + std.mem.indexOfScalar(u8, llvm[second..], '\n').?;
            try testing.expect(std.mem.indexOf(u8, llvm[second..second_end], group) == null);
        }
    }
}

test "ordinary call policy preserves relative PATH tool identity" {
    if (std.process.Environ.Block != std.process.Environ.PosixBlock) return error.SkipZigTest;
    const gpa = testing.allocator;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(testing.io, ".", gpa);
    defer gpa.free(root);
    const cwd = try std.Io.Dir.cwd().realPathFileAlloc(testing.io, ".", gpa);
    defer gpa.free(cwd);
    const relative = try std.fs.path.relative(gpa, cwd, null, cwd, root);
    defer gpa.free(relative);
    try tmp.dir.writeFile(testing.io, .{ .sub_path = "mlir-opt", .flags = .{ .permissions = .executable_file }, .data = "#!/bin/sh\nprintf 'expected-parent-tool' >&2\nexit 23\n" });
    const path = try std.fmt.allocPrintSentinel(gpa, "PATH={s}", .{relative}, 0);
    defer gpa.free(path);
    const environment = [_:null]?[*:0]const u8{path};
    var threaded = std.Io.Threaded.init(gpa, .{ .environ = .{ .block = .{ .slice = &environment } } });
    defer threaded.deinit();
    const io = threaded.io();
    const output = try std.fs.path.join(gpa, &.{ root, "artifact" });
    defer gpa.free(output);
    const mid = try Intermediates.of(gpa, output);
    defer {
        gpa.free(mid.ir);
        gpa.free(mid.lowered);
        gpa.free(mid.assembly);
    }
    try tmp.dir.writeFile(io, .{ .sub_path = std.fs.path.basename(mid.ir), .data = "module {}\n" });
    const failure = (try lowerWithOrdinaryCallPolicy(gpa, io, mid)).?;
    defer gpa.free(failure.output);
    try testing.expect(!failure.missing);
    try testing.expectEqualStrings("expected-parent-tool", failure.output);
}

test "simd mask target packs full active loops before O0 and retains protected tails" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    const module = try @import("../mir/mask_test.zig").guardProgram(gpa, .f32, 129);
    var table: @import("../support/source.zig").FileTable = .{};
    _ = try table.add(gpa, .{ .path = "mask-packed.lin", .text = "mask packed proof" });
    var sink = @import("../diagnostics/sink.zig").Sink.init(gpa);
    var emitted: std.Io.Writer.Allocating = .init(gpa);
    try testing.expect(try @import("../backend/mlir.zig").emit(gpa, &emitted.writer, &module, &table, &sink, .{ .locations = false }));
    try testing.expect(std.mem.indexOf(u8, emitted.written(), "vector<") == null);
    emitted.writer.end -= 2;
    for ([_][]const u8{ "eq", "lt", "le", "select" }) |operation| {
        try emitted.writer.print("  func.func @test_{s}(%dst: !llvm.ptr, %a: !llvm.ptr, %b: !llvm.ptr, %mask: !llvm.ptr) {{\n    func.call @\"lin.guard_{s}\"(%dst, %a, %b, %mask) : (!llvm.ptr, !llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }}\n", .{ operation, operation });
    }
    try emitted.writer.writeAll("}\n");
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    const output = try std.fs.path.join(gpa, &.{ directory, "mask-packed" });
    const mid = try Intermediates.of(gpa, output);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = emitted.written() });
    const optimized = try std.fmt.allocPrint(gpa, "{s}.optimized.ll", .{output});
    if (try optimizedLlvm(gpa, io, mid, optimized, "0")) |failure| {
        std.debug.print("mask target LLVM: {s}: {s}\n", .{ failure.tool.command(), failure.output });
        return error.MaskTargetVectorizationFailed;
    }
    const native = @import("native_text.zig");
    const llvm = try std.Io.Dir.cwd().readFileAlloc(io, optimized, gpa, .unlimited);
    const llvm_index = try native.parse(gpa, llvm, .llvm);
    const eq = llvm_index.entities[llvm_index.find("lin.guard_eq") orelse return error.MissingPackedComparison];
    const select = llvm_index.entities[llvm_index.find("lin.guard_select") orelse return error.MissingPackedSelection];
    try testing.expect(eq.body and select.body);
    try testing.expect(std.mem.indexOf(u8, llvm[eq.start..eq.end], "fcmp oeq <") != null);
    try testing.expect(std.mem.indexOf(u8, llvm[select.start..select.end], "select <") != null);
    const assembly = try std.fmt.allocPrint(gpa, "{s}.s", .{output});
    if (try assemble(gpa, io, mid, assembly, "0")) |failure| {
        std.debug.print("mask target ASM: {s}: {s}\n", .{ failure.tool.command(), failure.output });
        return error.MaskTargetAssemblyFailed;
    }
    const asm_text = try std.Io.Dir.cwd().readFileAlloc(io, assembly, gpa, .unlimited);
    const asm_index = try native.parse(gpa, asm_text, .assembly);
    const eq_symbol = if (asm_index.darwin) "_lin.guard_eq" else "lin.guard_eq";
    const selected_eq = asm_index.entities[asm_index.find(eq_symbol) orelse return error.MissingNativePackedComparison];
    const body = asm_text[selected_eq.start..selected_eq.end];
    const target = switch (try describeTarget(gpa, io, mid.assembly, Tool.cc.command())) {
        .failure => return error.MissingMaskTargetDescription,
        .target => |target| target,
    };
    if (std.mem.startsWith(u8, target.triple, "aarch64") or std.mem.startsWith(u8, target.triple, "arm64")) {
        var has_packed = false;
        var lines = std.mem.splitScalar(u8, body, '\n');
        while (lines.next()) |line| {
            var words = std.mem.tokenizeAny(u8, line, " \t,");
            const opcode = words.next() orelse continue;
            const destination = words.next() orelse continue;
            if (std.mem.startsWith(u8, opcode, "fcmeq") and destination.len > 1 and
                (destination[0] == 'v' or destination[0] == 'p') and std.ascii.isDigit(destination[1])) has_packed = true;
        }
        try testing.expect(has_packed);
    } else if (std.mem.startsWith(u8, target.triple, "x86_64")) {
        try testing.expect(std.mem.indexOf(u8, body, "cmpeqps") != null);
    } else return error.UnsupportedMaskPackedQualificationTarget;
    const select_symbol = if (asm_index.darwin) "_lin.guard_select" else "lin.guard_select";
    const selected_select = asm_index.entities[asm_index.find(select_symbol) orelse return error.MissingNativePackedSelection];
    const select_body = asm_text[selected_select.start..selected_select.end];
    if (std.mem.startsWith(u8, target.triple, "aarch64") or std.mem.startsWith(u8, target.triple, "arm64")) {
        var has_selection = false;
        var lines = std.mem.splitScalar(u8, select_body, '\n');
        while (lines.next()) |line| {
            var words = std.mem.tokenizeAny(u8, line, " \t,");
            const opcode = words.next() orelse continue;
            const destination = words.next() orelse continue;
            const selection = for ([_][]const u8{ "bsl", "bit", "bif", "sel" }) |name| {
                if (std.mem.startsWith(u8, opcode, name) and (opcode.len == name.len or opcode[name.len] == '.')) break true;
            } else false;
            if (selection and destination.len > 1 and (destination[0] == 'v' or destination[0] == 'z') and std.ascii.isDigit(destination[1])) has_selection = true;
        }
        try testing.expect(has_selection);
    } else {
        try testing.expect(std.mem.indexOf(u8, select_body, "blendvps") != null or std.mem.indexOf(u8, select_body, "blendmps") != null or std.mem.indexOf(u8, select_body, "pblend") != null or std.mem.indexOf(u8, select_body, "andnps") != null or std.mem.indexOf(u8, select_body, "pandn") != null);
    }
    const c_path = try std.fmt.allocPrint(gpa, "{s}.c", .{output});
    const c = try std.fmt.allocPrint(gpa, "#define LANES 129\n#define WORD_BITS 32\n{s}", .{@embedFile("testdata/simd_mask_guard.c")});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = c_path, .data = c });
    for ([_][]const u8{ "0", "3" }) |opt| {
        if (try build(gpa, io, .{ .mid = mid, .out_path = output, .runtime_path = @import("runtime_test_options").checked_runtime, .opt = opt, .native = &.{c_path} })) |failure| {
            std.debug.print("mask packed O{s}: {s}: {s}\n", .{ opt, failure.tool.command(), failure.output });
            return error.MaskPackedBuildFailed;
        }
        const result = try std.process.run(gpa, io, .{ .argv = &.{output} });
        switch (result.term) {
            .exited => |code| try testing.expectEqual(@as(u8, 0), code),
            else => return error.MaskPackedNativeFailed,
        }
        try testing.expectEqual(@as(usize, 0), result.stdout.len);
        try testing.expectEqual(@as(usize, 0), result.stderr.len);
    }
}

test "slow: simd standalone arithmetic preserves guard tails snapshots and publication" {
    try slow_tests.skipUnlessRun();
    const io = testing.io;
    for ([_]@import("../sema/types.zig").TypeId{ .i8, .u8, .i16, .u16, .i32, .u32, .i64, .u64, .f32, .f64 }) |element| {
        for ([_]u32{ 1, 129 }) |lanes| {
            var arena = std.heap.ArenaAllocator.init(testing.allocator);
            defer arena.deinit();
            const a = arena.allocator();
            const mir = @import("../mir/mir.zig");
            const operations: []const mir.Inst.Simd.Operation = if (element.isFloat()) &.{ .add, .sub, .mul, .div } else &.{ .add, .sub, .mul, .div, .rem };
            var module: mir.Module = undefined;
            const functions = try a.alloc(mir.Mir, operations.len);
            const names = try a.alloc([]const u8, operations.len);
            for (operations, 0..) |op, index| {
                const fixture = try @import("../mir/mask_test.zig").make(a, .select, element, lanes);
                if (index == 0) module = fixture.module;
                const f = &fixture.module.functions[0];
                const start = f.insts.items(.data)[fixture.operation.index()].simd_mask;
                const operation: mir.Inst.Simd = .{ .operation = op, .destination = fixture.destination, .lhs = fixture.left, .rhs = fixture.right, .element = element, .lanes = lanes };
                @memcpy(@constCast(f.extra[start.index()..][0..mir.Inst.Simd.extra_len]), &operation.encode());
                f.insts.items(.tag)[fixture.operation.index()] = .simd_arithmetic;
                f.insts.items(.data)[fixture.operation.index()] = .{ .simd = start };
                functions[index] = f.*;
                names[index] = try std.fmt.allocPrint(a, "guard_{s}", .{@tagName(op)});
            }
            module.functions = functions;
            module.names = names;
            const external = try a.alloc(bool, operations.len);
            @memset(external, false);
            module.external = external;
            var table: @import("../support/source.zig").FileTable = .{};
            _ = try table.add(a, .{ .path = "integer-guard.lin", .text = "integer guard proof" });
            var sink = @import("../diagnostics/sink.zig").Sink.init(a);
            var emitted: std.Io.Writer.Allocating = .init(a);
            try testing.expect(try @import("../backend/mlir.zig").emit(a, &emitted.writer, &module, &table, &sink, .{ .locations = false }));
            try testing.expect(std.mem.endsWith(u8, emitted.written(), "}\n"));
            emitted.writer.end -= 2;
            for (operations) |op| {
                try emitted.writer.print("  func.func @test_{0s}(%dst: !llvm.ptr, %a: !llvm.ptr, %b: !llvm.ptr, %unused: !llvm.ptr) {{\n    func.call @\"lin.guard_{0s}\"(%dst, %a, %b, %unused) : (!llvm.ptr, !llvm.ptr, !llvm.ptr, !llvm.ptr) -> ()\n    func.return\n  }}\n", .{@tagName(op)});
            }
            try emitted.writer.writeAll("}\n");
            var tmp = testing.tmpDir(.{});
            defer tmp.cleanup();
            const directory = try tmp.dir.realPathFileAlloc(io, ".", a);
            const output = try std.fs.path.join(a, &.{ directory, "integer-guard" });
            const native = try std.fs.path.join(a, &.{ directory, "guard.c" });
            const mid = try Intermediates.of(a, output);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = emitted.written() });
            const bits = element.floatBits() orelse element.integerInfo().?.bits;
            const signed = if (element.integerInfo()) |info| info.signed else false;
            const c = try std.fmt.allocPrint(a, "#define LANES {d}\n#define WORD_BITS {d}\n#define SIGNED_WORD {d}\n#define FLOAT_WORD {d}\n{s}", .{ lanes, bits, @intFromBool(signed), @intFromBool(element.isFloat()), @embedFile("testdata/simd_arithmetic_guard.c") });
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = native, .data = c });
            if (element == .i32 and lanes == 129) {
                const optimized = try std.fmt.allocPrint(a, "{s}.optimized.ll", .{output});
                if (try optimizedLlvm(a, io, mid, optimized, "0")) |_| return error.IntegerPackedLlvmFailed;
                const native_text = @import("native_text.zig");
                const llvm = try std.Io.Dir.cwd().readFileAlloc(io, optimized, a, .unlimited);
                const llvm_index = try native_text.parse(a, llvm, .llvm);
                const assembly = try std.fmt.allocPrint(a, "{s}.s", .{output});
                if (try assemble(a, io, mid, assembly, "0")) |_| return error.IntegerPackedAssemblyFailed;
                const asm_text = try std.Io.Dir.cwd().readFileAlloc(io, assembly, a, .unlimited);
                const asm_index = try native_text.parse(a, asm_text, .assembly);
                const target = switch (try describeTarget(a, io, mid.assembly, Tool.cc.command())) {
                    .failure => return error.MissingIntegerTargetDescription,
                    .target => |target| target,
                };
                for ([_][]const u8{ "add", "sub", "mul" }) |op| {
                    const symbol = try std.fmt.allocPrint(a, "lin.guard_{s}", .{op});
                    const function = llvm_index.entities[llvm_index.find(symbol) orelse return error.MissingPackedIntegerFunction];
                    try testing.expect(function.body);
                    const needle = try std.fmt.allocPrint(a, " = {s} <", .{op});
                    var has_narrow_packed = false;
                    var llvm_lines = std.mem.splitScalar(u8, llvm[function.start..function.end], '\n');
                    while (llvm_lines.next()) |line| {
                        const at = std.mem.indexOf(u8, line, needle) orelse continue;
                        const shape = line[at + needle.len ..];
                        const count_end = std.mem.indexOfScalar(u8, shape, ' ') orelse continue;
                        const width = try std.fmt.parseInt(u32, shape[0..count_end], 10);
                        if (width > 1 and std.mem.startsWith(u8, shape[count_end..], " x i32>")) has_narrow_packed = true;
                    }
                    try testing.expect(has_narrow_packed);
                    const asm_symbol = if (asm_index.darwin) try std.fmt.allocPrint(a, "_{s}", .{symbol}) else symbol;
                    const actual = asm_index.entities[asm_index.find(asm_symbol) orelse return error.MissingNativePackedIntegerFunction];
                    const body = asm_text[actual.start..actual.end];
                    if (std.mem.startsWith(u8, target.triple, "aarch64") or std.mem.startsWith(u8, target.triple, "arm64")) {
                        var has_packed = false;
                        var lines = std.mem.splitScalar(u8, body, '\n');
                        while (lines.next()) |line| {
                            var words = std.mem.tokenizeAny(u8, line, " \t,");
                            const opcode = words.next() orelse continue;
                            const destination = words.next() orelse continue;
                            if (std.mem.startsWith(u8, opcode, op) and destination.len > 1 and
                                (destination[0] == 'v' or destination[0] == 'z') and std.ascii.isDigit(destination[1]) and
                                ((std.mem.indexOfScalar(u8, opcode, '.') != null and std.mem.endsWith(u8, opcode, "s")) or
                                    std.mem.endsWith(u8, destination, "s"))) has_packed = true;
                        }
                        try testing.expect(has_packed);
                    } else if (std.mem.startsWith(u8, target.triple, "x86_64")) {
                        const opcode = if (std.mem.eql(u8, op, "add")) "paddd" else if (std.mem.eql(u8, op, "sub")) "psubd" else "pmul";
                        try testing.expect(std.mem.indexOf(u8, body, opcode) != null);
                    } else return error.UnsupportedIntegerPackedQualificationTarget;
                }
            }
            for ([_][]const u8{ "0", "3" }) |opt| {
                if (try build(a, io, .{ .mid = mid, .out_path = output, .runtime_path = @import("runtime_test_options").checked_runtime, .opt = opt, .native = &.{native} })) |failure| {
                    std.debug.print("integer guard {s}x{d} O{s}: {s}: {s}\n", .{ @tagName(element), lanes, opt, failure.tool.command(), failure.output });
                    return error.IntegerGuardBuildFailed;
                }
                const result = try std.process.run(a, io, .{ .argv = &.{output} });
                switch (result.term) {
                    .exited => |code| {
                        if (code != 0) std.debug.print("integer guard {s}x{d} O{s}: status{d}: {s}\n", .{ @tagName(element), lanes, opt, code, result.stderr });
                        try testing.expectEqual(@as(u8, 0), code);
                    },
                    else => return error.IntegerGuardExecutionFailed,
                }
                try testing.expectEqual(@as(usize, 0), result.stdout.len);
                try testing.expectEqual(@as(usize, 0), result.stderr.len);
            }
        }
    }
}
test "explicit vector qualification disables earlier requested loop preparation" {
    if (builtin.cpu.arch != .aarch64 and builtin.cpu.arch != .x86_64) return error.UnsupportedNativeQualificationTarget;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", gpa);
    const output = try std.fs.path.join(gpa, &.{ directory, "no-vectorizers.o" });
    const mid = try Intermediates.of(gpa, output);
    const text =
        \\module {
        \\  func.func @explicit_packet(%out: !llvm.ptr, %input: !llvm.ptr) {
        \\    %value = llvm.load %input {alignment = 4 : i64} : !llvm.ptr -> vector<4xf32>
        \\    %answer = arith.addf %value, %value : vector<4xf32>
        \\    llvm.store %answer, %out {alignment = 4 : i64} : vector<4xf32>, !llvm.ptr
        \\    func.return
        \\  }
        \\  func.func @marked_scalar(%out: !llvm.ptr, %input: !llvm.ptr) {
        \\    %zero = arith.constant 0 : index
        \\    %limit = arith.constant 64 : index
        \\    %one = arith.constant 1 : index
        \\    scf.for %i = %zero to %limit step %one {
        \\      %index = arith.index_cast %i : index to i64
        \\      %src = llvm.getelementptr %input[%index] : (!llvm.ptr, i64) -> !llvm.ptr, f32
        \\      %value = llvm.load %src {alignment = 4 : i64} : !llvm.ptr -> f32
        \\      %answer = arith.addf %value, %value : f32
        \\      %dst = llvm.getelementptr %out[%index] : (!llvm.ptr, i64) -> !llvm.ptr, f32
        \\      llvm.store %answer, %dst {alignment = 4 : i64} : f32, !llvm.ptr
        \\      scf.yield
        \\    } {loop_annotation = #llvm.loop_annotation<vectorize = <disable = false>>}
        \\    func.return
        \\  }
        \\}
    ;
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = mid.ir, .data = text });
    if (try verifyEmitted(gpa, io, mid.ir)) |failure| {
        std.debug.print("no-vectorizers control MLIR: {s}\n", .{failure.output});
        return error.InvalidQualificationControl;
    }
    for ([_][]const u8{ "0", "3" }) |opt| {
        if (try buildWithoutAutomaticVectorizers(gpa, io, .{ .mid = mid, .out_path = output, .artifact = .object, .runtime_path = null, .opt = opt })) |failure| {
            std.debug.print("no-vectorizers O{s}: {s}\n", .{ opt, failure.output });
            return error.NoVectorizerControlBuildFailed;
        }
        const llvm = try std.Io.Dir.cwd().readFileAlloc(io, mid.assembly, gpa, .unlimited);
        // A live force marker makes this a test of the earlier preparation
        // boundary, not an accidental success because no loop requested it.
        try testing.expect(try hasRequestedVectorization(io, mid.assembly));
        const packet_at = std.mem.indexOf(u8, llvm, "@explicit_packet(") orelse return error.MissingExplicitPacket;
        const packet_end = std.mem.indexOf(u8, llvm[packet_at..], "\n}") orelse return error.UnboundedExplicitPacket;
        try testing.expect(std.mem.indexOf(u8, llvm[packet_at..][0..packet_end], "fadd <4 x float>") != null);
        const scalar_at = std.mem.indexOf(u8, llvm, "@marked_scalar(") orelse return error.MissingScalarControl;
        const scalar_end = std.mem.indexOf(u8, llvm[scalar_at..], "\n}") orelse return error.UnboundedScalarControl;
        try testing.expect(std.mem.indexOf(u8, llvm[scalar_at..][0..scalar_end], "fadd float") != null);
        try testing.expect(std.mem.indexOf(u8, llvm[scalar_at..][0..scalar_end], "fadd <") == null);
    }
    // Positive control: the unchanged production path still consumes that
    // same request before -O0. Disabling it for qualification must be local.
    if (try build(gpa, io, .{ .mid = mid, .out_path = output, .artifact = .object, .runtime_path = null, .opt = "0" })) |failure| {
        std.debug.print("production request control: {s}\n", .{failure.output});
        return error.ProductionVectorizerControlBuildFailed;
    }
    const llvm = try std.Io.Dir.cwd().readFileAlloc(io, mid.assembly, gpa, .unlimited);
    const at = std.mem.indexOf(u8, llvm, "@marked_scalar(") orelse return error.MissingScalarControl;
    const end = std.mem.indexOf(u8, llvm[at..], "\n}") orelse return error.UnboundedScalarControl;
    try testing.expect(std.mem.indexOf(u8, llvm[at..][0..end], "fadd <") != null);
}
