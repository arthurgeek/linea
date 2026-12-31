//! Bootstrap and verify the release compiler before running a checkout build.
const std = @import("std");
const builtin = @import("builtin");
const Bytes = []const u8;
const Dir = std.Io.Dir;
const File = std.Io.File;
const Sha256 = std.crypto.hash.sha2.Sha256;
const Digest = [64]u8;
const cwd = Dir.cwd();

const Inputs = struct {
    revision: Bytes,
    checkout: Digest,
    source_sha256: Digest,
    source_stamp: Digest,
};

const Receipt = struct {
    executable_sha256: ?Digest = null,
    source_sha256: ?Digest = null,
    source_stamp: ?Digest = null,
};

const Build = struct {
    revision: Bytes,
    checkout: Digest,
    source_sha256: Digest,
    optimize: Bytes,
    gpu: bool,
    tracy: bool,
    arch: Bytes,
    os: Bytes,
    runtime_abi: u32,
    numerics: Bytes,
    executable_sha256: Digest,
};

fn run(init: std.process.Init, argv: []const Bytes) !Bytes {
    const result = try std.process.run(init.arena.allocator(), init.io, .{ .argv = argv });
    if (result.stderr.len != 0) try File.stderr().writeStreamingAll(init.io, result.stderr);
    if (result.term != .exited or result.term.exited != 0) return error.CommandFailed;
    return result.stdout;
}

fn fileHash(io: std.Io, path: Bytes) ![32]u8 {
    const file = try cwd.openFile(io, path, .{ .follow_symlinks = false });
    defer file.close(io);
    var hash = Sha256.init(.{});
    var buffer: [65536]u8 = undefined;
    while (true) {
        const n = file.readStreaming(io, &.{&buffer}) catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        hash.update(buffer[0..n]);
    }
    return hash.finalResult();
}

fn regular(io: std.Io, path: Bytes) !Digest {
    if ((try cwd.statFile(io, path, .{ .follow_symlinks = false })).kind != .file) return error.ExpectedRegularFile;
    return std.fmt.bytesToHex(try fileHash(io, path), .lower);
}

fn checkoutDigest(init: std.process.Init) !Digest {
    const root = try cwd.realPathFileAlloc(init.io, ".", init.arena.allocator());
    var checkout: [32]u8 = undefined;
    Sha256.hash(root, &checkout, .{});
    return std.fmt.bytesToHex(checkout, .lower);
}

