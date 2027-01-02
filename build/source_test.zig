//! What the gates read out of the project's own text, held to cases.
//!
//! The root of a test binary of its own, because a build script's `test` blocks
//! are never run by anything: `zig build` evaluates `build.zig` and runs no test
//! in it, so a heuristic living there is a heuristic nothing can fail.

const std = @import("std");
const testing = std.testing;
const source = @import("source.zig");
const test_roots = @import("test_roots.zig");

// Compiles the tests `pool.zig` holds beside the function they test.
comptime {
    _ = @import("pool.zig");
    _ = @import("gpu_matrix_layout.zig");
    _ = @import("native_boundary.zig");
}
const runtime_symbols = @import("runtime_symbols");

test "runtime archive members have stable names and separate linkage" {
    const archive = @embedFile("runtime_archive");
    try testing.expect(std.mem.startsWith(u8, archive, "!<arch>\n"));
    const expected = [_][]const u8{ "linea_rt.o", "gpu.o", "gpu_metal.o", "io.o", "executable.o", "net.o", "process.o", "clock.o", "profile.o", "task.o", "park.o", "waitset.o", "signals.o", "loop.o", "fiber.o", "completion.o", "foreign.o", "parallelism.o", "context.o", "sim.o", "tls.o", "tls_config.o", "linea_float.o", "math.o" };
    // The members of rustls-ffi's archive follow the runtime's own, which
    // `build.zig` appends after them; none takes a runtime member's name.
    var appended: usize = 0;
    var member: usize = 0;
    var offset: usize = 8;
    var long_names: []const u8 = "";
    while (offset < archive.len) {
        try testing.expect(archive.len - offset >= 60);
        const header = archive[offset..][0..60];
        try testing.expectEqualStrings("`\n", header[58..60]);
        const size = try std.fmt.parseInt(usize, std.mem.trim(u8, header[48..58], " "), 10);
        offset += 60;
        try testing.expect(size <= archive.len - offset);
        const contents = archive[offset..][0..size];
        offset += size + size % 2;
        var name = std.mem.trimEnd(u8, header[0..16], " ");
        if (std.mem.eql(u8, name, "/") or std.mem.eql(u8, name, "/SYM64/")) continue;
        if (std.mem.eql(u8, name, "//")) {
            long_names = contents;
            continue;
        }
        if (std.mem.startsWith(u8, name, "#1/")) {
            const length = try std.fmt.parseInt(usize, name[3..], 10);
            try testing.expect(length <= contents.len);
            name = std.mem.trimEnd(u8, contents[0..length], "\x00");
        } else if (std.mem.startsWith(u8, name, "/")) {
            const start = try std.fmt.parseInt(usize, name[1..], 10);
            try testing.expect(start < long_names.len);
            const end = std.mem.indexOfScalarPos(u8, long_names, start, '\n') orelse return error.InvalidArchive;
            name = std.mem.trimEnd(u8, long_names[start..end], "/");
        } else {
            name = std.mem.trimEnd(u8, name, "/");
        }
        if (std.mem.startsWith(u8, name, "__.SYMDEF")) continue;
        if (member == expected.len) {
            for (expected) |own| try testing.expect(!std.mem.eql(u8, own, name));
            try testing.expect(std.mem.endsWith(u8, name, ".o"));
            appended += 1;
            continue;
        }
        try testing.expectEqualStrings(expected[member], name);
        member += 1;
    }
    try testing.expectEqual(expected.len, member);
    try testing.expect(appended > 0);
}

test "CI outcome snapshots preserve restore and save contracts" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    // Each job that records outcomes keeps them in directories of its own
    // under the scratch directory: the corpus's, the checked-library entries
    // its walks read, and the examples', and beside them what only that job
    // walks -- the recompilation properties in `check` and the generated
    // storage programs in `optimised-soundness`, which walks no corpus.
    // `optimised-unit` records no outcome and keeps only the checked-library
    // entries the guide reads.
    const jobs = [_]struct { name: []const u8, dirs: []const []const u8 }{
        .{ .name = "check", .dirs = &.{ "/outcomes", "/linea-cache", "/examples/outcomes", "/properties/outcomes" } },
        .{ .name = "sanitize", .dirs = &.{ "/outcomes", "/linea-cache" } },
        .{ .name = "optimised-unit", .dirs = &.{"/linea-cache"} },
        .{ .name = "optimised-corpus", .dirs = &.{ "/outcomes", "/linea-cache", "/examples/outcomes" } },
        .{ .name = "optimised-soundness", .dirs = &.{ "/linea-cache", "/soundness/outcomes" } },
    };
    for (jobs) |entry| {
        const job_name = entry.name;
        const job = try workflowJob(workflow, job_name);
        const restore = outcomeStep(job, "actions/cache/restore@v4") orelse return error.MissingRestoreStep;
        const save = outcomeStep(job, "actions/cache/save@v4") orelse return error.MissingSaveStep;
        try testing.expectEqualStrings("outcomes_restore", source.between(restore, "id: ", "\n").?);
        const first_run = std.mem.indexOf(u8, job, "\n        run:") orelse return error.MissingRunStep;
        const last_run = std.mem.lastIndexOf(u8, job, "\n        run:").?;
        try testing.expect(@intFromPtr(restore.ptr) < @intFromPtr(job.ptr) + first_run);
        try testing.expect(@intFromPtr(job.ptr) + last_run < @intFromPtr(save.ptr));
        try testing.expectEqualStrings(
            "!cancelled() && steps.outcomes_restore.outcome == 'success' && steps.outcomes_restore.outputs.cache-hit != 'true'",
            source.between(save, "if: ${{ ", " }}") orelse return error.MissingSaveCondition,
        );
        const paths = source.between(restore, "          path: |\n", "          key:") orelse return error.MissingRestorePaths;
        try testing.expectEqualStrings(paths, source.between(save, "          path: |\n", "          key:").?);
        try testing.expectEqualStrings("${{ steps.outcomes_restore.outputs.cache-primary-key }}", source.between(save, "          key: ", "\n").?);

        const sanitizer = std.mem.eql(u8, job_name, "sanitize");
        const lane = if (sanitizer) "-${{ matrix.sanitizer }}" else "";
        const shard = if (sanitizer)
            "${{ matrix.part == 'corpus-second' && '-second' || '' }}"
        else if (std.mem.eql(u8, job_name, "check"))
            "${{ matrix.part == 'corpus' && '-corpus' || '' }}"
        else
            "";
        const prefix = try std.mem.concat(testing.allocator, u8, &.{ "outcomes-${{ github.job }}", lane, shard, "-${{ runner.os }}-${{ hashFiles('flake.lock') }}-" });
        defer testing.allocator.free(prefix);
        const key = try std.mem.concat(testing.allocator, u8, &.{ prefix, "${{ github.sha }}-${{ github.run_id }}-${{ github.run_attempt }}" });
        defer testing.allocator.free(key);
        try testing.expectEqualStrings(key, source.between(restore, "          key: ", "\n").?);
        const expected_prefixes = try std.mem.concat(testing.allocator, u8, &.{ prefix, "${{ github.sha }}-\n            ", prefix });
        defer testing.allocator.free(expected_prefixes);
        const prefix_marker = "          restore-keys: |\n";
        const prefix_start = (std.mem.indexOf(u8, restore, prefix_marker) orelse return error.MissingRestorePrefixes) + prefix_marker.len;
        const prefix_tail = restore[prefix_start..];
        const prefixes = prefix_tail[0 .. std.mem.indexOf(u8, prefix_tail, "\n\n") orelse prefix_tail.len];
        try testing.expectEqualStrings(expected_prefixes, std.mem.trim(u8, prefixes, " \n"));
        var expected_paths: std.ArrayList(u8) = .empty;
        defer expected_paths.deinit(testing.allocator);
        for (entry.dirs, 0..) |dir, i| {
            if (i > 0) try expected_paths.appendSlice(testing.allocator, "\n            ");
            try expected_paths.appendSlice(testing.allocator, "${{ env.LINEA_SCRATCH }}-${{ github.job }}");
            try expected_paths.appendSlice(testing.allocator, lane);
            try expected_paths.appendSlice(testing.allocator, dir);
        }
        try testing.expectEqualStrings(expected_paths.items, std.mem.trim(u8, paths, " \n"));
    }
}

/// The text of the job `name` in the workflow, from the line after its key to
/// the next key at the same indentation.
fn workflowJob(workflow: []const u8, name: []const u8) ![]const u8 {
    var marker_buffer: [64]u8 = undefined;
    const marker = try std.fmt.bufPrint(&marker_buffer, "\n  {s}:\n", .{name});
    const job_start = (std.mem.indexOf(u8, workflow, marker) orelse return error.MissingJob) + marker.len;
    var job_end = job_start;
    while (job_end < workflow.len) {
        const line_end = std.mem.indexOfScalarPos(u8, workflow, job_end, '\n') orelse workflow.len;
        const line = workflow[job_end..line_end];
        if (line.len > 2 and std.mem.startsWith(u8, line, "  ") and line[2] != ' ') break;
        job_end = @min(line_end + 1, workflow.len);
    }
    return workflow[job_start..job_end];
}

test "CI splits sanitized program cases from transcripts, native tests and examples" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    const check = try workflowJob(workflow, "check");
    const sanitize = try workflowJob(workflow, "sanitize");
    const native = "- name: Runtime C tests under ${{ matrix.sanitizer }}";
    try testing.expect(std.mem.indexOf(u8, check, native) == null);
    try testing.expectEqualStrings("part: [corpus, corpus-second, runtime, transcripts]", try onlyLineWith(sanitize, "part: ["));
    try testing.expectEqualStrings("name: sanitize (${{ matrix.sanitizer }}, ${{ matrix.part }})", try onlyLineWith(sanitize, "name: sanitize ("));
    const runtime = try stepText(sanitize, "Runtime C tests under ${{ matrix.sanitizer }}");
    const examples = try stepText(sanitize, "Examples under ${{ matrix.sanitizer }}");
    const transcripts = try stepText(sanitize, "Command transcripts under ${{ matrix.sanitizer }}");
    const corpus = try stepText(sanitize, "Conformance suite under ${{ matrix.sanitizer }}");
    try testing.expectEqualStrings("if: matrix.part == 'runtime'", try onlyLineWith(runtime, "if:"));
    try testing.expectEqualStrings("if: matrix.part == 'transcripts'", try onlyLineWith(examples, "if:"));
    try testing.expect(std.mem.indexOf(u8, sanitize, examples).? < std.mem.indexOf(u8, sanitize, transcripts).?);
    const scratch = "-Dscratch=\"$LINEA_SCRATCH-$GITHUB_JOB-${{ matrix.sanitizer }}\"";
    try testing.expect(std.mem.indexOf(u8, examples, scratch) != null);
    try testing.expect(std.mem.indexOf(u8, transcripts, scratch) != null);
    try testing.expectEqualStrings("if: matrix.part == 'transcripts'", try onlyLineWith(transcripts, "if:"));
    try testing.expectEqualStrings("if: matrix.part == 'corpus' || matrix.part == 'corpus-second'", try onlyLineWith(corpus, "if:"));
    try testing.expectEqualStrings(
        "run: nix develop --command zig build test-native-math test-native-io test-native-net test-native-process test-native-clock test-native-runtime test-native-task test-fiber-completion-backend test-gpu-reuse -Dsanitize=${{ matrix.sanitizer }}",
        try onlyLineWith(runtime, "zig build test-native-math "),
    );
    try testing.expect(std.mem.indexOf(u8, examples, "-Dwalkers=1 -Dconformance-part=examples ") != null);
    try testing.expect(std.mem.indexOf(u8, transcripts, "-Dwalkers=1 -Dconformance-part=transcripts ") != null);
}

test "CI bounds sanitizer work and retains runner resource evidence" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    const sanitize = try workflowJob(workflow, "sanitize");
    try testing.expectEqualStrings("timeout-minutes: ${{ matrix.part == 'transcripts' && 300 || 75 }}", try onlyLineWith(sanitize, "timeout-minutes:"));
    try testing.expect(std.mem.indexOf(u8, sanitize, "run: .github/scripts/resource-log.sh start") != null);
    const corpus = try stepText(sanitize, "Conformance suite under ${{ matrix.sanitizer }}");
    try testing.expect(std.mem.indexOf(u8, corpus, ".github/scripts/resource-log.sh follow") != null);
    try testing.expectEqualStrings(
        "nice -n 10 nix develop --command zig build conformance --release=safe -j2 -Dsequential -Dwalkers=1 -Dconformance-part=\"$part\" -Dscratch=\"$LINEA_SCRATCH-$GITHUB_JOB-${{ matrix.sanitizer }}\" -Dsanitize=${{ matrix.sanitizer }}",
        try onlyLineWith(corpus, "zig build conformance "),
    );
    try testing.expectEqualStrings("corpus) part=cases_first ;;", try onlyLineWith(corpus, "corpus)"));
    try testing.expectEqualStrings("corpus-second) part=cases_second ;;", try onlyLineWith(corpus, "corpus-second)"));
    try testing.expectEqualStrings("*) exit 1 ;;", try onlyLineWith(corpus, "*) exit"));
    const saved = try stepText(sanitize, "Keep the resource log");
    try testing.expect(std.mem.indexOf(u8, saved, "if: always()") != null);
    try testing.expect(std.mem.indexOf(u8, saved, "resource-log-${{ github.job }}-${{ matrix.sanitizer }}-${{ matrix.part }}-${{ github.run_attempt }}") != null);
    try testing.expect(std.mem.indexOf(u8, saved, "path: ${{ runner.temp }}/resource.log") != null);
}

test "CI disables hosted crash collection before running fault tests" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    for ([_][]const u8{ "check", "optimised-unit", "optimised-corpus", "sanitize", "fibers" }) |name| {
        const job = try workflowJob(workflow, name);
        const setup = try stepText(job, "Disable runner core dumps");
        try testing.expectEqualStrings(
            "- name: Disable runner core dumps\n        run: sudo sysctl -w kernel.core_uses_pid=0 kernel.core_pattern=",
            std.mem.trimStart(u8, setup, " "),
        );
        const before = try stepText(job, if (std.mem.eql(u8, name, "fibers"))
            "Contexts, parks, kernel completions and fault recovery"
        else
            "Record runner resources");
        try testing.expect(@intFromPtr(setup.ptr) < @intFromPtr(before.ptr));
    }
}

test "both Linux fiber ABIs execute strict kernel completion regressions" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    const fibers = try workflowJob(workflow, "fibers");
    try testing.expectEqualStrings("timeout-minutes: 90", try onlyLineWith(fibers, "timeout-minutes:"));
    try testing.expect(std.mem.indexOf(u8, fibers, "runner: [ubuntu-24.04, ubuntu-24.04-arm]") != null);
    try testing.expectEqualStrings(
        "run: nix develop --command zig build test-native-task test-native-fiber-scale test-native-net test-native-process test-native-clock test-fiber-completion-backend -Drelease",
        try onlyLineWith(fibers, "zig build test-native-task "),
    );
}

test "CI runs the unit tests named slow in a lane every pull request requires" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    // `check` skips them on every event but a push to main, which runs no
    // optimised lane; `optimised-unit` runs every unit test, unfiltered and
    // with safety checks, on every other event, and a pull request cannot
    // merge without it. A weekly or manual run also runs them ReleaseFast.
    const check = try workflowJob(workflow, "check");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, workflow, " -Dslow-tests="));
    try testing.expectEqualStrings(
        "nice -n 10 nix develop --command zig build test -j4 -Dsequential -Dsafe-runner -Dwalkers=4 -Dguide=${{ github.event_name == 'push' }} -Dslow-tests=${{ github.event_name == 'push' }} -Dscratch=\"$LINEA_SCRATCH-$GITHUB_JOB\"",
        try onlyLineWith(check, "zig build test "),
    );
    try testing.expectEqualStrings("name: ${{ matrix.part == 'corpus' && 'check (corpus)' || 'check' }}", try onlyLineWith(check, "name: ${{ matrix.part"));
    try testing.expectEqualStrings(
        \\part: ${{ fromJSON(github.event_name == 'pull_request' && '["support","corpus"]' || '["all"]') }}
    , try onlyLineWith(check, "part: "));
    try testing.expectEqualStrings("fail-fast: false", try onlyLineWith(check, "fail-fast: "));
    for ([_]struct { name: []const u8, condition: []const u8, command: []const u8 }{
        .{ .name = "Pull request Debug checks", .condition = "if: matrix.part == 'support'", .command = "nice -n 10 nix develop --command zig build test-support -j4 -Dsequential -Dsafe-runner -Dwalkers=1 -Dguide=false -Dslow-tests=false -Dscratch=\"$LINEA_SCRATCH-$GITHUB_JOB\"" },
        .{ .name = "Pull request checked corpus", .condition = "if: matrix.part == 'corpus'", .command = "nice -n 10 nix develop --command zig build test-corpus --release=safe -j4 -Dsequential -Dwalkers=3 -Dscratch=\"$LINEA_SCRATCH-$GITHUB_JOB\"" },
    }) |lane| {
        const step = try stepText(check, lane.name);
        try testing.expectEqualStrings(lane.condition, try onlyLineWith(step, "if: "));
        try testing.expectEqualStrings(lane.command, try onlyLineWith(step, "zig build test-"));
    }
    const unit = try workflowJob(workflow, "optimised-unit");
    // The whole step, so a step-level `if:` or `continue-on-error:` cannot
    // turn it off.
    try testing.expectEqualStrings(
        \\      - name: Unit tests, optimised
        \\        run: |
        \\          .github/scripts/resource-log.sh follow & follower=$!
        \\          trap 'kill "$follower" 2>/dev/null || true' EXIT
        \\          nice -n 10 nix develop --command zig build test-unit --release=safe -j4 -Dsequential -Dscratch="$LINEA_SCRATCH-$GITHUB_JOB"
    , try stepText(unit, "Unit tests, optimised"));
    // The unit tests against compiler code built as `-Drelease` builds it,
    // weekly and on a manual run.
    try testing.expectEqualStrings(
        \\      - name: Unit tests, ReleaseFast
        \\        if: ${{ github.event_name == 'workflow_dispatch' || github.event_name == 'schedule' }}
        \\        run: |
        \\          .github/scripts/resource-log.sh follow & follower=$!
        \\          trap 'kill "$follower" 2>/dev/null || true' EXIT
        \\          nice -n 10 nix develop --command zig build test-unit --release=fast -j4 -Dsequential -Dscratch="$LINEA_SCRATCH-$GITHUB_JOB"
    , try stepText(unit, "Unit tests, ReleaseFast"));
    // The guide executes every program with compiler safety checks enabled.
    try testing.expectEqualStrings(
        \\      - name: The guide's programs print what it shows
        \\        run: nix develop --command zig build guide --release=safe -Dwalkers=2 -Dscratch="$LINEA_SCRATCH-$GITHUB_JOB"
    , try stepText(unit, "The guide's programs print what it shows"));
    try testing.expectEqualStrings(
        \\      - name: The library's own tests pass
        \\        run: |
        \\          .github/scripts/resource-log.sh follow & follower=$!
        \\          trap 'kill "$follower" 2>/dev/null || true' EXIT
        \\          nix develop --command bash -ec 'for part in {1..192}; do echo "Library shard $part/192"; zig build run --release=safe -- test std --shard "$part/192"; done'
    , try stepText(unit, "The library's own tests pass"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, workflow, "zig build example-tests "));
    try testing.expectEqualStrings(
        \\      - name: The examples' own tests pass
        \\        if: matrix.part != 'corpus'
        \\        run: nix develop --command zig build example-tests -Dwalkers=${{ github.event_name == 'push' && 1 || 2 }}
    , try stepText(check, "The examples' own tests pass"));
    try expectPrunesCheckedLibraries(unit);
    try testing.expectEqualStrings("timeout-minutes: 240", try onlyLineWith(unit, "timeout-minutes:"));
}

test "CI runs the optimised corpus and the soundness property in lanes every pull request requires" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    // Each whole step, so a step-level `if:` or `continue-on-error:` cannot
    // turn it off.
    try testing.expectEqualStrings(
        \\      - name: Conformance suite, optimised
        \\        run: |
        \\          .github/scripts/resource-log.sh follow & follower=$!
        \\          trap 'kill "$follower" 2>/dev/null || true' EXIT
        \\          nice -n 10 nix develop --command zig build conformance --release=fast -j4 -Dsequential -Dwalkers=2 -Dscratch="$LINEA_SCRATCH-$GITHUB_JOB"
    , try stepText(try workflowJob(workflow, "optimised-corpus"), "Conformance suite, optimised"));
    try expectPrunesCheckedLibraries(try workflowJob(workflow, "optimised-corpus"));
    try testing.expectEqualStrings("timeout-minutes: 300", try onlyLineWith(try workflowJob(workflow, "optimised-corpus"), "timeout-minutes:"));
    try testing.expectEqualStrings(
        \\      - name: Soundness matrix and generated storage programs
        \\        run: |
        \\          .github/scripts/resource-log.sh follow & follower=$!
        \\          trap 'kill "$follower" 2>/dev/null || true' EXIT
        \\          nice -n 10 nix develop --command zig build soundness --release=fast -j1 -Dscratch="$LINEA_SCRATCH-$GITHUB_JOB"
    , try stepText(try workflowJob(workflow, "optimised-soundness"), "Soundness matrix and generated storage programs"));
    // A pull request checks the fixed window after the default seeds, and a
    // weekly or manual run a window that moves with the run number.
    try testing.expectEqualStrings(
        \\      - name: Generated storage programs over further seeds
        \\        env:
        \\          ROTATE: ${{ github.event_name == 'schedule' || github.event_name == 'workflow_dispatch' }}
        \\        run: |
        \\          .github/scripts/resource-log.sh follow & follower=$!
        \\          trap 'kill "$follower" 2>/dev/null || true' EXIT
        \\          if [ "$ROTATE" = true ]; then seed=$(( GITHUB_RUN_NUMBER * 16 )); else seed=16; fi
        \\          echo "storage program seeds $seed..$(( seed + 15 ))"
        \\          nice -n 10 nix develop --command zig build soundness --release=fast -j1 -Dsoundness-matrix=false -Dseed=$seed -Dscratch="$LINEA_SCRATCH-$GITHUB_JOB"
    , try stepText(try workflowJob(workflow, "optimised-soundness"), "Generated storage programs over further seeds"));
    try expectPrunesCheckedLibraries(try workflowJob(workflow, "optimised-soundness"));
    try testing.expectEqualStrings("timeout-minutes: 60", try onlyLineWith(try workflowJob(workflow, "optimised-soundness"), "timeout-minutes:"));
}

/// Holds `job` to pruning its checked-library entries to the sixty-four most
/// recently used before it saves them, whenever it saves them.
fn expectPrunesCheckedLibraries(job: []const u8) !void {
    try testing.expectEqualStrings(
        \\      - name: Keep the newest checked libraries
        \\        if: ${{ !cancelled() && steps.outcomes_restore.outcome == 'success' && steps.outcomes_restore.outputs.cache-hit != 'true' }}
        \\        run: |
        \\          dir="${{ env.LINEA_SCRATCH }}-${{ github.job }}/linea-cache"
        \\          if [ -d "$dir" ]; then ls -t "$dir" | grep -E '^checked-std-[0-9a-f]{64}$' | tail -n +65 | sed "s|^|$dir/|" | xargs -r rm -f; fi
    , try stepText(job, "Keep the newest checked libraries"));
}

test "CI deletes each lane's older caches on its own ref after the lanes save" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    // The jobs that save a cache, each once and through `actions/cache/save`
    // alone: a combined `actions/cache` saves in a post step no prune follows.
    const saving = [_][]const u8{ "check", "sanitize", "optimised-unit", "optimised-corpus", "optimised-soundness", "fuzz" };
    try testing.expectEqual(@as(usize, saving.len), std.mem.count(u8, workflow, "uses: actions/cache/save@"));
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, workflow, "uses: actions/cache@"));
    for (saving) |name| {
        const job = try workflowJob(workflow, name);
        try testing.expectEqual(@as(usize, 1), std.mem.count(u8, job, "uses: actions/cache/save@v4"));
        // A job that installs Nix exposes its token to every later step, so
        // no such job may hold more than the repository's read-only default.
        try testing.expect(std.mem.indexOf(u8, job, "\n    permissions:") == null);
    }
    // The prune key of each outcome lane is what its restore step names, with
    // the job and the sanitizer written out; the pinned step below spells
    // `outcomes-$lane-$RUNNER_OS-$LOCK-$GITHUB_SHA-$this_run` for each.
    try testing.expectEqualStrings("sanitizer: [address, thread]", try onlyLineWith(try workflowJob(workflow, "sanitize"), "sanitizer: ["));
    try testing.expectEqualStrings(
        "key: fuzz-inputs-${{ runner.os }}-${{ github.run_id }}-${{ github.run_attempt }}",
        try onlyLineWith(try stepText(try workflowJob(workflow, "fuzz"), "Restore the inputs earlier searches reached"), "key: "),
    );
    // The one job that may delete caches waits for every job that saves, and
    // runs nothing else: no Nix, no build, and a checkout of the script and
    // the lock file alone, keeping no credentials.
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, workflow, "actions: write"));
    try testing.expectEqualStrings(
        \\    needs: [check, sanitize, optimised-unit, optimised-corpus, optimised-soundness, fuzz]
        \\    if: ${{ !cancelled() && !github.event.pull_request.draft && (github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository) }}
        \\    runs-on: ubuntu-24.04
        \\    timeout-minutes: 10
        \\    permissions:
        \\      actions: write
        \\      contents: read
        \\    steps:
        \\      - uses: actions/checkout@v7
        \\        with:
        \\          persist-credentials: false
        \\          sparse-checkout-cone-mode: false
        \\          sparse-checkout: |
        \\            /.github/scripts/
        \\            /flake.lock
        \\
        \\      # Each key is the one its lane's restore step names for this run; the
        \\      # sanitizers are the `sanitize` matrix's. One call lists the ref's
        \\      # caches once for every lane.
        \\      - name: Delete each lane's older caches on this ref
        \\        env:
        \\          GH_TOKEN: ${{ github.token }}
        \\          LOCK: ${{ hashFiles('flake.lock') }}
        \\        run: |
        \\          this_run="$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
        \\          lanes=()
        \\          for lane in check check-corpus sanitize-address sanitize-thread sanitize-thread-second optimised-unit optimised-corpus optimised-soundness; do
        \\            lanes+=("outcomes-$lane-$RUNNER_OS-$LOCK-$GITHUB_SHA-$this_run" "$GITHUB_SHA-$this_run")
        \\          done
        \\          .github/scripts/prune-caches.sh "${lanes[@]}" "fuzz-inputs-$RUNNER_OS-$this_run" "$this_run"
        \\
        \\
    , try workflowJob(workflow, "prune-caches"));
    // A job added to the ones that save is one the prune must wait for.
    const needs = try std.mem.join(testing.allocator, ", ", &saving);
    defer testing.allocator.free(needs);
    const needs_line = try std.mem.concat(testing.allocator, u8, &.{ "needs: [", needs, "]" });
    defer testing.allocator.free(needs_line);
    try testing.expectEqualStrings(needs_line, try onlyLineWith(try workflowJob(workflow, "prune-caches"), "needs: ["));
    // The token is written out in two jobs alone: `changes`, which reads
    // check runs, and the prune.
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, workflow, "github.token"));
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, workflow, "secrets.GITHUB_TOKEN"));
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, workflow, "github["));
    // `merge-ready` does not wait for it.
    try testing.expect(std.mem.indexOf(u8, try workflowJob(workflow, "merge-ready"), "prune-caches") == null);
}

