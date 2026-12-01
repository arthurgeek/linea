//! Capture an existing benchmark unchanged, with explicit artifact provenance.
const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const Value = std.json.Value;
const cwd = Io.Dir.cwd;

fn field(value: Value, key: []const u8) !Value {
    if (value != .object) return error.InvalidManifest;
    return value.object.get(key) orelse error.InvalidManifest;
}
fn string(value: Value) ![]const u8 {
    if (value != .string or value.string.len == 0 or std.mem.indexOfScalar(u8, value.string, 0) != null) return error.InvalidManifest;
    return value.string;
}
fn strings(value: Value, nonempty: bool) !void {
    if (value != .array or (nonempty and value.array.items.len == 0)) return error.InvalidManifest;
    for (value.array.items) |item| _ = try string(item);
}
fn facts(value: Value) !void {
    if (value != .object or value.object.count() == 0) return error.InvalidManifest;
}

pub fn validate(manifest: Value) !void {
    const version = try field(manifest, "version");
    if (version != .integer or version.integer != 1) return error.InvalidManifest;
    for ([_][]const u8{ "executable", "compiler", "runtime", "cwd", "conditions" }) |key| _ = try string(try field(manifest, key));
    for ([_][]const u8{ "sources", "build_argv" }) |key| try strings(try field(manifest, key), true);
    const shaders = try field(manifest, "shaders");
    try strings(shaders, false);
    try facts(try field(manifest, "machine"));
    const device = try field(manifest, "device");
    try facts(device);
    const kind = try string(try field(device, "kind"));
    _ = try string(try field(device, "description"));
    if (std.mem.eql(u8, kind, "gpu")) {
        const driver = try field(device, "driver");
        switch (driver) {
            .string => _ = try string(driver),
            .object => try facts(driver),
            else => return error.InvalidManifest,
        }
        if (shaders.array.items.len == 0) return error.InvalidManifest;
        _ = try string(try field(device, "icd"));
    } else if (!std.mem.eql(u8, kind, "cpu")) return error.InvalidManifest;
    const tools = try field(manifest, "tools");
    if (tools != .array or tools.array.items.len == 0) return error.InvalidManifest;
    for (tools.array.items) |tool| {
        _ = try string(try field(tool, "path"));
        try strings(try field(tool, "version_argv"), true);
    }
}

