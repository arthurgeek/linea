//! Review boundary for handwritten platform, numerical and device code.
//! See ADR 0482. Changes require an explicit inventory update and review.
const std = @import("std");
const testing = std.testing;
const Bytes = []const u8;
const Hash = std.crypto.hash.sha2.Sha256;
const Entry = struct { kind: Bytes, digest: Bytes };

fn classify(path: Bytes) ?Bytes {
    if (std.mem.eql(u8, path, "tools/target-plan/main.cpp")) return "tool";
    if (std.mem.eql(u8, path, "editor-support/tree-sitter-linea/src/scanner.c")) return "editor";
    if (std.mem.endsWith(u8, path, "/shim.c")) return "bridge";
    if (std.mem.eql(u8, path, "src/sema/intrinsics.zig") or
        std.mem.eql(u8, path, "src/support/runtime_symbols.zig")) return "authority";
    if (std.mem.eql(u8, path, "runtime/gpu.c") or std.mem.eql(u8, path, "runtime/gpu_metal.c"))
        return "mixed";
    if (std.mem.startsWith(u8, path, "runtime/tests/") or std.mem.endsWith(u8, path, "_test.c")) return null;
    const ext = std.fs.path.extension(path);
    if (std.mem.eql(u8, ext, ".metal") or std.mem.eql(u8, ext, ".mlir") or
        std.mem.startsWith(u8, path, "runtime/gpu_metal_")) return "device";
    if (std.mem.eql(u8, path, "runtime/math.c") or std.mem.eql(u8, path, "runtime/math_runtime.h") or
        std.mem.eql(u8, path, "runtime/float.zig")) return "numeric";
    for ([_]Bytes{ ".c", ".h", ".cpp", ".m", ".mm", ".s", ".S", ".inc", ".cu", ".cl", ".glsl", ".comp" }) |suffix| {
        if (std.mem.eql(u8, ext, suffix)) return "platform";
    }
    return null;
}

fn checkCompiler(path: Bytes, source: Bytes) !void {
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        const start = std.mem.indexOf(u8, line, "libraryDeclIn(") orelse continue;
        const call = line[start..];
        if (std.mem.indexOf(u8, call, "\"nn\"") == null and
            std.mem.indexOf(u8, call, "\"tensor\"") == null and
            std.mem.indexOf(u8, call, "\"gpu\"") == null) continue;
        const quote = std.mem.indexOfScalar(u8, call, ')') orelse return error.UnreviewedLibraryRecognition;
        const selection = call[0 .. quote + 1];
        const adapters = [_]Bytes{
            "libraryDeclIn(\"gpu\", \"submit_rows\")",
            "libraryDeclIn(\"gpu\", \"submit_vector_rows\")",
            "libraryDeclIn(\"gpu\", \"submit_view_rows\")",
            "libraryDeclIn(\"gpu\", \"_submit_uploaded_columns\")",
            "libraryDeclIn(\"gpu\", \"compile_map_reduce\")",
        };
        for (adapters) |adapter| {
            if (std.mem.eql(u8, selection, adapter)) break;
        } else {
            std.debug.print("{s} recognizes a new computational declaration: {s}\n", .{ path, line });
            return error.UnreviewedLibraryRecognition;
        }
    }
}

fn checkLibrary(path: Bytes, text: Bytes) !void {
    for ([_]Bytes{ "arm_neon", "immintrin", "emmintrin", "__aarch64__", "__x86_64__", "vfmaq_", "_mm_", "__asm__", "llvm.arm.", "llvm.aarch64.", "llvm.x86." }) |marker| {
        if (std.mem.indexOf(u8, text, marker) != null) {
            std.debug.print("{s} introduces target-specific code ({s}) in the library\n", .{ path, marker });
            return error.TargetSpecificLibrary;
        }
    }
}

test "native boundary requires explicit review of all handwritten sources and compiler privileges" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    const root = std.Io.Dir.cwd();
    const manifest = try root.readFileAlloc(io, "build/native-boundary.txt", gpa, .limited(1 << 20));
    var reviewed: std.StringHashMapUnmanaged(Entry) = .empty;
    var rows = std.mem.tokenizeScalar(u8, manifest, '\n');
    while (rows.next()) |row| {
        if (row[0] == '#') continue;
        var fields = std.mem.tokenizeScalar(u8, row, ' ');
        const kind = fields.next() orelse return error.InvalidEntry;
        const digest = fields.next() orelse return error.InvalidEntry;
        const path = fields.next() orelse return error.InvalidEntry;
        if (fields.next() != null or digest.len != 64 or reviewed.contains(path)) return error.InvalidEntry;
        try reviewed.put(gpa, path, .{ .kind = kind, .digest = digest });
    }

    for ([_]Bytes{ "runtime", "src", "std", "packages", "examples", "tools/target-plan", "editor-support/tree-sitter-linea/src" }) |tree| {
        var dir = try root.openDir(io, tree, .{ .iterate = true });
        defer dir.close(io);
        var walker = try dir.walk(gpa);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind == .directory) continue;
            const path = try std.fs.path.join(gpa, &.{ tree, entry.path });
            if (std.mem.eql(u8, tree, "tools/target-plan") and !std.mem.eql(u8, entry.path, "main.cpp")) continue;
            if (std.mem.startsWith(u8, tree, "editor-support/") and !std.mem.eql(u8, entry.path, "scanner.c")) continue;
            const library = std.mem.startsWith(u8, path, "std/") and std.mem.endsWith(u8, path, ".lin");
            if (std.mem.startsWith(u8, path, "src/") and std.mem.endsWith(u8, path, ".zig")) {
                if (entry.kind != .file) return error.NonRegularSource;
                const source = try root.readFileAlloc(io, path, gpa, .limited(1 << 24));
                try checkCompiler(path, source);
            }
            const kind = classify(path) orelse if (library) "foreign" else continue;
            if (entry.kind != .file) return error.NonRegularSource;
            const text = try root.readFileAlloc(io, path, gpa, .limited(1 << 24));
            var hash = Hash.init(.{});
            if (library) {
                try checkLibrary(path, text);
                var lines = std.mem.splitScalar(u8, text, '\n');
                var found = false;
                while (lines.next()) |line| {
                    const declaration = std.mem.trim(u8, line, " \t");
                    const foreign = std.mem.startsWith(u8, declaration, "extern fn ");
                    const branches = std.mem.indexOf(u8, declaration, "if ") != null or
                        std.mem.indexOf(u8, declaration, "match ") != null;
                    const numeric = std.mem.indexOf(u8, declaration, ".Accelerated") != null or
                        std.mem.indexOf(u8, declaration, ".Strict") != null or
                        std.mem.indexOf(u8, declaration, "accelerated") != null or
                        std.mem.indexOf(u8, declaration, "numerics") != null;
                    if (!foreign and !(branches and numeric)) continue;
                    hash.update(declaration);
                    hash.update("\n");
                    found = true;
                }
                if (!found) continue;
            } else hash.update(text);
            const recorded = reviewed.fetchRemove(path) orelse {
                std.debug.print("unreviewed {s} source: {s}\n", .{ kind, path });
                return error.UnreviewedSource;
            };
            try testing.expectEqualStrings(kind, recorded.value.kind);
            try testing.expectEqualStrings(recorded.value.digest, &std.fmt.bytesToHex(hash.finalResult(), .lower));
        }
    }
    var remaining = reviewed.keyIterator();
    while (remaining.next()) |key| std.debug.print("stale native inventory entry: {s}\n", .{key.*});
    try testing.expectEqual(@as(usize, 0), reviewed.count());
}