test "prune-caches deletes only a lane's older caches on the run's own ref" {
    // A `gh` answering from files, covering older attempts and commits,
    // another ref and another lane, a newer save by a concurrent run, a key
    // that was not saved, failures to list and to delete, and arguments that
    // name no prefix.
    const result = try std.process.run(testing.allocator, testing.io, .{
        .argv = &.{ "bash", ".github/scripts/prune-caches_test.sh" },
    });
    defer testing.allocator.free(result.stdout);
    defer testing.allocator.free(result.stderr);
    if (!std.meta.eql(result.term, std.process.Child.Term{ .exited = 0 })) {
        std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
        return error.TestUnexpectedResult;
    }
}

test "CI deletes a closed pull request's caches without running its code" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/pull-request-caches.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    // `pull_request_target` runs the base branch's copy of this file with a
    // token that may delete, so nothing of the pull request may run in it: no
    // checkout of any ref, and nothing read from the head it came from.
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, workflow, "actions/checkout"));
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, workflow, "github.event.pull_request.head"));
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, workflow, "head_ref"));
    // Everything from the trigger on, whole: the `closed` trigger alone, a
    // token that may delete caches and nothing else, and a delete scoped to
    // the ref the event's number names.
    try testing.expectEqualStrings(
        \\on:
        \\  pull_request_target:
        \\    types: [closed]
        \\
        \\permissions: {}
        \\
        \\jobs:
        \\  delete-caches:
        \\    runs-on: ubuntu-24.04
        \\    timeout-minutes: 10
        \\    permissions:
        \\      actions: write
        \\    steps:
        \\      # `--all` lists every page of the ref's caches before deleting them, and
        \\      # `--succeed-on-no-caches` makes a pull request that saved none pass.
        \\      - name: Delete the caches only this pull request could restore
        \\        env:
        \\          GH_TOKEN: ${{ github.token }}
        \\          GH_REPO: ${{ github.repository }}
        \\          REF: refs/pull/${{ github.event.pull_request.number }}/merge
        \\        run: gh cache delete --all --ref "$REF" --succeed-on-no-caches
        \\
    , workflow[(std.mem.indexOf(u8, workflow, "\non:\n") orelse return error.MissingTrigger) + 1 ..]);
    // The CI workflow, whose `merge-ready` is the required status, does not
    // start on a close.
    const ci = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(ci);
    try testing.expectEqualStrings("types: [opened, synchronize, reopened, ready_for_review]", try onlyLineWith(ci, "    types: ["));
}

test "CI runs what reads gated Markdown only in lanes such Markdown reruns" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    const build_zig = try std.Io.Dir.cwd().readFileAlloc(testing.io, "build.zig", testing.allocator, .limited(1 << 22));
    defer testing.allocator.free(build_zig);
    // The build steps that read the guide, the decision index or the
    // semantics: the guide gate, and each suite that runs the documentation
    // gates and the unit tests (`source`) or the guide.
    const suites = [_]struct { suite: test_roots.Suite, step: []const u8 }{
        .{ .suite = .full, .step = "test" },
        .{ .suite = .corpus, .step = "test-corpus" },
        .{ .suite = .support, .step = "test-support" },
        .{ .suite = .unit, .step = "test-unit" },
        .{ .suite = .conformance, .step = "conformance" },
        .{ .suite = .fuzz, .step = "fuzz" },
    };
    var reading: std.ArrayList([]const u8) = .empty;
    defer reading.deinit(testing.allocator);
    try reading.append(testing.allocator, "guide");
    for (suites) |entry| {
        var buffer: [64]u8 = undefined;
        const declared = try std.fmt.bufPrint(&buffer, ".{{ test_roots.Suite.{s}, \"{s}\",", .{ @tagName(entry.suite), entry.step });
        try testing.expect(std.mem.indexOf(u8, build_zig, declared) != null);
        const selected = test_roots.select(.{ .suite = entry.suite, .optimize = .Debug, .filtered = false });
        if (selected.source or selected.guide) try reading.append(testing.allocator, entry.step);
    }
    // Every job running one of them must be a lane a change to that
    // Markdown reruns, or the change would merge on a pass that never read it.
    var found: usize = 0;
    const jobs_start = (std.mem.indexOf(u8, workflow, "\njobs:\n") orelse return error.MissingJobs) + "\njobs:\n".len;
    var lines = std.mem.splitScalar(u8, workflow[jobs_start..], '\n');
    while (lines.next()) |line| {
        if (line.len < 4 or !std.mem.startsWith(u8, line, "  ") or line[2] == ' ' or line[2] == '#' or line[line.len - 1] != ':') continue;
        const job_name = line[2 .. line.len - 1];
        const job = try workflowJob(workflow, job_name);
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, job, at, "zig build ")) |start| {
            at = start + "zig build ".len;
            const end = std.mem.indexOfAnyPos(u8, job, at, " \n") orelse job.len;
            const step = job[at..end];
            for (reading.items) |name| {
                if (!std.mem.eql(u8, name, step)) continue;
                found += 1;
                const decision = laneDecision(job_name, "docs/learn/01-basics.md\n", null) catch |err| {
                    std.debug.print("{s} runs `zig build {s}` and is no lane changes.sh decides\n", .{ job_name, step });
                    return err;
                };
                defer testing.allocator.free(decision);
                if (!std.mem.eql(u8, decision, "run\n")) {
                    std.debug.print("{s} runs `zig build {s}`, and a guide edit {s}", .{ job_name, step, decision });
                    return error.GatedMarkdownInherited;
                }
            }
        }
    }
    // `check`'s suite, and the unit tests and the guide of `optimised-unit`.
    try testing.expect(found >= 3);
}

/// The step of `job` named `name`: its `- name:` line and every line after it
/// indented past it, without the final line break.
fn stepText(job: []const u8, name: []const u8) ![]const u8 {
    var marker_buffer: [128]u8 = undefined;
    const marker = try std.fmt.bufPrint(&marker_buffer, "      - name: {s}\n", .{name});
    const start = std.mem.indexOf(u8, job, marker) orelse return error.MissingStep;
    if (std.mem.indexOfPos(u8, job, start + marker.len, marker) != null) return error.SeveralSteps;
    var end = start + marker.len;
    while (end < job.len and std.mem.startsWith(u8, job[end..], "        ")) {
        end = if (std.mem.indexOfScalarPos(u8, job, end, '\n')) |line_end| line_end + 1 else job.len;
    }
    return std.mem.trimEnd(u8, job[start..end], "\n");
}

/// The one line of `text` holding `needle`, without its indentation.
fn onlyLineWith(text: []const u8, needle: []const u8) ![]const u8 {
    var found: ?[]const u8 = null;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, needle) == null) continue;
        if (found != null) return error.SeveralLines;
        found = std.mem.trim(u8, line, " ");
    }
    return found orelse error.NoLine;
}

fn outcomeStep(job: []const u8, action: []const u8) ?[]const u8 {
    var steps = std.mem.splitSequence(u8, job, "\n      - ");
    while (steps.next()) |step| if (std.mem.indexOf(u8, step, action) != null) return step;
    return null;
}

test "CI sweep reserves its job for fresh measurements" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    const build = try workflowJob(workflow, "sweep-build");
    const measure = try workflowJob(workflow, "sweep");
    try testing.expectEqualStrings("needs: [changes, sweep-build]", try onlyLineWith(measure, "    needs:"));
    try testing.expectEqualStrings("timeout-minutes: 30", try onlyLineWith(measure, "    timeout-minutes:"));
    try testing.expect(std.mem.indexOf(u8, build, "zig build conformance-runner -Drelease -Dcpu=baseline") != null);
    try testing.expect(std.mem.indexOf(u8, build, "name: sweep-runner\n") != null);
    try testing.expect(std.mem.indexOf(u8, measure, "uses: actions/download-artifact@v4") != null);
    try testing.expect(std.mem.indexOf(u8, measure, "name: sweep-runner\n") != null);
    try testing.expect(std.mem.indexOf(u8, measure, "zig build") == null);
    try testing.expect(std.mem.indexOf(u8, measure, "continue-on-error") == null);
    try testing.expect(std.mem.indexOf(u8, measure, "--sweep\n") != null);
    try testing.expect(std.mem.indexOf(u8, measure, "--sweep-filter") == null);
}

test "CI lanes run on the decision changes makes for each of them" {
    const workflow = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/workflows/ci.yml", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(workflow);
    const script = try std.Io.Dir.cwd().readFileAlloc(testing.io, ".github/scripts/changes.sh", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(script);

    // `changes` reads the check runs of earlier commits, so it needs the
    // whole history and the right to read checks, and decides through the
    // script the cases below run.
    const changes = try workflowJob(workflow, "changes");
    try testing.expect(std.mem.indexOf(u8, changes, "fetch-depth: 0") != null);
    try testing.expectEqualStrings("\n      contents: read\n      checks: read\n", source.between(changes, "    permissions:", "    outputs:").?);
    try testing.expect(std.mem.indexOf(u8, changes, "run: .github/scripts/changes.sh ci\n") != null);
    try testing.expect(std.mem.indexOf(u8, changes, "GH_TOKEN: ${{ github.token }}") != null);

    // The base a run records is the one a later run reads back.
    try testing.expect(std.mem.indexOf(u8, script, "echo \"::notice title=tested base::$EVENT $tested_base\"") != null);
    try testing.expect(std.mem.indexOf(u8, script, "select(.title == \"tested base\")") != null);

    // Each lane runs only where `changes` said `run`, and never on a draft;
    // the whole line, so a condition dropped from it fails here.
    const merge_ready = try workflowJob(workflow, "merge-ready");
    const lanes = [_]struct { job: []const u8, @"if": []const u8 }{
        .{ .job = "fibers", .@"if" = "${{ needs.changes.outputs.fibers == 'run' && !github.event.pull_request.draft }}" },
        .{ .job = "check", .@"if" = "${{ needs.changes.outputs.check == 'run' && !github.event.pull_request.draft }}" },
        .{ .job = "sanitize", .@"if" = "${{ needs.changes.outputs.sanitize == 'run' && github.event_name != 'push' && !github.event.pull_request.draft }}" },
        .{ .job = "optimised-unit", .@"if" = "${{ needs.changes.outputs.optimised-unit == 'run' && github.event_name != 'push' && !github.event.pull_request.draft }}" },
        .{ .job = "optimised-corpus", .@"if" = "${{ needs.changes.outputs.optimised-corpus == 'run' && github.event_name != 'push' && !github.event.pull_request.draft }}" },
        .{ .job = "optimised-soundness", .@"if" = "${{ needs.changes.outputs.optimised-soundness == 'run' && github.event_name != 'push' && !github.event.pull_request.draft }}" },
        .{ .job = "sweep", .@"if" = "${{ needs.changes.outputs.sweep == 'run' && github.event_name != 'push' && !github.event.pull_request.draft }}" },
        .{ .job = "fuzz-mir", .@"if" = "${{ github.event_name == 'pull_request' && !github.event.pull_request.draft && needs.changes.outputs.fuzz-mir == 'run' }}" },
    };
    for (lanes) |lane| {
        var buffer: [256]u8 = undefined;
        const output = try std.fmt.bufPrint(&buffer, "      {s}: ${{{{ steps.lanes.outputs.{s} }}}}\n", .{ lane.job, lane.job });
        try testing.expect(std.mem.indexOf(u8, changes, output) != null);
        const condition = source.between(try workflowJob(workflow, lane.job), "\n    if: ", "\n") orelse return error.MissingCondition;
        try testing.expectEqualStrings(lane.@"if", condition);
    }
    // Inherited entries are left out of each matrix independently.
    try testing.expect(std.mem.indexOf(u8, try workflowJob(workflow, "fibers"), "        exclude: ${{ fromJSON(needs.changes.outputs.fibers-exclude) }}\n") != null);
    // A sanitizer the script finds inherited is left out of the matrix.
    try testing.expect(std.mem.indexOf(u8, try workflowJob(workflow, "sanitize"), "        exclude: ${{ fromJSON(needs.changes.outputs.sanitize-exclude) }}\n") != null);
    // `merge-ready` waits for every lane it judges, so each result it reads
    // is the job's own.
    try testing.expectEqualStrings(
        "needs: [changes, check, sanitize, optimised-unit, optimised-corpus, optimised-soundness, fuzz, fuzz-mir, fibers]",
        try onlyLineWith(merge_ready, "    needs: ["),
    );
    // A lane inherits through the check run of the job that runs it, which
    // GitHub names after the job's `name:`; the script names each the same.
    try testing.expect(std.mem.indexOf(u8, script, "    optimised-*) echo \"optimised (${1#optimised-})\" ;;\n") != null);
    for ([_][]const u8{ "unit", "corpus", "soundness" }) |part| {
        var buffer: [64]u8 = undefined;
        const job = try std.fmt.bufPrint(buffer[0..32], "optimised-{s}", .{part});
        const name = try std.fmt.bufPrint(buffer[32..], "    name: optimised ({s})\n", .{part});
        try testing.expect(std.mem.startsWith(u8, try workflowJob(workflow, job), name));
    }
    // The whole step, so a lane `changes` said to run cannot pass without
    // passing, and one it said to keep cannot pass by running and failing.
    try testing.expectEqualStrings(
        \\      - name: Every lane the event requires passed
        \\        env:
        \\          EVENT: ${{ github.event_name }}
        \\          DRAFT: ${{ github.event.pull_request.draft || false }}
        \\          CHANGES: ${{ needs.changes.result }}
        \\          WANT_FIBERS: ${{ needs.changes.outputs.fibers }}
        \\          WANT_CHECK: ${{ needs.changes.outputs.check }}
        \\          WANT_SANITIZE: ${{ needs.changes.outputs.sanitize }}
        \\          WANT_OPTIMISED_UNIT: ${{ needs.changes.outputs.optimised-unit }}
        \\          WANT_OPTIMISED_CORPUS: ${{ needs.changes.outputs.optimised-corpus }}
        \\          WANT_OPTIMISED_SOUNDNESS: ${{ needs.changes.outputs.optimised-soundness }}
        \\          WANT_FUZZ_MIR: ${{ needs.changes.outputs.fuzz-mir }}
        \\          CHECK: ${{ needs.check.result }}
        \\          SANITIZE: ${{ needs.sanitize.result }}
        \\          OPTIMISED_UNIT: ${{ needs.optimised-unit.result }}
        \\          OPTIMISED_CORPUS: ${{ needs.optimised-corpus.result }}
        \\          OPTIMISED_SOUNDNESS: ${{ needs.optimised-soundness.result }}
        \\          FUZZ: ${{ needs.fuzz.result }}
        \\          FUZZ_MIR: ${{ needs.fuzz-mir.result }}
        \\          FIBERS: ${{ needs.fibers.result }}
        \\        run: |
        \\          echo "changes: $CHANGES (fibers=$WANT_FIBERS, check=$WANT_CHECK, sanitize=$WANT_SANITIZE, optimised-unit=$WANT_OPTIMISED_UNIT, optimised-corpus=$WANT_OPTIMISED_CORPUS, optimised-soundness=$WANT_OPTIMISED_SOUNDNESS, fuzz-mir=$WANT_FUZZ_MIR)"
        \\          echo "check: $CHECK, sanitize: $SANITIZE, optimised-unit: $OPTIMISED_UNIT, optimised-corpus: $OPTIMISED_CORPUS, optimised-soundness: $OPTIMISED_SOUNDNESS, fuzz: $FUZZ, fuzz-mir: $FUZZ_MIR"
        \\          if [ "$CHANGES" != success ]; then
        \\            echo "which lanes the change needs is unknown, so no lane can be judged"
        \\            exit 1
        \\          fi
        \\          case " $CHECK $SANITIZE $OPTIMISED_UNIT $OPTIMISED_CORPUS $OPTIMISED_SOUNDNESS $FUZZ $FUZZ_MIR $FIBERS " in
        \\            *" failure "*|*" cancelled "*)
        \\              echo "a lane failed or was cancelled"
        \\              exit 1 ;;
        \\          esac
        \\          if [ "$EVENT" = pull_request ] && [ "$DRAFT" = true ]; then
        \\            echo "a draft pull request runs no lane"
        \\            exit 1
        \\          fi
        \\          status=0
        \\          judge() {
        \\            local lane=$1 want=$2 result=$3
        \\            case "$want" in
        \\              run)
        \\                if [ "$result" != success ]; then
        \\                  echo "$lane had to run and was $result"
        \\                  status=1
        \\                fi ;;
        \\              inherit|skip)
        \\                if [ "$result" != skipped ]; then
        \\                  echo "$lane was $want and still ran: $result"
        \\                  status=1
        \\                else
        \\                  echo "$lane: $want"
        \\                fi ;;
        \\              *)
        \\                echo "changes named no decision for $lane"
        \\                status=1 ;;
        \\            esac
        \\          }
        \\          judge fibers "$WANT_FIBERS" "$FIBERS"
        \\          judge check "$WANT_CHECK" "$CHECK"
        \\          judge sanitize "$WANT_SANITIZE" "$SANITIZE"
        \\          judge optimised-unit "$WANT_OPTIMISED_UNIT" "$OPTIMISED_UNIT"
        \\          judge optimised-corpus "$WANT_OPTIMISED_CORPUS" "$OPTIMISED_CORPUS"
        \\          judge optimised-soundness "$WANT_OPTIMISED_SOUNDNESS" "$OPTIMISED_SOUNDNESS"
        \\          judge fuzz-mir "$WANT_FUZZ_MIR" "$FUZZ_MIR"
        \\          case "$EVENT" in
        \\            pull_request|push) ;;
        \\            *) judge fuzz run "$FUZZ" ;;
        \\          esac
        \\          exit "$status"
    , try stepText(merge_ready, "Every lane the event requires passed"));
}

test "changes decides each lane from the check runs of the history" {
    // A scratch repository and a `gh` answering from files, covering a base
    // that matches, one that does not or was never recorded, an API that
    // fails, a run on the base itself, pushes and a scheduled run.
    const result = try std.process.run(testing.allocator, testing.io, .{
        .argv = &.{ "bash", ".github/scripts/changes_test.sh" },
    });
    defer testing.allocator.free(result.stdout);
    defer testing.allocator.free(result.stderr);
    if (!std.meta.eql(result.term, std.process.Child.Term{ .exited = 0 })) {
        std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
        return error.TestUnexpectedResult;
    }
}

/// What `changes.sh decide` prints for `lane`, given the paths changed since
/// the lane last passed and since the pull request's base; null stands for
/// no such list.
fn laneDecision(lane: []const u8, since_green: ?[]const u8, since_base: ?[]const u8) ![]const u8 {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    var paths: [2][]const u8 = .{ "-", "-" };
    var buffers: [2][128]u8 = undefined;
    for ([_]?[]const u8{ since_green, since_base }, [_][]const u8{ "green", "base" }, 0..) |list, name, i| {
        const text = list orelse continue;
        try tmp.dir.writeFile(io, .{ .sub_path = name, .data = text });
        paths[i] = try std.fmt.bufPrint(&buffers[i], ".zig-cache/tmp/{s}/{s}", .{ tmp.sub_path, name });
    }
    const result = try std.process.run(testing.allocator, io, .{
        .argv = &.{ "bash", ".github/scripts/changes.sh", "decide", lane, paths[0], paths[1] },
    });
    defer testing.allocator.free(result.stderr);
    errdefer testing.allocator.free(result.stdout);
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    return result.stdout;
}

fn expectDecision(want: []const u8, lane: []const u8, since_green: ?[]const u8, since_base: ?[]const u8) !void {
    const got = try laneDecision(lane, since_green, since_base);
    defer testing.allocator.free(got);
    if (!std.mem.eql(u8, std.mem.trimEnd(u8, got, "\n"), want)) {
        std.debug.print("{s}: wanted {s}, got {s}", .{ lane, want, got });
        return error.TestExpectedEqual;
    }
}

const ci_lanes = [_][]const u8{ "check", "sanitize-address", "sanitize-thread", "optimised-unit", "optimised-corpus", "optimised-soundness", "sweep", "fuzz-mir", "fibers-x86_64", "fibers-aarch64" };

test "a lane inherits a green commit across Markdown no gate reads" {
    for (ci_lanes) |lane| {
        try expectDecision("inherit", lane, "AGENTS.md\nstd/README.md\n", "src/main.zig\n");
        try expectDecision("inherit", lane, "", "src/main.zig\n");
    }
}

test "Markdown a gate reads reruns only the lanes that read it" {
    for ([_][]const u8{ "docs/learn/03-errors.md\n", "docs/adr/README.md\n", "docs/linea-semantics.md\nAGENTS.md\n" }) |changed| {
        for (ci_lanes) |lane| {
            const reads = std.mem.eql(u8, lane, "check") or std.mem.eql(u8, lane, "optimised-unit");
            try expectDecision(if (reads) "run" else "inherit", lane, changed, null);
        }
    }
}

test "anything else reruns every lane" {
    for ([_][]const u8{ "tests/cmd/README.md\n", "build.zig\n", "docs/learn/notes.txt\n", "AGENTS.md\nsrc/sema/types.zig\n" }) |changed| {
        for (ci_lanes) |lane| {
            if (std.mem.eql(u8, lane, "fuzz-mir")) continue;
            try expectDecision("run", lane, changed, "src/main.zig\n");
        }
    }
}

test "the fuzz-mir lane reruns on any code change of a pull request that touches what it guards" {
    // Code it guards, changed since the green commit.
    try expectDecision("run", "fuzz-mir", "src/mir/lower.zig\n", "src/mir/lower.zig\n");
    try expectDecision("run", "fuzz-mir", "src/sema/types.zig\n", null);
    // Other code, on a pull request whose change touches what it guards: the
    // head is fuzzed again, as every head of such a pull request is.
    try expectDecision("run", "fuzz-mir", "build.zig\n", "src/mir/lower.zig\nbuild.zig\n");
    try expectDecision("run", "fuzz-mir", "std/http/request_ids.lin\n", "src/driver/loader.zig\n");
    // Other code where the base diff is unknown.
    try expectDecision("run", "fuzz-mir", "build.zig\n", null);
    // Other code on a pull request that touches nothing it guards.
    try expectDecision("inherit", "fuzz-mir", "build.zig\n", "build.zig\n");
    // Documentation alone, whatever the pull request touches.
    try expectDecision("inherit", "fuzz-mir", "AGENTS.md\n", "src/mir/lower.zig\n");
    try expectDecision("inherit", "fuzz-mir", "docs/learn/03-errors.md\n", "src/mir/lower.zig\n");
}

test "a lane with no green commit is decided by the diff against the base" {
    for (ci_lanes) |lane| {
        const fuzz_mir = std.mem.eql(u8, lane, "fuzz-mir");
        try expectDecision("skip", lane, null, "AGENTS.md\n");
        try expectDecision(if (fuzz_mir) "skip" else "run", lane, null, "docs/learn/03-errors.md\n");
        try expectDecision(if (fuzz_mir) "skip" else "run", lane, null, "tests/a.lin\n");
        try expectDecision("run", lane, null, "src/mir/lower.zig\n");
        // Without either diff every lane runs.
        try expectDecision("run", lane, null, null);
    }
}

test "a Markdown path is a literal the build names, outside comments and fixtures" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const text =
        \\    const semantics = b.path("docs/linea-semantics.md");
        \\    run.addArg(b.pathFromRoot("docs/learn"));
        \\    // read(b, io, "docs/formatting.md") is prose
        \\    const page = read(b, io, "std/README.md");
        \\    if (c == '"') read(b, io, "docs/architecture.md");
        \\    @panic("no table in docs/linea-semantics.md");
        \\    const agents = dir.readFileAlloc(io, "AGENTS.md", gpa, .unlimited);
        \\    const formatting = b.pathJoin(&.{ "docs", "formatting.md" });
        \\    if (std.mem.endsWith(u8, name, ".md")) continue;
        \\    \\"examples/notes.md"
        \\
    ;
    const found = source.markdownPaths(arena.allocator(), text);
    const want = [_][]const u8{ "docs/linea-semantics.md", "docs/learn", "std/README.md", "docs/architecture.md", "AGENTS.md", "docs", "formatting.md" };
    try testing.expectEqual(want.len, found.len);
    for (want, found) |w, f| try testing.expectEqualStrings(w, f);
}

test "an embedded Markdown file is the literal an embed call is given" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const zig =
        \\const notes = @embedFile("notes.md");
        \\const toolchain = @embedFile("driver/toolchain.zig");
        \\const semantics = @embedFile("semantics");
        \\
    ;
    const embedded = source.embeddedMarkdown(gpa, zig, "@embedFile(");
    try testing.expectEqual(@as(usize, 1), embedded.len);
    try testing.expectEqualStrings("notes.md", embedded[0]);
    const lin =
        \\let notes = embed("../docs/notes.md")
        \\let page = embed("page.html")
        \\let other = reembed("x.md")
        \\
    ;
    const linea = source.embeddedMarkdown(gpa, lin, "embed(");
    try testing.expectEqual(@as(usize, 1), linea.len);
    try testing.expectEqualStrings("../docs/notes.md", linea[0]);
}

test "only the guide, the decision index, the semantics and the corpus are Markdown a lane reads" {
    for ([_][]const u8{ "docs/learn", "docs/learn/README.md", "docs/adr/README.md", "docs/linea-semantics.md", "tests/cmd/README.md" }) |path|
        try testing.expect(source.markdownIsGated(path));
    for ([_][]const u8{ "docs", "docs/architecture.md", "docs/learner/x.md", "std/README.md", "tests.md", "AGENTS.md", "README.md" }) |path|
        try testing.expect(!source.markdownIsGated(path));
}

/// Markdown literals the build names that are not paths of their own, each
/// with what it is read against.
const markdown_names_allowed = [_]struct { name: []const u8, why: []const u8 }{
    // `build/guide_gate.zig` reads it inside the guide's directory, and
    // `build/source.zig` compares names listed there against it: the guide's
    // index, `docs/learn/README.md`.
    .{ .name = "README.md", .why = "the guide's index, read inside docs/learn" },
};