fn put(gpa: Allocator, value: *Value, key: []const u8, item: Value) !void {
    try value.object.put(gpa, key, item);
}
fn obj(gpa: Allocator) Value {
    _ = gpa;
    return .{ .object = .empty };
}
fn text(bytes: []const u8) Value {
    return .{ .string = bytes };
}
fn list(gpa: Allocator) Value {
    return .{ .array = std.array_list.Managed(Value).init(gpa) };
}
fn argvValue(gpa: Allocator, argv: []const []const u8) !Value {
    var value = list(gpa);
    for (argv) |arg| try value.array.append(text(arg));
    return value;
}
fn digest(gpa: Allocator, io: Io, path: []const u8) ![]const u8 {
    const file = try cwd().openFile(io, path, .{});
    defer file.close(io);
    if ((try file.stat(io)).kind != .file) return error.NotAFile;
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    var bytes: [64 * 1024]u8 = undefined;
    var offset: u64 = 0;
    while (true) {
        const n = try file.readPositional(io, &.{&bytes}, offset);
        if (n == 0) break;
        hash.update(bytes[0..n]);
        offset += n;
    }
    const result = hash.finalResult();
    return std.fmt.allocPrint(gpa, "{x}", .{&result});
}
fn resolve(gpa: Allocator, io: Io, base: []const u8, name: []const u8) ![]const u8 {
    const path = try std.fs.path.resolve(gpa, &.{ base, name });
    return cwd().realPathFileAlloc(io, path, gpa);
}
fn artifact(gpa: Allocator, io: Io, inputs: *Value, base: []const u8, name: []const u8) ![]const u8 {
    const path = try resolve(gpa, io, base, name);
    try put(gpa, inputs, path, text(try digest(gpa, io, path)));
    return path;
}
fn exitCode(term: std.process.Child.Term) i64 {
    return switch (term) {
        .exited => |n| n,
        .signal, .stopped => |signal| -@as(i64, @intFromEnum(signal)),
        .unknown => 127,
    };
}
fn publicExit(code: i64) u8 {
    return @intCast(@min(@as(i64, 255), if (code < 0) 128 - code else code));
}
fn utc(gpa: Allocator, io: Io) ![]const u8 {
    const stamp = Io.Clock.real.now(io);
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(stamp.toSeconds()) };
    const day = epoch.getEpochDay().calculateYearDay();
    const date = day.calculateMonthDay();
    const time = epoch.getDaySeconds();
    return std.fmt.allocPrint(gpa, "{d:0>4}-{d:0>2}-{d:0>2}T{d:0>2}:{d:0>2}:{d:0>2}Z", .{ day.year, @intFromEnum(date.month), @as(u8, date.day_index) + 1, time.getHoursIntoDay(), time.getMinutesIntoHour(), time.getSecondsIntoMinute() });
}
fn atomicRecord(gpa: Allocator, io: Io, dir: Io.Dir, record: Value) !void {
    const bytes = try std.json.Stringify.valueAlloc(gpa, record, .{ .whitespace = .indent_2 });
    const file = try dir.createFile(io, "provenance.json.tmp", .{ .exclusive = true });
    defer file.close(io);
    errdefer dir.deleteFile(io, "provenance.json.tmp") catch {};
    var buffer: [4096]u8 = undefined;
    var writer = file.writer(io, &buffer);
    try writer.interface.writeAll(bytes);
    try writer.interface.writeByte('\n');
    try writer.flush();
    try file.sync(io);
    try dir.rename("provenance.json.tmp", dir, "provenance.json", io);
}
fn lossyText(gpa: Allocator, bytes: []const u8) !Value {
    var output = std.array_list.Managed(u8).init(gpa);
    var i: usize = 0;
    while (i < bytes.len) {
        const n = std.unicode.utf8ByteSequenceLength(bytes[i]) catch 0;
        const valid = n != 0 and n <= bytes.len - i and std.unicode.utf8ValidateSlice(bytes[i..][0..n]);
        if (valid) {
            try output.appendSlice(bytes[i..][0..n]);
            i += n;
        } else {
            try output.appendSlice("\xef\xbf\xbd");
            i += 1;
        }
    }
    return text(try output.toOwnedSlice());
}

fn probe(gpa: Allocator, io: Io, argv: []const []const u8, directory: []const u8) !Value {
    const result = try std.process.run(gpa, io, .{ .argv = argv, .cwd = .{ .path = directory } });
    var value = obj(gpa);
    try put(gpa, &value, "argv", try argvValue(gpa, argv));
    try put(gpa, &value, "exit", .{ .integer = exitCode(result.term) });
    // JSON strings replace malformed UTF-8; measured streams remain raw files.
    try put(gpa, &value, "stdout", try lossyText(gpa, result.stdout));
    try put(gpa, &value, "stderr", try lossyText(gpa, result.stderr));
    return value;
}