fn inputs(init: std.process.Init, cached: ?Receipt) !Inputs {
    const gpa = init.arena.allocator();
    const io = init.io;
    const listing = try run(init, &.{
        "git",       "ls-files",      "-z",                "--cached", "--others", "--exclude-standard",      "--",
        "build.zig", "build.zig.zon", "build",             "src",      "runtime",  "docs/linea-semantics.md", "tests/fuzz/corpus.zig",
        "flake.nix", "flake.lock",    "tools/target-plan",
    });
    var paths: std.StringHashMapUnmanaged(void) = .empty;
    var names = std.mem.tokenizeScalar(u8, listing, 0);
    while (names.next()) |path| try paths.put(gpa, path, {});
    // Embedded data includes ignored regular files. The compiler also names
    // specific source fixtures from the corpus in its build graph.
    var library = try cwd.openDir(io, "std", .{ .iterate = true, .follow_symlinks = false });
    defer library.close(io);
    var walker = try library.walk(gpa);
    defer walker.deinit();
    while (try walker.next(io)) |entry| {
        if (entry.kind == .sym_link) return error.SymlinkedSource;
        if (entry.kind != .file or std.mem.endsWith(u8, entry.path, ".md")) continue;
        try paths.put(gpa, try std.fs.path.join(gpa, &.{ "std", entry.path }), {});
    }
    const build = try cwd.readFileAlloc(io, "build.zig", gpa, .limited(1 << 22));
    var literals = std.mem.splitScalar(u8, build, '"');
    while (literals.next()) |path| {
        if (std.mem.startsWith(u8, path, "tests/") and std.mem.endsWith(u8, path, ".lin")) try paths.put(gpa, path, {});
    }
    const sorted = try gpa.alloc(Bytes, paths.count());
    var iterator = paths.keyIterator();
    for (sorted) |*path| path.* = iterator.next().?.*;
    std.mem.sort(Bytes, sorted, {}, struct {
        fn less(_: void, a: Bytes, b: Bytes) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    var stamp = Sha256.init(.{});
    for (sorted) |path| {
        stamp.update(path);
        stamp.update("\x00");
        const stat = cwd.statFile(io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
            error.FileNotFound => {
                stamp.update("-");
                continue;
            },
            else => return err,
        };
        if (stat.kind == .sym_link) return error.SymlinkedSource;
        if (stat.kind != .file) return error.InvalidSource;
        stamp.update("F");
        stamp.update(std.mem.asBytes(&stat.inode));
        stamp.update(std.mem.asBytes(&stat.size));
        stamp.update(std.mem.asBytes(&stat.mtime.nanoseconds));
        stamp.update(std.mem.asBytes(&stat.ctime.nanoseconds));
    }
    const source_stamp = std.fmt.bytesToHex(stamp.finalResult(), .lower);
    const checkout = try checkoutDigest(init);
    // Only ordinary launches may reuse the installed source digest. Recheck
    // membership and change times even when size and mtime have been restored.
    if (cached) |saved| {
        if (saved.source_stamp) |previous| {
            if (std.mem.eql(u8, &previous, &source_stamp)) {
                return .{ .revision = "", .checkout = checkout, .source_sha256 = saved.source_sha256 orelse return error.InvalidReceipt, .source_stamp = source_stamp };
            }
        }
    }

    var hash = Sha256.init(.{});
    for (sorted) |path| {
        hash.update(path);
        hash.update("\x00");
        const bytes = fileHash(io, path) catch |err| switch (err) {
            error.FileNotFound => {
                hash.update("-");
                continue;
            },
            else => return err,
        };
        hash.update("F");
        hash.update(&bytes);
    }
    return .{
        .revision = if (cached != null) "" else std.mem.trim(u8, try run(init, &.{ "git", "rev-parse", "--verify", "HEAD" }), "\r\n"),
        .checkout = checkout,
        .source_sha256 = std.fmt.bytesToHex(hash.finalResult(), .lower),
        .source_stamp = source_stamp,
    };
}

fn checkField(field: Bytes, actual: Bytes, expected: Bytes) !void {
    if (!std.mem.eql(u8, actual, expected)) {
        std.debug.print("compiler {s} differs from this checkout or build\n", .{field});
        return error.BuildMismatch;
    }
}

fn plannerHash(init: std.process.Init, bin: Bytes) !Digest {
    const gpa = init.arena.allocator();
    const name = "linea-target-plan";
    const installed = try std.fs.path.join(gpa, &.{ bin, name });
    const digest = try regular(init.io, installed);
    var dirs = std.mem.splitScalar(u8, init.environ_map.get("PATH") orelse return error.MissingPath, ':');
    while (dirs.next()) |dir| {
        const path = try std.fs.path.join(gpa, &.{ dir, name });
        cwd.access(init.io, path, .{ .execute = true }) catch continue;
        if (!std.mem.eql(u8, &digest, &std.fmt.bytesToHex(try fileHash(init.io, try cwd.realPathFileAlloc(init.io, path, gpa)), .lower))) {
            std.debug.print("target planner on PATH differs from the installed build\n", .{});
            return error.PlannerMismatch;
        }
        return digest;
    }
    return error.MissingPlanner;
}

fn verify(init: std.process.Init, compiler: Bytes, source: Inputs, launching: bool, gpu: bool, digest: Digest, stamp: Digest) !Bytes {
    const gpa = init.arena.allocator();
    const actual = try run(init, &.{ compiler, "--build-info", "--json" });
    const info = try std.json.parseFromSliceLeaky(Build, gpa, actual, .{});
    // A documentation-only commit can move HEAD without changing the build.
    // Qualification and installation additionally require the exact revision.
    if (!launching) try checkField("revision", info.revision, source.revision);
    try checkField("source_sha256", &info.source_sha256, &source.source_sha256);
    try checkField("checkout", &info.checkout, &source.checkout);
    try checkField("executable_sha256", &info.executable_sha256, &digest);
    try checkField("optimize", info.optimize, "ReleaseFast");
    try checkField("arch", info.arch, @tagName(builtin.cpu.arch));
    try checkField("os", info.os, @tagName(builtin.os.tag));
    try checkField("numerics", info.numerics, "accelerated");
    if (info.gpu != gpu or info.tracy or info.runtime_abi != 1) return error.BuildConfigurationMismatch;
    const bin = std.fs.path.dirname(compiler).?;
    const prefix = std.fs.path.dirname(bin).?;
    return std.json.Stringify.valueAlloc(gpa, .{
        .revision = info.revision,
        .checkout = info.checkout,
        .source_sha256 = info.source_sha256,
        .source_stamp = stamp,
        .optimize = info.optimize,
        .gpu = info.gpu,
        .tracy = info.tracy,
        .arch = info.arch,
        .os = info.os,
        .runtime_abi = info.runtime_abi,
        .numerics = info.numerics,
        .executable_sha256 = info.executable_sha256,
        .runtime_sha256 = .{
            .@"liblinea_rt.a" = try regular(init.io, try std.fs.path.join(gpa, &.{ prefix, "lib", "liblinea_rt.a" })),
            .@"liblinea_rt_checked.a" = try regular(init.io, try std.fs.path.join(gpa, &.{ prefix, "lib", "liblinea_rt_checked.a" })),
        },
        .target_plan_sha256 = try plannerHash(init, bin),
    }, .{});
}

fn execute(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const args = try init.minimal.args.toSlice(gpa);
    if (args.len < 4 or init.environ_map.get("LINEA_RUNTIME") != null) return error.InvalidEnvironment;
    const building = std.mem.eql(u8, args[1], "build");
    const launching = std.mem.eql(u8, args[1], "launch");
    if (!building and (args.len != 4 or (!launching and !std.mem.eql(u8, args[1], "verify")))) return error.InvalidCommand;
    const compiler = args[2];
    if (!std.fs.path.isAbsolute(compiler) or !std.mem.endsWith(u8, compiler, "/bin/linea")) return error.InvalidCompilerPath;
    const gpu = std.mem.eql(u8, args[3], "true");
    if (!gpu and !std.mem.eql(u8, args[3], "false")) return error.InvalidGpuSelection;
    const receipt = try std.mem.concat(gpa, u8, &.{ compiler, ".build.json" });
    var recorded: Bytes = "";
    var saved: Receipt = .{};
    if (!building) {
        if ((try cwd.statFile(init.io, receipt, .{ .follow_symlinks = false })).kind != .file) return error.InvalidReceipt;
        recorded = try cwd.readFileAlloc(init.io, receipt, gpa, .limited(16384));
        saved = try std.json.parseFromSliceLeaky(Receipt, gpa, recorded, .{ .ignore_unknown_fields = true });
        if (saved.executable_sha256 == null) return error.MissingCompilerDigest;
    }
    const source = try inputs(init, if (launching) saved else null);
    if (building) {
        const prefix = std.fs.path.dirname(std.fs.path.dirname(compiler).?).?;
        const command = [_]Bytes{
            "zig",                                                                      "build",                                                                        "-Drelease",                                                                 try std.mem.concat(gpa, u8, &.{ "-Dgpu=", args[3] }),
            try std.mem.concat(gpa, u8, &.{ "-Dcompiler-revision=", source.revision }), try std.mem.concat(gpa, u8, &.{ "-Dcompiler-source=", &source.source_sha256 }), try std.mem.concat(gpa, u8, &.{ "-Dcompiler-checkout=", &source.checkout }), "--prefix",
            prefix,
        };
        _ = try run(init, try std.mem.concat(gpa, Bytes, &.{ &command, args[4..] }));
        const now = try inputs(init, null);
        try checkField("revision", now.revision, source.revision);
        try checkField("checkout", &now.checkout, &source.checkout);
        try checkField("source_sha256", &now.source_sha256, &source.source_sha256);
    }
    const digest = try regular(init.io, compiler);
    try cwd.access(init.io, compiler, .{ .execute = true });
    if (!building) try checkField("digest", &digest, &saved.executable_sha256.?);
    const stamp = if (building) source.source_stamp else saved.source_stamp orelse return error.InvalidReceipt;
    const actual = try verify(init, compiler, source, launching, gpu, digest, stamp);
    if (building) {
        var file = try cwd.createFileAtomic(init.io, receipt, .{ .replace = true });
        defer file.deinit(init.io);
        try file.file.writeStreamingAll(init.io, actual);
        try file.replace(init.io);
    } else try checkField("build information", actual, recorded);
    try File.stdout().writeStreamingAll(init.io, actual);
    try File.stdout().writeStreamingAll(init.io, "\n");
}

pub fn main(init: std.process.Init) u8 {
    execute(init) catch |err| {
        std.debug.print("linea: {s}. Run linea-update in this development shell.\n", .{@errorName(err)});
        return 1;
    };
    return 0;
}