test "the build reads no Markdown that CI lets a lane skip" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    var ungated: usize = 0;

    // Literals in `build.zig` and the gates under `build/`. A test file's
    // literals are its cases' fixtures.
    var sources: std.ArrayList([]const u8) = .empty;
    try sources.append(gpa, "build.zig");
    var dir = try std.Io.Dir.cwd().openDir(io, "build", .{ .iterate = true });
    defer dir.close(io);
    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".zig")) continue;
        if (std.mem.endsWith(u8, entry.name, "_test.zig")) continue;
        try sources.append(gpa, try std.fmt.allocPrint(gpa, "build/{s}", .{entry.name}));
    }
    for (sources.items) |path| {
        const text = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 22));
        named: for (source.markdownPaths(gpa, text)) |named| {
            if (source.markdownIsGated(named)) continue;
            for (markdown_names_allowed) |allowed| if (std.mem.eql(u8, named, allowed.name)) continue :named;
            std.debug.print("{s} reads {s}, which CI lets every lane skip; read it from a path .github/scripts/changes.sh classes as read, or class it so\n", .{ path, named });
            ungated += 1;
        }
    }

    // What the compiler embeds, and what the library and the examples embed.
    // The compiler's gated documents reach it as named modules, so no
    // `@embedFile` of Markdown is read by a path.
    const trees = [_]struct { dir: []const u8, extension: []const u8, call: []const u8 }{
        .{ .dir = "src", .extension = ".zig", .call = "@embedFile(" },
        .{ .dir = "std", .extension = ".lin", .call = "embed(" },
        .{ .dir = "examples", .extension = ".lin", .call = "embed(" },
    };
    for (trees) |tree| {
        var root = try std.Io.Dir.cwd().openDir(io, tree.dir, .{ .iterate = true });
        defer root.close(io);
        var walker = try root.walk(gpa);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.basename, tree.extension)) continue;
            const text = try root.readFileAlloc(io, entry.path, gpa, .limited(1 << 24));
            for (source.embeddedMarkdown(gpa, text, tree.call)) |named| {
                std.debug.print("{s}/{s} embeds {s}, which CI lets every lane skip\n", .{ tree.dir, entry.path, named });
                ungated += 1;
            }
        }
    }
    try testing.expectEqual(@as(usize, 0), ungated);
}

test "a name ending in a suffix is found whole, and a longer name or the bare word is not" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const text =
        \\fn fold_inout[F: inout fn()](inout combine: F) {}
        \\for inout item in items { &values.for_each_inout(&visit) }
        \\let for_inout_walk = _inout
        \\// `upsert_inout` borrows both callbacks.
        \\
    ;
    const found = source.namesEndingIn(arena.allocator(), text, "_inout");
    const want = [_][]const u8{ "fold_inout", "for_each_inout", "upsert_inout" };
    try testing.expectEqual(want.len, found.len);
    for (want, found) |w, f| try testing.expectEqualStrings(w, f);
}

test "the library and the examples name no operation for the convention of its callback" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    var named: usize = 0;

    // An `inout` parameter takes a closure written in the call and a place
    // lent with `&`, so one operation serves both and no `_inout` form of it
    // is declared, called or described.
    for ([_][]const u8{ "std", "examples" }) |tree| {
        var root = try std.Io.Dir.cwd().openDir(io, tree, .{ .iterate = true });
        defer root.close(io);
        var walker = try root.walk(gpa);
        defer walker.deinit();
        while (try walker.next(io)) |entry| {
            if (entry.kind != .file) continue;
            if (!std.mem.endsWith(u8, entry.basename, ".lin") and !std.mem.endsWith(u8, entry.basename, ".md")) continue;
            const text = try root.readFileAlloc(io, entry.path, gpa, .limited(1 << 24));
            for (source.namesEndingIn(gpa, text, "_inout")) |name| {
                std.debug.print("{s}/{s} names `{s}`; declare one operation that takes its callback `inout`\n", .{ tree, entry.path, name });
                named += 1;
            }
        }
    }
    try testing.expectEqual(@as(usize, 0), named);
}

test "explicit release modes preserve their requested safety and size policy" {
    const Case = struct {
        release: std.Build.ReleaseMode,
        preferred: ?bool,
        want: std.builtin.OptimizeMode,
    };
    const cases = [_]Case{
        .{ .release = .off, .preferred = null, .want = .Debug },
        .{ .release = .off, .preferred = false, .want = .Debug },
        .{ .release = .off, .preferred = true, .want = .ReleaseFast },
        .{ .release = .any, .preferred = null, .want = .ReleaseFast },
        .{ .release = .any, .preferred = false, .want = .Debug },
        .{ .release = .any, .preferred = true, .want = .ReleaseFast },
        .{ .release = .safe, .preferred = null, .want = .ReleaseSafe },
        .{ .release = .safe, .preferred = false, .want = .ReleaseSafe },
        .{ .release = .safe, .preferred = true, .want = .ReleaseSafe },
        .{ .release = .fast, .preferred = null, .want = .ReleaseFast },
        .{ .release = .fast, .preferred = false, .want = .ReleaseFast },
        .{ .release = .fast, .preferred = true, .want = .ReleaseFast },
        .{ .release = .small, .preferred = null, .want = .ReleaseSmall },
        .{ .release = .small, .preferred = false, .want = .ReleaseSmall },
        .{ .release = .small, .preferred = true, .want = .ReleaseSmall },
    };
    for (cases) |case| try testing.expectEqual(case.want, test_roots.optimizeMode(case.release, case.preferred));
}

test "the unit tests run once, in the mode the build selects" {
    for (std.enums.values(std.builtin.OptimizeMode)) |optimize| {
        for ([_]bool{ false, true }) |filtered| {
            const roots = test_roots.select(.{ .optimize = optimize, .filtered = filtered });
            try testing.expectEqual(test_roots.Root.joined, roots.selected.?);
        }
    }
}

test "test suites keep compiler coverage disjoint from instrumented and fuzz runs" {
    const Case = struct {
        suite: test_roots.Suite,
        optimize: std.builtin.OptimizeMode,
        filtered: bool = false,
        part: test_roots.ConformancePart = .all,
        want: test_roots.Selection,
    };
    const cases = [_]Case{
        .{ .suite = .full, .optimize = .Debug, .want = .{ .selected = .joined, .source = true, .corpus = true, .examples = true, .guide = true, .editor = true } },
        .{ .suite = .full, .optimize = .ReleaseSafe, .want = .{ .selected = .joined, .source = true, .corpus = true, .examples = true, .guide = true, .editor = true } },
        .{ .suite = .full, .optimize = .Debug, .filtered = true, .want = .{ .selected = .joined, .source = true, .corpus = false, .examples = false, .guide = false, .editor = false } },
        .{ .suite = .unit, .optimize = .ReleaseFast, .want = .{ .selected = .joined, .source = true, .corpus = false, .examples = false, .guide = false, .editor = false } },
        .{ .suite = .conformance, .optimize = .ReleaseFast, .want = .{ .selected = null, .source = false, .corpus = true, .examples = true, .guide = false, .editor = false } },
        .{ .suite = .conformance, .optimize = .Debug, .want = .{ .selected = null, .source = false, .corpus = true, .examples = true, .guide = false, .editor = false } },
        .{ .suite = .conformance, .optimize = .ReleaseSafe, .part = .corpus, .want = .{ .selected = null, .source = false, .corpus = true, .examples = false, .guide = false, .editor = false } },
        .{ .suite = .conformance, .optimize = .ReleaseSafe, .part = .examples, .want = .{ .selected = null, .source = false, .corpus = false, .examples = true, .guide = false, .editor = false } },
        .{ .suite = .fuzz, .optimize = .ReleaseSafe, .want = .{ .selected = .fuzz, .source = false, .corpus = false, .examples = false, .guide = false, .editor = false } },
    };
    for (cases) |case| {
        const got = test_roots.select(.{ .suite = case.suite, .optimize = case.optimize, .filtered = case.filtered, .conformance_part = case.part });
        try testing.expectEqualDeep(case.want, got);
        // A named scope keeps its inclusion boundary even when another target
        // in the same invocation uses the development filter.
        if (case.suite != .full) {
            try testing.expectEqualDeep(case.want, test_roots.select(.{ .suite = case.suite, .optimize = case.optimize, .filtered = true, .conformance_part = case.part }));
        }
    }
}

test "conformance walks the directory it is given, or the whole corpus" {
    try testing.expectEqualDeep(test_roots.Walk.whole, try test_roots.walkOf(null));
    try testing.expectEqualDeep(test_roots.Walk.whole, try test_roots.walkOf(&.{}));
    try testing.expectEqualDeep(test_roots.Walk{ .narrowed = "tests/cmd/http_json_echo" }, try test_roots.walkOf(&.{"tests/cmd/http_json_echo"}));
    try testing.expectError(error.SeveralDirectories, test_roots.walkOf(&.{ "tests/decl", "tests/cmd" }));
}

test "both whole conformance roots forward the optional walker count" {
    const build_zig = try std.Io.Dir.cwd().readFileAlloc(testing.io, "build.zig", testing.allocator, .limited(1 << 22));
    defer testing.allocator.free(build_zig);
    for ([_][]const u8{ "fn corpus(self: *const HeavySteps", "fn examples(self: *const HeavySteps" }) |method| {
        const start = std.mem.indexOf(u8, build_zig, method) orelse return error.MissingWalk;
        const body = source.indentedUnder(build_zig, start);
        const guard = std.mem.indexOf(u8, body, "if (self.walkers) |n| {") orelse {
            std.debug.print("missing optional walker count in {s}\n", .{method});
            return error.MissingWalkerCount;
        };
        try testing.expectEqualStrings(
            "            run.addArg(\"--walkers\");\n            run.addArg(b.fmt(\"{d}\", .{n}));\n",
            source.indentedUnder(body, guard),
        );
        try testing.expectEqual(@as(usize, 1), std.mem.count(u8, body, "\"--walkers\""));
    }
}

test "test suites partition the full graph without omitting or repeating roots" {
    for (std.enums.values(std.builtin.OptimizeMode)) |optimize| {
        for ([_]bool{ false, true }) |filtered| {
            const full = test_roots.select(.{ .suite = .full, .optimize = optimize, .filtered = filtered });
            const corpus = test_roots.select(.{ .suite = .corpus, .optimize = optimize, .filtered = filtered });
            const support = test_roots.select(.{ .suite = .support, .optimize = optimize, .filtered = filtered });
            try testing.expectEqual(test_roots.Selection{
                .selected = null,
                .source = false,
                .corpus = !filtered,
                .examples = false,
                .guide = false,
                .editor = false,
            }, corpus);
            try testing.expect(!support.corpus);
            try testing.expectEqual(full.selected, support.selected);
            inline for (@typeInfo(test_roots.Selection).@"struct".fields) |field| {
                if (field.type == bool) {
                    const owners = @as(u8, @intFromBool(@field(corpus, field.name))) + @intFromBool(@field(support, field.name));
                    try testing.expectEqual(@as(u8, @intFromBool(@field(full, field.name))), owners);
                }
            }
        }
    }
}

test "test suites retain each CI compiler mode and runtime instrumentation once" {
    const Lane = struct {
        suite: test_roots.Suite,
        optimize: std.builtin.OptimizeMode,
        instrumentation: enum { none, address } = .none,
    };
    const lanes = [_]Lane{
        .{ .suite = .corpus, .optimize = .Debug },
        .{ .suite = .support, .optimize = .Debug },
        .{ .suite = .unit, .optimize = .ReleaseFast },
        .{ .suite = .conformance, .optimize = .ReleaseFast },
        .{ .suite = .conformance, .optimize = .ReleaseSafe, .instrumentation = .address },
        .{ .suite = .fuzz, .optimize = .ReleaseSafe },
    };
    var joined: [4]u8 = @splat(0);
    var build_source: [4]u8 = @splat(0);
    var corpus: [2][4]u8 = @splat(@splat(0));
    var examples: [2][4]u8 = @splat(@splat(0));
    var editor: u8 = 0;
    var fuzz: u8 = 0;
    for (lanes) |lane| {
        const selected = test_roots.select(.{ .suite = lane.suite, .optimize = lane.optimize, .filtered = false });
        const mode = @intFromEnum(lane.optimize);
        if (selected.selected) |root| switch (root) {
            .joined => joined[mode] += 1,
            .fuzz => fuzz += 1,
        };
        if (selected.source) build_source[mode] += 1;
        if (selected.corpus) corpus[@intFromEnum(lane.instrumentation)][mode] += 1;
        if (selected.examples) examples[@intFromEnum(lane.instrumentation)][mode] += 1;
        if (selected.editor) editor += 1;
    }
    try testing.expectEqualSlices(u8, &.{ 1, 0, 1, 0 }, &joined);
    try testing.expectEqualSlices(u8, &.{ 1, 0, 1, 0 }, &build_source);
    const runtimes = [2][4]u8{ .{ 1, 0, 1, 0 }, .{ 0, 1, 0, 0 } };
    try testing.expectEqualDeep(runtimes, corpus);
    try testing.expectEqualDeep(runtimes, examples);
    try testing.expectEqual(@as(u8, 1), editor);
    try testing.expectEqual(@as(u8, 1), fuzz);
}

test "a name is counted where it stands alone" {
    // A count of a name and not of every name holding it: the gate reading this
    // decides whether a declaration is dead, and `foo` inside `foobar` is a
    // different declaration entirely.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const counts = source.wordCounts(arena.allocator(), "foo foobar barfoo _foo foo_ aa aa");
    try testing.expectEqual(@as(?u32, 1), counts.get("foo"));
    try testing.expectEqual(@as(?u32, 2), counts.get("aa"));
    try testing.expectEqual(@as(?u32, null), counts.get("bar"));
    try testing.expectEqual(@as(?u32, 1), source.wordCounts(arena.allocator(), "foo").get("foo"));
}

test "a private declaration is one at column zero without pub" {
    try testing.expectEqualStrings("thing", source.privateDeclaration("fn thing(a: u8) void {").?);
    try testing.expectEqualStrings("x", source.privateDeclaration("const x = 1;").?);
    try testing.expectEqualStrings("Numbers", source.privateDeclaration("const Numbers = struct {").?);

    // A `pub` declaration is reachable from outside the file, so the file
    // cannot answer for whether anything names it.
    try testing.expectEqual(@as(?[]const u8, null), source.privateDeclaration("pub fn thing() void {"));
    try testing.expectEqual(@as(?[]const u8, null), source.privateDeclaration("    fn nested() void {"));
    try testing.expectEqual(@as(?[]const u8, null), source.privateDeclaration("fn ("));
    try testing.expectEqual(@as(?[]const u8, null), source.privateDeclaration("constant = 5"));
    try testing.expectEqual(@as(?[]const u8, null), source.privateDeclaration(""));
}

test "a comptime block is the first one, and only a whole line opens it" {
    const named =
        \\const std = @import("std");
        \\
        \\comptime {
        \\    _ = @import("a.zig");
        \\}
        \\
        \\pub fn main() void {}
        \\
    ;
    try testing.expectEqualStrings("    _ = @import(\"a.zig\");", source.comptimeBlock(named));

    try testing.expectEqualStrings("", source.comptimeBlock("const a = 1;\n"));

    // The opener carries its own newline, so a file whose very first bytes are
    // the block has none in front of it and states nothing.
    try testing.expectEqualStrings("", source.comptimeBlock("comptime {\n    _ = @import(\"a.zig\");\n}\n"));

    // Unterminated, which is what a truncated file looks like: what is there is
    // read rather than nothing, so a name inside it still counts as named.
    try testing.expectEqualStrings("    _ = x;\n", source.comptimeBlock("\ncomptime {\n    _ = x;\n"));
}

test "a container holding tests is reached only where a comptime block names it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const text =
        \\const std = @import("std");
        \\
        \\pub const Named = struct {
        \\    x: u8,
        \\    test "reached" {}
        \\};
        \\
        \\const Outer = struct {
        \\    const Inner = union(enum) {
        \\        a,
        \\        test "unreached, nested twice" {}
        \\    };
        \\};
        \\
        \\const Quiet = struct {
        \\    const source = "{ test \"not a test\" {} }";
        \\};
        \\
        \\const Loud = enum {
        \\    a,
        \\    test "unreached" {}
        \\};
        \\
        \\test "at file level" {}
        \\
        \\fn Built(comptime T: type) type {
        \\    return struct {
        \\        value: T,
        \\        test "unreached, no name reaches it" {}
        \\    };
        \\}
        \\
        \\comptime {
        \\    _ = Named;
        \\}
        \\
    ;
    const unreached = source.unreachedNestedTests(gpa, text);
    try testing.expectEqual(@as(usize, 3), unreached.len);
    try testing.expectEqualStrings("Outer.Inner", unreached[0]);
    try testing.expectEqualStrings("Loud", unreached[1]);
    try testing.expectEqualStrings("a container no name reaches, line 29", unreached[2]);

    const all_named = text ++
        \\comptime {
        \\    _ = Outer.Inner;
        \\    _ = Loud;
        \\}
        \\
    ;
    const still = source.unreachedNestedTests(gpa, all_named);
    try testing.expectEqual(@as(usize, 1), still.len);
    try testing.expectEqualStrings("a container no name reaches, line 29", still[0]);
}

test "a test is named slow exactly where it opens by skipping itself" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const paired =
        \\test "slow: compiles every program" {
        \\    try slow_tests.skipUnlessRun();
        \\    try compileEverything();
        \\}
        \\
        \\test "parses one line" {
        \\    try parseOne();
        \\}
        \\
        \\test {}
        \\
    ;
    try testing.expectEqual(@as(usize, 0), source.slowTestMismatches(gpa, .{ .path = "conformance_main.zig", .text = paired }).len);

    const broken =
        \\test "slow: skips nothing" {
        \\    try compileEverything();
        \\}
        \\
        \\test "slow: skips too late" {
        \\    try compileEverything();
        \\    try slow_tests.skipUnlessRun();
        \\}
        \\
        \\test "named for a quick run" {
        \\    try slow_tests.skipUnlessRun();
        \\}
        \\
        \\test "slow: empty" {}
        \\
    ;
    const mismatches = source.slowTestMismatches(gpa, .{ .path = "conformance_main.zig", .text = broken });
    try testing.expectEqual(@as(usize, 5), mismatches.len);
    try testing.expectEqualStrings("line 1: a test named `slow:` does not open with `try slow_tests.skipUnlessRun();`", mismatches[0]);
    try testing.expectEqualStrings("line 5: a test named `slow:` does not open with `try slow_tests.skipUnlessRun();`", mismatches[1]);
    try testing.expectEqualStrings("line 14: a test named `slow:` does not open with `try slow_tests.skipUnlessRun();`", mismatches[2]);
    try testing.expectEqualStrings("line 7: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", mismatches[3]);
    try testing.expectEqualStrings("line 11: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", mismatches[4]);
}

test "a test that skips itself in another form is refused unless named slow" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const evasions =
        \\const s = slow_tests;
        \\
        \\test "skips through an alias" {
        \\    try s.skipUnlessRun();
        \\}
        \\
        \\test "skips and returns" {
        \\    slow_tests.skipUnlessRun() catch return;
        \\}
        \\
        \\test "reads the option itself" {
        \\    if (!@import("test_options").slow_tests) return error.SkipZigTest;
        \\}
        \\
        \\test "skips through a field named by a string" {
        \\    try @field(slow_tests, "skipUnlessRun")();
        \\}
        \\
    ;
    const mismatches = source.slowTestMismatches(gpa, .{ .path = "conformance_main.zig", .text = evasions });
    try testing.expectEqual(@as(usize, 4), mismatches.len);
    try testing.expectEqualStrings("line 4: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", mismatches[0]);
    try testing.expectEqualStrings("line 8: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", mismatches[1]);
    try testing.expectEqualStrings("line 12: `@import(\"test_options\")` is written outside `support/slow_tests.zig`", mismatches[2]);
    try testing.expectEqualStrings("line 16: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", mismatches[3]);

    // Named `slow:`, the same forms are refused for the opening they lack.
    const named =
        \\const run = @import("test_options").slow_tests;
        \\const skip = slow_tests.skipUnlessRun;
        \\
        \\test "slow: skips through an alias" {
        \\    const s = slow_tests;
        \\    try s.skipUnlessRun();
        \\}
        \\
    ;
    const refused = source.slowTestMismatches(gpa, .{ .path = "conformance_main.zig", .text = named });
    try testing.expectEqual(@as(usize, 4), refused.len);
    try testing.expectEqualStrings("line 4: a test named `slow:` does not open with `try slow_tests.skipUnlessRun();`", refused[0]);
    try testing.expectEqualStrings("line 1: `@import(\"test_options\")` is written outside `support/slow_tests.zig`", refused[1]);
    try testing.expectEqualStrings("line 2: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", refused[2]);
    try testing.expectEqualStrings("line 6: `skipUnlessRun` is named where it is not the first statement, `try slow_tests.skipUnlessRun();`, of a test named `slow:`", refused[3]);

    // The file that declares the call reads the option and names the call.
    const declaring =
        \\const run_slow_tests = @import("test_options").slow_tests;
        \\pub fn skipUnlessRun() error{SkipZigTest}!void {
        \\    if (!run_slow_tests) return error.SkipZigTest;
        \\}
        \\
    ;
    try testing.expectEqual(@as(usize, 0), source.slowTestMismatches(gpa, .{ .path = "support/slow_tests.zig", .text = declaring }).len);
    try testing.expectEqual(@as(usize, 2), source.slowTestMismatches(gpa, .{ .path = "conformance_main.zig", .text = declaring }).len);
}

test "an import is resolved against the file that writes it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const up: source.SourceFile = .{
        .path = "sema/types.zig",
        .text = "const node = @import(\"../syntax/node.zig\");\n",
    };
    try testing.expect(source.importsPath(gpa, up, "syntax/node.zig"));
    try testing.expect(!source.importsPath(gpa, up, "sema/node.zig"));

    const beside: source.SourceFile = .{
        .path = "mir/lower.zig",
        .text = "const mir = @import(\"mir.zig\");\n",
    };
    try testing.expect(source.importsPath(gpa, beside, "mir/mir.zig"));

    const root: source.SourceFile = .{
        .path = "main.zig",
        .text = "const driver = @import(\"driver/driver.zig\");\n",
    };
    try testing.expect(source.importsPath(gpa, root, "driver/driver.zig"));

    // `src/` holds three `dump.zig`, so the answer is about a path and never
    // about the name a file ends with.
    const ambiguous: source.SourceFile = .{
        .path = "mir/lower.zig",
        .text = "const dump = @import(\"dump.zig\");\n",
    };
    try testing.expect(source.importsPath(gpa, ambiguous, "mir/dump.zig"));
    try testing.expect(!source.importsPath(gpa, ambiguous, "syntax/dump.zig"));

    // A package rather than a file of this compiler, which names nothing here.
    const package: source.SourceFile = .{
        .path = "lsp/server.zig",
        .text = "const std = @import(\"std\");\nconst lsp = @import(\"lsp\");\n",
    };
    try testing.expect(!source.importsPath(gpa, package, "std"));
    try testing.expect(!source.importsPath(gpa, package, "lsp"));

    const truncated: source.SourceFile = .{
        .path = "a.zig",
        .text = "const b = @import(\"b.zig",
    };
    try testing.expect(!source.importsPath(gpa, truncated, "b.zig"));
}

test "a joined test root imports exactly its manifests" {
    const files = [_]source.SourceFile{
        .{
            .path = "test_main.zig",
            .text =
            \\const ignored = @import("extra.zig");
            \\
            \\comptime {
            \\    _ = @import("main.zig");
            \\    _ = @import("conformance_main.zig");
            \\}
            ,
        },
        .{ .path = "main.zig", .text = "" },
        .{ .path = "conformance_main.zig", .text = "" },
        .{ .path = "extra.zig", .text = "" },
    };
    const wanted = [_][]const u8{ "main.zig", "conformance_main.zig" };
    try testing.expect(source.importsExactly(testing.allocator, files[0], &wanted, &files));

    const missing = source.SourceFile{
        .path = "test_main.zig",
        .text =
        \\comptime {
        \\    _ = @import("main.zig");
        \\}
        ,
    };
    try testing.expect(!source.importsExactly(testing.allocator, missing, &wanted, &files));

    const extra = source.SourceFile{
        .path = "test_main.zig",
        .text =
        \\comptime {
        \\    _ = @import("main.zig");
        \\    _ = @import("conformance_main.zig");
        \\    _ = @import("extra.zig");
        \\}
        ,
    };
    try testing.expect(!source.importsExactly(testing.allocator, extra, &wanted, &files));
}

test "a marker names the text up to what closes it" {
    try testing.expectEqualStrings(
        "address, thread, memory",
        source.between("        sanitizer: [address, thread, memory]\n", "sanitizer: [", "]").?,
    );
    try testing.expectEqualStrings(
        "4",
        source.between("const indent_width = 4;\n", "const indent_width = ", ";").?,
    );
    try testing.expectEqual(
        @as(?[]const u8, null),
        source.between("nothing here\n", "sanitizer: [", "]"),
    );

    // Nothing closes it, which is a malformed file. Empty rather than the rest
    // of it: half a document read as a value is worse than no value.
    try testing.expectEqualStrings("", source.between("const indent_width = 4\n", "const indent_width = ", ";").?);
}

test "a value is closed by whatever spells the end of it, however long" {
    try testing.expectEqualStrings(
        " 4 ",
        source.between("width = /* 4 */ 8\n", "/*", "*/").?,
    );

    // The end is sought after the whole of the start, so a document whose
    // delimiters share bytes reads the value between them rather than an
    // overlap of the two.
    try testing.expectEqualStrings(
        "linea",
        source.between("<<name>>linea<<name>>\n", "<<name>>", "<<name>>").?,
    );

    try testing.expectEqualStrings("", source.between("/* 4\n", "/*", "*/").?);
}

test "the longer relation wins over the one spelled inside it" {
    // `refined by` holds `refine`: taking the shorter reads "refined by 0051"
    // as "refines 0051" and demands the reciprocal of a relation nobody wrote.
    const found = source.findRelation("Refined by 0051", 0).?;
    try testing.expectEqualStrings("refined by", found.says);
    try testing.expectEqualStrings("refines", found.back);

    const other = source.findRelation("Superseded by 0042", 0).?;
    try testing.expectEqualStrings("superseded by", other.says);
    try testing.expectEqualStrings("supersedes", other.back);

    try testing.expectEqual(@as(?source.Relation, null), source.findRelation("Accepted", 0));
}

test "a relation reaches to the next one, and the prose between is not a relation" {
    const found = source.findRelation("Superseded by the exclusivity clause of 0025", 0).?;
    var targets: source.Numbers = .{ .rest = found.targets };
    try testing.expectEqualStrings("0025", targets.next().?);
    try testing.expectEqual(@as(?[]const u8, null), targets.next());

    // Two relations in one status: each owns the numbers before the next.
    const status = "Supersedes 0010, refined by 0020";
    const first = source.findRelation(status, 0).?;
    try testing.expectEqualStrings("supersedes", first.says);
    var mine: source.Numbers = .{ .rest = first.targets };
    try testing.expectEqualStrings("0010", mine.next().?);
    try testing.expectEqual(@as(?[]const u8, null), mine.next());

    const second = source.findRelation(status, first.after).?;
    try testing.expectEqualStrings("refined by", second.says);
    var theirs: source.Numbers = .{ .rest = second.targets };
    try testing.expectEqualStrings("0020", theirs.next().?);
}