/// Owns all temporary discovery/provenance storage for one run. Measured output
/// goes directly to files, so capture memory does not scale with child output.
pub fn capture(parent: Allocator, io: Io, manifest_path: []const u8, output: []const u8, arguments: []const []const u8, environment: ?*const std.process.Environ.Map) !u8 {
    var arena = std.heap.ArenaAllocator.init(parent);
    defer arena.deinit();
    const gpa = arena.allocator();
    const raw = try cwd().readFileAlloc(io, manifest_path, gpa, .unlimited);
    const manifest = try std.json.parseFromSliceLeaky(Value, gpa, raw, .{});
    try validate(manifest);
    const manifest_absolute = try cwd().realPathFileAlloc(io, manifest_path, gpa);
    const base = std.fs.path.dirname(manifest_absolute).?;
    var inputs = obj(gpa);
    var paths = obj(gpa);
    for ([_][]const u8{ "executable", "compiler", "runtime" }) |key| try put(gpa, &paths, key, text(try artifact(gpa, io, &inputs, base, try string(try field(manifest, key)))));
    for ([_][]const u8{ "sources", "shaders" }) |key| {
        var entries = list(gpa);
        for ((try field(manifest, key)).array.items) |entry| try entries.array.append(text(try artifact(gpa, io, &inputs, base, try string(entry))));
        try put(gpa, &paths, key, entries);
    }
    const directory = try resolve(gpa, io, base, try string(try field(manifest, "cwd")));
    const opened = try cwd().openDir(io, directory, .{});
    opened.close(io);
    const device = try field(manifest, "device");
    if (std.mem.eql(u8, try string(try field(device, "kind")), "gpu")) try put(gpa, &paths, "icd", text(try artifact(gpa, io, &inputs, base, try string(try field(device, "icd")))));
    var versions = list(gpa);
    // Resolve every tool before any probe, then use only explicit path argv.
    var tool_argv = std.array_list.Managed([]const []const u8).init(gpa);
    for ((try field(manifest, "tools")).array.items) |tool| {
        var args = std.array_list.Managed([]const u8).init(gpa);
        try args.append(try artifact(gpa, io, &inputs, base, try string(try field(tool, "path"))));
        for ((try field(tool, "version_argv")).array.items) |arg| try args.append(try string(arg));
        try tool_argv.append(try args.toOwnedSlice());
    }
    try put(gpa, &inputs, manifest_absolute, text(try digest(gpa, io, manifest_absolute)));
    const self = try std.process.executablePathAlloc(io, gpa);
    try put(gpa, &inputs, self, text(try digest(gpa, io, self)));
    for (tool_argv.items) |args| {
        const version = try probe(gpa, io, args, directory);
        if ((try field(version, "exit")).integer != 0) return error.ToolVersionFailed;
        try versions.array.append(version);
    }
    var git = obj(gpa);
    const commands = [_][]const []const u8{ &.{ "git", "rev-parse", "HEAD" }, &.{ "git", "rev-parse", "HEAD^{tree}" }, &.{ "git", "status", "--porcelain=v1", "--untracked-files=all" } };
    for ([_][]const u8{ "head", "tree", "status" }, commands) |key, args| {
        const answer = probe(gpa, io, args, directory) catch |err| blk: {
            var failed = obj(gpa);
            try put(gpa, &failed, "error", text(@errorName(err)));
            break :blk failed;
        };
        try put(gpa, &git, key, answer);
    }
    var host = obj(gpa);
    try put(gpa, &host, "os", text(@tagName(builtin.os.tag)));
    try put(gpa, &host, "architecture", text(@tagName(builtin.cpu.arch)));
    try put(gpa, &host, "uname", probe(gpa, io, &.{ "uname", "-a" }, directory) catch .null);
    var selected_env = obj(gpa);
    if (environment) |env| for ([_][]const u8{ "LINEA_RUNTIME", "VK_DRIVER_FILES", "VK_ICD_FILENAMES", "SDKROOT", "CC", "CXX", "AR", "CFLAGS", "CXXFLAGS", "LDFLAGS" }) |key| {
        if (env.get(key)) |value| try put(gpa, &selected_env, key, text(value));
    };
    var args = std.array_list.Managed([]const u8).init(gpa);
    try args.append((try field(paths, "executable")).string);
    try args.appendSlice(arguments);
    try cwd().createDirPath(io, std.fs.path.dirname(output) orelse ".");
    try cwd().createDir(io, output, .default_dir);
    const out = try cwd().openDir(io, output, .{});
    defer out.close(io);
    try out.writeFile(io, .{ .sub_path = "manifest.json", .data = raw });
    var record = obj(gpa);
    try put(gpa, &record, "version", .{ .integer = 1 });
    try put(gpa, &record, "state", text("running"));
    try put(gpa, &record, "manifest", manifest);
    var manifest_hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &manifest_hash, .{});
    try put(gpa, &record, "manifest_sha256", text(try std.fmt.allocPrint(gpa, "{x}", .{&manifest_hash})));
    try put(gpa, &record, "resolved_paths", paths);
    try put(gpa, &record, "inputs_before", inputs);
    try put(gpa, &record, "argv", try argvValue(gpa, args.items));
    try put(gpa, &record, "cwd", text(directory));
    try put(gpa, &record, "tools", versions);
    try put(gpa, &record, "git", git);
    try put(gpa, &record, "host", host);
    try put(gpa, &record, "environment", selected_env);
    try put(gpa, &record, "started_utc", text(try utc(gpa, io)));
    try atomicRecord(gpa, io, out, record);
    const stdout = try out.createFile(io, "stdout", .{});
    defer stdout.close(io);
    const stderr = try out.createFile(io, "stderr", .{});
    defer stderr.close(io);
    const start = Io.Clock.awake.now(io);
    const code: i64 = run: {
        var child = std.process.spawn(io, .{ .argv = args.items, .cwd = .{ .path = directory }, .stdout = .{ .file = stdout }, .stderr = .{ .file = stderr } }) catch |err| {
            try put(gpa, &record, "launch_error", text(@errorName(err)));
            break :run 127;
        };
        defer child.kill(io);
        break :run exitCode(try child.wait(io));
    };
    try put(gpa, &record, "elapsed_ns", .{ .integer = @intCast(start.durationTo(Io.Clock.awake.now(io)).toNanoseconds()) });
    try put(gpa, &record, "finished_utc", text(try utc(gpa, io)));
    try put(gpa, &record, "child_exit", .{ .integer = code });
    var after = obj(gpa);
    var changed = list(gpa);
    var iterator = inputs.object.iterator();
    while (iterator.next()) |entry| {
        const sum = digest(gpa, io, entry.key_ptr.*) catch null;
        try put(gpa, &after, entry.key_ptr.*, if (sum) |value| text(value) else .null);
        if (sum == null or !std.mem.eql(u8, sum.?, entry.value_ptr.string)) try changed.array.append(text(entry.key_ptr.*));
    }
    try put(gpa, &record, "inputs_after", after);
    try put(gpa, &record, "changed_inputs", changed);
    try put(gpa, &record, "inputs_unchanged", .{ .bool = changed.array.items.len == 0 });
    var outputs = obj(gpa);
    for ([_][]const u8{ "stdout", "stderr" }) |name| {
        var result = obj(gpa);
        try put(gpa, &result, "path", text(name));
        try put(gpa, &result, "bytes", .{ .integer = @intCast((try out.statFile(io, name, .{})).size) });
        const path = try std.fs.path.join(gpa, &.{ output, name });
        try put(gpa, &result, "sha256", text(try digest(gpa, io, path)));
        try put(gpa, &outputs, name, result);
    }
    try put(gpa, &record, "outputs", outputs);
    try put(gpa, &record, "state", text("complete"));
    try atomicRecord(gpa, io, out, record);
    return if (code != 0) publicExit(code) else if (changed.array.items.len == 0) 0 else 2;
}