test "a relation is stated about every record it names" {
    try testing.expect(source.statesRelation("Extends 0029 and 0055", "extends", "0029"));
    try testing.expect(source.statesRelation("Extends 0029 and 0055", "extends", "0055"));
    try testing.expect(!source.statesRelation("Extends 0029 and 0055", "extends", "0030"));
    try testing.expect(!source.statesRelation("Extends 0029", "refines", "0029"));
    try testing.expect(!source.statesRelation("Accepted", "extends", "0029"));
}

test "a four-digit run is a record number" {
    var two: source.Numbers = .{ .rest = "0029 and 0055" };
    try testing.expectEqualStrings("0029", two.next().?);
    try testing.expectEqualStrings("0055", two.next().?);
    try testing.expectEqual(@as(?[]const u8, null), two.next());

    var none: source.Numbers = .{ .rest = "no records here" };
    try testing.expectEqual(@as(?[]const u8, null), none.next());

    var short: source.Numbers = .{ .rest = "123" };
    try testing.expectEqual(@as(?[]const u8, null), short.next());
}

test "an index row is a bracketed number and the standing beside it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const text =
        \\# Decisions
        \\
        \\| Number | Title | Status |
        \\| --- | --- | --- |
        \\| [0025](0025-a.md) | A | Superseded by 0042 |
        \\| [0042](0042-b.md) | B | Supersedes 0025 |
        \\
        \\Prose that is not a row.
        \\
    ;
    const rows = source.indexRows(gpa, text);
    try testing.expectEqual(@as(usize, 2), rows.len);
    try testing.expectEqualStrings("0025", rows[0].number);
    try testing.expectEqualStrings("Superseded by 0042", rows[0].status);
    try testing.expectEqualStrings("0042", rows[1].number);
    try testing.expectEqualStrings("Supersedes 0025", rows[1].status);
}

test "a number two records claim is named, and a number one record claims is not" {
    // A duplicate is not a cosmetic clash. Every gate resolving a number takes
    // the first row carrying it, so the second row answers for a record that
    // never claimed the relation -- and the relation gate then reports a
    // disagreement between two records that do not refer to each other at all,
    // which names neither the duplicate nor the record that lost.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const claimed_twice =
        \\| [0009](0009-a.md) | A | Accepted |
        \\| [0097](0097-b.md) | B | Accepted; extends 0009 |
        \\| [0097](0097-c.md) | C | Accepted; extends 0009 |
        \\
    ;
    try testing.expectEqualStrings(
        "0097",
        source.numberClaimedTwice(gpa, source.indexRows(gpa, claimed_twice)).?,
    );

    const each_its_own =
        \\| [0009](0009-a.md) | A | Accepted |
        \\| [0097](0097-b.md) | B | Accepted; extends 0009 |
        \\| [0100](0100-c.md) | C | Accepted; extends 0009 |
        \\
    ;
    try testing.expectEqual(
        @as(?[]const u8, null),
        source.numberClaimedTwice(gpa, source.indexRows(gpa, each_its_own)),
    );
}

/// A conformance runner in miniature: an enum of properties, a call that counts
/// each one, and the loop that reports them and checks them against the corpus.
///
/// Written out rather than read from the runner, because a case that reads the
/// file the gate reads passes for whatever that file happens to say and can
/// never state the failing shape at all.
const accounting_runner =
    \\const Property = enum {
    \\    formatting,
    \\    /// A name reaches a binding the scope makes visible.
    \\    names_in_scope,
    \\
    \\    fn floor(self: Property) u32 {
    \\        return switch (self) {
    \\            .formatting => 350,
    \\            .names_in_scope => 300,
    \\        };
    \\    }
    \\};
    \\
    \\fn run() void {
    \\    tally(&w.properties, &w.passed_over, .formatting, true);
    \\    tally(properties, passed_over, .names_in_scope, false);
    \\
    \\    for (std.enums.values(Property)) |q| {
    \\        std.debug.print("conformance: {d} checked that {s}\n", .{ reached, q.why() });
    \\        if (!q.accountsFor(corpus, reached, declined)) fail();
    \\    }
    \\}
    \\
;

test "a property is accounted for where a call counts it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const accounted = source.accountingOf(gpa, accounting_runner, "Property", "tally");
    try testing.expectEqual(@as(usize, 2), accounted.declared);
    try testing.expectEqual(@as(usize, 0), accounted.uncounted.len);
    try testing.expect(source.reportsAndAccounts(gpa, accounting_runner, "Property", "conformance:", "accountsFor"));
}

test "a property counted by a variable of its own is accounted for by nothing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The shape every one of these defects had: a check with a counter beside
    // it and a line reporting the number, and no population the number is
    // compared against.
    const counting =
        \\const Property = enum {
        \\    formatting,
        \\    trait_members,
        \\};
        \\
        \\fn run() void {
        \\    tally(&w.properties, &w.passed_over, .formatting, true);
        \\    if (checkTraitMembers()) traits_asked += 1;
        \\    std.debug.print("conformance: {d} trait(s) checked\n", .{traits_asked});
        \\
        \\    for (std.enums.values(Property)) |q| {
        \\        std.debug.print("conformance: {d} checked that {s}\n", .{ reached, q.why() });
        \\        if (!q.accountsFor(corpus, reached, declined)) fail();
        \\    }
        \\}
        \\
    ;

    const accounted = source.accountingOf(gpa, counting, "Property", "tally");
    try testing.expectEqual(@as(usize, 2), accounted.declared);
    try testing.expectEqual(@as(usize, 1), accounted.uncounted.len);
    try testing.expectEqualStrings("trait_members", accounted.uncounted[0]);
}

test "a run that reports a property and checks it against nothing accounts for none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The counts still printed, and the equality gone. Every property is
    // tallied, so the names alone say nothing is wrong.
    const unchecked =
        \\const Property = enum {
        \\    formatting,
        \\};
        \\
        \\fn run() void {
        \\    tally(&w.properties, &w.passed_over, .formatting, true);
        \\
        \\    for (std.enums.values(Property)) |q| {
        \\        std.debug.print("conformance: {d} checked that {s}\n", .{ reached, q.why() });
        \\    }
        \\}
        \\
    ;
    try testing.expectEqual(@as(usize, 0), source.accountingOf(gpa, unchecked, "Property", "tally").uncounted.len);
    try testing.expect(!source.reportsAndAccounts(gpa, unchecked, "Property", "conformance:", "accountsFor"));

    // Nothing reports the properties at all, which is the same silence read
    // from the other end: an enum renamed, or a loop deleted, leaves a gate
    // that passes over a file it no longer understands.
    try testing.expect(!source.reportsAndAccounts(gpa, "fn run() void {}\n", "Property", "conformance:", "accountsFor"));
}

test "an enum declares the names it lists, and nothing else written between them" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // A doc comment, a method and the prongs of a switch inside it are all
    // written differently from a member, which is what makes the count a count
    // of what the enum offers.
    const accounted = source.accountingOf(gpa, accounting_runner, "Property", "tally");
    try testing.expectEqual(@as(usize, 2), accounted.declared);

    // An enum the file does not declare. Nothing declared is what the gate
    // reads as the runner having been renamed under it.
    try testing.expectEqual(@as(usize, 0), source.accountingOf(gpa, accounting_runner, "Mutation", "tally").declared);
}

test "a call names a literal where the literal is an argument of it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // A dot inside `&w.passed_over` begins no literal, and the one this call
    // names is written after the arguments that carry the counts.
    const spread =
        \\const Property = enum {
        \\    parameter_hints,
        \\};
        \\
        \\fn run() void {
        \\    tally(
        \\        &w.properties,
        \\        &w.passed_over,
        \\        .parameter_hints,
        \\        true,
        \\    );
        \\}
        \\
    ;
    try testing.expectEqual(@as(usize, 0), source.accountingOf(gpa, spread, "Property", "tally").uncounted.len);

    // A call whose statement ends before any literal is written, and a name
    // this one only begins with: neither counts the property.
    const neither =
        \\const Property = enum {
        \\    parameter_hints,
        \\};
        \\
        \\fn run() void {
        \\    tally(counts, declined, q, true);
        \\    tallyTwice(&w.properties, &w.passed_over, .parameter_hints, true);
        \\}
        \\
    ;
    try testing.expectEqual(@as(usize, 1), source.accountingOf(gpa, neither, "Property", "tally").uncounted.len);
}

test "a block is what stands indented under the line that opens it" {
    const text =
        \\fn run() void {
        \\    for (values) |q| {
        \\        one();
        \\
        \\        two();
        \\    }
        \\    after();
        \\}
        \\
    ;
    const at = std.mem.indexOf(u8, text, "for (values)").?;
    const body = source.indentedUnder(text, at);
    try testing.expect(std.mem.indexOf(u8, body, "one();") != null);
    try testing.expect(std.mem.indexOf(u8, body, "two();") != null);
    try testing.expect(std.mem.indexOf(u8, body, "after();") == null);

    // A blank line is part of the block it sits in rather than the end of it,
    // and a line that opens nothing has nothing under it.
    const last = std.mem.indexOf(u8, text, "after();").?;
    try testing.expectEqualStrings("", source.indentedUnder(text, last));
}

test "the source of a tree is every zig file beneath it, in one order" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "src/sema");
    try tmp.dir.writeFile(io, .{ .sub_path = "src/main.zig", .data = "const a = 1;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/sema/types.zig", .data = "const b = 2;\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "src/notes.txt", .data = "not source\n" });

    const files = source.compilerSource(gpa, io, tmp.dir, "src");
    try testing.expectEqual(@as(usize, 2), files.len);
    try testing.expectEqualStrings("main.zig", files[0].path);
    try testing.expectEqualStrings("const a = 1;\n", files[0].text);
    try testing.expectEqualStrings("sema/types.zig", files[1].path);
    try testing.expectEqualStrings("const b = 2;\n", files[1].text);
}

test "example roots: every example and every nested manifest is a root" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const found = source.exampleRoots(gpa, &.{
        .{ .path = "README.md", .directory = false },
        .{ .path = "hello.lin", .directory = false },
        .{ .path = "discounts", .directory = true },
        .{ .path = "discounts/linea.json", .directory = false },
        .{ .path = "discounts/main.lin", .directory = false },
        .{ .path = "discounts/mail", .directory = true },
        .{ .path = "discounts/mail/send.lin", .directory = false },
        .{ .path = "guest-book", .directory = true },
        .{ .path = "guest-book/linea.json", .directory = false },
        .{ .path = "guest-book/sqlite", .directory = true },
        .{ .path = "guest-book/sqlite/linea.json", .directory = false },
        .{ .path = "guest-book/sqlite/deep", .directory = true },
        .{ .path = "loose", .directory = true },
        .{ .path = "loose/main.lin", .directory = false },
    });
    try testing.expectEqual(@as(usize, 5), found.len);
    try testing.expectEqualStrings("discounts", found[0]);
    try testing.expectEqualStrings("guest-book", found[1]);
    try testing.expectEqualStrings("guest-book/sqlite", found[2]);
    try testing.expectEqualStrings("hello.lin", found[3]);
    try testing.expectEqualStrings("loose", found[4]);
}

test "example roots: a symlink under examples is refused by name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "elsewhere");
    try tmp.dir.createDirPath(io, "examples");
    try tmp.dir.writeFile(io, .{ .sub_path = "elsewhere/main.lin", .data = "fn main() {}\n" });
    try tmp.dir.symLink(io, "../elsewhere", "examples/linked", .{ .is_directory = true });

    const layout = try source.exampleLayout(gpa, io, tmp.dir, "examples");
    try testing.expectEqualStrings("linked", layout.symlink);
}

test "example roots: the walk lists nested directories and files and nothing else" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "examples/guest-book/sqlite");
    try tmp.dir.writeFile(io, .{ .sub_path = "examples/hello.lin", .data = "fn main() {}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "examples/guest-book/sqlite/linea.json", .data = "{}" });

    const layout = try source.exampleLayout(gpa, io, tmp.dir, "examples");
    const roots = source.exampleRoots(gpa, layout.entries);
    try testing.expectEqual(@as(usize, 3), roots.len);
    try testing.expectEqualStrings("guest-book", roots[0]);
    try testing.expectEqualStrings("guest-book/sqlite", roots[1]);
    try testing.expectEqualStrings("hello.lin", roots[2]);
}

test "example roots: a source no root reaches belongs to no example root" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The same manifest text and directories as the loader's test "a manifest's
    // source key narrows the files a root reaches", which must agree.
    const entries = [_]source.ExampleEntry{
        .{ .path = "hello.lin", .directory = false },
        .{ .path = "app", .directory = true },
        .{ .path = "app/linea.json", .directory = false, .text = "{\"source\": \"./src/\"}" },
        .{ .path = "app/src/main.lin", .directory = false },
        .{ .path = "app/src/deep/part.lin", .directory = false },
        .{ .path = "app/stray.lin", .directory = false },
        .{ .path = "app/lib", .directory = true },
        .{ .path = "app/lib/linea.json", .directory = false, .text = "{}" },
        .{ .path = "app/lib/main.lin", .directory = false },
        .{ .path = "flat", .directory = true },
        .{ .path = "flat/main.lin", .directory = false },
        .{ .path = "flat/mail/send.lin", .directory = false },
    };
    const roots = source.exampleRoots(gpa, &entries);
    const stray = source.unreachedSources(gpa, &entries, roots);
    try testing.expectEqual(@as(usize, 0), stray.problems.len);
    try testing.expectEqual(@as(usize, 1), stray.files.len);
    try testing.expectEqualStrings("app/stray.lin", stray.files[0]);
}

test "example roots: a file named like a manifest is not the manifest" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const entries = [_]source.ExampleEntry{
        .{ .path = "app", .directory = true },
        .{ .path = "app/alinea.json", .directory = false },
        .{ .path = "app/linea.json", .directory = false, .text = "{\"source\": \"src\"}" },
        .{ .path = "app/src/main.lin", .directory = false },
        .{ .path = "app/stray.lin", .directory = false },
    };
    const roots = source.exampleRoots(gpa, &entries);
    const stray = source.unreachedSources(gpa, &entries, roots);
    try testing.expectEqual(@as(usize, 0), stray.problems.len);
    try testing.expectEqual(@as(usize, 1), stray.files.len);
    try testing.expectEqualStrings("app/stray.lin", stray.files[0]);
}

test "example roots: a source that is not a path down from its root, and a manifest that is not JSON, are named" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The spellings of the test "a manifest's source stays inside the
    // directory holding it" in `src/support/manifest_source.zig`.
    const entries = [_]source.ExampleEntry{
        .{ .path = "up", .directory = true },
        .{ .path = "up/linea.json", .directory = false, .text = "{\"source\": \"../d\"}" },
        .{ .path = "up/main.lin", .directory = false },
        .{ .path = "climbs", .directory = true },
        .{ .path = "climbs/linea.json", .directory = false, .text = "{\"source\": \"src/../../x\"}" },
        .{ .path = "absolute", .directory = true },
        .{ .path = "absolute/linea.json", .directory = false, .text = "{\"source\": \"/tmp\"}" },
        .{ .path = "inside", .directory = true },
        .{ .path = "inside/linea.json", .directory = false, .text = "{\"source\": \"src/../lib\"}" },
        .{ .path = "inside/lib/main.lin", .directory = false },
        .{ .path = "broken", .directory = true },
        .{ .path = "broken/linea.json", .directory = false, .text = "{\"source\": " },
        .{ .path = "broken/main.lin", .directory = false },
    };
    const roots = source.exampleRoots(gpa, &entries);
    const found = source.unreachedSources(gpa, &entries, roots);
    try testing.expectEqual(@as(usize, 0), found.files.len);
    try testing.expectEqual(@as(usize, 5), found.problems.len);
    try testing.expectEqualStrings("absolute/linea.json names a source, \"/tmp\", that is not a path down from its directory", found.problems[0]);
    try testing.expectEqualStrings("broken/linea.json is not valid JSON", found.problems[1]);
    try testing.expectEqualStrings("climbs/linea.json names a source, \"src/../../x\", that is not a path down from its directory", found.problems[2]);
    try testing.expectEqualStrings("inside/linea.json names a source, \"src/../lib\", that is not a path down from its directory", found.problems[3]);
    try testing.expectEqualStrings("up/linea.json names a source, \"../d\", that is not a path down from its directory", found.problems[4]);
}

test "example roots: the tests a run reported are read from its closing line" {
    try testing.expectEqual(@as(?usize, 3), source.testsReported("ok    a\n\n3 passed, 0 failed\n"));
    try testing.expectEqual(@as(?usize, 0), source.testsReported("0 passed, 0 failed\n"));
    try testing.expectEqual(@as(?usize, 0), source.testsReported("no tests found in examples/hello.lin\n"));
    try testing.expectEqual(@as(?usize, 5), source.testsReported("x\n4 passed, 1 failed"));
    try testing.expectEqual(@as(?usize, 7), source.testsReported("4 passed, 1 failed, 2 skipped\n"));
    try testing.expectEqual(@as(?usize, 2), source.testsReported("0 passed, 0 failed, 2 skipped\n"));
    try testing.expectEqual(@as(?usize, null), source.testsReported("error[N-Undefined]: no such name\n"));
    try testing.expectEqual(@as(?usize, null), source.testsReported(""));
}

test "example roots: test summaries refuse malformed text and overflowing totals" {
    for ([_][]const u8{
        "4 passed, 1 failed, 2 skipped unexpected content",
        "4 passed, 1 failed unexpected content",
        "4 passed 1 failed",
        "4 passed,, 1 failed",
        "4 passed, 1 failed, 2 skipped,",
        "4 passed, 1 failed, 2 skipped, 3 skipped",
        "4 passed, 1 failed, skipped",
        "4 passed, 1 failed, 2 skipped extra",
    }) |text| try testing.expectEqual(@as(?usize, null), source.testsReported(text));
    var buffer: [160]u8 = undefined;
    const first = try std.fmt.bufPrint(&buffer, "{d} passed, 1 failed", .{std.math.maxInt(usize)});
    try testing.expectEqual(@as(?usize, null), source.testsReported(first));
    const skipped = try std.fmt.bufPrint(&buffer, "{d} passed, 0 failed, 1 skipped", .{std.math.maxInt(usize)});
    try testing.expectEqual(@as(?usize, null), source.testsReported(skipped));
}

test "the quoted strings of a text are read in order" {
    const gpa = testing.allocator;
    const rows =
        \\    .{ .name = "Index", .args = &.{.{ .primitive = .u64 }} },
        \\    .{ .name = "Index", .args = &.{.{ .prelude = "FromEnd" }} },
    ;
    const found = source.quotedIn(gpa, rows);
    defer gpa.free(found);

    try testing.expectEqual(@as(usize, 3), found.len);
    try testing.expectEqualStrings("Index", found[0]);
    try testing.expectEqualStrings("Index", found[1]);
    try testing.expectEqualStrings("FromEnd", found[2]);
}

test "a text with nothing quoted holds no names" {
    const gpa = testing.allocator;

    // An opening quote nothing closes is not half a name: a file that ends
    // mid-literal is malformed, and the tail of it read as one is worse than
    // reading none.
    for ([_][]const u8{ "", "no quotes here", "\"unclosed" }) |text| {
        const found = source.quotedIn(gpa, text);
        defer gpa.free(found);
        try testing.expectEqual(@as(usize, 0), found.len);
    }
}

test "the names a table lists are read from its first column after the marker" {
    const gpa = testing.allocator;
    const text =
        \\| `Str` | not this table |
        \\
        \\**The core vocabulary** is the second group:
        \\
        \\| Name | Declared in |
        \\| --- | --- |
        \\| `Release` | `std.release` |
        \\| `Vec` | `std.mem` |
        \\
        \\| `After` | a later table |
    ;
    const found = source.tableNamesAfter(gpa, text, "**The core vocabulary**");
    defer gpa.free(found);

    try testing.expectEqual(@as(usize, 2), found.len);
    try testing.expectEqualStrings("Release", found[0]);
    try testing.expectEqualStrings("Vec", found[1]);
}

test "a marker with no table after it lists no names" {
    const gpa = testing.allocator;
    for ([_][]const u8{ "", "**The core vocabulary** and no table", "no marker\n| `Str` | x |" }) |text| {
        const found = source.tableNamesAfter(gpa, text, "**The core vocabulary**");
        defer gpa.free(found);
        try testing.expectEqual(@as(usize, 0), found.len);
    }
}

test "what a call was given is read from that call's own line" {
    const calls =
        \\    const a = preludeDecl(ast, res, "Option");
        \\    const b = preludeDecl(ast, res, name) orelse return null;
        \\    const c = preludeDecl(ast, res, "Str");
    ;
    const first = std.mem.indexOf(u8, calls, "preludeDecl(").?;
    try testing.expectEqualStrings("Option", source.quotedOnLine(calls, first).?);

    // A call handed a variable names nothing, and the answer is nothing rather
    // than the literal some later call was given -- a wrong name reads as a
    // gate that works.
    const second = std.mem.indexOfPos(u8, calls, first + 1, "preludeDecl(").?;
    try testing.expectEqual(@as(?[]const u8, null), source.quotedOnLine(calls, second));

    const third = std.mem.indexOfPos(u8, calls, second + 1, "preludeDecl(").?;
    try testing.expectEqualStrings("Str", source.quotedOnLine(calls, third).?);
}

const io_header =
    \\enum linea_io_category {
    \\    LINEA_IO_OTHER = 0,
    \\    LINEA_IO_NOT_FOUND = 1,
    \\    LINEA_IO_TIMED_OUT = 2
    \\};
;
const io_std =
    \\pub enum IoCategory {
    \\    Other,
    \\    NotFound,
    \\    NoProgress,
    \\    TimedOut,
    \\}
    \\let category: IoCategory = match linea_io_category(code) {
    \\    1 => .NotFound,
    \\    2 => .TimedOut,
    \\    _ => .Other,
    \\}
;

test "io categories the runtime numbers and std reads agree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const found = source.ioCategoryDisagreements(arena.allocator(), io_header, io_std);
    try testing.expectEqual(@as(usize, 0), found.len);
}

test "an io category numbered differently on the two sides is reported" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The runtime renumbers a category.
    const renumbered = std.mem.replaceOwned(u8, gpa, io_header, "TIMED_OUT = 2", "TIMED_OUT = 3") catch unreachable;
    try testing.expect(source.ioCategoryDisagreements(gpa, renumbered, io_std).len > 0);

    // The runtime gains a category std never maps: it would read as Other.
    const grown = std.mem.replaceOwned(u8, gpa, io_header, "TIMED_OUT = 2", "TIMED_OUT = 2,\n    LINEA_IO_NO_SPACE = 3") catch unreachable;
    try testing.expect(source.ioCategoryDisagreements(gpa, grown, io_std).len > 0);

    // Std swaps two arms.
    const swapped = std.mem.replaceOwned(u8, gpa, io_std, "1 => .NotFound", "1 => .TimedOut") catch unreachable;
    try testing.expect(source.ioCategoryDisagreements(gpa, io_header, swapped).len > 0);

    // Std keeps an arm for a number the runtime dropped.
    const stale = std.mem.replaceOwned(u8, gpa, io_std, "_ => .Other", "7 => .Other,\n    _ => .Other") catch unreachable;
    try testing.expect(source.ioCategoryDisagreements(gpa, io_header, stale).len > 0);

    // Std drops the member a category maps to.
    const dropped = std.mem.replaceOwned(u8, gpa, io_std, "    TimedOut,\n}\nlet", "}\nlet") catch unreachable;
    try testing.expect(source.ioCategoryDisagreements(gpa, io_header, dropped).len > 0);

    // A text without the shape the gate reads is a disagreement, not a pass.
    try testing.expect(source.ioCategoryDisagreements(gpa, "", io_std).len > 0);
    try testing.expect(source.ioCategoryDisagreements(gpa, io_header, "").len > 0);
}

/// A runtime function as its source declares it.
const Declared = struct {
    symbol: []const u8,
    parameters: []const runtime_symbols.Parameter,
    result: runtime_symbols.Scalar,
    /// Each parameter's name as the source spells it.
    names: []const []const u8 = &.{},
};

/// Whether a runtime parameter's name says it is the address of bytes the
/// runtime reads, writes or frees: `at`, `from`, `to`, or a name ending in
/// `_at`. The runtime's sources name every such parameter so, which is what
/// lets the table's `address` marks be held to them. The table in
/// `runtime_symbols.zig` is the authoritative declaration of which parameters
/// are addresses; this scan of the sources is a supplementary consistency
/// check that catches a function added to the runtime without a mark.
fn namesAddress(name: []const u8) bool {
    return std.mem.eql(u8, name, "at") or std.mem.eql(u8, name, "from") or std.mem.eql(u8, name, "to") or
        std.mem.endsWith(u8, name, "_at");
}

test "fixed-width runtime word declarations preserve the scalar and borrowed pointer ABI" {
    const no_typedefs: Typedefs = .empty;
    const word = scalarOf("uint64_t", &no_typedefs).?;
    const pointer = scalarOf("uint64_t *", &no_typedefs).?;
    try testing.expect(runtime_symbols.sameParameter(word, .{ .scalar = .u64 }));
    try testing.expect(runtime_symbols.sameParameter(pointer, .{ .scalar = .u64, .passing = .inout }));
    try testing.expect(!runtime_symbols.sameParameter(word, pointer));
    try testing.expect(scalarOf("uint64_t **", &no_typedefs) == null);
}

test "an address parameter is named as one" {
    try testing.expect(namesAddress("at"));
    try testing.expect(namesAddress("answer_at"));
    try testing.expect(namesAddress("from"));
    try testing.expect(!namesAddress("address"));
    try testing.expect(!namesAddress("attempts"));
    try testing.expect(!namesAddress("len"));
}

/// The function pointer types the runtime's headers declare, by name, and
/// the names of those declared inside a conditional block, whose shape
/// depends on a branch these gates do not evaluate.
const Typedefs = struct {
    shapes: std.StringHashMapUnmanaged(*const runtime_symbols.Callback) = .empty,
    conditional: std.StringHashMapUnmanaged(void) = .empty,

    const empty: Typedefs = .{};

    /// Whether `written` names a callback typedef declared inside a
    /// conditional block.
    fn isConditional(self: *const Typedefs, written: []const u8) bool {
        return self.conditional.contains(std.mem.trim(u8, written, " \t\n"));
    }
};

/// `text` as the declaration scan reads it, the same length: a backslash
/// that ends a line and the newline after it are replaced by spaces, so a
/// continued directive is one line, as the preprocessor joins it; every
/// comment is replaced by spaces, newlines kept, so a declaration written
/// inside one is not read; and the contents of every string and character
/// literal are replaced by spaces, quotes kept, so a `linea_` name or a `/*`
/// inside one is neither a declaration nor a comment. A literal left open at
/// the end of its line is not C, so what follows it cannot be read: `open`
/// is where the first such literal starts.
const Scanned = struct { text: []u8, open: ?usize };

fn scannable(gpa: std.mem.Allocator, text: []const u8) !Scanned {
    const out = try gpa.dupe(u8, text);
    var open: ?usize = null;
    var j: usize = 0;
    while (j + 1 < out.len) : (j += 1) {
        if (out[j] != '\\') continue;
        if (out[j + 1] == '\n') {
            out[j] = ' ';
            out[j + 1] = ' ';
        } else if (out[j + 1] == '\r' and j + 2 < out.len and out[j + 2] == '\n') {
            out[j] = ' ';
            out[j + 1] = ' ';
            out[j + 2] = ' ';
        }
    }
    var i: usize = 0;
    while (i < out.len) {
        const c = out[i];
        if (c == '"' or c == '\'') {
            const opening = i;
            i += 1;
            while (i < out.len and out[i] != c and out[i] != '\n') {
                const step: usize = if (out[i] == '\\' and i + 1 < out.len) 2 else 1;
                for (out[i .. i + step]) |*byte| byte.* = ' ';
                i += step;
            }
            if ((i >= out.len or out[i] == '\n') and open == null) open = opening;
            i += 1;
        } else if (c == '/' and i + 1 < out.len and (out[i + 1] == '/' or out[i + 1] == '*')) {
            const end = if (out[i + 1] == '/')
                std.mem.indexOfScalarPos(u8, out, i, '\n') orelse out.len
            else if (std.mem.indexOfPos(u8, out, i + 2, "*/")) |close| close + 2 else out.len;
            for (out[i..end]) |*byte| {
                if (byte.* != '\n') byte.* = ' ';
            }
            i = end;
        } else i += 1;
    }
    return .{ .text = out, .open = open };
}

/// A preprocessor directive's text after its `#` and any whitespace on either
/// side of it, such as `ifndef NAME` from `  #  ifndef NAME`, or null for a
/// line that is not a directive.
fn directive(line: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimStart(u8, line, " \t");
    if (!std.mem.startsWith(u8, trimmed, "#")) return null;
    return std.mem.trimStart(u8, trimmed[1..], " \t");
}

/// Whether `text` is the directive `name` followed by its end or whitespace.
fn isDirective(text: []const u8, name: []const u8) bool {
    if (!std.mem.startsWith(u8, text, name)) return false;
    return text.len == name.len or text[name.len] == ' ' or text[name.len] == '\t' or text[name.len] == '\r' or text[name.len] == '(';
}

/// Walks a C source's lines in order and says whether a line lies inside a
/// conditional block. Which branch of a conditional is compiled depends on the
/// platform and the build's definitions, which these gates do not evaluate,
/// so a declaration inside one could be read from a branch never compiled. A
/// header's include guard, `#ifndef NAME` with `#define NAME` on the very next
/// line, holds the whole header and is not counted. A guard written with a
/// blank line or a comment between the two is counted as a conditional, so
/// its header's declarations are reported unread rather than read. Directives are read with whitespace
/// before and after the `#`, from text `scannable` has joined.
const Conditionals = struct {
    at: usize = 0,
    depth: usize = 0,

    /// Whether the line starting at `line_start` lies inside a conditional
    /// block. Lines are asked about in increasing order, so the walk is one
    /// pass over the text.
    fn inside(self: *Conditionals, text: []const u8, line_start: usize) bool {
        while (self.at < line_start) {
            const end = std.mem.indexOfScalarPos(u8, text, self.at, '\n') orelse text.len;
            const line = text[self.at..end];
            const next = @min(end + 1, text.len);
            if (directive(line)) |d| {
                if (isDirective(d, "if") or isDirective(d, "ifdef") or isDirective(d, "ifndef")) {
                    if (!isIncludeGuard(d, text[next..])) self.depth += 1;
                } else if (isDirective(d, "endif")) {
                    if (self.depth > 0) self.depth -= 1;
                }
            }
            self.at = next;
        }
        return self.depth > 0;
    }

    fn isIncludeGuard(opening: []const u8, rest: []const u8) bool {
        if (!isDirective(opening, "ifndef")) return false;
        const name = std.mem.trim(u8, opening["ifndef".len..], " \t\r");
        const following = directive(rest[0 .. std.mem.indexOfScalar(u8, rest, '\n') orelse rest.len]) orelse return false;
        if (!isDirective(following, "define")) return false;
        return std.mem.eql(u8, std.mem.trim(u8, following["define".len..], " \t\r"), name);
    }
};

/// Every `typedef R (*name)(P, …);` written at the start of a line in `text`,
/// outside comments, read into the callback shape a table parameter names. A
/// typedef whose result or parameters this cannot read is left out, so a
/// prototype naming it does not read either. One inside a conditional block
/// is recorded only by name, so a declaration naming it is reported unread
/// and a typedef no declaration names is no failure.
fn callbackTypedefs(gpa: std.mem.Allocator, written: []const u8, out: *Typedefs) !void {
    const scanned = try scannable(gpa, written);
    // A typedef after a literal left open is not read, so a prototype naming
    // it is reported unread.
    const text = scanned.text[0 .. scanned.open orelse scanned.text.len];
    var conditionals: Conditionals = .{};
    var start: usize = 0;
    while (start < text.len) {
        const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
        const line = text[start..end];
        const line_start = start;
        start = end + 1;
        if (!std.mem.startsWith(u8, line, "typedef ")) continue;
        const pointer = std.mem.indexOf(u8, line, "(*") orelse continue;
        const name_end = std.mem.indexOfScalarPos(u8, line, pointer, ')') orelse continue;
        if (conditionals.inside(text, line_start)) {
            try out.conditional.put(gpa, line[pointer + 2 .. name_end], {});
            continue;
        }
        const open = std.mem.indexOfScalarPos(u8, line, name_end, '(') orelse continue;
        const close = std.mem.lastIndexOfScalar(u8, line, ')') orelse continue;
        if (close <= open) continue;
        const result = scalarOf(line["typedef ".len..pointer], out) orelse continue;
        var parameters: std.ArrayList(runtime_symbols.Scalar) = .empty;
        var readable = true;
        var pieces = std.mem.splitScalar(u8, line[open + 1 .. close], ',');
        while (pieces.next()) |piece| {
            const trimmed = std.mem.trim(u8, piece, " \t");
            // Callback shapes encode scalar values, including opaque runtime
            // pointers. Inout scalars cannot be represented in this shape.
            const cut = std.mem.lastIndexOfAny(u8, trimmed, " *") orelse {
                readable = false;
                break;
            };
            const spelled = if (trimmed[cut] == '*') trimmed[0 .. cut + 1] else trimmed[0..cut];
            const parameter = scalarOf(spelled, out) orelse {
                readable = false;
                break;
            };
            if (parameter.passing != .read) {
                readable = false;
                break;
            }
            try parameters.append(gpa, parameter.scalar);
        }
        if (!readable) continue;
        const shape = try gpa.create(runtime_symbols.Callback);
        shape.* = .{ .parameters = try parameters.toOwnedSlice(gpa), .result = result.scalar };
        try out.shapes.put(gpa, line[pointer + 2 .. name_end], shape);
    }
}

test "a callback typedef is read into the shape a table parameter names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var typedefs: Typedefs = .empty;
    try callbackTypedefs(gpa,
        \\typedef void (*linea_task_release)(unsigned long at, unsigned long len);
        \\typedef void (*linea_opaque)(void *argument);
        \\typedef size_t (*linea_unreadable)(unsigned long at);
        \\typedef void (*linea_by_pointer)(unsigned long at, unsigned long *len);
    , &typedefs);
    const release = scalarOf("linea_task_release", &typedefs).?;
    const two: runtime_symbols.Callback = .{ .parameters = &.{ .u64, .u64 }, .result = .unit };
    const three: runtime_symbols.Callback = .{ .parameters = &.{ .u64, .u64, .u64 }, .result = .unit };
    try testing.expect(runtime_symbols.sameParameter(release, .{ .scalar = .callback, .callback = &two }));
    try testing.expect(!runtime_symbols.sameParameter(release, .{ .scalar = .callback, .callback = &three }));
    const opaque_shape: runtime_symbols.Callback = .{ .parameters = &.{.ptr}, .result = .unit };
    try testing.expect(runtime_symbols.sameParameter(scalarOf("linea_opaque", &typedefs).?, .{ .scalar = .callback, .callback = &opaque_shape }));
    try testing.expect(scalarOf("linea_unreadable", &typedefs) == null);
    try testing.expect(scalarOf("linea_by_pointer", &typedefs) == null);
}

/// The scalar a C or Zig type spells, and whether it is passed through a
/// pointer the callee writes, or the shape of a callback a typedef in
/// `typedefs` names. Null for a spelling the table has no scalar for.
fn scalarOf(written: []const u8, typedefs: *const Typedefs) ?runtime_symbols.Parameter {
    const t = std.mem.trim(u8, written, " \t\n");
    if (typedefs.shapes.get(t)) |shape| return .{ .scalar = .callback, .callback = shape };
    const Spelling = struct { []const u8, runtime_symbols.Parameter };
    const spellings = [_]Spelling{
        .{ "uint8_t", .{ .scalar = .u8 } },
        .{ "uint64_t", .{ .scalar = .u64 } },
        .{ "int", .{ .scalar = .i32 } },
        .{ "long", .{ .scalar = .i64 } },
        .{ "unsigned long", .{ .scalar = .u64 } },
        .{ "double", .{ .scalar = .f64 } },
        .{ "const char *", .{ .scalar = .ptr } },
        .{ "char **", .{ .scalar = .ptr } },
        .{ "void *", .{ .scalar = .ptr } },
        .{ "const void *", .{ .scalar = .ptr } },
        .{ "void", .{ .scalar = .unit } },
        .{ "u8", .{ .scalar = .u8 } },
        .{ "i32", .{ .scalar = .i32 } },
        .{ "i64", .{ .scalar = .i64 } },
        .{ "u64", .{ .scalar = .u64 } },
        .{ "f64", .{ .scalar = .f64 } },
        .{ "*u64", .{ .scalar = .u64, .passing = .inout } },
        .{ "*i64", .{ .scalar = .i64, .passing = .inout } },
        .{ "unsigned long *", .{ .scalar = .u64, .passing = .inout } },
        .{ "uint64_t *", .{ .scalar = .u64, .passing = .inout } },
        .{ "long *", .{ .scalar = .i64, .passing = .inout } },
        .{ "int *", .{ .scalar = .i32, .passing = .inout } },
    };
    for (spellings) |s| if (std.mem.eql(u8, s[0], t)) return s[1];
    // A pointer to a record of the runtime's own, such as `struct linea_op *`.
    if (std.mem.startsWith(u8, t, "struct linea_") and std.mem.endsWith(u8, t, " *")) {
        const name = t["struct ".len .. t.len - " *".len];
        for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return null;
        return .{ .scalar = .ptr };
    }
    return null;
}

test "a pointer to a runtime record is a pointer, and to any other record is unread" {
    const no_typedefs: Typedefs = .empty;
    try testing.expectEqual(runtime_symbols.Scalar.ptr, scalarOf("struct linea_park *", &no_typedefs).?.scalar);
    try testing.expect(scalarOf("struct timespec *", &no_typedefs) == null);
    try testing.expect(scalarOf("struct linea_park **", &no_typedefs) == null);
    try testing.expect(scalarOf("struct linea_park * *", &no_typedefs) == null);
    try testing.expect(scalarOf("struct linea_park", &no_typedefs) == null);
}

/// Why a declaration naming a callback typedef declared inside a conditional
/// block is unread: which shape it has depends on the platform.
const conditional_callback = "it names a callback typedef declared inside a conditional block";

/// Why a runtime source could not be read as declarations, naming the symbol.
const Unread = struct { symbol: []const u8, why: []const u8 };

/// Every `linea_` function a runtime source defines or declares: C
/// prototypes and definitions and Zig `export fn`s, written at the start of a
/// line outside comments and literals.
///
/// This is a constrained source-consistency check, not a C parser: the
/// runtime symbol table in `runtime_symbols.zig` is the authoritative
/// declaration of every runtime function, and this scan only holds the
/// sources to it. It reads the shapes the runtime is written in, and where it
/// cannot classify a declaration with certainty it reports it as unread,
/// which fails the gate, rather than leaving it out. A `static` C function is private to its file and is
/// not one; one declared inside a conditional block is returned as unread. A
/// declaration of a function the compiler owns is read like any other and
/// held to `owned_functions`. Any `linea_` name at the start of
/// a declaration whose shape or types this cannot read is returned as
/// unread rather than skipped: a runtime function the table cannot be held to
/// is a failure, not an omission.
fn declaredIn(gpa: std.mem.Allocator, written: []const u8, typedefs: *const Typedefs, out: *std.ArrayList(Declared), unread: *std.ArrayList(Unread)) !void {
    return declaredInScope(gpa, written, typedefs, out, unread, false);
}

fn declaredInScope(gpa: std.mem.Allocator, written: []const u8, typedefs: *const Typedefs, out: *std.ArrayList(Declared), unread: *std.ArrayList(Unread), private_provider: bool) !void {
    const scanned = try scannable(gpa, written);
    const text = scanned.text;
    var conditionals: Conditionals = .{};
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, text, at, "linea_")) |found| {
        at = found + 1;
        const line_start = if (std.mem.lastIndexOfScalar(u8, text[0..found], '\n')) |n| n + 1 else 0;
        const head = text[line_start..found];
        // Indented, or inside a comment: a use or a description, not a
        // declaration.
        if (head.len > 0 and (head[0] == ' ' or head[0] == '\t' or head[0] == '/' or head[0] == '*' or head[0] == '#')) continue;
        if (found > 0 and (std.ascii.isAlphanumeric(text[found - 1]) or text[found - 1] == '_')) continue;
        var end = found;
        while (end < text.len and (std.ascii.isAlphanumeric(text[end]) or text[end] == '_')) end += 1;
        const symbol = text[found..end];
        if (end >= text.len or text[end] != '(') continue;
        if (scanned.open) |open| if (found > open) {
            try unread.append(gpa, .{ .symbol = symbol, .why = "it follows a string or character literal left open on its line" });
            continue;
        };
        if (std.mem.startsWith(u8, head, "static")) continue;
        // The private Metal interface is reserved but is not a language
        // call ABI. Only its registered C declarations may be skipped.
        if (private_provider and runtime_symbols.isPrivateProviderFunction(symbol)) continue;
        if (conditionals.inside(text, line_start)) {
            try unread.append(gpa, .{ .symbol = symbol, .why = "it is declared inside a conditional block" });
            continue;
        }
        const close = std.mem.indexOfScalarPos(u8, text, end, ')') orelse {
            try unread.append(gpa, .{ .symbol = symbol, .why = "its parameter list does not close" });
            continue;
        };
        const zig = std.mem.startsWith(u8, head, "export fn ") or std.mem.startsWith(u8, head, "pub export fn ");
        const result_spelling = if (zig) zig: {
            const after = text[close + 1 ..];
            const brace = std.mem.indexOfScalar(u8, after, '{') orelse {
                try unread.append(gpa, .{ .symbol = symbol, .why = "its result is not followed by a body" });
                continue;
            };
            var tail = std.mem.trim(u8, after[0..brace], " ");
            if (std.mem.startsWith(u8, tail, "callconv(.c)")) tail = std.mem.trim(u8, tail["callconv(.c)".len..], " ");
            break :zig tail;
        } else head;
        const result = scalarOf(result_spelling, typedefs) orelse {
            const why = if (typedefs.isConditional(result_spelling)) conditional_callback else "its result type is not one the table spells";
            try unread.append(gpa, .{ .symbol = symbol, .why = why });
            continue;
        };
        var parameters: std.ArrayList(runtime_symbols.Parameter) = .empty;
        var names: std.ArrayList([]const u8) = .empty;
        var unreadable: ?[]const u8 = null;
        const inner = std.mem.trim(u8, text[end + 1 .. close], " \n");
        if (inner.len > 0 and !std.mem.eql(u8, inner, "void")) {
            var pieces = std.mem.splitScalar(u8, inner, ',');
            while (pieces.next()) |piece| {
                const trimmed = std.mem.trim(u8, piece, " \t\n");
                // A C parameter is its type then its name; a Zig one is its
                // name, a colon, then its type.
                const spelled = if (std.mem.indexOfScalar(u8, trimmed, ':')) |colon|
                    trimmed[colon + 1 ..]
                else if (std.mem.lastIndexOfAny(u8, trimmed, " *")) |cut|
                    (if (trimmed[cut] == '*') trimmed[0 .. cut + 1] else trimmed[0..cut])
                else
                    trimmed;
                const parameter = scalarOf(spelled, typedefs) orelse {
                    unreadable = if (typedefs.isConditional(spelled)) conditional_callback else "a parameter type is not one the table spells";
                    break;
                };
                try parameters.append(gpa, parameter);
                const name = if (std.mem.indexOfScalar(u8, trimmed, ':')) |colon|
                    std.mem.trim(u8, trimmed[0..colon], " ")
                else if (std.mem.lastIndexOfAny(u8, trimmed, " *")) |cut|
                    trimmed[cut + 1 ..]
                else
                    "";
                try names.append(gpa, name);
            }
        }
        if (unreadable) |why| {
            try unread.append(gpa, .{ .symbol = symbol, .why = why });
            continue;
        }
        try out.append(gpa, .{ .symbol = symbol, .parameters = try parameters.toOwnedSlice(gpa), .result = result.scalar, .names = try names.toOwnedSlice(gpa) });
    }
}

test "a runtime typedef inside a comment is not read" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var typedefs: Typedefs = .empty;
    try callbackTypedefs(gpa,
        \\#ifndef LINEA_FIXTURE_H
        \\#define LINEA_FIXTURE_H
        \\/*
        \\typedef void (*linea_commented)(unsigned long at);
        \\*/
        \\typedef void (*linea_read)(unsigned long at);
        \\#endif
    , &typedefs);
    try testing.expect(scalarOf("linea_commented", &typedefs) == null);
    try testing.expect(scalarOf("linea_read", &typedefs) != null);
}

test "a declaration naming a callback typedef declared inside a conditional is unread" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const text =
        \\#if defined(__APPLE__)
        \\typedef void (*linea_task_release)(unsigned long at);
        \\#else
        \\typedef void (*linea_task_release)(unsigned long at, unsigned long len);
        \\#endif
        \\void linea_task_hand(unsigned long at, linea_task_release release);
        \\linea_task_release linea_task_releaser(void);
    ;
    var typedefs: Typedefs = .empty;
    try callbackTypedefs(gpa, text, &typedefs);
    try testing.expect(scalarOf("linea_task_release", &typedefs) == null);
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    try declaredIn(gpa, text, &typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 0), declared.items.len);
    try testing.expectEqual(@as(usize, 2), unread.items.len);
    try testing.expectEqualStrings("linea_task_hand", unread.items[0].symbol);
    try testing.expectEqualStrings(conditional_callback, unread.items[0].why);
    try testing.expectEqualStrings("linea_task_releaser", unread.items[1].symbol);
    try testing.expectEqualStrings(conditional_callback, unread.items[1].why);
}

test "a typedef inside a conditional that no declaration names is no failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const text =
        \\#if defined(SOME_PLATFORM)
        \\typedef unsigned long platform_word;
        \\typedef void (*platform_hook)(unsigned long at);
        \\#endif
        \\typedef void (*linea_read)(unsigned long at);
        \\void linea_hand(unsigned long at, linea_read read);
    ;
    var typedefs: Typedefs = .empty;
    try callbackTypedefs(gpa, text, &typedefs);
    try testing.expect(scalarOf("linea_read", &typedefs) != null);
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    try declaredIn(gpa, text, &typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 0), unread.items.len);
    try testing.expectEqual(@as(usize, 1), declared.items.len);
    try testing.expectEqualStrings("linea_hand", declared.items[0].symbol);
}

test "a runtime declaration inside a comment is not read, and one inside a conditional is unread" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const no_typedefs: Typedefs = .empty;
    try declaredIn(gpa,
        \\/*
        \\long linea_commented(int fd);
        \\*/
        \\#if LINEA_CHECK_STORAGE
        \\long linea_checked(int fd);
        \\#endif
        \\long linea_close(int fd);
    , &no_typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 1), declared.items.len);
    try testing.expectEqualStrings("linea_close", declared.items[0].symbol);
    try testing.expectEqual(@as(usize, 1), unread.items.len);
    try testing.expectEqualStrings("linea_checked", unread.items[0].symbol);
}

test "a runtime declaration inside a string or character literal is not read" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const no_typedefs: Typedefs = .empty;
    try declaredIn(gpa,
        \\static const char *text =
        \\"linea_ghost(int fd);";
        \\static const char quote = '"';
        \\long linea_close(int fd);
    , &no_typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 1), declared.items.len);
    try testing.expectEqualStrings("linea_close", declared.items[0].symbol);
    try testing.expectEqual(@as(usize, 0), unread.items.len);
}

test "a runtime declaration after a literal left open on its line is unread" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const no_typedefs: Typedefs = .empty;
    try declaredIn(gpa,
        \\long linea_before(int fd);
        \\static const char *text = "linea_ghost(int fd);
        \\long linea_after(int fd);
        \\static const char quote = 'x;
        \\long linea_close(int fd);
    , &no_typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 1), declared.items.len);
    try testing.expectEqualStrings("linea_before", declared.items[0].symbol);
    try testing.expectEqual(@as(usize, 2), unread.items.len);
    try testing.expectEqualStrings("linea_after", unread.items[0].symbol);
    try testing.expectEqualStrings("linea_close", unread.items[1].symbol);
}

test "a literal left open at the end of the text, with no newline after it, is found" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const text = "long linea_close(int fd);\nstatic const char *text = \"linea_ghost(int fd);";
    const scanned = try scannable(gpa, text);
    try testing.expectEqual(@as(?usize, std.mem.indexOfScalar(u8, text, '"')), scanned.open);
    try testing.expectEqual(text.len, scanned.text.len);
    try testing.expect(std.mem.indexOf(u8, scanned.text, "linea_ghost") == null);
    const closed = try scannable(gpa, "long linea_close(int fd);\nstatic const char *text = \"done\";");
    try testing.expectEqual(@as(?usize, null), closed.open);
}

test "a directive is read with whitespace before and after its hash" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const no_typedefs: Typedefs = .empty;
    try declaredIn(gpa,
        \\#ifndef LINEA_FIXTURE_H
        \\  #  define LINEA_FIXTURE_H
        \\long linea_close(int fd);
        \\#  if LINEA_CHECK_STORAGE
        \\long linea_checked(int fd);
        \\#  endif
        \\#endif
    , &no_typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 1), declared.items.len);
    try testing.expectEqualStrings("linea_close", declared.items[0].symbol);
    try testing.expectEqual(@as(usize, 1), unread.items.len);
    try testing.expectEqualStrings("linea_checked", unread.items[0].symbol);
}

test "a directive continued by a backslash is one line" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const no_typedefs: Typedefs = .empty;
    try declaredIn(gpa,
        \\#define LINEA_CALL(x) \
        \\linea_spliced(x)
        \\#if defined(LINEA_A) \
        \\    || defined(LINEA_B)
        \\long linea_checked(int fd);
        \\#endif
        \\long linea_close(int fd);
    , &no_typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 1), declared.items.len);
    try testing.expectEqualStrings("linea_close", declared.items[0].symbol);
    try testing.expectEqual(@as(usize, 1), unread.items.len);
    try testing.expectEqualStrings("linea_checked", unread.items[0].symbol);
}

test "a runtime declaration the table cannot read is reported, not skipped" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const no_typedefs: Typedefs = .empty;
    try declaredIn(gpa,
        \\long linea_close(int fd);
        \\size_t linea_measure(int fd);
        \\long linea_split(int fd,
        \\                 size_t length);
        \\static long linea_private(int fd) { return fd; }
        \\void linea_trap(int kind, const char *file, int line, int col) {
        \\    linea_close(1);
        \\/* linea_commented(int) */
        \\export fn linea_float64_parse(address: u64, length: u64, bits: *u64, offset: *u64) callconv(.c) u64 {
    , &no_typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 3), declared.items.len);
    try testing.expectEqualStrings("linea_close", declared.items[0].symbol);
    // A symbol the compiler owns is read like any other, so its widths are
    // compared.
    try testing.expectEqualStrings("linea_trap", declared.items[1].symbol);
    try testing.expectEqual(runtime_symbols.Scalar.ptr, declared.items[1].parameters[1].scalar);
    try testing.expectEqualStrings("linea_float64_parse", declared.items[2].symbol);
    try testing.expectEqual(runtime_symbols.Passing.inout, declared.items[2].parameters[2].passing);
    try testing.expectEqual(@as(usize, 2), unread.items.len);
    try testing.expectEqualStrings("linea_measure", unread.items[0].symbol);
    try testing.expectEqualStrings("linea_split", unread.items[1].symbol);
}

test "private provider scope admits only registered private C functions" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const prototypes =
        \\#if defined(__APPLE__)
        \\void linea_metal_close(struct linea_metal_device *device);
        \\void linea_metal_unregistered(struct linea_metal_device *device);
        \\#endif
    ;
    var typedefs: Typedefs = .empty;
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    try declaredInScope(gpa, prototypes, &typedefs, &declared, &unread, true);
    try testing.expectEqual(@as(usize, 0), declared.items.len);
    try testing.expectEqual(@as(usize, 1), unread.items.len);
    try testing.expectEqualStrings("linea_metal_unregistered", unread.items[0].symbol);
    unread.clearRetainingCapacity();
    try declaredIn(gpa, prototypes, &typedefs, &declared, &unread);
    try testing.expectEqual(@as(usize, 2), unread.items.len);
}