pub fn main(init: std.process.Init) !u8 {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    var manifest: ?[]const u8 = null;
    var output: ?[]const u8 = null;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--")) {
            i += 1;
            break;
        }
        const slot = if (std.mem.eql(u8, args[i], "--manifest")) &manifest else if (std.mem.eql(u8, args[i], "--output")) &output else break;
        if (slot.* != null or i + 1 >= args.len) return usage();
        i += 1;
        slot.* = args[i];
    }
    return capture(init.gpa, init.io, manifest orelse return usage(), output orelse return usage(), args[i..], init.environ_map) catch |err| {
        std.debug.print("benchmark capture: {t}\n", .{err});
        return 2;
    };
}
fn usage() u8 {
    std.debug.print("usage: capture --manifest BUILD.json --output NEW_DIRECTORY -- [arguments...]\n", .{});
    return 2;
}
test "capture refuses missing manifest facts before launching a child" {
    const parsed = try std.json.parseFromSlice(Value, std.testing.allocator, "{\"version\":1}", .{});
    defer parsed.deinit();
    try std.testing.expectError(error.InvalidManifest, validate(parsed.value));
}

test "capture refuses GPU manifests without driver shader and ICD identities" {
    const parsed = try std.json.parseFromSlice(Value, std.testing.allocator,
        \\{"version":1,"executable":"/bin/sh","compiler":"/bin/sh","runtime":"runtime.a","sources":["source.lin"],"shaders":[],"build_argv":["cc"],"cwd":".","machine":{"description":"fixture"},"device":{"kind":"gpu","description":"fixture"},"tools":[{"path":"/bin/sh","version_argv":["--version"]}],"conditions":"test"}
    , .{});
    defer parsed.deinit();
    try std.testing.expectError(error.InvalidManifest, validate(parsed.value));
}

const fixture_manifest =
    \\{"version":1,"executable":"/bin/sh","compiler":"/bin/sh","runtime":"runtime.a","sources":["source.lin"],"shaders":[],"build_argv":["cc","source.lin","-o","original"],"cwd":".","machine":{"description":"native fixture"},"device":{"kind":"cpu","description":"fixture CPU"},"tools":[{"path":"/usr/bin/true","version_argv":["--version"]}],"conditions":"test only; no timing claim"}