test "the runtime signature table is the runtime's own sources" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var declared: std.ArrayList(Declared) = .empty;
    var unread: std.ArrayList(Unread) = .empty;
    const sources = @import("runtime_sources").files;
    try testing.expect(sources.len > 0);
    // A prototype may name a typedef another header declares, so every
    // typedef is read before any prototype.
    var typedefs: Typedefs = .empty;
    for (sources) |file| try callbackTypedefs(gpa, file.text, &typedefs);
    for (sources) |file| {
        const provider = std.mem.eql(u8, file.path, "runtime/gpu_metal.c") or
            std.mem.eql(u8, file.path, "runtime/gpu_metal.h");
        if (provider) {
            for (runtime_symbols.private_provider_functions) |symbol| {
                try testing.expect(std.mem.indexOf(u8, file.text, symbol) != null);
            }
        }
        try declaredInScope(gpa, file.text, &typedefs, &declared, &unread, provider);
    }

    // Every language-callable declaration reads, so nothing the runtime provides escapes the
    // comparison below.
    for (unread.items) |u| std.debug.print("{s}: {s}\n", .{ u.symbol, u.why });
    try testing.expectEqual(@as(usize, 0), unread.items.len);

    // Every function the runtime provides is in a table, with the same
    // signature wherever the runtime declares it, and every function a table
    // says the runtime provides is in the runtime.
    for (runtime_symbols.runtime_functions ++ runtime_symbols.owned_functions) |expected| {
        if (expected.provider != .runtime) continue;
        var found = false;
        for (declared.items) |d| {
            if (!std.mem.eql(u8, d.symbol, expected.symbol)) continue;
            found = true;
            try testing.expectEqual(expected.result, d.result);
            try testing.expectEqual(expected.parameters.len, d.parameters.len);
            for (expected.parameters, d.parameters, d.names) |want, got, name| {
                if (!runtime_symbols.sameParameter(want, got)) std.debug.print("{s}: a parameter differs from the runtime's\n", .{expected.symbol});
                try testing.expect(runtime_symbols.sameParameter(want, got));
                // A parameter the runtime names as an address takes only the
                // number in an `Address` ([T-RawAddress]), so a function
                // added later cannot take a plain one.
                if (expected.declared_by == .compiler or want.scalar != .u64) continue;
                if (namesAddress(name) != want.address) std.debug.print("{s}: `{s}` is an address in one of the runtime and the table and not the other\n", .{ expected.symbol, name });
                try testing.expectEqual(namesAddress(name), want.address);
            }
        }
        if (!found) std.debug.print("the runtime does not define {s}\n", .{expected.symbol});
        try testing.expect(found);
    }
    for (declared.items) |d| {
        const listed = runtime_symbols.signatureOf(d.symbol) != null or for (runtime_symbols.owned_functions) |owned| {
            if (std.mem.eql(u8, owned.symbol, d.symbol)) break true;
        } else false;
        if (!listed) std.debug.print("{s} is not in a runtime signature table\n", .{d.symbol});
        try testing.expect(listed);
    }
}

test "the guide's chapters are the numbered files its index links to, in its order" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const index =
        \\1. [Linea in an hour](01-linea-in-an-hour.md) — the first chapter.
        \\2. [Errors](03-errors.md) — listed out of number order.
        \\The appendix, [Errors the guide shows](errors.md), is not a chapter,
        \\and neither is the [language definition](../linea-semantics.md).
        \\[Linea in an hour](01-linea-in-an-hour.md) is listed once.
        \\
    ;
    const chapters = source.guideChapters(gpa, index);
    try testing.expectEqual(@as(usize, 2), chapters.len);
    try testing.expectEqualStrings("Linea in an hour", chapters[0].name);
    try testing.expectEqualStrings("01-linea-in-an-hour.md", chapters[0].file);
    try testing.expectEqualStrings("Errors", chapters[1].name);
    try testing.expectEqualStrings("03-errors.md", chapters[1].file);

    // The gate reads the appendices beside the chapters too.
    const pages = source.guidePages(gpa, index);
    try testing.expectEqual(@as(usize, 3), pages.len);
    try testing.expectEqualStrings("01-linea-in-an-hour.md", pages[0].file);
    try testing.expectEqualStrings("03-errors.md", pages[1].file);
    try testing.expectEqualStrings("errors.md", pages[2].file);
    try testing.expectEqualStrings("Errors the guide shows", pages[2].name);
}

test "a heading's anchor is the one GitHub gives it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    try testing.expectEqualStrings("39-opaque-types", source.headingSlug(gpa, "§3.9 Opaque types"));
    try testing.expectEqualStrings("-marks-a-receiver-the-call-will-change", source.headingSlug(gpa, "`&` marks a receiver the call will change"));
    try testing.expectEqualStrings("borrows--my-result-points-into-what-you-gave-me", source.headingSlug(gpa, "`borrows` — my result points into what you gave me"));
    try testing.expectEqualStrings("let--else-bind-the-value", source.headingSlug(gpa, "`let … else`: bind the value"));
    try testing.expectEqualStrings("a-names-case", source.headingSlug(gpa, "A name's case"));
    try testing.expectEqualStrings("olá-mundo", source.headingSlug(gpa, "Olá mundo"));
}

test "a walk tells headings, pasted output and prose apart, and numbers a repeated heading" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const text =
        \\# Title
        \\Prose names [O-Leak].
        \\```linea
        \\# not a heading inside source
        \\```
        \\## Repeated
        \\```
        \\error[O-Move]: moved
        \\```
        \\## Repeated
        \\- a list item holds a block:
        \\
        \\  ```text
        \\  note[S-Continuation]: indented
        \\  ```
        \\
    ;
    var walk = source.MarkdownWalk.init(gpa, text);
    var headings: std.ArrayList([]const u8) = .empty;
    var output: std.ArrayList([]const u8) = .empty;
    while (walk.next()) |line| switch (line) {
        .heading => |h| try headings.append(gpa, h.anchor),
        .fenced => |o| if (source.diagnosticOpening(o) != null) try output.append(gpa, o),
        .prose => {},
    };
    try testing.expectEqual(@as(usize, 3), headings.items.len);
    try testing.expectEqualStrings("title", headings.items[0]);
    try testing.expectEqualStrings("repeated", headings.items[1]);
    try testing.expectEqualStrings("repeated-1", headings.items[2]);
    try testing.expectEqual(@as(usize, 2), output.items.len);
    try testing.expectEqualStrings("error[O-Move]: moved", output.items[0]);
    try testing.expectEqualStrings("  note[S-Continuation]: indented", output.items[1]);
}

test "an output line opens with a diagnostic only when it names a rule" {
    const shown = source.diagnosticOpening("  warning[N-Shadowed]: `Coffee` declares `cents`").?;
    try testing.expectEqualStrings("warning", shown.kind);
    try testing.expectEqualStrings("N-Shadowed", shown.code);
    try testing.expectEqual(@as(?source.Diagnostic, null), source.diagnosticOpening("   = help: settle it first"));
    try testing.expectEqual(@as(?source.Diagnostic, null), source.diagnosticOpening("error[not a code]: text"));
    try testing.expectEqual(@as(?source.Diagnostic, null), source.diagnosticOpening("linea: panic: called Result.unwrap"));
}

test "a line names a rule in brackets or backticks, and writes one bare otherwise" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = source.codesOnLine(gpa, "| `O-Move` | ambiguous (`[N-Ambiguous]`); see [Errors](03-errors.md), [T-Impl] and O-Leak |");
    try testing.expectEqual(@as(usize, 3), codes.named.len);
    try testing.expectEqualStrings("O-Move", codes.named[0]);
    try testing.expectEqualStrings("N-Ambiguous", codes.named[1]);
    try testing.expectEqualStrings("T-Impl", codes.named[2]);
    try testing.expectEqual(@as(usize, 1), codes.bare.len);
    try testing.expectEqualStrings("O-Leak", codes.bare[0]);
}

test "a rule code is a capital, a dash and a capitalised word" {
    try testing.expect(source.isRuleCode("O-Leak"));
    try testing.expect(source.isRuleCode("T-TryAnswer"));
    try testing.expect(!source.isRuleCode("A-Z"));
    try testing.expect(!source.isRuleCode("UTF-8"));
    try testing.expect(!source.isRuleCode("O-leak"));
    try testing.expect(!source.isRuleCode("OL-Leak"));
}

test "the first differing line of a stale page is named with both versions" {
    const d = source.firstDifference("a\nb\nc\n", "a\nB\nc\n").?;
    try testing.expectEqual(@as(usize, 2), d.number);
    try testing.expectEqualStrings("b", d.expected);
    try testing.expectEqualStrings("B", d.found);
    const short = source.firstDifference("a\nb", "a").?;
    try testing.expectEqual(@as(usize, 2), short.number);
    try testing.expectEqualStrings("(the end of the page)", short.found);
    try testing.expectEqual(@as(?source.FirstDifference, null), source.firstDifference("same\n", "same\n"));
}

test "an error pasted under any fence is shown, however the fence is written" {
    // A `console` fence, an info string after a space, a four-backtick fence
    // holding a three-backtick line, and a tilde fence each paste one error.
    // Prose after each names a code, so a fence read as still open would lose
    // that prose.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const chapters = [_]source.GuideChapter{
        .{ .name = "Fences", .file = "01-fences.md", .text =
        \\# Fences
        \\```console
        \\error[O-Move]: under console
        \\```
        \\``` text
        \\error[O-Leak]: after a space
        \\```
        \\````
        \\```
        \\error[O-Merge]: inside four backticks
        \\```
        \\````
        \\~~~
        \\error[O-Copy]: under tildes
        \\~~~
        \\Prose after every fence names [N-Ambiguous].
        \\
        },
    };
    const semantics =
        \\## §3 Names
        \\**[N-Ambiguous]** Two traits declare it.
        \\## §5 Ownership
        \\**[O-Copy]** Copy.
        \\**[O-Leak]** Leak.
        \\**[O-Merge]** Merge.
        \\**[O-Move]** Move.
        \\
    ;
    const index = source.guideErrorIndex(gpa, &chapters, semantics);
    try testing.expectEqual(@as(usize, 0), index.undefined_codes.len);
    inline for (.{ "O-Move", "O-Leak", "O-Merge", "O-Copy" }) |code| {
        try testing.expect(std.mem.indexOf(u8, index.page, "| `" ++ code ++ "` | error |") != null);
    }
    try testing.expect(std.mem.indexOf(u8, index.page, "| `N-Ambiguous` | Fences:") != null);
}

test "a misspelt code in a heading or a table cell is refused, and a bare one is unclassified" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const chapters = [_]source.GuideChapter{
        .{ .name = "Tables", .file = "01-tables.md", .text =
        \\# Tables
        \\## What [X-Bogus] means
        \\| Error | Meaning |
        \\| --- | --- |
        \\| `O-Moev` | a misspelt code in a cell |
        \\| O-Move | a code written bare in a cell |
        \\### The O-Leak heading
        \\
        },
    };
    const semantics =
        \\## §5 Ownership
        \\**[O-Leak]** Leak.
        \\**[O-Move]** Move.
        \\
    ;
    const index = source.guideErrorIndex(gpa, &chapters, semantics);
    try testing.expectEqual(@as(usize, 2), index.undefined_codes.len);
    try testing.expectEqualStrings("O-Moev", index.undefined_codes[0]);
    try testing.expectEqualStrings("X-Bogus", index.undefined_codes[1]);
    try testing.expectEqual(@as(usize, 2), index.unclassified.len);
    try testing.expectEqualStrings("O-Move", index.unclassified[0].code);
    try testing.expectEqualStrings("O-Leak", index.unclassified[1].code);
    try testing.expectEqualStrings("01-tables.md", index.unclassified[1].file);
}

test "a rule is found in the section whose paragraph opens with its bold name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const semantics =
        \\## §3 Names
        \\
        \\**[N-Case]** A declared name starts in the case its kind requires.
        \\A later mention of [N-Case] defines nothing.
        \\
        \\### §3.8 Visibility
        \\
        \\**[M-Vis]** A private name is reached only from its module.
        \\```
        \\**[S-Fake]** inside a block defines nothing
        \\```
        \\
    ;
    var rules = source.ruleSections(gpa, semantics);
    try testing.expectEqual(@as(usize, 2), rules.count());
    try testing.expectEqualStrings("3-names", rules.get("N-Case").?.anchor);
    try testing.expectEqualStrings("§3.8 Visibility", rules.get("M-Vis").?.title);
    try testing.expectEqualStrings("38-visibility", rules.get("M-Vis").?.anchor);
}

test "the error index lists each shown code once, names the unshown ones apart, and refuses an undefined one" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const chapters = [_]source.GuideChapter{
        .{ .name = "Basics", .file = "01-basics.md", .text =
        \\# Basics
        \\## Moving
        \\```
        \\error[O-Move]: `gift` has already been moved
        \\```
        \\## Again
        \\```
        \\error[O-Move]: shown a second time
        \\error[X-Nowhere]: no rule defines this
        \\```
        \\Two traits make the call ambiguous, `[N-Ambiguous]`, and [O-Move] is named too.
        \\
        },
    };
    const semantics =
        \\## §3 Names
        \\**[N-Ambiguous]** Two traits declare it.
        \\## §5 Ownership
        \\**[O-Move]** A value is taken once.
        \\
    ;
    const index = source.guideErrorIndex(gpa, &chapters, semantics);
    try testing.expectEqual(@as(usize, 1), index.undefined_codes.len);
    try testing.expectEqualStrings("X-Nowhere", index.undefined_codes[0]);
    try testing.expect(std.mem.indexOf(
        u8,
        index.page,
        "| `O-Move` | error | Basics: [Moving](01-basics.md#moving) | [§5 Ownership](../linea-semantics.md#5-ownership), at `[O-Move]` |",
    ) != null);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, index.page, "| `O-Move` |"));
    try testing.expect(std.mem.indexOf(
        u8,
        index.page,
        "| `N-Ambiguous` | Basics: [Again](01-basics.md#again) | [§3 Names](../linea-semantics.md#3-names), at `[N-Ambiguous]` |",
    ) != null);
}

const guide_chapter: source.GuideChapter = .{ .name = "Fixture", .file = "01-fixture.md" };

fn readFixture(gpa: std.mem.Allocator, text: []const u8) source.GuideReading {
    var chapter = guide_chapter;
    chapter.text = text;
    return source.readGuideChapter(gpa, chapter);
}

test "the guide gate: a program whose pasted output matches what it prints passes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\# Fixture
        \\
        \\```linea
        \\import std.io
        \\
        \\fn main() -> Result[UInt8, io.IoError] {
        \\    io.println("hi")?
        \\    .Ok(0)
        \\}
        \\```
        \\
        \\```
        \\hi
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    const program = reading.programs[0];
    try testing.expectEqual(@as(usize, 3), program.line);
    try testing.expectEqual(source.GuideCommand.run, program.command);
    try testing.expectEqualStrings("main.lin", program.files[0].path);
    try testing.expect(source.judgeGuideProgram(gpa, program, "hi\n", true) == null);
}

test "the guide gate: a program whose pasted output differs from what it prints fails with the line" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```
        \\hello
        \\world
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    const failure = source.judgeGuideProgram(gpa, reading.programs[0], "hello\nthere\n", true).?;
    try testing.expect(std.mem.indexOf(u8, failure, "01-fixture.md:1") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "line 2") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "world") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "there") != null);
}

test "the guide gate: pasted output is all of the output unless a marker says how many diagnostics it stops after" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const unmarked = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```
        \\error[T-Mismatch]: first
        \\ --> main.lin:2:5
        \\```
        \\
    ).programs[0];
    const first = "error[T-Mismatch]: first\n --> main.lin:2:5\n";
    const second = "error[N-Undefined]: second\n --> main.lin:3:5\n";
    try testing.expect(source.judgeGuideProgram(gpa, unmarked, first, true) == null);
    try testing.expect(source.judgeGuideProgram(gpa, unmarked, first ++ second, true) != null);

    const marked = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: first 1 diagnostic -->
        \\```
        \\error[T-Mismatch]: first
        \\ --> main.lin:2:5
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), marked.problems.len);
    const program = marked.programs[0];
    try testing.expectEqual(@as(?usize, 1), program.expected_first);
    try testing.expect(source.judgeGuideProgram(gpa, program, first ++ second, true) == null);
    try testing.expect(source.judgeGuideProgram(gpa, program, first, true) != null);
    try testing.expect(source.judgeGuideProgram(gpa, program, "error[T-Mismatch]: first\n --> main.lin:2:5\n   | more of the first\n", true) != null);
    try testing.expect(source.judgeGuideProgram(gpa, program, first ++ "the program's own output\n", true) != null);
    try testing.expect(source.judgeGuideProgram(gpa, program, first ++ " " ++ second, true) != null);
}

test "the guide gate: a location inside the standard library compares by file, and any other location compares whole" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const program = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```
        \\linea: panic: called Result.unwrap on Err at std/result/result.lin:394:23
        \\```
        \\
    ).programs[0];
    try testing.expect(source.judgeGuideProgram(gpa, program, "linea: panic: called Result.unwrap on Err at std/result/result.lin:401:9\n", true) == null);
    try testing.expect(source.judgeGuideProgram(gpa, program, "linea: panic: called Result.unwrap on Err at std/option/option.lin:401:9\n", true) != null);
    try testing.expect(source.judgeGuideProgram(gpa, program, "linea: panic: called Result.unwrap on Err at main.lin:401:9\n", true) != null);
}

test "the guide gate: a first-N marker counts the diagnostics it shows and sits above an output block" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const two = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: first 2 diagnostics -->
        \\```
        \\error[T-Mismatch]: first
        \\```
        \\
    ).programs[0];
    try testing.expect(source.judgeGuideProgram(gpa, two, "error[T-Mismatch]: first\nerror[N-Undefined]: second\n", true) != null);

    for ([_][]const u8{ "first 0 diagnostics", "first two diagnostics", "first 2", "first 1 diagnostics" }) |text| {
        const reading = readFixture(gpa, std.fmt.allocPrint(gpa, "<!-- guide: {s} -->\n```\nout\n```\n", .{text}) catch unreachable);
        var refused: usize = 0;
        for (reading.problems) |problem| refused += @intFromBool(std.mem.indexOf(u8, problem.message, "guide markers are") != null);
        try testing.expectEqual(@as(usize, if (std.mem.eql(u8, text, "first 1 diagnostics")) 0 else 1), refused);
    }

    const misplaced = readFixture(gpa,
        \\<!-- guide: first 1 diagnostic -->
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), misplaced.problems.len);
}

test "the guide gate: pasted errors beside an unrun program must read as diagnostics the compiler prints" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\<!-- guide: unchecked the error an edit of the program above produces -->
        \\```
        \\error[O-Move]: `distance` is lent, and this takes it
        \\  --> pace_lent.lin:10:21
        \\   |
        \\10 |     let Meters(m) = distance
        \\   |                     ^^^^^^^^ `copy` it, or declare the parameter `sink` to take it
        \\   = help: settle it first with `distance.release()`
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), reading.unrun_output.len);

    var wording: source.DiagnosticWording = .{};
    wording.addOutput(gpa,
        \\error[O-Move]: `pace` is lent, and this takes it
        \\ --> other.lin:3:9
        \\  |
        \\3 |     let Meters(m) = pace
        \\  |                     ^^^^ `copy` it, or declare the parameter `sink` to take it
        \\  = help: settle it first with `pace.release()`
    );
    try testing.expect(wording.judge(gpa, reading.unrun_output[0]) == null);

    const altered = readFixture(gpa,
        \\<!-- guide: unchecked the error an edit of the program above produces -->
        \\```
        \\error[O-Move]: `distance` is MUTATED, and this takes it
        \\  --> pace_lent.lin:10:21
        \\   |
        \\   |                     ^^^^^^^^ MUTATED WRONG HINT
        \\   = help: settle it first with `distance.release()`
        \\```
        \\
    );
    const failure = wording.judge(gpa, altered.unrun_output[0]).?;
    try testing.expect(std.mem.indexOf(u8, failure, "is MUTATED") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "MUTATED WRONG HINT") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "01-fixture.md:3") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "settle it first") == null);
}

test "the guide gate: a pasted diagnostic names the file the program is written to" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```
        \\error[T-Mismatch]: first
        \\ --> pace_lent.lin:2:5
        \\```
        \\
    );
    try testing.expectEqualStrings("pace_lent.lin", reading.programs[0].files[0].path);
    try testing.expectEqualStrings("pace_lent.lin", reading.programs[0].target);
}

test "the guide gate: a run command between a program and its output chooses the command and the file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\test "works" {
        \\}
        \\```
        \\
        \\```sh
        \\linea test tiles.lin
        \\```
        \\
        \\```
        \\ok    works
        \\
        \\1 passed, 0 failed
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(source.GuideCommand.@"test", reading.programs[0].command);
    try testing.expectEqualStrings("tiles.lin", reading.programs[0].target);
}

test "the guide gate: a skipped test summary selects the test command" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const reading = readFixture(arena.allocator(),
        \\```linea
        \\import std.testing
        \\test "needs hardware" { return .Err(testing.skip("unavailable")) }
        \\```
        \\
        \\```text
        \\SKIP  needs hardware
        \\        unavailable
        \\
        \\0 passed, 0 failed, 1 skipped
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(source.GuideCommand.@"test", reading.programs[0].command);
}

test "the guide gate: labelled files make one project that runs from its main file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`shop/menu/menu.lin`:
        \\
        \\```linea
        \\pub fn price() -> UInt64 {
        \\    3
        \\}
        \\```
        \\
        \\`shop/main.lin`:
        \\
        \\```linea
        \\import menu
        \\
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```
        \\done
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    try testing.expectEqual(@as(usize, 2), reading.programs[0].files.len);
    try testing.expectEqualStrings("shop/menu/menu.lin", reading.programs[0].files[0].path);
    try testing.expectEqualStrings("shop", reading.programs[0].target);
}

test "the guide gate: a labelled manifest joins the project it sits in" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`garden/plants/linea.json`:
        \\
        \\```json
        \\{ "kind": "library", "name": "plants" }
        \\```
        \\
        \\`garden/plants/plants.lin`:
        \\
        \\```linea
        \\pub fn days() -> UInt8 {
        \\    3
        \\}
        \\```
        \\
        \\`garden/linea.json`:
        \\
        \\```json
        \\{ "dependencies": { "plants": { "path": "plants" } } }
        \\```
        \\
        \\`garden/main.lin`:
        \\
        \\```linea
        \\import plants
        \\
        \\fn main() -> UInt8 {
        \\    plants.days()
        \\}
        \\```
        \\
        \\```json
        \\{ "an": "unlabelled block, which is prose" }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    try testing.expectEqual(@as(usize, 4), reading.programs[0].files.len);
    try testing.expectEqualStrings("garden/plants/linea.json", reading.programs[0].files[0].path);
    try testing.expectEqualStrings("garden", reading.programs[0].target);
}

test "the guide gate: a library's file with tests completes a project beside its manifest" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`plants/linea.json`:
        \\
        \\```json
        \\{ "kind": "library", "name": "plants" }
        \\```
        \\
        \\`plants/plants.lin`:
        \\
        \\```linea
        \\pub fn days() -> UInt8 {
        \\    3
        \\}
        \\
        \\test "three days" {
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    try testing.expectEqual(@as(usize, 2), reading.programs[0].files.len);
    try testing.expectEqualStrings("plants/plants.lin", reading.programs[0].target);
}

test "the guide gate: a labelled data block is a file beside the next program, not its output" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`usage.txt`:
        \\
        \\```text
        \\usage: forecast CITY
        \\```
        \\
        \\```linea
        \\fn main() -> UInt8 {
        \\    UInt8(embed("usage.txt").length())
        \\}
        \\```
        \\
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```text
        \\done
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 2), reading.programs.len);
    try testing.expectEqual(@as(usize, 2), reading.programs[0].files.len);
    try testing.expectEqualStrings("main.lin", reading.programs[0].files[0].path);
    try testing.expectEqualStrings("usage.txt", reading.programs[0].files[1].path);
    try testing.expectEqualStrings("usage: forecast CITY", reading.programs[0].files[1].text);
    // A data block joins the program after it and no other.
    try testing.expectEqual(@as(usize, 1), reading.programs[1].files.len);
    try testing.expectEqualStrings("done", reading.programs[1].expected.?);
}

test "the guide gate: a data block with no program after it is reported" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const at_end = readFixture(gpa,
        \\`orphan.txt`:
        \\
        \\```text
        \\nobody embeds this
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), at_end.problems.len);
    try testing.expectEqual(@as(usize, 3), at_end.problems[0].line);

    const before_a_fragment = readFixture(gpa,
        \\`orphan.txt`:
        \\
        \\```text
        \\nobody embeds this
        \\```
        \\
        \\```linea
        \\let x = 1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), before_a_fragment.problems.len);
    try testing.expectEqual(@as(usize, 1), before_a_fragment.programs.len);
    try testing.expectEqual(source.GuideSource.fragment, before_a_fragment.programs[0].source);
    try testing.expectEqual(@as(usize, 2), before_a_fragment.programs[0].files.len);
}

test "the guide gate: a line naming something other than a .lin file above a Linea block is prose, and the block is compiled" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\The whole of it fits in one call to
        \\`str.split_once`:
        \\
        \\```linea
        \\fn main() -> UInt8 { 0 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    try testing.expectEqual(@as(usize, 1), reading.programs[0].files.len);
    try testing.expectEqualStrings("main.lin", reading.programs[0].files[0].path);
}

test "the guide gate: a labelled block directly after a program is its output, not data" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 { 0 }
        \\```
        \\
        \\It prints what `io.print` was given, which ends
        \\`report.txt`:
        \\
        \\```
        \\done
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    try testing.expectEqualStrings("done", reading.programs[0].expected.?);
}

test "the guide gate: an unchecked program takes the data above it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const then_another = readFixture(gpa,
        \\`page.txt`:
        \\
        \\```text
        \\hello
        \\```
        \\
        \\<!-- guide: unchecked the file is shown elsewhere -->
        \\```linea
        \\fn main() -> UInt8 { UInt8(embed("page.txt").length()) }
        \\```
        \\
        \\```
        \\error[M-Embed]: something
        \\```
        \\
        \\```linea
        \\fn main() -> UInt8 { 0 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), then_another.problems.len);
    try testing.expectEqual(@as(usize, 2), then_another.programs.len);
    try testing.expectEqual(source.GuideSource.unchecked, then_another.programs[0].source);
    try testing.expectEqual(@as(usize, 2), then_another.programs[0].files.len);
    try testing.expectEqual(@as(usize, 1), then_another.programs[1].files.len);

    const at_end = readFixture(gpa,
        \\`page.txt`:
        \\
        \\```text
        \\hello
        \\```
        \\
        \\<!-- guide: unchecked reason -->
        \\```linea
        \\fn main() -> UInt8 { UInt8(embed("page.txt").length()) }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), at_end.problems.len);
    try testing.expectEqual(@as(usize, 1), at_end.programs.len);
}

test "the guide gate: a labelled manifest and C source join the project" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`tally/linea.json`:
        \\
        \\```json
        \\{ "extern": ["counter"], "native": ["counter/counter.c"] }
        \\```
        \\
        \\`tally/counter/counter.c`:
        \\
        \\```c
        \\int counter_double(int value) { return value * 2; }
        \\```
        \\
        \\`tally/counter/counter.lin`:
        \\
        \\```linea
        \\extern fn counter_double(value: Int32) -> Int32
        \\
        \\pub fn double(value: Int32) -> Int32 {
        \\    counter_double(value)
        \\}
        \\```
        \\
        \\`tally/main.lin`:
        \\
        \\```linea
        \\import counter
        \\
        \\fn main() -> UInt8 {
        \\    UInt8(counter.double(2))
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    try testing.expectEqual(@as(usize, 4), reading.programs[0].files.len);
    try testing.expectEqualStrings("tally/linea.json", reading.programs[0].files[0].path);
    // A labelled C source is a data file of the program after it, written
    // beside the project's sources wherever it sits among them.
    const carries_c = for (reading.programs[0].files) |file| {
        if (std.mem.eql(u8, file.path, "tally/counter/counter.c")) break true;
    } else false;
    try testing.expect(carries_c);
    try testing.expectEqualStrings("tally", reading.programs[0].target);
}

test "the guide gate: an unmarked fragment is checked alone as the root file of a library" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const bare = readFixture(gpa,
        \\```linea
        \\pub fn twice(n: UInt64) -> UInt64 {
        \\    n * 2
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), bare.problems.len);
    try testing.expectEqual(@as(usize, 1), bare.programs.len);
    const alone = bare.programs[0];
    try testing.expectEqual(source.GuideSource.fragment, alone.source);
    try testing.expectEqual(source.GuideCommand.check, alone.command);
    try testing.expectEqualStrings("fragment.lin", alone.target);
    try testing.expectEqual(@as(usize, 2), alone.files.len);
    try testing.expectEqualStrings("fragment.lin", alone.files[0].path);
    try testing.expectEqualStrings("linea.json", alone.files[1].path);
    try testing.expect(std.mem.indexOf(u8, alone.files[1].text, "\"library\"") != null);
    try testing.expect(std.mem.indexOf(u8, alone.files[1].text, "\"fragment\"") != null);
    try testing.expect(source.judgeGuideProgram(gpa, alone, "", true) == null);

    // Output pasted after a fragment is what checking it alone prints, and
    // the file it names is the file the fragment is written to.
    const with_output = readFixture(gpa,
        \\```linea
        \\@sealed
        \\struct Ticket {}
        \\```
        \\
        \\```
        \\error[S-Entry]: attribute names are closed
        \\ --> policies_closed.lin:1:2
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), with_output.problems.len);
    try testing.expectEqual(@as(usize, 1), with_output.programs.len);
    try testing.expectEqualStrings("policies_closed.lin", with_output.programs[0].target);
    try testing.expect(std.mem.indexOf(u8, with_output.programs[0].files[1].text, "\"policies_closed\"") != null);
    try testing.expectEqual(source.GuideCommand.check, with_output.programs[0].command);
    try testing.expect(with_output.programs[0].expected != null);
}

test "the guide gate: a fragment's own declarations may go unused, and nothing else may" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn describe(samples: UInt64) -> UInt64 {
        \\    let spare = 0
        \\    samples
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    const fragment = reading.programs[0];
    const unused_declaration =
        \\error[N-Unused]: `describe` is never used
        \\ --> fragment.lin:1:4
        \\  |
        \\1 | fn describe(samples: UInt64) -> UInt64 {
        \\  |    ^^^^^^^^ call it, or name it with a leading `_`
        \\
    ;
    try testing.expect(source.judgeGuideProgram(gpa, fragment, unused_declaration, false) == null);

    const unused_local =
        \\error[N-Unused]: `spare` is never used
        \\ --> fragment.lin:2:9
        \\  |
        \\2 |     let spare = 0
        \\  |         ^^^^^ use it, or name it with a leading `_`
        \\
    ;
    try testing.expect(source.judgeGuideProgram(gpa, fragment, unused_local, false) != null);
    const both = try std.mem.concat(gpa, u8, &.{ unused_declaration, "error[T-Mismatch]: expected `UInt64`, found `Str`\n --> fragment.lin:3:5\n" });
    try testing.expect(source.judgeGuideProgram(gpa, fragment, both, false) != null);

    // A complete program uses what it declares, so the allowance is a
    // fragment's alone.
    var program = fragment;
    program.source = .program;
    try testing.expect(source.judgeGuideProgram(gpa, program, unused_declaration, false) != null);
}

test "the guide gate: an unmarked fragment that does not check names itself and the markers that place it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\Prose.
        \\
        \\```linea
        \\let total = basket.length()
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    const failure = source.judgeGuideProgram(gpa, reading.programs[0], "error[S-Parse]: expected a declaration\n", false).?;
    try testing.expect(std.mem.indexOf(u8, failure, "01-fixture.md:3:") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "fragment") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "expected a declaration") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "<!-- guide: edit LINES -->") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "<!-- guide: excerpt PATH -->") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "<!-- guide: unchecked REASON -->") != null);
}

test "the guide gate: an edit marker applies the fragment to the program above and claims the output after it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    let a = 1
        \\    let b = 2
        \\    a + b
        \\}
        \\```
        \\
        \\Replace `b`, and add a line after it:
        \\
        \\<!-- guide: edit 3 let b = 2 -->
        \\```linea
        \\    let b = "two"
        \\```
        \\
        \\<!-- guide: edit after 3 let b = 2 -->
        \\```linea
        \\    let c = b
        \\```
        \\
        \\```
        \\error[T-Mismatch]: expected `UInt8`, found `Str`
        \\ --> two.lin:4:9
        \\```
        \\
        \\A second edit of the same program, which must check:
        \\
        \\<!-- guide: edit 2-3 let a = 1 … let b = 2 -->
        \\```linea
        \\    let a = 3
        \\    let b = 4
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 3), reading.programs.len);

    const edited = reading.programs[1];
    try testing.expectEqual(source.GuideSource.edit, edited.source);
    try testing.expectEqual(@as(usize, 12), edited.line);
    try testing.expectEqualStrings("two.lin", edited.target);
    try testing.expectEqual(source.GuideCommand.run, edited.command);
    try testing.expectEqualStrings(
        \\fn main() -> UInt8 {
        \\    let a = 1
        \\    let b = "two"
        \\    let c = b
        \\    a + b
        \\}
    , edited.files[0].text);
    try testing.expectEqual(@as(usize, 21), edited.expected_line);

    // Each run of edits starts again from the program as it is pasted.
    const again = reading.programs[2];
    try testing.expectEqual(source.GuideCommand.check, again.command);
    try testing.expectEqualStrings(
        \\fn main() -> UInt8 {
        \\    let a = 3
        \\    let b = 4
        \\    a + b
        \\}
    , again.files[0].text);

    const failure = source.judgeGuideProgram(gpa, again, "error[T-Mismatch]: no\n", false).?;
    try testing.expect(std.mem.indexOf(u8, failure, "01-fixture.md:29:") != null);
    try testing.expect(std.mem.indexOf(u8, failure, "edit") != null);
}

test "the guide gate: an edit of a project names the file it changes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`shop/prices.lin`:
        \\
        \\```linea
        \\pub fn price() -> UInt8 {
        \\    3
        \\}
        \\```
        \\
        \\`shop/main.lin`:
        \\
        \\```linea
        \\import prices
        \\
        \\fn main() -> UInt8 {
        \\    prices.price()
        \\}
        \\```
        \\
        \\<!-- guide: edit shop/prices.lin 2 3 -->
        \\```linea
        \\    4
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 2), reading.programs.len);
    const edited = reading.programs[1];
    try testing.expectEqualStrings("shop", edited.target);
    try testing.expectEqualStrings("pub fn price() -> UInt8 {\n    4\n}", edited.files[0].text);
    try testing.expectEqualStrings(reading.programs[0].files[1].text, edited.files[1].text);

    // A project has several files, so an edit of one says which.
    const unnamed = readFixture(gpa,
        \\`shop/prices.lin`:
        \\
        \\```linea
        \\pub fn price() -> UInt8 {
        \\    3
        \\}
        \\```
        \\
        \\`shop/main.lin`:
        \\
        \\```linea
        \\import prices
        \\
        \\fn main() -> UInt8 {
        \\    prices.price()
        \\}
        \\```
        \\
        \\<!-- guide: edit 2 3 -->
        \\```linea
        \\    1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), unnamed.problems.len);
    try testing.expectEqual(@as(usize, 20), unnamed.problems[0].line);
}

test "the guide gate: an edit naming a file changes the last program above with that file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\`station.lin`:
        \\
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\```linea
        \\fn main() -> UInt8 {
        \\    1
        \\}
        \\```
        \\
        \\<!-- guide: edit station.lin 2 0 -->
        \\```linea
        \\    2
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 3), reading.programs.len);
    try testing.expectEqualStrings("station.lin", reading.programs[2].target);
    try testing.expectEqualStrings("fn main() -> UInt8 {\n    2\n}", reading.programs[2].files[0].text);

    const missing = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    1
        \\}
        \\```
        \\
        \\<!-- guide: edit station.lin 2 3 -->
        \\```linea
        \\    3
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), missing.problems.len);
    try testing.expectEqual(@as(usize, 8), missing.problems[0].line);
    try testing.expectEqual(@as(usize, 1), missing.programs.len);
}

test "the guide gate: an edit's anchor holds its line number to the line it means" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const program =
        \\```linea
        \\import std.io
        \\
        \\fn main() -> Result[UInt8, io.IoError] {
        \\    // greet
        \\    io.println("hi")?
        \\    .Ok(0)
        \\}
        \\```
        \\
        \\Replace the greeting:
        \\
    ;
    const wrong_line = readFixture(gpa, program ++
        \\<!-- guide: edit 4 io.println("hi") -->
        \\```linea
        \\    io.println("hello")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), wrong_line.problems.len);
    try testing.expectEqual(@as(usize, 13), wrong_line.problems[0].line);
    try testing.expect(std.mem.indexOf(u8, wrong_line.problems[0].message, "// greet") != null);
    try testing.expectEqual(@as(usize, 1), wrong_line.programs.len);

    const right_line = readFixture(gpa, program ++
        \\<!-- guide: edit 5 io.println("hi")? -->
        \\```linea
        \\    io.println("hello")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), right_line.problems.len);
    try testing.expectEqual(@as(usize, 2), right_line.programs.len);

    // A range names its last line too, so an end that still compiles is
    // caught.
    const wrong_end = readFixture(gpa, program ++
        \\<!-- guide: edit 4-6 // greet … io.println("hi") -->
        \\```linea
        \\    io.println("hello")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), wrong_end.problems.len);
    try testing.expect(std.mem.indexOf(u8, wrong_end.problems[0].message, ".Ok(0)") != null);
    const right_end = readFixture(gpa, program ++
        \\<!-- guide: edit 4-5 // greet … io.println("hi")? -->
        \\```linea
        \\    io.println("hello")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), right_end.problems.len);

    // An anchor is the whole line, so a shorter one that also starts another
    // line does not stand for it.
    const partial = readFixture(gpa, program ++
        \\<!-- guide: edit 5 io.println( -->
        \\```linea
        \\    io.println("hello")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), partial.problems.len);
    // A trailing `…` makes it a prefix, for a line too long to write out,
    // and a prefix must say enough to tell one line from another.
    const prefix = readFixture(gpa, program ++
        \\<!-- guide: edit 5 io.println("h… -->
        \\```linea
        \\    io.println("hello")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), prefix.problems.len);
    for ([_][]const u8{ "<!-- guide: edit 5 io.… -->", "<!-- guide: edit 5 ((((((((((… -->" }) |marker| {
        const weak = readFixture(gpa, try std.mem.concat(gpa, u8, &.{ program, marker, "\n```linea\n    io.println(\"hello\")?\n```\n" }));
        try testing.expectEqual(@as(usize, 1), weak.problems.len);
        try testing.expectEqual(@as(usize, 12), weak.problems[0].line);
        try testing.expect(std.mem.indexOf(u8, weak.problems[0].message, "8") != null);
    }

    // An anchor left out is named as what the edit lacks.
    for ([_]struct { marker: []const u8, says: []const u8 }{
        .{ .marker = "<!-- guide: edit 5 -->", .says = "needs the text of line 5" },
        .{ .marker = "<!-- guide: edit after 5 -->", .says = "needs the text of line 5, which it goes after" },
        .{ .marker = "<!-- guide: edit 4-5 // greet -->", .says = "needs the text of line 4 and of line 5" },
        .{ .marker = "<!-- guide: edit after 0 import std.io -->", .says = "names no line" },
    }) |case| {
        const lacking = readFixture(gpa, try std.mem.concat(gpa, u8, &.{ program, case.marker, "\n```linea\n    io.println(\"hello\")?\n```\n" }));
        try testing.expect(lacking.problems.len >= 1);
        try testing.expectEqual(@as(usize, 12), lacking.problems[0].line);
        try testing.expect(std.mem.indexOf(u8, lacking.problems[0].message, case.says) != null);
    }

    // An insertion names the line it goes after.
    const insertion = readFixture(gpa, program ++
        \\<!-- guide: edit after 5 .Ok(0) -->
        \\```linea
        \\    io.println("again")?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), insertion.problems.len);
}

test "the guide gate: an anchor names one line of its file, and a declaration or the end names itself" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const program =
        \\```linea
        \\fn twice(n: UInt8) -> UInt8 {
        \\    n * 2
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    twice(0)
        \\}
        \\```
        \\
    ;
    // `}` closes both functions, so it cannot say which one line 3 is.
    const shared = readFixture(gpa, program ++
        \\<!-- guide: edit 3 } -->
        \\```linea
        \\}
        \\fn thrice(n: UInt8) -> UInt8 { n * 3 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), shared.problems.len);
    try testing.expectEqual(@as(usize, 11), shared.problems[0].line);
    try testing.expect(std.mem.indexOf(u8, shared.problems[0].message, "lines 3 and 7") != null);

    // A short line that no other line repeats names itself.
    const unique = readFixture(gpa, program ++
        \\<!-- guide: edit 6 twice(0) -->
        \\```linea
        \\    twice(1)
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), unique.problems.len);

    // `fn NAME` replaces that function, from its line to the `}` that ends
    // it at the start of a line.
    const declaration = readFixture(gpa, program ++
        \\<!-- guide: edit fn twice -->
        \\```linea
        \\fn twice(n: UInt8) -> UInt8 {
        \\    n + n
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), declaration.problems.len);
    try testing.expectEqualStrings(
        \\fn twice(n: UInt8) -> UInt8 {
        \\    n + n
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    twice(0)
        \\}
    , declaration.programs[1].files[0].text);
    const no_such = readFixture(gpa, program ++
        \\<!-- guide: edit fn thrice -->
        \\```linea
        \\fn thrice(n: UInt8) -> UInt8 { n * 3 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), no_such.problems.len);
    try testing.expect(std.mem.indexOf(u8, no_such.problems[0].message, "fn thrice") != null);

    // `end` appends to the file, and names no line.
    const appended = readFixture(gpa, program ++
        \\<!-- guide: edit end -->
        \\```linea
        \\fn thrice(n: UInt8) -> UInt8 { n * 3 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), appended.problems.len);
    try testing.expect(std.mem.endsWith(u8, appended.programs[1].files[0].text, "}\nfn thrice(n: UInt8) -> UInt8 { n * 3 }"));
}

test "the guide gate: an edit marker must name lines of a program above it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const no_program = readFixture(gpa,
        \\<!-- guide: edit 1 let x = 1 -->
        \\```linea
        \\let x = 1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), no_program.problems.len);
    try testing.expectEqual(@as(usize, 2), no_program.problems[0].line);
    try testing.expectEqual(@as(usize, 0), no_program.programs.len);

    const out_of_range = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: edit 2-9 0 … } -->
        \\```linea
        \\    1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), out_of_range.problems.len);
    try testing.expectEqual(@as(usize, 8), out_of_range.problems[0].line);
    try testing.expectEqual(@as(usize, 1), out_of_range.programs.len);

    const overlapping = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: edit 1-2 fn main() -> UInt8 { … 0 -->
        \\```linea
        \\fn main() -> UInt8 {
        \\```
        \\
        \\<!-- guide: edit 2 0 -->
        \\```linea
        \\    1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), overlapping.problems.len);
    try testing.expectEqual(@as(usize, 13), overlapping.problems[0].line);

    // A marker that does not parse is reported where it is written.
    for ([_][]const u8{
        "<!-- guide: edit -->",
        "<!-- guide: edit 3-2 -->",
        "<!-- guide: edit 0 -->",
        "<!-- guide: edit after -->",
        "<!-- guide: edit after two -->",
        "<!-- guide: edit 2-3 0 -->",
        "<!-- guide: edit 2 0 … 0 -->",
        "<!-- guide: edit 2 -->",
        "<!-- guide: edit after 2 -->",
        "<!-- guide: edit /abs.lin 2 -->",
    }) |marker| {
        const text = try std.mem.concat(gpa, u8, &.{ marker, "\n```linea\nlet x = 1\n```\n" });
        const malformed = readFixture(gpa, text);
        try testing.expect(malformed.problems.len > 0);
        try testing.expectEqual(@as(usize, 1), malformed.problems[0].line);
    }
}

test "the guide gate: an unchecked marker excludes a fragment and the output after it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\<!-- guide: unchecked a signature without its body -->
        \\```linea
        \\fn label(station: Station) -> Str where borrows(station)
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 1), reading.excluded);
    // The gate still checks the block, alone, to hold the marker to being
    // needed: a block that checks cleanly makes the marker stale.
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
    const sketch = reading.programs[0];
    try testing.expectEqual(source.GuideSource.unchecked, sketch.source);
    try testing.expectEqual(source.GuideCommand.check, sketch.command);
    try testing.expect(sketch.expected == null);
    try testing.expect(source.judgeGuideProgram(gpa, sketch, "error[S-Parse]: expected `{`\n", false) == null);
    const stale = source.judgeGuideProgram(gpa, sketch, "", true).?;
    try testing.expect(std.mem.indexOf(u8, stale, "01-fixture.md:2:") != null);
    try testing.expect(std.mem.indexOf(u8, stale, "<!-- guide: check REASON -->") != null);
    const unused_only =
        \\error[N-Unused]: `label` is never used
        \\ --> fragment.lin:1:4
        \\
    ;
    try testing.expect(source.judgeGuideProgram(gpa, sketch, unused_only, false) != null);
}

test "the guide gate: an explicit marker excludes a block and the output beside it, and needs a reason" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const marked = readFixture(gpa,
        \\<!-- guide: unchecked the program is an edit of the one above -->
        \\```linea
        \\fn main() -> UInt8 {
        \\    1
        \\}
        \\```
        \\
        \\```
        \\whatever it printed
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), marked.problems.len);
    try testing.expectEqual(@as(usize, 1), marked.programs.len);
    try testing.expectEqual(source.GuideSource.unchecked, marked.programs[0].source);
    try testing.expectEqual(@as(usize, 1), marked.excluded);
    try testing.expectEqual(@as(usize, 1), marked.unrun_output.len);

    const bare_marker = readFixture(gpa,
        \\<!-- guide: unchecked -->
        \\```
        \\output
        \\```
        \\
    );
    try testing.expect(bare_marker.problems.len > 0);
    try testing.expectEqual(@as(usize, 1), bare_marker.problems[0].line);
}

test "the guide gate: a program without pasted output is only checked, and output after no program is refused" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const checked = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), checked.programs.len);
    try testing.expectEqual(source.GuideCommand.check, checked.programs[0].command);
    try testing.expect(checked.programs[0].expected == null);
    try testing.expectEqual(@as(usize, 0), checked.problems.len);

    const loose = readFixture(gpa,
        \\Prose.
        \\
        \\```
        \\output that follows no program
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), loose.problems.len);
    try testing.expectEqual(@as(usize, 3), loose.problems[0].line);
}

test "the guide gate: an excerpt marker holds a fragment to consecutive lines of its file" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    try tmp.dir.createDirPath(io, "examples/guest-book");
    try tmp.dir.writeFile(
        io,
        .{
            .sub_path = "examples/guest-book/main.lin",
            .data =
            \\import std.http
            \\
            \\fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
            \\    &router.route("GET /", home)?
            \\    &router.route("POST /sign", sign)
            \\}
            \\
            \\fn main() -> UInt8 {
            \\    0
            \\}
            \\
            ,
        },
    );

    const readWithRoot = struct {
        fn call(a: std.mem.Allocator, i: std.Io, dir: std.Io.Dir, text: []const u8) source.GuideReading {
            var chapter = guide_chapter;
            chapter.text = text;
            chapter.root = .{ .io = i, .dir = dir };
            chapter.pages = &.{"docs/learn/05-pages.md"};
            return source.readGuideChapter(a, chapter);
        }
    }.call;

    const matching = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt examples/guest-book/main.lin -->
        \\```linea
        \\fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
        \\    &router.route("GET /", home)?
        \\    &router.route("POST /sign", sign)
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), matching.problems.len);
    try testing.expectEqual(@as(usize, 0), matching.programs.len);
    try testing.expectEqual(@as(usize, 1), matching.excerpts);

    // The fragment may drop an indentation every line of the file shares.
    const dedented = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt examples/guest-book/main.lin -->
        \\```linea
        \\&router.route("GET /", home)?
        \\&router.route("POST /sign", sign)
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), dedented.problems.len);
    const uneven = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt examples/guest-book/main.lin -->
        \\```linea
        \\fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
        \\&router.route("GET /", home)?
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), uneven.problems.len);

    // An excerpt of a guide page quotes a program that page compiles, never
    // one of its fragments.
    try tmp.dir.createDirPath(io, "docs/learn");
    try tmp.dir.writeFile(io, .{
        .sub_path = "docs/learn/05-pages.md",
        .data =
        \\```linea
        \\fn main() -> UInt8 {
        \\    let kept = 0
        \\    kept
        \\}
        \\```
        \\
        \\<!-- guide: unchecked a sketch -->
        \\```linea
        \\    let sketched = 0
        \\```
        \\
        ,
    });
    const from_program = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt docs/learn/05-pages.md -->
        \\```linea
        \\let kept = 0
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), from_program.problems.len);
    const from_sketch = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt docs/learn/05-pages.md -->
        \\```linea
        \\let sketched = 0
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), from_sketch.problems.len);

    // A page the index does not link is read by no gate, so it cannot vouch
    // for an excerpt.
    try tmp.dir.writeFile(io, .{ .sub_path = "docs/learn/orphan.md", .data = "```linea\nfn main() -> UInt8 {\n    let kept = 0\n    kept\n}\n```\n" });
    const from_orphan = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt docs/learn/orphan.md -->
        \\```linea
        \\let kept = 0
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), from_orphan.problems.len);
    try testing.expect(std.mem.indexOf(u8, from_orphan.problems[0].message, "README.md") != null);

    const altered = readWithRoot(gpa, io, tmp.dir,
        \\Prose.
        \\
        \\<!-- guide: excerpt examples/guest-book/main.lin -->
        \\```linea
        \\fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
        \\    &router.route("GET /", home)?
        \\    &router.route("POST /changed", sign)
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), altered.problems.len);
    try testing.expectEqual(@as(usize, 4), altered.problems[0].line);
    try testing.expect(std.mem.indexOf(u8, altered.problems[0].message, "examples/guest-book/main.lin") != null);
    // The message says where the quotation leaves the file, and what the file
    // has there.
    try testing.expect(std.mem.indexOf(u8, altered.problems[0].message, "&router.route(\"POST /changed\", sign)") != null);
    try testing.expect(std.mem.indexOf(u8, altered.problems[0].message, "&router.route(\"POST /sign\", sign)") != null);
    try testing.expect(std.mem.indexOf(u8, altered.problems[0].message, "line 5") != null);

    const missing = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt examples/guest-book/missing.lin -->
        \\```linea
        \\let x = 1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), missing.problems.len);
    try testing.expectEqual(@as(usize, 2), missing.problems[0].line);
    try testing.expect(std.mem.indexOf(u8, missing.problems[0].message, "examples/guest-book/missing.lin") != null);

    const above_sh = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt examples/guest-book/main.lin -->
        \\```sh
        \\linea run examples/guest-book
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), above_sh.problems.len);
    try testing.expectEqual(@as(usize, 2), above_sh.problems[0].line);

    const above_output = readWithRoot(gpa, io, tmp.dir,
        \\<!-- guide: excerpt examples/guest-book/main.lin -->
        \\```
        \\some output
        \\```
        \\
    );
    try testing.expect(above_output.problems.len >= 1);
    try testing.expectEqual(@as(usize, 2), above_output.problems[0].line);
}

test "the guide gate: an unused parameter on a fragment's top line is not an unused declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\pub fn total(price: UInt64, tax: UInt64) -> UInt64 { price }
        \\```
        \\
    );
    const unused_parameter =
        \\error[N-Unused]: `tax` is never used
        \\ --> fragment.lin:1:29
        \\  |
        \\1 | pub fn total(price: UInt64, tax: UInt64) -> UInt64 { price }
        \\  |                             ^^^ use it, or name it with a leading `_`
        \\
    ;
    try testing.expect(source.judgeGuideProgram(gpa, reading.programs[0], unused_parameter, false) != null);
    const unused_function =
        \\error[N-Unused]: `total` is never used
        \\ --> fragment.lin:1:8
        \\
    ;
    try testing.expect(source.judgeGuideProgram(gpa, reading.programs[0], unused_function, false) == null);
}

test "the guide gate: a labelled file no main.lin completes is reported" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const then_fragment = readFixture(gpa,
        \\`helper.lin`:
        \\
        \\```linea
        \\pub fn width() -> UInt64 {
        \\    "not a number"
        \\}
        \\```
        \\
        \\```linea
        \\pub fn height() -> UInt64 {
        \\    3
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), then_fragment.problems.len);
    try testing.expectEqual(@as(usize, 3), then_fragment.problems[0].line);
    try testing.expect(std.mem.indexOf(u8, then_fragment.problems[0].message, "helper.lin") != null);

    const at_end = readFixture(gpa,
        \\`shop/prices.lin`:
        \\
        \\```linea
        \\pub fn price() -> UInt8 {
        \\    3
        \\}
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), at_end.problems.len);
    try testing.expectEqual(@as(usize, 3), at_end.problems[0].line);
}

test "the guide gate: an edit applies to the nearest program, and an excluded one cannot take it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: unchecked the loop never ends -->
        \\```linea
        \\fn main() -> UInt8 {
        \\    while true {}
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: edit 2 while -->
        \\```linea
        \\    1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), reading.problems.len);
    try testing.expectEqual(@as(usize, 16), reading.problems[0].line);
    try testing.expect(std.mem.indexOf(u8, reading.problems[0].message, "line 8") != null);
    for (reading.programs) |program| try testing.expect(program.source != .edit);
}

test "the guide gate: an edit that changes nothing is refused" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    0
        \\}
        \\```
        \\
        \\<!-- guide: edit 2 0 -->
        \\```linea
        \\    0
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), reading.problems.len);
    try testing.expectEqual(@as(usize, 8), reading.problems[0].line);
    try testing.expectEqual(@as(usize, 1), reading.programs.len);
}