;
const Fixture = struct {
    gpa: Allocator,
    root: []const u8,
    dir: Io.Dir,
    manifest: Value,

    fn init(gpa: Allocator, dir: Io.Dir) !Fixture {
        var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
        const n = try dir.realPath(std.testing.io, &path_buffer);
        try dir.writeFile(std.testing.io, .{ .sub_path = "source.lin", .data = "fixture source\n" });
        try dir.writeFile(std.testing.io, .{ .sub_path = "runtime.a", .data = "archive fixture" });
        return .{ .gpa = gpa, .root = try gpa.dupe(u8, path_buffer[0..n]), .dir = dir, .manifest = try std.json.parseFromSliceLeaky(Value, gpa, fixture_manifest, .{}) };
    }
    fn path(self: Fixture, name: []const u8) ![]const u8 {
        return std.fs.path.join(self.gpa, &.{ self.root, name });
    }
    fn run(self: Fixture, arguments: []const []const u8) !u8 {
        const raw = try std.json.Stringify.valueAlloc(self.gpa, self.manifest, .{});
        try self.dir.writeFile(std.testing.io, .{ .sub_path = "input.json", .data = raw });
        return capture(self.gpa, std.testing.io, try self.path("input.json"), try self.path("run"), arguments, null);
    }
    fn read(self: Fixture, name: []const u8) ![]const u8 {
        return self.dir.readFileAlloc(std.testing.io, name, self.gpa, .unlimited);
    }
    fn record(self: Fixture) !Value {
        return std.json.parseFromSliceLeaky(Value, self.gpa, try self.read("run/provenance.json"), .{});
    }
    fn noChild(self: Fixture) !void {
        try std.testing.expectError(error.FileNotFound, self.dir.statFile(std.testing.io, "ran", .{}));
        try std.testing.expectError(error.FileNotFound, self.dir.openDir(std.testing.io, "run", .{}));
    }
};

test "capture keeps literal argv binary streams and atomically published running and complete records" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const f = try Fixture.init(arena.allocator(), tmp.dir);
    const argument = "$(touch injected); with spaces";
    // This fixture deliberately chooses a shell as its executable; the capture
    // utility itself never inserts a shell or joins the supplied argument vector.
    const args = &.{ "-c", "grep '\"state\": \"running\"' run/provenance.json >/dev/null || exit 91; printf '%s' \"$1\"; printf '\\377\\000'; printf '\\376\\000' >&2", "fixture", argument };
    try std.testing.expectEqual(@as(u8, 0), try f.run(args));
    const stdout = try f.read("run/stdout");
    try std.testing.expectEqualSlices(u8, argument ++ "\xff\x00", stdout);
    try std.testing.expectEqualSlices(u8, "\xfe\x00", try f.read("run/stderr"));
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(std.testing.io, "injected", .{}));
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(std.testing.io, "run/provenance.json.tmp", .{}));
    const record = try f.record();
    try std.testing.expectEqualStrings("complete", (try field(record, "state")).string);
    try std.testing.expect((try field(record, "inputs_unchanged")).bool);
    const argv = (try field(record, "argv")).array.items;
    try std.testing.expectEqualStrings(argument, argv[argv.len - 1].string);
    try std.testing.expectEqualDeep(try field(f.manifest, "build_argv"), try field(try field(record, "manifest"), "build_argv"));
    for ([_][]const u8{ "stdout", "stderr" }) |name| {
        const path = try f.path(try std.fs.path.join(f.gpa, &.{ "run", name }));
        try std.testing.expectEqualStrings(try digest(f.gpa, std.testing.io, path), (try field(try field(try field(record, "outputs"), name), "sha256")).string);
    }
}

test "capture preserves a failed child exit and output" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const f = try Fixture.init(arena.allocator(), tmp.dir);
    try std.testing.expectEqual(@as(u8, 7), try f.run(&.{ "-c", "printf 'failure output\\n'; exit 7" }));
    try std.testing.expectEqual(@as(i64, 7), (try field(try f.record(), "child_exit")).integer);
    try std.testing.expectEqualStrings("failure output\n", try f.read("run/stdout"));
}

test "capture invalidates changed and missing input artifacts" {
    for ([_][]const u8{ "printf changed > source.lin", "rm source.lin" }) |script| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        const f = try Fixture.init(arena.allocator(), tmp.dir);
        try std.testing.expectEqual(@as(u8, 2), try f.run(&.{ "-c", script }));
        const record = try f.record();
        try std.testing.expectEqual(@as(i64, 0), (try field(record, "child_exit")).integer);
        try std.testing.expect(!(try field(record, "inputs_unchanged")).bool);
        const changed = (try field(record, "changed_inputs")).array.items;
        try std.testing.expectEqual(@as(usize, 1), changed.len);
        try std.testing.expectEqualStrings(try f.path("source.lin"), changed[0].string);
    }
}