test "the guide gate: a failed edit names the block whose lines the compiler reports" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\```linea
        \\fn main() -> UInt8 {
        \\    let a = 1
        \\    let b = 2
        \\    a + b
        \\}
        \\```
        \\
        \\<!-- guide: edit 2 let a = 1 -->
        \\```linea
        \\    let a = 3
        \\```
        \\
        \\<!-- guide: edit after 3 let b = 2 -->
        \\```linea
        \\    let c = "three"
        \\    let d = c + 1
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    const edited = reading.programs[1];
    const output =
        \\error[T-Mismatch]: expected `Str`, found an integer
        \\ --> main.lin:5:17
        \\
    ;
    const failure = source.judgeGuideProgram(gpa, edited, output, false).?;
    try testing.expect(std.mem.startsWith(u8, failure, "01-fixture.md:15:"));
    // A diagnostic in lines the edits leave alone falls back to the run's
    // first block.
    const elsewhere = source.judgeGuideProgram(gpa, edited, "error[T-Mismatch]: no\n --> main.lin:1:1\n", false).?;
    try testing.expect(std.mem.startsWith(u8, elsewhere, "01-fixture.md:10:"));
}

test "the guide gate: a check marker compiles a program without running it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const reading = readFixture(gpa,
        \\<!-- guide: check the server runs until it is stopped -->
        \\```linea
        \\fn main() -> UInt8 {
        \\    while true {}
        \\    0
        \\}
        \\```
        \\
        \\```
        \\$ linea run server.lin
        \\listening
        \\```
        \\
        \\<!-- guide: edit 3 0 -->
        \\```linea
        \\    "zero"
        \\```
        \\
        \\```
        \\error[T-Mismatch]: expected `UInt8`, found `Str`
        \\ --> main.lin:3:5
        \\```
        \\
        \\<!-- guide: edit 3 0 -->
        \\```linea
        \\    1
        \\```
        \\
        \\```
        \\$ linea run server.lin
        \\stopped
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), reading.problems.len);
    try testing.expectEqual(@as(usize, 3), reading.programs.len);
    // Output that is not diagnostics is what a run prints, so it is held to
    // the compiler's wording and nothing else.
    const program = reading.programs[0];
    try testing.expectEqual(source.GuideCommand.check, program.command);
    try testing.expect(program.expected == null);
    // An edit of a program that is only checked is only checked too, and
    // diagnostics pasted after it are compared.
    const refused = reading.programs[1];
    try testing.expectEqual(source.GuideSource.edit, refused.source);
    try testing.expectEqual(source.GuideCommand.check, refused.command);
    try testing.expect(refused.expected != null);
    const accepted = reading.programs[2];
    try testing.expectEqual(source.GuideCommand.check, accepted.command);
    try testing.expect(accepted.expected == null);
    try testing.expectEqual(@as(usize, 2), reading.unrun_output.len);

    // A marker may sit between a file's label and its block.
    const labelled = readFixture(gpa,
        \\`server.lin`:
        \\
        \\<!-- guide: check the server never stops -->
        \\```linea
        \\fn main() -> UInt8 { 0 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 0), labelled.problems.len);
    try testing.expectEqualStrings("server.lin", labelled.programs[0].target);
    try testing.expect(labelled.programs[0].check_only);

    const on_fragment = readFixture(gpa,
        \\<!-- guide: check a fragment needs no run -->
        \\```linea
        \\pub fn twice(n: UInt64) -> UInt64 { n * 2 }
        \\```
        \\
    );
    try testing.expectEqual(@as(usize, 1), on_fragment.problems.len);
    try testing.expectEqual(@as(usize, 2), on_fragment.problems[0].line);

    const bare = readFixture(gpa,
        \\<!-- guide: check -->
        \\```linea
        \\fn main() -> UInt8 { 0 }
        \\```
        \\
    );
    try testing.expect(bare.problems.len > 0);
    try testing.expectEqual(@as(usize, 1), bare.problems[0].line);
}

test "the guide gate: a page's path from the repository root does not depend on the working directory" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    try testing.expectEqualStrings("docs/learn/02-x.md", try source.guidePagePath(gpa, "/repo", "/repo", "/repo/docs/learn", "02-x.md"));
    try testing.expectEqualStrings("docs/learn/02-x.md", try source.guidePagePath(gpa, "/repo", ".", "docs/learn", "02-x.md"));
    try testing.expectEqualStrings("docs/learn/02-x.md", try source.guidePagePath(gpa, "/repo/docs/learn", "/repo", ".", "02-x.md"));
    try testing.expectEqualStrings("02-x.md", try source.guidePagePath(gpa, "/elsewhere", "/repo/docs/learn", "/repo/docs/learn", "02-x.md"));
}

test "the guide gate: every Markdown page beside the index must be linked from it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const pages = source.guidePages(gpa, "1. [Basics](01-basics.md)\n[Patterns](patterns.md)\n");
    const unlinked = source.unlinkedGuidePages(gpa, pages, &.{ "README.md", "01-basics.md", "orphan.md", "patterns.md", "notes.txt" });
    try testing.expectEqual(@as(usize, 1), unlinked.len);
    try testing.expectEqualStrings("orphan.md", unlinked[0]);
}

test "a sequential run orders exactly the heavy steps its suite selects" {
    // The unit tests come first: they fail most often, and a failure stops
    // every step ordered after it.
    const full = test_roots.select(.{ .optimize = .Debug, .filtered = false });
    const all = test_roots.heavyOrder(full, .{ .properties = true, .guide = true });
    try testing.expectEqualSlices(test_roots.Heavy, &.{
        .compile_unit_tests, .unit_tests, .compile_compiler, .compile_runner,
        .corpus,             .properties, .examples,         .guide,
    }, all.slice());

    // A step the suite leaves out is not ordered, so ordering adds none.
    const without_guide = test_roots.heavyOrder(full, .{ .properties = true, .guide = false });
    for (without_guide.slice()) |heavy| try testing.expect(heavy != .guide);
    const filtered = test_roots.heavyOrder(test_roots.select(.{ .optimize = .Debug, .filtered = true }), .{ .properties = false, .guide = true });
    try testing.expectEqualSlices(test_roots.Heavy, &.{ .compile_unit_tests, .unit_tests }, filtered.slice());
    const unit = test_roots.heavyOrder(test_roots.select(.{ .suite = .unit, .optimize = .ReleaseFast, .filtered = false }), .{ .properties = false, .guide = true });
    try testing.expectEqualSlices(test_roots.Heavy, &.{ .compile_unit_tests, .unit_tests }, unit.slice());
    const conformance = test_roots.heavyOrder(test_roots.select(.{ .suite = .conformance, .optimize = .ReleaseFast, .filtered = false }), .{ .properties = false, .guide = true });
    try testing.expectEqualSlices(test_roots.Heavy, &.{ .compile_compiler, .compile_runner, .corpus, .examples }, conformance.slice());
}

test "http.serve must always default to concurrent worker execution (.Threads(128))" {
    const serve_lin = try std.Io.Dir.cwd().readFileAlloc(testing.io, "std/http/serve.lin", testing.allocator, .limited(1 << 20));
    defer testing.allocator.free(serve_lin);
    try testing.expect(servesConcurrentlyByDefault(serve_lin));
}

/// Whether the declaration of `pub fn serve` in `text`, its signature up to
/// the body's opening brace, defaults its policy to `.Threads(128)`. Another
/// function declaring that default answers nothing for `serve`.
fn servesConcurrentlyByDefault(text: []const u8) bool {
    const head = "\npub fn serve[";
    const start = std.mem.indexOf(u8, text, head) orelse return false;
    const signature_end = std.mem.indexOfScalarPos(u8, text, start + 1, '{') orelse return false;
    const signature = text[start..signature_end];
    return std.mem.indexOf(u8, signature, "policy: task.Policy = .Threads(128)") != null;
}

test "only serve's own signature answers for its default" {
    try testing.expect(servesConcurrentlyByDefault("x\npub fn serve[L](sink listener: L, policy: task.Policy = .Threads(128)) -> R {\n}"));
    try testing.expect(!servesConcurrentlyByDefault("x\npub fn serve[L](sink listener: L, policy: task.Policy = .Sequential) -> R {\n}\npub fn other(policy: task.Policy = .Threads(128)) {\n}"));
    try testing.expect(!servesConcurrentlyByDefault("x\npub fn listen_and_serve(policy: task.Policy = .Threads(128)) {\n}"));
}

test "each call a pass reports through is refused where its failure is discarded" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // One statement for each name and each receiver rule, so dropping any
    // one of them leaves its statement unrefused.
    const swallowed = [_][]const u8{
        "self.sink.add(d) catch {};",
        "sink.addError(code, file, span, message, label) catch {};",
        "self.sink.addErrorFmt(code, file, span, label, message, .{}) catch {};",
        "sink.addNote(code, file, span, message, label) catch {};",
        "self.addFix(at, kind, 0, edits) catch {};",
        "self.noteRefused(at) catch {};",
        "self.noteRefusedDemand(demand) catch {};",
        "_ = self.record(id, .poison) catch .poison;",
        "self.sealedAt(file, span, ty, what) catch {};",
        "self.explainShadowedHead(id, before) catch {};",
        "const name = self.typeName(t) catch return true;",
        "const help = self.helpName(t, &missing) catch return true;",
        "self.poisonPattern(pattern) catch {};",
        "self.settlePatternAs(pattern, ty) catch {};",
        "self.refused.put(self.gpa, id, {}) catch {};",
        "self.reportAtToken(code, at, message, label, null) catch continue;",
        "self.refuseArrayInference(ref, true) catch break;",
        "const labels = gpa.alloc(Label, 2) catch return self.record(id, .poison);",
        "const text = format(name) catch return self.recordMismatch(id);",
    };
    for (swallowed) |statement| {
        const text = try std.fmt.allocPrint(gpa, "fn check(self: *Checker) void {{\n    {s}\n}}\n", .{statement});
        const found = source.swallowedReports(gpa, .{ .path = "lsp/check.zig", .text = text });
        testing.expectEqual(@as(usize, 1), found.len) catch |err| {
            std.debug.print("not refused: {s}\n", .{statement});
            return err;
        };
    }

    const kept =
        \\fn check(self: *Checker) !void {
        \\    try self.sink.add(.{ .severity = .err, .message = "no" });
        \\    self.sink.addErrorFmt(.t_bound, file, span, "label", "no", .{}) catch |err| return err;
        \\    const name = self.typeName(t) catch return error.OutOfMemory;
        \\    const value = parse(text) catch return null;
        \\    self.seen.put(self.gpa, value, {}) catch {};
        \\    self.names.add(name) catch {};
        \\    _ = self.report(.t_bound, id, "no", .{}, "label") catch @panic("OOM");
        \\}
        \\
    ;
    try testing.expectEqual(@as(usize, 0), source.swallowedReports(gpa, .{ .path = "lsp/check.zig", .text = kept }).len);
}

test "a pass file hands every error on, whatever is called" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // One statement for each form that leaves an error with no one, with
    // what the gate calls it. None is told apart by the name of the call.
    const Planted = struct { statement: []const u8, form: []const u8, callee: []const u8 };
    const discards = [_]Planted{
        .{ .statement = "self.emit(d) catch {};", .form = "catch {}", .callee = "self.emit" },
        .{ .statement = "_ = self.errExpr(at) catch return;", .form = "catch return", .callee = "self.errExpr" },
        .{ .statement = "self.checkExtern(d) catch {};", .form = "catch {}", .callee = "self.checkExtern" },
        .{ .statement = "self.walk(d) catch |err| switch (err) { error.OutOfMemory => {} };", .form = "catch |…| that does not return the error", .callee = "self.walk" },
        .{ .statement = "(self.sink.addErrorFmt(code, file, span, label, message, .{})) catch {};", .form = "catch {}", .callee = "" },
        .{ .statement = "if (self.sink.addErrorFmt(code, file, span, label, message, .{})) |_| {} else |_| {}", .form = "else |…| that does not return the error", .callee = "else" },
        .{ .statement = "diagnostics.add(d) catch {};", .form = "catch {}", .callee = "diagnostics.add" },
        .{ .statement = "made catch {};", .form = "catch {}", .callee = "made" },
        .{ .statement = "for (items) |item| self.visit(item) catch continue;", .form = "catch continue", .callee = "self.visit" },
        .{ .statement = "while (true) self.step() catch break;", .form = "catch break", .callee = "self.step" },
        .{ .statement = "const count = self.count(d) catch 0;", .form = "catch with a value", .callee = "self.count" },
        .{ .statement = "const found = self.find(d) catch null;", .form = "catch with a value", .callee = "self.find" },
        .{ .statement = "const text = render(d) catch unreachable;", .form = "catch unreachable", .callee = "render" },
        .{ .statement = "self.visit(d) catch { self.failed = true; };", .form = "catch { … } that does not return an error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch |err| { self.failure = err; };", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "if (self.find(d)) |found| use(found) else |err| log(err);", .form = "else |…| that does not return the error", .callee = "else" },
        // A return on one path leaves the others reaching the end.
        .{ .statement = "self.visit(d) catch |err| { if (self.strict) return err; };", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch |err| { if (self.strict) { return err; } };", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch |err| { return err; self.undo(); };", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch { if (self.strict) return error.OutOfMemory; };", .form = "catch { … } that does not return an error", .callee = "self.visit" },
        // `unreachable` after a call that can fail is undefined behaviour
        // in a ReleaseFast build, in every spelling.
        .{ .statement = "self.visit(d) catch { unreachable; };", .form = "catch { … } that does not return an error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch { self.undo(); unreachable; };", .form = "catch { … } that does not return an error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch |err| unreachable;", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch |_| unreachable;", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch |err| { self.undo(); unreachable; };", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "if (self.find(d)) |found| use(found) else |_| unreachable;", .form = "else |…| that does not return the error", .callee = "else" },
        .{ .statement = "self.walk(d) catch |err| switch (err) { error.OutOfMemory => unreachable, else => return err };", .form = "catch |…| that does not return the error", .callee = "self.walk" },
        .{ .statement = "self.walk(d) catch |err| switch (err) { error.OutOfMemory, error.Refused => unreachable, else => return err };", .form = "catch |…| that does not return the error", .callee = "self.walk" },
        .{ .statement = "self.walk(d) catch |err| switch (err) { error.OutOfMemory => return err, else => unreachable };", .form = "catch |…| that does not return the error", .callee = "self.walk" },
        // An `unreachable` on any path of the handler is reached when the
        // call fails, whatever the handler ends in.
        .{ .statement = "self.visit(d) catch |err| { if (self.strict) unreachable; return err; };", .form = "catch |…| that does not return the error", .callee = "self.visit" },
        .{ .statement = "self.visit(d) catch { if (self.strict) unreachable; return error.OutOfMemory; };", .form = "catch { … } that does not return an error", .callee = "self.visit" },
        .{ .statement = "self.walk(d) catch |err| switch (err) { error.OutOfMemory => {}, else => return err };", .form = "catch |…| that does not return the error", .callee = "self.walk" },
        .{ .statement = "self.walk(d) catch |err| switch (err) { error.Refused => return err, else => {} };", .form = "catch |…| that does not return the error", .callee = "self.walk" },
    };
    for (discards) |planted| {
        const text = try std.fmt.allocPrint(gpa, "fn check(self: *Checker) void {{\n    {s}\n}}\n", .{planted.statement});
        const found = source.discardedFailures(gpa, .{ .path = "sema/check.zig", .text = text });
        errdefer std.debug.print("not refused as planted: {s}\n", .{planted.statement});
        try testing.expectEqual(@as(usize, 1), found.len);
        try testing.expectEqualStrings(planted.form, found[0].form);
        try testing.expectEqualStrings(planted.callee, found[0].callee);
        try testing.expectEqualStrings("check", found[0].function);
        try testing.expectEqual(@as(usize, 2), found[0].line);
    }

    // Each of these hands the error on, or stops the process.
    const kept = [_][]const u8{
        "try self.emit(d);",
        "self.emit(d) catch |err| return err;",
        "self.emit(d) catch |err| { self.undo(); return err; };",
        "self.emit(d) catch return error.OutOfMemory;",
        "self.emit(d) catch { self.undo(); return error.OutOfMemory; };",
        "self.walk(d) catch |err| switch (err) { error.OutOfMemory => return error.OutOfMemory, error.Refused => return };",
        "self.emit(d) catch @panic(\"OOM\");",
        "if (self.find(d)) |found| use(found) else |err| return err;",
        "self.emit(d) catch |err| { if (self.strict) self.undo(); return err; };",
        // `@panic` stops the process, a defined end, in every spelling.
        "self.emit(d) catch { @panic(\"OOM\"); };",
        "self.emit(d) catch { self.undo(); @panic(\"OOM\"); };",
        "self.emit(d) catch |err| @panic(@errorName(err));",
        "self.emit(d) catch |err| { self.undo(); @panic(@errorName(err)); };",
        "if (self.find(d)) |found| use(found) else |_| @panic(\"OOM\");",
        "self.walk(d) catch |err| switch (err) { error.OutOfMemory => @panic(\"OOM\"), else => return err };",
        // A prong hands the error on through its own capture, from a block,
        // or among the other errors it names.
        "self.walk(d) catch |err| switch (err) { error.OutOfMemory => |oom| return oom, else => {} };",
        "self.walk(d) catch |err| switch (err) { error.OutOfMemory => { return err; }, else => {} };",
        "self.walk(d) catch |err| switch (err) { error.Refused, error.OutOfMemory => return err, else => {} };",
        "self.walk(d) catch |err| switch (err) { error.Refused => {}, else => return err };",
        "self.walk(d) catch |err| switch (err) { error.OutOfMemory => return err, error.Refused => {} };",
        "const found = self.find(d) orelse return;",
    };
    for (kept) |statement| {
        const text = try std.fmt.allocPrint(gpa, "fn check(self: *Checker) !void {{\n    {s}\n}}\n", .{statement});
        const found = source.discardedFailures(gpa, .{ .path = "sema/check.zig", .text = text });
        errdefer std.debug.print("refused: {s}\n", .{statement});
        try testing.expectEqual(@as(usize, 0), found.len);
    }

    // A test is not a pass: it may look at the error it provoked.
    const in_a_test =
        \\test "a refused allocation is reported" {
        \\    sink.add(d) catch {};
        \\}
        \\
        \\fn helper(sink: *Sink) void {
        \\    sink.add(d) catch {};
        \\}
        \\
    ;
    const outside = source.discardedFailures(gpa, .{ .path = "diagnostics/sink.zig", .text = in_a_test });
    try testing.expectEqual(@as(usize, 1), outside.len);
    try testing.expectEqualStrings("helper", outside[0].function);

    // Only a file of a pass is held to it.
    try testing.expect(source.isPassFile("sema/typecheck.zig"));
    try testing.expect(source.isPassFile("ownership/check.zig"));
    try testing.expect(source.isPassFile("diagnostics/sink.zig"));
    try testing.expect(!source.isPassFile("driver/loader.zig"));
    try testing.expect(!source.isPassFile("lsp/server.zig"));
    try testing.expect(!source.isPassFile("conformance_main.zig"));
}

test "a discard in a pass file is explained by exactly one named exception" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const files = [_]source.SourceFile{
        .{ .path = "sema/fold.zig", .text = "fn add(a: u8, b: u8) ?u8 {\n    return std.math.add(u8, a, b) catch null;\n}\n" },
        .{ .path = "driver/load.zig", .text = "fn read(path: []const u8) ?[]u8 {\n    return open(path) catch null;\n}\n" },
    };
    const explains: source.DiscardAllowed = .{ .path = "sema/fold.zig", .function = "add", .callee = "std.math.add", .reason = "overflow is the answer" };
    try testing.expectEqual(@as(usize, 0), source.unexplainedDiscards(gpa, &files, &.{explains}).len);

    // With no entry the discard is refused, and the file outside the passes
    // is not read.
    const unexplained = source.unexplainedDiscards(gpa, &files, &.{});
    try testing.expectEqual(@as(usize, 1), unexplained.len);
    try testing.expectEqualStrings(
        "sema/fold.zig, line 2: `catch with a value` after `std.math.add` in `add` hands the error to no one; propagate it, or name this place in `discards_allowed` with why nothing is lost",
        unexplained[0],
    );

    // An entry is for one file, one function and one call.
    for ([_]source.DiscardAllowed{
        .{ .path = "sema/other.zig", .function = "add", .callee = "std.math.add", .reason = "" },
        .{ .path = "sema/fold.zig", .function = "sub", .callee = "std.math.add", .reason = "" },
        .{ .path = "sema/fold.zig", .function = "add", .callee = "std.math.sub", .reason = "" },
    }) |other| {
        // The discard is unexplained, and the entry explains nothing.
        try testing.expectEqual(@as(usize, 2), source.unexplainedDiscards(gpa, &files, &.{other}).len);
    }

    // An entry excuses the number of discards it states, in either direction:
    // a second one in the same function needs the reason to hold for it too.
    const twice = [_]source.SourceFile{
        .{ .path = "sema/fold.zig", .text = "fn add(a: u8, b: u8) ?u8 {\n    const once = std.math.add(u8, a, b) catch null;\n    _ = once;\n    return std.math.add(u8, b, a) catch null;\n}\n" },
    };
    const counted = source.unexplainedDiscards(gpa, &twice, &.{explains});
    try testing.expectEqual(@as(usize, 1), counted.len);
    try testing.expectEqualStrings(
        "sema/fold.zig: `discards_allowed` excuses 1 discard(s) after `std.math.add` in `add`, and the function holds 2; each one needs the reason to hold for it",
        counted[0],
    );
    var both = explains;
    both.sites = 2;
    try testing.expectEqual(@as(usize, 0), source.unexplainedDiscards(gpa, &twice, &.{both}).len);
    try testing.expectEqual(@as(usize, 1), source.unexplainedDiscards(gpa, &files, &.{both}).len);

    // Two functions of one name in a file are told apart by their order.
    const named_twice = [_]source.SourceFile{
        .{ .path = "sema/keys.zig", .text = "const A = struct {\n    fn hash(k: u8) u8 {\n        return k;\n    }\n};\nconst B = struct {\n    fn hash(k: u8) u8 {\n        return std.math.add(u8, k, 1) catch 0;\n    }\n};\n" },
    };
    const second: source.DiscardAllowed = .{ .path = "sema/keys.zig", .function = "hash#2", .callee = "std.math.add", .reason = "overflow is the answer" };
    try testing.expectEqual(@as(usize, 0), source.unexplainedDiscards(gpa, &named_twice, &.{second}).len);
    var first = second;
    first.function = "hash#1";
    try testing.expectEqual(@as(usize, 2), source.unexplainedDiscards(gpa, &named_twice, &.{first}).len);
    var bare = second;
    bare.function = "hash";
    try testing.expectEqual(@as(usize, 2), source.unexplainedDiscards(gpa, &named_twice, &.{bare}).len);

    // An entry that explains nothing is refused, so the list never outlives
    // the code it excuses.
    const stale = source.unexplainedDiscards(gpa, &files, &.{ explains, .{ .path = "sema/fold.zig", .function = "gone", .callee = "std.math.add", .reason = "" } });
    try testing.expectEqual(@as(usize, 1), stale.len);
    try testing.expectEqualStrings("sema/fold.zig: `discards_allowed` names `std.math.add` in `gone`, where no error is discarded", stale[0]);
}

test "the passes discard no error but where an exception names it, and every exception is needed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const files = source.compilerSource(gpa, testing.io, std.Io.Dir.cwd(), "src");
    const wrong = source.unexplainedDiscards(gpa, files, &source.discards_allowed);
    for (wrong) |each| std.debug.print("{s}\n", .{each});
    try testing.expectEqual(@as(usize, 0), wrong.len);

    // Each entry gives a reason, and without any one of them the source it
    // excuses is refused.
    for (source.discards_allowed, 0..) |entry, skipped| {
        try testing.expect(entry.reason.len != 0);
        var rest: std.ArrayList(source.DiscardAllowed) = .empty;
        for (source.discards_allowed, 0..) |other, at| {
            if (at != skipped) try rest.append(gpa, other);
        }
        try testing.expect(source.unexplainedDiscards(gpa, files, rest.items).len != 0);
        // And with one site more or fewer than the function holds.
        for ([_]u32{ entry.sites + 1, entry.sites - 1 }) |sites| {
            var changed = try gpa.dupe(source.DiscardAllowed, &source.discards_allowed);
            changed[skipped].sites = sites;
            try testing.expect(source.unexplainedDiscards(gpa, files, changed).len != 0);
        }
    }
}

test "the package holds every top-level path the build reads" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const io = testing.io;
    const cwd = std.Io.Dir.cwd();

    // What `zig fetch` keeps of the repository: the strings `.paths` lists.
    const zon = try cwd.readFileAlloc(io, "build.zig.zon", gpa, .limited(1 << 16));
    const listed_at = std.mem.indexOf(u8, zon, ".paths") orelse return error.TestUnexpectedResult;
    var packaged: std.StringHashMapUnmanaged(void) = .empty;
    for (try stringLiterals(gpa, zon[listed_at..])) |path| try packaged.put(gpa, path, {});

    // The repository's own top-level entries, as git tracks them, so a cache
    // or an output beside them is not taken for something the build reads.
    const tracked = try std.process.run(gpa, io, .{ .argv = &.{ "git", "ls-files", "-z" } });
    try testing.expectEqual(std.process.Child.Term{ .exited = 0 }, tracked.term);
    var top: std.StringHashMapUnmanaged(void) = .empty;
    var files = std.mem.tokenizeScalar(u8, tracked.stdout, 0);
    while (files.next()) |file| try top.put(gpa, file[0 .. std.mem.indexOfScalar(u8, file, '/') orelse file.len], {});

    // Every path the build script and the gates it imports name, by the
    // top-level entry it starts with.
    var readers: std.ArrayList([]const u8) = .empty;
    try readers.append(gpa, "build.zig");
    var build_dir = try cwd.openDir(io, "build", .{ .iterate = true });
    defer build_dir.close(io);
    var entries = build_dir.iterate();
    while (try entries.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".zig") or std.mem.endsWith(u8, entry.name, "_test.zig")) continue;
        try readers.append(gpa, try std.fmt.allocPrint(gpa, "build/{s}", .{entry.name}));
    }
    var missing = false;
    for (readers.items) |reader| {
        const text = try cwd.readFileAlloc(io, reader, gpa, .limited(1 << 22));
        for (try stringLiterals(gpa, text)) |literal| {
            const first = literal[0 .. std.mem.indexOfScalar(u8, literal, '/') orelse literal.len];
            if (!top.contains(first) or packaged.contains(first)) continue;
            std.debug.print("{s} names \"{s}\", and build.zig.zon's paths leave out \"{s}\"\n", .{ reader, literal, first });
            missing = true;
        }
    }
    try testing.expect(!missing);
}

/// The contents of every plain string literal in `text`.
fn stringLiterals(gpa: std.mem.Allocator, text: []const u8) ![]const []const u8 {
    const z = try gpa.dupeZ(u8, text);
    var tokens: std.zig.Tokenizer = .init(z);
    var out: std.ArrayList([]const u8) = .empty;
    while (true) {
        const token = tokens.next();
        switch (token.tag) {
            .eof => break,
            .string_literal => {
                const quoted = z[token.loc.start..token.loc.end];
                if (quoted.len >= 2) try out.append(gpa, quoted[1 .. quoted.len - 1]);
            },
            else => {},
        }
    }
    return out.items;
}