test "capture rejects missing artifacts malformed manifests and invalid tools before a child" {
    for (0..4) |case| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        var f = try Fixture.init(arena.allocator(), tmp.dir);
        switch (case) {
            0 => {
                _ = f.manifest.object.swapRemove("runtime");
                try std.testing.expectError(error.InvalidManifest, f.run(&.{ "-c", "touch ran" }));
            },
            1 => {
                try tmp.dir.deleteFile(std.testing.io, "runtime.a");
                try std.testing.expectError(error.FileNotFound, f.run(&.{ "-c", "touch ran" }));
            },
            2 => {
                try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "bad.json", .data = "{" });
                if (capture(f.gpa, std.testing.io, try f.path("bad.json"), try f.path("run"), &.{ "-c", "touch ran" }, null)) |_| return error.ExpectedInvalidJson else |_| {}
            },
            3 => {
                f.manifest.object.getPtr("tools").?.array.items[0].object.getPtr("path").?.* = text("/usr/bin/false");
                try std.testing.expectError(error.ToolVersionFailed, f.run(&.{ "-c", "touch ran" }));
            },
            else => unreachable,
        }
        try f.noChild();
    }
}

test "capture hashes GPU shader and ICD and refuses absent driver identities" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var f = try Fixture.init(arena.allocator(), tmp.dir);
    const device = f.manifest.object.getPtr("device").?;
    try device.object.put(f.gpa, "kind", text("gpu"));
    try std.testing.expectError(error.InvalidManifest, f.run(&.{ "-c", "touch ran" }));
    try f.noChild();
    try device.object.put(f.gpa, "driver", text("explicit fixture driver"));
    try device.object.put(f.gpa, "icd", text("icd.json"));
    try f.manifest.object.getPtr("shaders").?.array.append(text("shader.spv"));
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "icd.json", .data = "fixture ICD" });
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "shader.spv", .data = "fixture shader" });
    try std.testing.expectEqual(@as(u8, 0), try f.run(&.{ "-c", "exit 0" }));
    const inputs = try field(try f.record(), "inputs_before");
    try std.testing.expect(inputs.object.contains(try f.path("shader.spv")));
    try std.testing.expect(inputs.object.contains(try f.path("icd.json")));
}

test "capture records launch failure and never overwrites an existing output directory" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var f = try Fixture.init(arena.allocator(), tmp.dir);
    f.manifest.object.getPtr("executable").?.* = text("source.lin");
    try std.testing.expectEqual(@as(u8, 127), try f.run(&.{}));
    const record = try f.record();
    try std.testing.expectEqualStrings("complete", (try field(record, "state")).string);
    _ = try field(record, "launch_error");
    try std.testing.expectError(error.PathAlreadyExists, f.run(&.{}));
}

test "capture streaming digests match an independent SHA256 known answer" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "abc", .data = "abc" });
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const n = try tmp.dir.realPath(std.testing.io, &buffer);
    const path = try std.fs.path.join(std.testing.allocator, &.{ buffer[0..n], "abc" });
    defer std.testing.allocator.free(path);
    const sum = try digest(std.testing.allocator, std.testing.io, path);
    defer std.testing.allocator.free(sum);
    try std.testing.expectEqualStrings("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", sum);
}

test "capture version text replaces malformed UTF8 without changing measured raw streams" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var f = try Fixture.init(arena.allocator(), tmp.dir);
    const tool = &f.manifest.object.getPtr("tools").?.array.items[0];
    tool.object.getPtr("path").?.* = text("/bin/sh");
    const version = tool.object.getPtr("version_argv").?;
    version.* = list(f.gpa);
    try version.array.append(text("-c"));
    try version.array.append(text("printf '\\377\\000'"));
    try std.testing.expectEqual(@as(u8, 0), try f.run(&.{ "-c", "printf '\\376'" }));
    const record = try f.record();
    const tools = (try field(record, "tools")).array.items;
    try std.testing.expectEqualStrings("\xef\xbf\xbd\x00", (try field(tools[0], "stdout")).string);
    try std.testing.expectEqualSlices(u8, "\xfe", try f.read("run/stdout"));
}
