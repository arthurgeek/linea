const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
const slow_tests = @import("../support/slow_tests.zig");

/// Syntax-only dumps stay Debug-only. Semantic/native inspection is available
/// in every compiler mode and is grouped separately in command help.
const expose_dumps = builtin.mode == .Debug;

const source_mod = @import("../support/source.zig");
const FileTable = @import("../support/source.zig").FileTable;
const Source = source_mod.Source;
const Sink = @import("../diagnostics/sink.zig").Sink;
const Interner = @import("../support/interner.zig").Interner;
const render = @import("../diagnostics/render.zig");
const render_json = @import("../diagnostics/render_json.zig");
const token = @import("../lexer/token.zig");
const tokenize = @import("../lexer/lexer.zig").tokenize;
const dumpAst = @import("../syntax/dump.zig").dumpAst;
const dumpExpanded = @import("../syntax/expanded_dump.zig").dumpExpanded;
const generated_text = @import("../sema/generated_text.zig");
const lexer_dump = @import("../lexer/dump.zig");
const lower = @import("../mir/lower.zig").lowerProgram;
const Purpose = @import("../mir/lower.zig").Purpose;
const runner = @import("runner.zig");

/// Preserve ordinary entry-point loading. A case-only inspection then asks the
/// existing loader to discover all owned case modules, including unimported
/// ones for a directory. A named file retains the loader's file-only contract.
fn loadInspection(gpa: std.mem.Allocator, io: std.Io, table: *FileTable, sink: *Sink, interner: *Interner, path: []const u8) !@import("../syntax/program.zig").Program {
    var program = try loader.loadFromDisk(gpa, io, table, sink, interner, path, .program, true, .entry);
    if (sink.hasErrors() or inspection.hasEntryPoint(&program)) return program;
    program.deinit(gpa);
    table.deinit(gpa);
    table.* = .empty;
    return loader.loadFromDisk(gpa, io, table, sink, interner, path, .benchmarks, true, .entry);
}

/// Where a test binary, or the program `run` executes, is built.
///
/// Not beside the source: a root is a directory somebody wrote, and for a
/// corpus case it is one whose contents are compared against goldens. The
/// variable a host sets is honoured so a sandbox can say where writing is
/// allowed, and `/tmp` is the fallback every POSIX host has.
fn scratchDir(environ: std.process.Environ) []const u8 {
    if (environ.getPosix("TMPDIR")) |named| {
        if (named.len > 0) return std.mem.trimEnd(u8, named, "/");
    }
    return "/tmp";
}
const mir = @import("../mir/mir.zig");

const mlir_backend = @import("../backend/mlir.zig");
fn emitMlir(gpa: std.mem.Allocator, io: std.Io, environ: std.process.Environ, writer: *std.Io.Writer, module: *const mir.Module, table: *FileTable, sink: *Sink, options: mlir_backend.Options) !?u8 {
    if (!try @import("../mir/verify.zig").verify(gpa, module, sink)) return exit_defect;
    var preparation = try @import("simd.zig").prepare(gpa, io, environ, scratchDir(environ), module, table, sink);
    defer preparation.deinit(gpa);
    if (!preparation.ready) return if (preparation.failure == .source) exit_diagnostics else exit_io;
    var selected = options;
    selected.vector_regions = preparation.selections;
    return if (try mlir_backend.emit(gpa, writer, module, table, sink, selected)) null else exit_defect;
}
const toolchain = @import("toolchain.zig");
const inspection = @import("inspection.zig");
const native_inspection = @import("native_inspection.zig");
const gpu_driver = @import("gpu.zig");
const gpu_backend = @import("../backend/gpu.zig");
const runtime_symbols = @import("../support/runtime_symbols.zig");
const loader = @import("loader.zig");
const prototypes = @import("prototypes.zig");
const library = @import("library.zig");

const Program = @import("../syntax/program.zig").Program;
const loadFromDisk = @import("loader.zig").loadFromDisk;
const loadFromMemory = @import("loader.zig").loadFromMemory;
const checkProgram = @import("loader.zig").checkProgram;
const library_cache = @import("library_cache.zig");
const annotated = @import("../fmt/annotated.zig");

pub const exit_ok: u8 = 0;
pub const exit_diagnostics: u8 = 1;
pub const exit_usage: u8 = 64;
/// A module the backend refused to emit, because it is not what emitting it
/// assumes. Its own status rather than the one a rejected program gets: the
/// file in front of the user was accepted by every rule the language states,
/// and a script cannot be asked to tell the two apart from a shared number.
pub const exit_defect: u8 = 70;
pub const exit_io: u8 = 74;

/// What a tool that started and then refused says about whose fault it is.
///
/// The two that read only generated text are judging what this compiler
/// emitted -- their pinned version rides in the same flake as the compiler,
/// so a refusal is not an installation being older than the emitter -- and a
/// refusal carries the defect status the emission verifier's own refusal
/// does. `cc` also takes what the machine provides, the runtime archive and
/// the linker's view of the world, so its failure stays an environment's. A
/// tool that could not start at all says nothing about the program and is
/// classified before this is asked.
fn refusalStatus(tool: toolchain.Tool) u8 {
    return switch (tool) {
        .mlir_opt, .mlir_translate, .llvm_opt, .spirv_val, .spirv_dis, .metal_shader_converter => exit_defect,
        .cc, .target_plan => exit_io,
    };
}

test "a refusal of generated text is a defect, and a link failure is not" {
    try std.testing.expectEqual(exit_defect, refusalStatus(.mlir_opt));
    try std.testing.expectEqual(exit_defect, refusalStatus(.mlir_translate));
    try std.testing.expectEqual(exit_defect, refusalStatus(.llvm_opt));
    try std.testing.expectEqual(exit_io, refusalStatus(.cc));
    try std.testing.expectEqual(exit_io, refusalStatus(.target_plan));
}

/// Whether a level is one a build offers. The value is passed through as
/// `-O<value>`, so what is accepted here is exactly what is spelled there, and
/// a level the tool would refuse is a usage error before anything compiles.
fn knownOptLevel(value: []const u8) bool {
    for (toolchain.levels) |k| if (std.mem.eql(u8, value, k)) return true;
    return false;
}

test "benchmarks use the build optimization default" {
    try std.testing.expectEqualStrings(defaultOptLevel(.build), defaultOptLevel(.bench));
}

test "an optimisation level is one the compiler will spell" {
    for ([_][]const u8{ "0", "1", "2", "3", "s", "z" }) |v| {
        try std.testing.expect(knownOptLevel(v));
    }
    for ([_][]const u8{ "fast", "4", "", "O2", "-O2", "S" }) |v| {
        try std.testing.expect(!knownOptLevel(v));
    }
}

/// Use the source file's stem or module directory as the default output name.
/// `prime_sieve.lin` builds `prime_sieve`; `discounts/` builds `discounts`.
/// Preserve a name such as `.lin` when removing the extension would leave it empty.
fn defaultOutputName(path: []const u8) []const u8 {
    const base = std.fs.path.basename(std.mem.trimEnd(u8, path, "/"));
    if (std.mem.endsWith(u8, base, ".lin") and base.len > ".lin".len) {
        return base[0 .. base.len - ".lin".len];
    }
    return base;
}

test "a build is named after its source" {
    try std.testing.expectEqualStrings("prime_sieve", defaultOutputName("examples/prime_sieve.lin"));
    try std.testing.expectEqualStrings("main", defaultOutputName("main.lin"));
    try std.testing.expectEqualStrings("discounts", defaultOutputName("examples/discounts/"));
    try std.testing.expectEqualStrings("discounts", defaultOutputName("examples/discounts"));
    try std.testing.expectEqualStrings(".lin", defaultOutputName(".lin"));
}

/// A writer the driver hands out.
///
/// Nothing the compiler writes is bounded by anything but the input: a token
/// is as long as the text it came from, a formatted file is longer than the
/// file it was made from, a diff writes a line and a file without newlines is
/// one line, and a failing tool's output is as long as it likes. A single call
/// asking the host to move more than it will fails with a code the standard
/// library treats as impossible -- a panic in a debug build and a
/// `WriteFailed` in a release one, which is one input with two outcomes
/// decided by optimisation level.
///
/// This is the only place the driver opens a writer, so bounding it here is
/// what leaves no route around it. A consumer is handed a `std.Io.Writer` and
/// nothing else, and stays bounded without knowing it -- including consumers
/// not written yet, which is what a rule applied at each call site cannot say.
pub const Out = struct {
    buffer: [4096]u8 = undefined,
    file: std.Io.File.Writer = undefined,
    bounded: source_mod.Piecewise = undefined,

    /// The writer for `file`. Borrows `self`, which must outlive every use of
    /// what comes back. It writes at the file's shared offset rather than at a
    /// position of its own, so standard output and standard error redirected
    /// to one file append to it in turn instead of overwriting each other.
    pub fn open(self: *Out, io: std.Io, file: std.Io.File) *std.Io.Writer {
        self.file = file.writerStreaming(io, &.{});
        self.bounded = .init(&self.file.interface, &self.buffer);
        return &self.bounded.writer;
    }

    pub fn flush(self: *Out) std.Io.Writer.Error!void {
        return self.bounded.writer.flush();
    }
};

fn dumpGpuImageInspection(gpa: std.mem.Allocator, io: std.Io, module: *const mir.Module, sink: *Sink, definitions: []const bool, program: *const @import("../syntax/expanded_program.zig").ExpandedProgram, request: inspection.Request, scratch: []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !?u8 {
    const prefix = try toolchain.uniqueTarget(gpa, io, scratch, "linea-inspection-image");
    defer gpa.free(prefix);
    var prepared = switch (try gpu_driver.prepare(gpa, io, module, sink, prefix, false, true, false)) {
        .images => |images| images,
        .defect => return exit_defect,
        .failure => |failure| return try gpuInspectionFailure(gpa, err, failure),
    };
    defer prepared.deinit(gpa);
    const images = prepared.images;

    const path = try std.fmt.allocPrint(gpa, "{s}.spv", .{prefix});
    defer gpa.free(path);
    defer std.Io.Dir.cwd().deleteFile(io, path) catch {};

    const profile = request.gpu_profile orelse .software;
    var found = false;
    for (images) |image| {
        if (!definitions[image.function.index()] and (image.other == .none or !definitions[image.other.index()])) continue;
        const bytes = (switch (profile) {
            .software => image.bytes,
            .guarded => image.guarded,
            .preserve => image.preserve,
            .@"guarded-fma" => image.guarded_fma,
            .@"preserve-fma" => image.preserve_fma,
        }) orelse continue;
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes });
        switch (try toolchain.disassembleGpuImage(gpa, io, path)) {
            .failure => |failure| return try gpuInspectionFailure(gpa, err, failure),
            .output => |assembly| {
                defer gpa.free(assembly);
                if (!found) try inspection.writeHeader(out, program, module, definitions);
                try out.print("; Device implementation {d}; production {s} image.\n", .{ image.function.index(), @tagName(profile) });
                try out.writeAll(assembly);
                found = true;
            },
        }
    }
    if (!found) {
        try err.print("error: no production {s} GPU image matches the selected source functions\n", .{@tagName(profile)});
        return exit_usage;
    }
    return null;
}

fn gpuInspectionFailure(gpa: std.mem.Allocator, err: *std.Io.Writer, failure: toolchain.Failure) !u8 {
    defer gpa.free(failure.output);
    if (failure.missing) {
        try err.print("error: '{s}' not found on PATH\n", .{failure.tool.command()});
        return exit_io;
    }
    try err.writeAll(failure.output);
    return refusalStatus(failure.tool);
}

/// Device inspection calls the production producer. The lowered and spirv
/// stages stop before image serialization and Vulkan validation.
fn dumpGpuInspection(gpa: std.mem.Allocator, io: std.Io, module: *const mir.Module, sink: *Sink, definitions: []const bool, program: *const @import("../syntax/expanded_program.zig").ExpandedProgram, request: inspection.Request, display_names: ?[]const ?[]const u8, scratch: []const u8, out: *std.Io.Writer, err: *std.Io.Writer) !?u8 {
    if (!@import("build_options").gpu) {
        try err.writeAll("error: GPU inspection is disabled in this compiler build\n");
        return exit_usage;
    }
    if (request.stage == .image)
        return dumpGpuImageInspection(gpa, io, module, sink, definitions, program, request, scratch, out, err);
    const sources = (try gpu_backend.emitAllInspected(gpa, module, sink, .{
        .definitions = definitions,
        .display_names = display_names,
        .software_bodies = request.scope == .all,
        .launch_support = request.function == null,
        .compact = request.detail == .compact,
    })) orelse return exit_defect;
    defer {
        for (sources) |source| gpa.free(source.mlir);
        gpa.free(sources);
    }
    if (sources.len == 0) {
        try err.writeAll("error: no admitted GPU implementation matches the selected source functions\n");
        return exit_usage;
    }
    try inspection.writeHeader(out, program, module, definitions);
    const prefix = try toolchain.uniqueTarget(gpa, io, scratch, "linea-inspection");
    defer gpa.free(prefix);
    for (sources, 0..) |source, i| {
        try out.print("// Device implementation {d}; required generated support is retained.\n", .{i});
        if (request.stage == .lowered) {
            try out.writeAll(source.mlir);
            continue;
        }
        const input = try std.fmt.allocPrint(gpa, "{s}-{d}.mlir", .{ prefix, i });
        defer gpa.free(input);
        const checked = try std.fmt.allocPrint(gpa, "{s}-{d}.spirv.mlir", .{ prefix, i });
        defer gpa.free(checked);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = input, .data = source.mlir });
        const failure = switch (source.format) {
            .spirv => try toolchain.checkGpuSource(gpa, io, input, checked),
            .staging => try toolchain.lowerStructuredGpuSource(gpa, io, input, checked),
        };
        if (failure) |failed| {
            const status = try gpuInspectionFailure(gpa, err, failed);
            if (!failed.missing) try err.print("note: inspection input retained at '{s}'\n", .{input});
            return status;
        }
        const text = try std.Io.Dir.cwd().readFileAlloc(io, checked, gpa, .unlimited);
        defer gpa.free(text);
        try out.writeAll(text);
        std.Io.Dir.cwd().deleteFile(io, input) catch {};
        std.Io.Dir.cwd().deleteFile(io, checked) catch {};
    }
    return null;
}

/// Renders what a compile reported. Every command that compiles renders
/// through this once: where it goes on to run what it built, before running
/// it, so its notes precede the program's own output; otherwise as it exits.
const Report = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    file: std.Io.File,
    out: *Out,
    color: ColorArg,
    error_format: ErrorFormat,

    fn emit(self: Report, table: *FileTable, sink: *Sink) !void {
        if (sink.items().len == 0) return;
        // Prepare every remaining source map before rendering.
        try table.buildMaps(self.gpa);
        const w = &self.out.bounded.writer;
        switch (self.error_format) {
            .human => {
                const use_color: render.Color = switch (self.color) {
                    .always => .always,
                    .never => .never,
                    .auto => if (self.file.isTty(self.io) catch false) .always else .never,
                };
                try render.renderAll(w, table, sink, .{ .color = use_color });
            },
            .json => try render_json.renderAllJson(w, table, sink),
        }
        try self.out.flush();
    }
};

pub const ColorArg = enum { auto, always, never };
pub const ErrorFormat = enum { human, json };

pub fn parseColor(s: []const u8) ?ColorArg {
    return std.meta.stringToEnum(ColorArg, s);
}

const cli = @import("../support/cli.zig");
const format = @import("format.zig");
const init = @import("init.zig");

/// The debugging aids, described whether or not this build offers them: a
/// build that hides one still has to be able to say which name it hid.
const debug_commands = [_]cli.Command{
    .{ .tag = .dump_tokens, .debug = true, .name = "dump-tokens", .operand = "<file>", .help = "print the token stream" },
    .{ .tag = .dump_ast, .debug = true, .name = "dump-ast", .operand = "<file>", .help = "print the syntax tree" },
};

const inspection_entry_options = [_]cli.Option{
    .{ .name = "--tests", .arity = .flag, .help = "inspect the test executable, even when main is declared" },
    .{ .name = "--benchmarks", .arity = .flag, .help = "inspect the benchmark executable, even when main is declared" },
};
const source_inspection_options = [_]cli.Option{
    .{ .name = "--scope", .arity = .value, .metavar = "user|all", .help = "source definitions to show (default: user)" },
    .{ .name = "--function", .arity = .value, .metavar = "<qualified-source-function>", .help = "show this declaration's concrete instances" },
    .{ .name = "--detail", .arity = .value, .metavar = "compact|full", .help = "presentation detail (default: compact)" },
} ++ inspection_entry_options;
const native_inspection_options = source_inspection_options ++ [_]cli.Option{optLevelOption(toolchain.build_level)};
const inspection_commands = [_]cli.Command{
    .{ .tag = .dump_expanded, .inspection = true, .name = "dump-expanded", .operand = "<path>", .help = "print generated derive files" },
    .{ .tag = .dump_mir, .inspection = true, .name = "dump-mir", .operand = "<path>", .help = "print the code that will be generated", .options = &(source_inspection_options ++ [_]cli.Option{
        .{ .name = "--explain-transfers", .arity = .flag, .help = "annotate aggregate snapshots and explicit copies" },
    }) },
    .{ .tag = .dump_inferred, .inspection = true, .name = "dump-inferred", .operand = "<path>", .help = "print the source with what the checker settled written in" },
    .{ .tag = .dump_mono, .inspection = true, .name = "dump-mono", .operand = "<path>", .help = "print the program with its generics gone", .options = &source_inspection_options },
    .{
        .tag = .dump_mlir,
        .inspection = true,
        .name = "dump-mlir",
        .operand = "<path>",
        .help = "inspect source-focused MLIR (not a standalone executable)",
        .options = &(source_inspection_options ++ [_]cli.Option{
            .{ .name = "--target", .arity = .value, .metavar = "host|gpu", .help = "backend to inspect (default: host)" },
            .{ .name = "--stage", .arity = .value, .metavar = "lowered|spirv|image", .help = "inspection stage (default: lowered, spirv and image require gpu)" },
            .{ .name = "--gpu-profile", .arity = .value, .metavar = "software|guarded|preserve|guarded-fma|preserve-fma", .help = "production image variant (default: software)" },
            .{ .name = "--locations", .arity = .flag, .help = "include inline source locations (default: off)" },
        }),
    },
    .{
        .tag = .dump_llvm,
        .inspection = true,
        .name = "dump-llvm",
        .operand = "<path>",
        .help = "inspect optimized LLVM IR (all/full preserves the raw artifact)",
        .options = &native_inspection_options,
    },
    .{
        .tag = .dump_asm,
        .inspection = true,
        .name = "dump-asm",
        .operand = "<path>",
        .help = "inspect optimized assembly (all/full preserves the raw artifact)",
        .options = &native_inspection_options,
    },
};

/// Whether `name` is a debugging aid: a command a Debug build offers and a
/// release build keeps off the command line.
///
/// A command case drives a real binary, and one naming an aid the binary does
/// not offer has nothing to assert: what a user of that build sees is a usage
/// error, not the case's subject. The conformance runner asks this rather than
/// keeping its own list of the aids, so a name that moves between the two
/// groups cannot leave the two disagreeing.
pub fn isDebuggingAid(name: []const u8) bool {
    for (debug_commands) |c| {
        if (std.mem.eql(u8, c.name, name)) return true;
    }
    return false;
}

/// The `-O` option of a command that compiles at `default` when none is named.
fn optLevelOption(comptime default: []const u8) cli.Option {
    return .{ .name = "-O", .arity = .value, .metavar = "0|1|2|3|s|z", .help = "optimisation level for the generated code (default: " ++ default ++ ")" };
}

/// The level a command compiles at when `-O` names none. `build` makes the
/// program that ships, `bench` measures that policy, and `dump-asm` prints
/// what it ships; `run` and `test` rebuild on every edit and skip the optimiser.
fn defaultOptLevel(tag: cli.Tag) []const u8 {
    return switch (tag) {
        .run, .@"test" => toolchain.run_level,
        else => toolchain.build_level,
    };
}

/// Whether a command holds the program's C declarations to the C compiler's
/// prototypes once the semantic passes accept it: every command that builds
/// the program or prints the code a build ships, which calls each C function
/// by the symbol C gives it, and `check`, which reports what `build` would.
/// The switch names every command, so a new one is decided here.
fn holdsCDeclarations(tag: cli.Tag) bool {
    return switch (tag) {
        .check, .run, .profile, .build, .@"test", .bench, .emit_mlir, .dump_mlir, .dump_llvm, .dump_asm => true,
        .fmt, .lsp, .init, .dump_tokens, .dump_ast, .dump_expanded, .dump_mir, .dump_inferred, .dump_mono => false,
    };
}

/// Links the checking allocator, which `test` always links: a use of freed
/// storage, a second disposal or a store outside an allocation aborts.
const check_storage_option: cli.Option = .{ .name = "--check-storage", .arity = .flag, .help = "abort on a use of freed storage (slower; always on for `test`)" };

/// The command line, described once. Usage text and validation are generated
/// from this, so a command cannot advertise an option it rejects or accept one
/// it does not document.
pub const spec: cli.Spec = .{
    .commands = &([_]cli.Command{
        .{
            .tag = .run,
            .name = "run",
            .operand = "<path> [-- <args>...]",
            .help = "compile a file or program root, run it, and exit as it did",
            .passthrough = true,
            .options = &.{
                optLevelOption(toolchain.run_level),
                check_storage_option,
            },
        },
        .{
            .tag = .profile,
            .name = "profile",
            .operand = "<path> [-- <args>...]",
            .help = "compile and run a program with source-correlated performance tracing",
            .passthrough = true,
            .options = &.{
                optLevelOption(toolchain.build_level),
                .{ .name = "--trace", .arity = .value, .metavar = "<path>", .help = "create a Chrome Trace JSON file (default: trace.json)" },
                .{ .name = "--gpu", .arity = .flag, .help = "include GPU runtime tracing" },
                .{ .name = "--include-call", .arity = .value, .metavar = "<name>", .help = "also trace calls whose callee contains this name (repeatable)" },
            },
        },
        .{ .tag = .check, .name = "check", .operand = "<path>", .help = "report diagnostics without generating code" },
        .{
            .tag = .emit_mlir,
            .name = "emit-mlir",
            .operand = "<path>",
            .help = "write MLIR to standard output",
            .options = &(inspection_entry_options ++ [_]cli.Option{
                .{ .name = "--filter", .arity = .value, .metavar = "<text>", .help = "with --tests, emit only tests whose names hold this text" },
            }),
        },
        .{
            .tag = .build,
            .name = "build",
            .operand = "<path>",
            .help = "compile a file or root to an executable, or a library to an object",
            .options = &.{
                .{ .name = "-o", .arity = .value, .metavar = "<path>", .help = "output path (default: the source's own name)" },
                optLevelOption(toolchain.build_level),
                .{ .name = "--keep", .arity = .flag, .help = "keep the intermediate .mlir, .mlir.llvm and .ll files" },
                check_storage_option,
            },
        },
        .{
            .tag = .fmt,
            .name = "fmt",
            .operand = "<path>...",
            .help = "rewrite source in canonical form, in place",
            .options = &.{
                .{ .name = "--stdin", .arity = .flag, .help = "read one file from stdin, write to stdout" },
                .{ .name = "--check", .arity = .flag, .help = "report what would change, writing nothing" },
            },
        },
        .{
            .tag = .bench,
            .name = "bench",
            .operand = "<root>",
            .help = "measure named benchmarks, one case at a time",
            .options = &.{
                optLevelOption(toolchain.build_level),
                .{ .name = "--filter", .arity = .value, .metavar = "<text>", .help = "measure only benchmarks whose names hold this text" },
            },
        },
        .{
            .tag = .@"test",
            .name = "test",
            .operand = "<root>",
            .help = "run every test beneath a program root",
            .options = &.{
                optLevelOption(toolchain.run_level),
                .{ .name = "--filter", .arity = .value, .metavar = "<text>", .help = "run only the tests whose names hold this text" },
                .{ .name = "--shard", .arity = .value, .metavar = "<index/count>", .help = "run one numbered share of the selected tests in name order" },
                .{ .name = "--deny-skips", .arity = .flag, .help = "fail when a selected test skips an unavailable prerequisite" },
            },
        },
        .{ .tag = .lsp, .name = "lsp", .operand = "", .help = "serve the Language Server Protocol on standard input and output", .common_options = false },
        .{
            .tag = .init,
            .name = "init",
            .common_options = false,
            .operand = "<directory>",
            .help = "start a program or library in the named directory",
            .options = &.{
                .{ .name = "--library", .arity = .flag, .help = "start a library with no entry point" },
                .{ .name = "--yes", .arity = .flag, .help = "start in a nonempty directory without prompting" },
            },
        },
    } ++ inspection_commands ++ if (expose_dumps) debug_commands else [_]cli.Command{}),
    .common = &.{
        .{ .name = "--color", .arity = .value, .metavar = "auto|always|never", .help = "colour output (default: auto)" },
        .{ .name = "--error-format", .arity = .value, .metavar = "human|json", .help = "diagnostic format (default: human)" },
    },
};

const BuildRequest = struct {
    mir: *const @import("../mir/mir.zig").Module,
    /// Emission prepares the indexes for the files its functions use.
    table: *FileTable,
    /// Where the backend says why it refused to emit. Every other failure here
    /// belongs to a tool and is quoted from that tool's own output; this one is
    /// the compiler's, so it renders with everything else the compilation had
    /// to say.
    sink: *Sink,
    out_path: []const u8,
    /// The `-O` level `cc` compiles the generated IR at.
    opt: []const u8,
    keep: bool,
    /// What to produce. A library stops at the object: it declares no entry
    /// point, so there is nothing to link a program around.
    artifact: toolchain.Artifact = .executable,
    /// Which allocator the executable links.
    storage: toolchain.Storage,
    /// The C sources and libraries the program's manifest names.
    native: []const []const u8 = &.{},
    link: []const []const u8 = &.{},
    /// The symbols C gives the program's `extern` declarations where they
    /// are not their names.
    foreign_symbols: []const mlir_backend.ForeignSymbol = &.{},
    profile: ?mlir_backend.ProfileOptions = null,
};

/// Source ownership ends before the host artifact pipeline. GPU serialization,
/// C-header probes and inspection commands still run while their source facts
/// are needed; the large host conversion/link and test children do not.
const Frontend = struct {
    arena: std.heap.ArenaAllocator,
    active: bool = true,

    fn init(backing: std.mem.Allocator) Frontend {
        return .{ .arena = .init(backing) };
    }
    fn allocator(self: *Frontend) std.mem.Allocator {
        std.debug.assert(self.active);
        return self.arena.allocator();
    }
    fn finish(self: *Frontend) void {
        if (self.active) {
            self.arena.deinit();
            self.active = false;
        }
    }
    fn deinit(self: *Frontend) void {
        self.finish();
    }
};

/// Serialized MLIR is the compiler/tool boundary. No source, semantic table,
/// MIR, sink, writer or GPU image bytes cross it. Only owned build/run inputs do.
const NativeAction = struct {
    const Test = @import("../sema/resolve.zig").Resolution.Test;
    const Execution = union(enum) {
        build,
        tests: struct {
            all: []const Test,
            root: []const u8,
            filter: []const u8,
            benchmarks: bool = false,
            deny_skips: bool = false,
        },
        program: struct { args: []const []const u8, output: ?toolchain.RunOutput = null },
    };
    options: toolchain.Options,
    gpu_inputs: []const []const u8 = &.{},
    keep: bool,
    execution: Execution,

    /// Input slices may belong to preparation. The returned action owns every
    /// slice it reads after the frontend endpoint, including nested strings.
    fn retained(self: NativeAction, gpa: std.mem.Allocator) !NativeAction {
        const options = try retainOptions(gpa, self.options);
        errdefer freeOptions(gpa, options);
        const inputs = try retainStrings(gpa, self.gpu_inputs);
        errdefer freeStrings(gpa, inputs);
        const execution: Execution = switch (self.execution) {
            .build => .build,
            .tests => |job| blk: {
                const all = try retainTests(gpa, job.all);
                errdefer freeTests(gpa, all);
                const root = try gpa.dupe(u8, job.root);
                errdefer gpa.free(root);
                const filter = try gpa.dupe(u8, job.filter);
                break :blk .{ .tests = .{ .all = all, .root = root, .filter = filter, .benchmarks = job.benchmarks, .deny_skips = job.deny_skips } };
            },
            .program => |job| blk: {
                const args = try retainStrings(gpa, job.args);
                errdefer freeStrings(gpa, args);
                var output = job.output;
                if (output) |*paths| {
                    paths.directory = try gpa.dupe(u8, paths.directory);
                    errdefer gpa.free(paths.directory);
                    paths.path = try gpa.dupe(u8, paths.path);
                }
                break :blk .{ .program = .{ .args = args, .output = output } };
            },
        };
        return .{ .options = options, .gpu_inputs = inputs, .keep = self.keep, .execution = execution };
    }

    fn deinit(self: NativeAction, gpa: std.mem.Allocator) void {
        freeOptions(gpa, self.options);
        freeStrings(gpa, self.gpu_inputs);
        switch (self.execution) {
            .build => {},
            .tests => |job| {
                freeTests(gpa, job.all);
                gpa.free(job.root);
                gpa.free(job.filter);
            },
            .program => |job| {
                freeStrings(gpa, job.args);
                if (job.output) |output| output.deinit(gpa);
            },
        }
    }

    /// These temporary artifacts were always removed on test/run returns,
    /// including native failure. A build retains failing intermediates.
    fn cleanup(self: *NativeAction, io: std.Io) void {
        switch (self.execution) {
            .build => {},
            .tests => {
                std.Io.Dir.cwd().deleteFile(io, self.options.out_path) catch {};
                self.options.mid.remove(io);
                gpu_driver.removeRecordedInputs(io, self.gpu_inputs);
            },
            .program => |*job| if (job.output) |*output| output.remove(io),
        }
    }

    fn execute(self: *NativeAction, gpa: std.mem.Allocator, io: std.Io, err: *std.Io.Writer) !u8 {
        if (try toolchain.build(gpa, io, self.options)) |failure| {
            defer gpa.free(failure.output);
            if (failure.missing) {
                try err.print("error: {s} is not installed\n", .{failure.tool.command()});
                return exit_io;
            }
            try err.print("error: {s} failed\n", .{failure.tool.command()});
            if (failure.output.len > 0) try err.writeAll(failure.output);
            return refusalStatus(failure.tool);
        }
        if (!self.keep) {
            self.options.mid.remove(io);
            gpu_driver.removeRecordedInputs(io, self.gpu_inputs);
        }
        switch (self.execution) {
            .tests => |job| {
                var stdout: Out = .{};
                const w = stdout.open(io, std.Io.File.stdout());
                defer stdout.flush() catch {};
                const passed = if (job.benchmarks)
                    try runner.runBenchmarks(gpa, io, self.options.out_path, job.all, job.root, job.filter, w)
                else
                    try runner.run(gpa, io, self.options.out_path, job.all, std.Thread.getCpuCount() catch 1, job.root, job.filter, job.deny_skips, w);
                try stdout.flush();
                return if (passed) exit_ok else exit_diagnostics;
            },
            .program => |job| {
                try err.flush();
                toolchain.replaceWith(gpa, io, self.options.out_path, job.args) catch {};
                try err.print("error: cannot execute '{s}'\n", .{self.options.out_path});
                return exit_io;
            },
            .build => {
                if (self.options.artifact == .object and self.options.link.len > 0) {
                    try err.print("note: link '{s}' with", .{self.options.out_path});
                    for (self.options.link) |name| try err.print(" -l{s}", .{name});
                    try err.writeAll("\n");
                }
                return exit_ok;
            },
        }
    }

    fn retainStrings(gpa: std.mem.Allocator, strings: []const []const u8) ![][]const u8 {
        const result = try gpa.alloc([]const u8, strings.len);
        var filled: usize = 0;
        errdefer {
            for (result[0..filled]) |text| gpa.free(text);
            gpa.free(result);
        }
        for (strings, result) |text, *owned| {
            owned.* = try gpa.dupe(u8, text);
            filled += 1;
        }
        return result;
    }
    fn freeStrings(gpa: std.mem.Allocator, strings: []const []const u8) void {
        for (strings) |text| gpa.free(text);
        gpa.free(strings);
    }
    fn retainTests(gpa: std.mem.Allocator, tests: []const Test) ![]Test {
        const result = try gpa.dupe(Test, tests);
        var filled: usize = 0;
        errdefer {
            for (result[0..filled]) |test_case| gpa.free(test_case.qualified_name);
            gpa.free(result);
        }
        for (result) |*test_case| {
            test_case.qualified_name = try gpa.dupe(u8, test_case.qualified_name);
            filled += 1;
        }
        return result;
    }
    fn freeTests(gpa: std.mem.Allocator, tests: []const Test) void {
        for (tests) |test_case| gpa.free(test_case.qualified_name);
        gpa.free(tests);
    }
    fn retainOptions(gpa: std.mem.Allocator, options: toolchain.Options) !toolchain.Options {
        var result = options;
        result.out_path = try gpa.dupe(u8, options.out_path);
        errdefer gpa.free(result.out_path);
        result.mid.ir = try gpa.dupe(u8, options.mid.ir);
        errdefer gpa.free(result.mid.ir);
        result.mid.lowered = try gpa.dupe(u8, options.mid.lowered);
        errdefer gpa.free(result.mid.lowered);
        result.mid.assembly = try gpa.dupe(u8, options.mid.assembly);
        errdefer gpa.free(result.mid.assembly);
        result.runtime_path = if (options.runtime_path) |path| try gpa.dupe(u8, path) else null;
        errdefer if (result.runtime_path) |path| gpa.free(path);
        result.opt = try gpa.dupe(u8, options.opt);
        errdefer gpa.free(result.opt);
        result.sanitize = if (options.sanitize) |name| try gpa.dupe(u8, name) else null;
        errdefer if (result.sanitize) |name| gpa.free(name);
        result.native = try retainStrings(gpa, options.native);
        errdefer freeStrings(gpa, result.native);
        result.link = try retainStrings(gpa, options.link);
        return result;
    }
    fn freeOptions(gpa: std.mem.Allocator, options: toolchain.Options) void {
        options.mid.deinit(gpa);
        gpa.free(options.out_path);
        if (options.runtime_path) |path| gpa.free(path);
        gpa.free(options.opt);
        if (options.sanitize) |name| gpa.free(name);
        freeStrings(gpa, options.native);
        freeStrings(gpa, options.link);
    }
};

fn retainNativeAction(durable: std.mem.Allocator, io: std.Io, borrowed: NativeAction) !NativeAction {
    var prepared = borrowed;
    errdefer if (prepared.execution == .tests) prepared.cleanup(io);
    return borrowed.retained(durable);
}

const PreparedGpu = union(enum) { images: gpu_driver.Prepared, stop: u8 };

fn prepareGpu(gpa: std.mem.Allocator, io: std.Io, module: *const mir.Module, sink: *Sink, prefix: []const u8, err: *std.Io.Writer, retain_failure: bool) !PreparedGpu {
    // The executable selects its physical device at run time. Include every
    // configured provider's admitted images independently of that selection.
    const native_metal = toolchain.Tool.metal_shader_converter.enabled();
    return switch (try gpu_driver.prepare(gpa, io, module, sink, prefix, true, retain_failure, native_metal)) {
        .images => |images| .{ .images = images },
        .defect => .{ .stop = exit_defect },
        .failure => |failure| blk: {
            defer gpa.free(failure.output);
            if (failure.missing) {
                try err.print("error: {s} is not installed\n", .{failure.tool.command()});
                break :blk .{ .stop = exit_io };
            }
            try err.print("error: {s} failed\n", .{failure.tool.command()});
            try err.writeAll(failure.output);
            break :blk .{ .stop = refusalStatus(failure.tool) };
        },
    };
}

const ArtifactPreparation = union(enum) { stop: u8, ready: NativeAction };

/// Serialize host IR while MIR, diagnostics and image bytes are live, then
/// retain only native inputs. A stop status is rendered/reported before the
/// source arena ends; a ready action runs host tools after that endpoint.
fn prepareArtifact(
    backing: std.mem.Allocator,
    durable: std.mem.Allocator,
    io: std.Io,
    environ: std.process.Environ,
    err: *std.Io.Writer,
    req: BuildRequest,
    execution: NativeAction.Execution,
) !ArtifactPreparation {
    // Native inputs are copied into durable storage below. Keep image and
    // path allocations separate from the retained source arena. Verification,
    // SIMD planning and emission each release their own working sets before
    // the next stage starts, even for a large library test dispatcher.
    var scratch = std.heap.ArenaAllocator.init(backing);
    defer scratch.deinit();
    const gpa = scratch.allocator();
    const runtime: ?[]const u8 = switch (req.artifact) {
        .executable => try toolchain.findRuntime(gpa, io, environ, req.storage) orelse {
            try err.print("error: cannot find {s} beside the compiler\n", .{
                req.storage.archive(),
            });
            return .{ .stop = exit_io };
        },
        .object => null,
    };
    defer if (runtime) |path| gpa.free(path);

    // A runtime named by `LINEA_RUNTIME` decides whether storage is checked,
    // so a checked build linking one without the checking allocator says so.
    // A sanitized runtime leaves the checking to its sanitizer.
    const sanitize = toolchain.findSanitize(environ);
    // The emitter instruments generated code for the sanitizers it names, so
    // a build naming another would link it and leave the program unwatched.
    if (sanitize) |named| if (mlir_backend.Sanitizer.named(named) == null) {
        try err.print("error: {s}={s} names a sanitizer the compiler cannot instrument for; use address or thread\n", .{ toolchain.sanitize_override, named });
        return .{ .stop = exit_usage };
    };
    if (req.storage == .checked and sanitize == null) if (runtime) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .unlimited) catch "";
        if (!runtime_symbols.holdsStorageChecks(bytes)) try err.print(
            "warning: {s} holds no checking allocator, so storage is not checked\n",
            .{path},
        );
    };

    const mid = try toolchain.Intermediates.of(gpa, req.out_path);
    defer mid.deinit(gpa);

    var gpu = switch (try prepareGpu(gpa, io, req.mir, req.sink, req.out_path, err, execution != .tests)) {
        .images => |images| images,
        .stop => |status| return .{ .stop = status },
    };
    defer gpu.deinit(gpa);
    const gpu_images = gpu.images;
    var handed_off = false;
    defer if (execution == .tests and !handed_off) gpu_driver.removeRecordedInputs(io, gpu.files.paths.items);

    {
        const file = std.Io.Dir.cwd().createFile(io, mid.ir, .{}) catch {
            try err.print("error: cannot write '{s}'\n", .{mid.ir});
            return .{ .stop = exit_io };
        };
        defer file.close(io);

        var out: Out = .{};
        const writer = out.open(io, file);
        const callable_proof = req.keep and req.artifact == .executable and req.native.len == 0 and req.link.len == 0;
        var hash_buffer: [4096]u8 = undefined;
        var hashed = writer.hashed(std.crypto.hash.sha2.Sha256.init(.{}), &hash_buffer);
        // A module the backend refuses leaves an empty file rather than half a
        // program: it wrote nothing, and what it wrote nothing about is in the
        // sink for the renderer at the end of the run.
        if (try emitMlir(backing, io, environ, if (callable_proof) &hashed.writer else writer, req.mir, req.table, req.sink, .{
            .map_allocator = req.sink.arena,
            .gpu_images = gpu_images,
            .sanitize = mlir_backend.Sanitizer.named(sanitize),
            .migratable_task_entries = req.artifact == .executable,
            .foreign_symbols = req.foreign_symbols,
            .profile = req.profile,
        })) |status| return .{ .stop = status };
        if (callable_proof) try hashed.writer.flush();
        try out.flush();
        if (callable_proof) {
            // Bind full-source callable/type checks to this exact emitted
            // module. These debug comments neither activate migration nor
            // certify arbitrary native code. The independent coverage checker
            // still scans every compatible target and every native boundary.
            var coverage = std.Io.Writer.Allocating.init(gpa);
            defer coverage.deinit();
            try mlir_backend.writeCallableCoverage(&coverage.writer, req.mir);
            hashed.hasher.update(coverage.written());
            var digest: [32]u8 = undefined;
            hashed.hasher.final(&digest);
            try writer.print("// linea-callable-proof-v1 {s}\n{s}", .{ std.fmt.bytesToHex(digest, .lower), coverage.written() });
            try out.flush();
        }
    }

    // Intermediates are removed on success only. A failed build leaves them
    // behind, which is the one time anyone wants to read them.
    const build_opts: toolchain.Options = .{
        .mid = mid,
        .out_path = req.out_path,
        .runtime_path = runtime,
        .artifact = req.artifact,
        .opt = req.opt,
        // Read from the same place the runtime path is, because it is the same
        // decision: whoever put a sanitized library there is the only one that
        // knows the link has to name what instruments it.
        .sanitize = sanitize,
        .native = req.native,
        .link = req.link,
    };
    const borrowed: NativeAction = .{ .options = build_opts, .gpu_inputs = gpu.files.paths.items, .keep = req.keep, .execution = execution };
    const owned = try retainNativeAction(durable, io, borrowed);
    handed_off = true;
    return .{ .ready = owned };
}

pub fn run(process: std.process.Init) !u8 {
    const retained = process.arena.allocator();
    var stderr: Out = .{};
    const err = stderr.open(process.io, std.Io.File.stderr());
    defer stderr.flush() catch {};
    var frontend = Frontend.init(process.gpa);
    defer frontend.deinit();
    var pending: ?NativeAction = null;
    defer if (pending) |*action| {
        action.cleanup(process.io);
        action.deinit(retained);
    };
    // Preparation's source-owned defers run before its arena ends. The
    // continuation contains no pointer into those representations or writers.
    const status = try prepare(process, frontend.allocator(), retained, &stderr, &pending);
    frontend.finish();
    if (pending) |*action| {
        std.debug.assert(status == exit_ok);
        return action.execute(retained, process.io, err);
    }
    return status;
}

fn prepare(process: std.process.Init, gpa: std.mem.Allocator, durable: std.mem.Allocator, stderr: *Out, pending: *?NativeAction) !u8 {
    const io = process.io;

    const args = try process.minimal.args.toSlice(durable);

    if (args.len == 3 and std.mem.eql(u8, args[1], "--build-info") and std.mem.eql(u8, args[2], "--json")) {
        const options = @import("build_options");
        const path = try std.process.executablePathAlloc(io, durable);
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, durable, .unlimited);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        var stdout: Out = .{};
        const writer = stdout.open(io, std.Io.File.stdout());
        try std.json.Stringify.value(.{
            .revision = options.compiler_revision,
            .source_sha256 = options.compiler_source,
            .checkout = options.compiler_checkout,
            .optimize = @tagName(builtin.mode),
            .gpu = options.gpu,
            .tracy = options.tracy,
            .arch = @tagName(builtin.cpu.arch),
            .os = @tagName(builtin.os.tag),
            .runtime_abi = mlir_backend.runtime_abi,
            .numerics = "accelerated",
            .executable_sha256 = &std.fmt.bytesToHex(digest, .lower),
        }, .{}, writer);
        try writer.writeByte('\n');
        try stdout.flush();
        return exit_ok;
    }

    const stderr_file = std.Io.File.stderr();
    const stderr_w = stderr.open(io, stderr_file);

    const global_help = args.len == 2 and
        (std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "help"));
    const help_target: ?[]const u8 = if (args.len == 3 and std.mem.eql(u8, args[1], "help"))
        args[2]
    else if (args.len == 3 and std.mem.eql(u8, args[2], "--help"))
        args[1]
    else
        null;
    if (global_help or help_target != null) {
        const selected = if (help_target) |name| spec.find(name) orelse {
            try spec.writeUsage(stderr_w);
            return exit_usage;
        } else null;
        var stdout: Out = .{};
        const stdout_w = stdout.open(io, std.Io.File.stdout());
        defer stdout.flush() catch {};
        if (selected) |cmd| {
            try spec.writeCommandUsage(stdout_w, cmd);
        } else {
            try spec.writeUsage(stdout_w);
        }
        return exit_ok;
    }

    // Handled before the general parsing below, which takes exactly one path at
    // a fixed position.
    if (args.len >= 2 and std.mem.eql(u8, args[1], "fmt")) {
        return format.run(gpa, io, args[2..], stderr_w);
    }

    // The general-purpose allocator and not the process arena every other
    // command runs on. A command is one compilation and exits; a server is a
    // session of thousands, and an arena that reclaims nothing until the
    // process ends holds every one of them at once.
    if (args.len >= 2 and std.mem.eql(u8, args[1], "lsp")) {
        if (args.len != 2) {
            try spec.writeCommandUsage(stderr_w, spec.find("lsp").?);
            return exit_usage;
        }
        return @import("../lsp/server.zig").serve(process.gpa, process.arena.child_allocator, io);
    }

    // Initializes a directory and writes files rather than compiling source.
    if (args.len >= 2 and std.mem.eql(u8, args[1], "init")) {
        return init.run(gpa, io, args[2..], stderr_w);
    }

    if (args.len < 2) {
        try spec.writeUsage(stderr_w);
        return exit_usage;
    }

    const command = args[1];
    const cmd = spec.find(command) orelse {
        try spec.writeUsage(stderr_w);
        return exit_usage;
    };

    var color: ColorArg = .auto;
    var error_format: ErrorFormat = .human;
    var out_path: ?[]const u8 = null;
    var opt_level: []const u8 = defaultOptLevel(cmd.tag);
    var trace_path: []const u8 = "trace.json";
    var trace_gpu = false;
    var trace_calls: std.ArrayList([]const u8) = .empty;
    defer trace_calls.deinit(gpa);
    var keep = false;
    var filter: []const u8 = "";
    var has_filter = false;
    var shard: ?runner.Shard = null;
    var deny_skips = false;
    var storage: toolchain.Storage = if (cmd.tag == .@"test") .checked else .unchecked;
    // Inspection uses the authored entry or a case-only root's production
    // harness, unless an explicit case flag selects its execution purpose.
    var purpose: Purpose = if (cmd.tag == .@"test") .tests else if (cmd.tag == .bench) .benchmarks else .program;
    var explicit_purpose: ?Purpose = null;
    var path: ?[]const u8 = null;
    var inspect: inspection.Request = .{};

    var it: cli.Iterator = .{ .spec = spec, .command = cmd, .args = args[2..] };
    while (it.next()) |item| switch (item) {
        .operand => |p| {
            if (path != null) {
                try stderr_w.print("error: `{s}` takes one file\n", .{command});
                try spec.writeCommandUsage(stderr_w, cmd);
                return exit_usage;
            }
            path = p;
        },
        .option => |o| {
            if (std.mem.eql(u8, o.name, "--scope")) {
                inspect.scope = std.meta.stringToEnum(inspection.Scope, o.value) orelse {
                    try stderr_w.writeAll("error: invalid --scope value\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--target")) {
                inspect.target = std.meta.stringToEnum(inspection.Target, o.value) orelse {
                    try stderr_w.writeAll("error: invalid --target value\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--stage")) {
                inspect.stage = std.meta.stringToEnum(inspection.Stage, o.value) orelse {
                    try stderr_w.writeAll("error: invalid --stage value\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--gpu-profile")) {
                inspect.gpu_profile = std.meta.stringToEnum(inspection.GpuProfile, o.value) orelse {
                    try stderr_w.writeAll("error: invalid --gpu-profile value\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--function")) {
                inspect.function = o.value;
            } else if (std.mem.eql(u8, o.name, "--detail")) {
                inspect.detail = std.meta.stringToEnum(inspection.Detail, o.value) orelse {
                    try stderr_w.writeAll("error: invalid --detail value\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--locations")) {
                inspect.locations = true;
            } else if (std.mem.eql(u8, o.name, "--explain-transfers")) {
                inspect.explain_transfers = true;
            } else if (std.mem.eql(u8, o.name, "-o")) {
                out_path = o.value;
            } else if (std.mem.eql(u8, o.name, "-O")) {
                if (!knownOptLevel(o.value)) {
                    try stderr_w.writeAll("error: invalid -O value\n");
                    try spec.writeCommandUsage(stderr_w, cmd);
                    return exit_usage;
                }
                opt_level = o.value;
            } else if (std.mem.eql(u8, o.name, "--trace")) {
                trace_path = o.value;
            } else if (std.mem.eql(u8, o.name, "--gpu")) {
                trace_gpu = true;
            } else if (std.mem.eql(u8, o.name, "--include-call")) {
                if (o.value.len == 0) {
                    try stderr_w.writeAll("error: --include-call requires a nonempty callee name\n");
                    return exit_usage;
                }
                try trace_calls.append(gpa, o.value);
            } else if (std.mem.eql(u8, o.name, "--keep")) {
                keep = true;
            } else if (std.mem.eql(u8, o.name, "--deny-skips")) {
                deny_skips = true;
            } else if (std.mem.eql(u8, o.name, "--filter")) {
                filter = o.value;
                has_filter = true;
            } else if (std.mem.eql(u8, o.name, "--shard")) {
                shard = runner.Shard.parse(o.value) orelse {
                    try stderr_w.writeAll("error: --shard expects index/count with 1 <= index <= count\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--check-storage")) {
                storage = .checked;
            } else if (std.mem.eql(u8, o.name, "--tests") or std.mem.eql(u8, o.name, "--benchmarks")) {
                const requested: Purpose = if (std.mem.eql(u8, o.name, "--tests")) .tests else .benchmarks;
                if (explicit_purpose != null and explicit_purpose.? != requested) {
                    try stderr_w.writeAll("error: choose either --tests or --benchmarks\n");
                    return exit_usage;
                }
                explicit_purpose = requested;
                purpose = requested;
            } else if (std.mem.eql(u8, o.name, "--color")) {
                color = parseColor(o.value) orelse {
                    try stderr_w.writeAll("error: invalid --color value\n");
                    return exit_usage;
                };
            } else if (std.mem.eql(u8, o.name, "--error-format")) {
                error_format = std.meta.stringToEnum(ErrorFormat, o.value) orelse {
                    try stderr_w.writeAll("error: invalid --error-format value\n");
                    return exit_usage;
                };
            }
        },
    };
    if (it.problem) |problem| {
        try problem.report(stderr_w);
        try spec.writeCommandUsage(stderr_w, cmd);
        return exit_usage;
    }

    if (cmd.tag == .dump_mlir or cmd.tag == .dump_asm or cmd.tag == .dump_llvm or cmd.tag == .dump_mir or cmd.tag == .dump_mono) {
        if (inspect.problem()) |problem| {
            try stderr_w.print("error: {s}\n", .{problem});
            return exit_usage;
        }
    }

    // What the program being run is started with, which is empty for every
    // command that runs nothing. Read off the iterator rather than scanned for
    // here: where the separator sits is the iterator's answer, and a second
    // search for it would be the same rule implemented twice.
    const program_args = it.rest;

    // A command with no path is about the project the working directory sits
    // in, which its manifest marks. Only where there is no such project is
    // there nothing to act on and a usage to print: naming a path stays the
    // way to act on something else, and on a file under no manifest at all.
    const found_here = if (path != null) null else try loader.rootFromHere(gpa, io);
    defer if (found_here) |here| gpa.free(here);

    const file_path = path orelse found_here orelse {
        try spec.writeCommandUsage(stderr_w, cmd);
        return exit_usage;
    };

    // Read from the command the spec already resolved, rather than compared
    // against the spellings it holds. The table is where a command exists, and
    // a run of string comparisons beside it is that table written twice: one
    // added to the spec and to nothing else compiled and did nothing.
    const is_run = cmd.tag == .run or cmd.tag == .profile;
    const is_dump_tokens = expose_dumps and cmd.tag == .dump_tokens;
    const is_dump_ast = expose_dumps and cmd.tag == .dump_ast;
    const is_dump_expanded = cmd.tag == .dump_expanded;
    const is_dump_mir = cmd.tag == .dump_mir;
    const is_dump_asm = cmd.tag == .dump_asm;
    const is_dump_llvm = cmd.tag == .dump_llvm;
    const is_dump_inferred = cmd.tag == .dump_inferred;
    const is_dump_mono = cmd.tag == .dump_mono;
    // Not a debugging aid: this is the compiler's output in another form,
    // and the shape a person reads when generated code misbehaves.
    const is_emit_mlir = cmd.tag == .emit_mlir;
    if (is_emit_mlir and has_filter and explicit_purpose != .tests) {
        try stderr_w.writeAll("error: emit-mlir --filter requires --tests\n");
        return exit_usage;
    }
    const is_dump_mlir = cmd.tag == .dump_mlir;
    const is_test = cmd.tag == .@"test" or cmd.tag == .bench;
    const is_build = cmd.tag == .build;
    const is_check = cmd.tag == .check;

    var table: FileTable = .empty;
    defer table.deinit(gpa);

    var sink = Sink.init(gpa);
    const report: Report = .{ .gpa = gpa, .io = io, .file = stderr_file, .out = stderr, .color = color, .error_format = error_format };
    var interner: Interner = .empty;

    // Whether the backend refused to emit what it was handed. Tracked apart
    // from the sink because it decides a status of its own: everything else in
    // there is a rule this program broke, and this is a rule the compiler did.
    var defect = false;
    var emission_failure: ?u8 = null;

    // `check`, `run`, `build` and `test` resume from the checked standard
    // library the cache holds, where the program allows it. The dumps and
    // `emit-mlir` compile afresh: a dump prints syntax IDs, and a resumed
    // program numbers its own after the library's. Whether the program can
    // resume is read from its own files before the entry, so a program that
    // cannot reads no entry and hashes no executable; with the cache off,
    // nothing is asked.
    const load_scope: loader.Scope = if (is_check) .check_library else .entry;
    const cache_dir = if (is_check or is_run or is_build or is_test)
        try library_cache.directory(gpa, process.minimal.environ)
    else
        null;
    const checked_library: ?*loader.CheckedLibrary = if (cache_dir) |dir|
        if (try loader.resumableLibraryOf(gpa, io, file_path, purpose, load_scope)) |modules| try library_cache.open(process.gpa, io, dir, modules) else null
    else
        null;
    defer if (checked_library) |checked| checked.deinit();

    // Every root loads from disk, the standard library's included: its
    // manifest is what makes it the library, wherever it sits.
    const inspection_roots = is_dump_mlir or is_dump_asm or is_dump_llvm or is_dump_mir or is_dump_mono;
    const loaded = if (inspection_roots)
        loadInspection(gpa, io, &table, &sink, &interner, file_path)
    else if (checked_library) |checked|
        checked.loadFromDisk(gpa, io, &table, &sink, &interner, file_path, purpose, load_scope)
    else
        loadFromDisk(gpa, io, &table, &sink, &interner, file_path, purpose, true, load_scope);
    var program = loaded catch |e| {
        // A manifest that was read and says what its root cannot be is not a
        // read failure, so it is said on its own.
        const named_std = e == error.ManifestNamesTheLibrary;
        const message = if (named_std)
            try gpa.dupe(u8, "a program may not be named `std`")
        else
            try std.fmt.allocPrint(gpa, "cannot read '{s}'", .{file_path});
        // The reason, for a missing path and for each thing a manifest may
        // not say. The entry path may name a directory, so these do not
        // claim to identify the individual source or manifest that failed.
        const reason: ?[]const u8 = switch (e) {
            error.ManifestNamesTheLibrary => try std.fmt.allocPrint(
                gpa,
                "the {s} for '{s}' names it `std`, the library every program depends on: give it another name, or make it a library",
                .{ loader.manifest_name, file_path },
            ),
            error.FileNotFound => "no file or directory of that name",
            error.ManifestSourceLoops => reason: {
                const source = try loader.entryOf(gpa, io, file_path, .as_named, "");
                defer gpa.free(source);
                break :reason try std.fmt.allocPrint(
                    gpa,
                    "its source, '{s}', is a symbolic link that leads back to itself; name a directory in the {s}",
                    .{ source, loader.manifest_name },
                );
            },
            error.SourceTooLarge => try std.fmt.allocPrint(
                gpa,
                "a source is larger than the {d} bytes a position can address",
                .{source_mod.max_bytes},
            ),
            error.ManifestNotJson => try std.fmt.allocPrint(
                gpa,
                "the {s} marking its program is not JSON",
                .{loader.manifest_name},
            ),
            error.ManifestKindUnknown => try std.fmt.allocPrint(
                gpa,
                "the {s} names a kind that is not `program` or `library`",
                .{loader.manifest_name},
            ),
            error.ManifestSourceLeavesRoot => try std.fmt.allocPrint(
                gpa,
                "the `source` in its {s} is not a path down from the directory holding it; name a directory inside that one, without `..`",
                .{loader.manifest_name},
            ),
            error.ManifestExternNotModules => try std.fmt.allocPrint(
                gpa,
                "the {s} grants `extern` to something other than a list of modules, such as [\"store\"] or [\".\"] for the root module",
                .{loader.manifest_name},
            ),
            error.ManifestNativeNotSource => try std.fmt.allocPrint(
                gpa,
                "the {s} names under `native` something other than a C source below it, such as \"store/bind.c\"",
                .{loader.manifest_name},
            ),
            error.ManifestNativeMissing => try std.fmt.allocPrint(
                gpa,
                "the {s} names under `native` a C source that does not exist",
                .{loader.manifest_name},
            ),
            error.ManifestLinkNotLibrary => try std.fmt.allocPrint(
                gpa,
                "the {s} names under `link` something other than a library name, such as \"sqlite3\" for -lsqlite3",
                .{loader.manifest_name},
            ),
            error.ManifestHeaderNotHeader => try std.fmt.allocPrint(
                gpa,
                "the {s} names under `headers` something other than a C header as an include names it, such as \"sqlite3.h\" or \"store/shim.h\"",
                .{loader.manifest_name},
            ),
            error.ManifestLinksWithoutExtern => try std.fmt.allocPrint(
                gpa,
                "the {s} names C to build or link but grants no module `extern`, so nothing could call it",
                .{loader.manifest_name},
            ),
            error.ManifestGrantsNoModule => try std.fmt.allocPrint(
                gpa,
                "the {s} grants `extern` to a module the root does not hold: each entry names a directory of source, as an import inside the root names it",
                .{loader.manifest_name},
            ),
            else => null,
        };
        switch (error_format) {
            .human => {
                try stderr_w.print("error: {s}\n", .{message});
                if (reason) |why| try stderr_w.print("  {s}\n", .{why});
            },
            // The format a consumer asked for carries this as it carries
            // every other problem: an object with no file, since no source
            // was loaded to point into.
            .json => {
                var unread = Sink.init(gpa);
                try unread.add(.{
                    .severity = .err,
                    .message = message,
                    .remarks = if (reason) |why| try gpa.dupe([]const u8, &.{why}) else &.{},
                });
                try report.emit(&table, &unread);
            },
        }
        return if (named_std) exit_usage else exit_io;
    };
    if (inspection_roots) purpose = explicit_purpose orelse inspection.defaultPurpose(&program);
    // Discovery can finish after parsing when no benchmark body could run.
    if (cmd.tag == .bench and !sink.hasErrors() and inspection.defaultCasePurpose(&program) != .benchmarks) {
        var stdout: Out = .{};
        try runner.reportNoBenchmarks(stdout.open(io, std.Io.File.stdout()), file_path, filter);
        try report.emit(&table, &sink);
        return exit_ok;
    }
    const ast = program.ast;

    // A library has nothing to run: it declares no entry point, and [M-Entry]
    // refuses one written in it. Refused here rather than diagnosed against the
    // source, because the source is not what is wrong -- the command is. So
    // this reads as a misuse of `run` and exits as one.
    // A library stops at an object and links no runtime, so there is no
    // allocator for the flag to choose.
    if (is_build and program.kind == .library and storage == .checked) {
        try stderr_w.writeAll(
            "error: a library links no runtime, so `--check-storage` has nothing to check\n" ++
                "  link the object against liblinea_rt_checked.a instead\n",
        );
        return exit_usage;
    }

    if (is_run and program.kind == .library) {
        try stderr_w.print(
            "error: a library has nothing to run\n" ++
                "  its {s} names it a library: build it, or test it\n",
            .{loader.manifest_name},
        );
        return exit_usage;
    }

    if (is_dump_tokens) {
        const stdout_file = std.Io.File.stdout();
        var stdout: Out = .{};
        const stdout_w = stdout.open(io, stdout_file);
        defer stdout.flush() catch {};

        // A token's span indexes the file that produced it, so each part is
        // dumped against its own text and its own run of the array.
        for (ast.parts) |part| {
            if (part.file == .none) continue;
            try lexer_dump.dumpTokens(stdout_w, part.source, ast.tokens, part.token_start, part.token_end);
        }
    } else {
        {
            if (is_dump_ast) {
                const stdout_file = std.Io.File.stdout();
                var stdout: Out = .{};
                const stdout_w = stdout.open(io, stdout_file);
                defer stdout.flush() catch {};

                try dumpAst(stdout_w, &ast, program.ownDeclarations());
            } else {
                // `run` and `check` differ only in whether the value is printed,
                // so a file that checks clean is a file that runs.
                var settled = if (checked_library) |checked|
                    if (is_check)
                        try checked.checkWhole(gpa, process.gpa, &program, &interner, &sink, purpose)
                    else
                        try checked.checkProgram(gpa, process.gpa, &program, &interner, &sink, purpose)
                else if (is_check)
                    try loader.checkWhole(gpa, process.gpa, &program, &interner, &sink, purpose)
                else
                    try checkProgram(gpa, process.gpa, &program, &interner, &sink, purpose);
                defer settled.deinit(gpa);
                const foreign_symbols = if (holdsCDeclarations(cmd.tag) and !sink.hasErrors())
                    try prototypes.check(gpa, io, &settled, &sink, .{ .scratch = scratchDir(process.minimal.environ) })
                else
                    &.{};
                const res = &settled.res;
                const typing = &settled.typing;
                const disposals = &settled.disposals;

                if (is_dump_expanded and !sink.hasErrors()) {
                    const stdout_file = std.Io.File.stdout();
                    var stdout: Out = .{};
                    const stdout_w = stdout.open(io, stdout_file);
                    defer stdout.flush() catch {};

                    const texts = try generated_text.settledGeneratedTexts(gpa, &settled.expanded, &settled.res, &settled.typing);
                    defer generated_text.freeTexts(gpa, texts);
                    try dumpExpanded(&settled.expanded, settled.expanded.modules, texts, stdout_w);
                }

                // Only where the passes were happy. Both of these render the
                // program as source, and a tree with an error node in it has
                // no source to render -- the frontend always returns a tree,
                // and it is the driver that decides whether to go on.
                if (is_dump_inferred and !sink.hasErrors()) {
                    const stdout_file = std.Io.File.stdout();
                    var stdout: Out = .{};
                    const stdout_w = stdout.open(io, stdout_file);
                    defer stdout.flush() catch {};

                    try annotated.dumpInferred(gpa, stdout_w, &ast, res, typing, program.ownDeclarations());
                }

                if ((is_dump_mono or is_dump_mir) and !sink.hasErrors()) {
                    if (try lower(gpa, &settled.expanded, res, typing, disposals, &sink, purpose)) |lowered| {
                        const definitions = inspection.select(gpa, &settled.expanded, &lowered, inspect) catch |err| switch (err) {
                            error.OutOfMemory => return error.OutOfMemory,
                            else => |selection_error| {
                                try stderr_w.print("error: {s}: '{s}'\n", .{ inspection.selectionProblem(selection_error), inspect.function orelse "" });
                                return exit_usage;
                            },
                        };
                        defer gpa.free(definitions);
                        const display_names = if (inspect.detail == .compact) try inspection.displayNames(gpa, &settled.expanded, &lowered) else null;
                        defer if (display_names) |names| inspection.deinitNames(gpa, names);
                        const stdout_file = std.Io.File.stdout();
                        var stdout: Out = .{};
                        const stdout_w = stdout.open(io, stdout_file);
                        defer stdout.flush() catch {};
                        if (inspect.detail == .compact) try inspection.writeHeader(stdout_w, &settled.expanded, &lowered, definitions);
                        if (is_dump_mono) {
                            try annotated.dumpMonoSelected(gpa, stdout_w, &settled.expanded, typing, &lowered, definitions, display_names);
                        } else {
                            try @import("../mir/dump.zig").dumpModuleSelected(stdout_w, &lowered, definitions, display_names, inspect.explain_transfers);
                        }
                    }
                }

                if ((is_dump_asm or is_dump_llvm) and !sink.hasErrors()) {
                    if (try lower(gpa, &settled.expanded, res, typing, disposals, &sink, purpose)) |lowered| {
                        // In the scratch directory and named for the run, for
                        // the reasons the test build is: nothing lands beside
                        // anything the user wrote, and two dumps at once do
                        // not overwrite each other.
                        const target = try toolchain.uniqueTarget(gpa, io, scratchDir(process.minimal.environ), "linea-asm");
                        defer gpa.free(target);
                        const mid = try toolchain.Intermediates.of(gpa, target);
                        defer mid.deinit(gpa);
                        var gpu = switch (try prepareGpu(gpa, io, &lowered, &sink, target, stderr_w, true)) {
                            .images => |images| images,
                            .stop => |status| return status,
                        };
                        defer gpu.deinit(gpa);
                        const gpu_images = gpu.images;
                        defer gpu_driver.removeRecordedInputs(io, gpu.files.paths.items);
                        const asm_path = try std.fmt.allocPrint(gpa, "{s}{s}", .{ target, if (is_dump_llvm) ".optimized.ll" else ".s" });
                        defer {
                            mid.remove(io);
                            std.Io.Dir.cwd().deleteFile(io, asm_path) catch {};
                        }

                        {
                            const file = std.Io.Dir.cwd().createFile(io, mid.ir, .{}) catch {
                                try stderr_w.print("error: cannot write '{s}'\n", .{mid.ir});
                                return exit_io;
                            };
                            defer file.close(io);
                            var out: Out = .{};
                            if (try emitMlir(gpa, io, process.minimal.environ, out.open(io, file), &lowered, &table, &sink, .{ .gpu_images = gpu_images, .foreign_symbols = foreign_symbols })) |status| {
                                try report.emit(&table, &sink);
                                return status;
                            }
                            try out.flush();
                        }

                        const native_failure = if (is_dump_llvm)
                            try toolchain.optimizedLlvm(gpa, io, mid, asm_path, opt_level)
                        else
                            try toolchain.assemble(gpa, io, mid, asm_path, opt_level);
                        if (native_failure) |f| {
                            if (f.missing) {
                                try stderr_w.print("error: {s} is not installed\n", .{f.tool.command()});
                                return exit_io;
                            }
                            try stderr_w.print("error: {s} failed\n", .{f.tool.command()});
                            if (f.output.len > 0) try stderr_w.writeAll(f.output);
                            return refusalStatus(f.tool);
                        }

                        const text = std.Io.Dir.cwd().readFileAlloc(io, asm_path, gpa, .limited(1 << 26)) catch {
                            try stderr_w.print("error: cannot read '{s}'\n", .{asm_path});
                            return exit_io;
                        };
                        const stdout_file = std.Io.File.stdout();
                        var stdout: Out = .{};
                        const stdout_w = stdout.open(io, stdout_file);
                        defer stdout.flush() catch {};
                        const symbols = (try mlir_backend.nativeSymbols(gpa, &lowered, &sink, foreign_symbols)) orelse {
                            defect = true;
                            return exit_defect;
                        };
                        defer symbols.deinit(gpa);
                        native_inspection.write(gpa, stdout_w, &settled.expanded, &lowered, symbols, text, inspect, if (is_dump_llvm) .llvm else .assembly) catch |err| switch (err) {
                            error.OutOfMemory, error.WriteFailed => return err,
                            error.UnknownFunction, error.AmbiguousFunction, error.FunctionOutsideScope, error.UnmaterializedFunction => |selection_error| {
                                try stderr_w.print("error: {s}: '{s}'\n", .{ inspection.selectionProblem(selection_error), inspect.function orelse "" });
                                return exit_usage;
                            },
                            error.UnsupportedNativeText => {
                                try stderr_w.writeAll("error: native text boundaries are unsupported; use --scope=all --detail=full for the raw artifact\n");
                                return exit_io;
                            },
                        };
                    }
                }

                if (is_test) {
                    if (!sink.hasErrors()) {
                        const selected = try runner.selectCases(gpa, res.tests, filter);
                        defer gpa.free(selected);
                        const case_roots = if (shard) |part| part.select(selected) else selected;
                        // A library's dispatcher can reach many numerical bodies.
                        // Let discovery return its temporary tables as they grow
                        // and settle, independently of the retained frontend.
                        if (try @import("../mir/lower.zig").lowerProgramCases(process.gpa, &settled.expanded, res, typing, disposals, &sink, purpose, case_roots)) |module| {
                            var lowered = module;
                            defer lowered.deinit(process.gpa);
                            // Beside nothing the user wrote. `run` builds next
                            // to the source so an interrupted one leaves
                            // something recognisable, and that is wrong here
                            // twice over: a test root is somebody's source
                            // directory, and a corpus case's root is a
                            // directory whose contents are compared against
                            // goldens.
                            //
                            // Named for the run rather than for the root, so
                            // two at once do not delete each other's binary and
                            // report the loss as tests that could not be run --
                            // a watch loop and a sharded CI job are both two at
                            // once.
                            const target = try toolchain.uniqueTarget(gpa, io, scratchDir(process.minimal.environ), "linea-test");
                            defer gpa.free(target);

                            const test_mid = try toolchain.Intermediates.of(gpa, target);
                            defer test_mid.deinit(gpa);
                            defer if (pending.* == null) {
                                std.Io.Dir.cwd().deleteFile(io, target) catch {};
                                test_mid.remove(io);
                            };
                            const prepared = try prepareArtifact(process.gpa, durable, io, process.minimal.environ, stderr_w, .{
                                .mir = &lowered,
                                .table = &table,
                                .sink = &sink,
                                .out_path = target,
                                .opt = opt_level,
                                .keep = keep,
                                .storage = storage,
                                .native = program.native,
                                .link = program.link,
                                .foreign_symbols = foreign_symbols,
                            }, .{ .tests = .{ .all = if (shard != null) case_roots else res.tests, .root = file_path, .filter = filter, .benchmarks = cmd.tag == .bench, .deny_skips = deny_skips } });
                            switch (prepared) {
                                .stop => |status| {
                                    if (status != exit_defect) {
                                        try report.emit(&table, &sink);
                                        return status;
                                    }
                                    defect = true;
                                },
                                .ready => |action| {
                                    pending.* = action;
                                    try report.emit(&table, &sink);
                                    return exit_ok;
                                },
                            }
                        }
                    }
                }

                // A module a named file selected is checked whether or not it
                // declares `main`, but only a `main` can be run or built. Said
                // as a misuse of the command, like running a library.
                if ((is_build or is_run) and program.named_module and res.entry == .none and !sink.hasErrors()) {
                    try report.emit(&table, &sink);
                    try stderr_w.print(
                        "error: the module of '{s}' declares no `main`, so there is nothing to {s}\n" ++
                            "  name a file of a module that declares one, or the program's own directory\n",
                        .{ file_path, if (is_run) "run" else "build" },
                    );
                    return exit_usage;
                }

                if (is_build or is_run) {
                    if (!sink.hasErrors()) {
                        // As with test dispatchers, instance discovery and
                        // lowering can release their temporary tables before
                        // the frontend arena and the emitted module retire.
                        if (try lower(process.gpa, &settled.expanded, res, typing, disposals, &sink, .program)) |module| {
                            var lowered = module;
                            defer lowered.deinit(process.gpa);
                            // Each run owns a directory under the scratch root,
                            // keeping overlapping invocations' builds and cleanup
                            // separate and the source tree untouched.
                            const scratch_root = scratchDir(process.minimal.environ);
                            var run_output = if (is_run) toolchain.RunOutput.create(gpa, io, scratch_root) catch {
                                try stderr_w.print("error: cannot create a directory to build in under '{s}'\n", .{scratch_root});
                                return exit_io;
                            } else null;
                            defer if (run_output) |*output| {
                                if (pending.* == null) output.remove(io);
                                output.deinit(gpa);
                            };
                            const target = if (run_output) |output| output.path else out_path orelse defaultOutputName(file_path);

                            // The name a module directory earns is its own,
                            // which sits exactly where the directory does --
                            // so a build from beside it would hand the linker
                            // a path that is the source. Refused with the
                            // answer, not as whatever a tool says about
                            // opening a directory for writing.
                            if (std.Io.Dir.cwd().openDir(io, target, .{ .iterate = true })) |d| {
                                var dir = d;
                                dir.close(io);
                                try stderr_w.print("error: '{s}' is a directory; pass -o to name the executable\n", .{target});
                                return exit_io;
                            } else |_| {}

                            const prepared = try prepareArtifact(process.gpa, durable, io, process.minimal.environ, stderr_w, .{
                                .mir = &lowered,
                                .table = &table,
                                .sink = &sink,
                                .out_path = target,
                                .opt = opt_level,
                                .keep = keep,
                                .artifact = if (program.kind == .library) .object else .executable,
                                .storage = storage,
                                .native = program.native,
                                .link = program.link,
                                .foreign_symbols = foreign_symbols,
                                .profile = if (cmd.tag == .profile) .{ .path = trace_path, .gpu = trace_gpu, .include_calls = trace_calls.items } else null,
                            }, if (is_run) .{ .program = .{ .args = program_args, .output = run_output } } else .build);
                            switch (prepared) {
                                .stop => |status| {
                                    if (status != exit_defect) {
                                        try report.emit(&table, &sink);
                                        return status;
                                    }
                                    defect = true;
                                },
                                .ready => |action| {
                                    pending.* = action;
                                    try report.emit(&table, &sink);
                                    return exit_ok;
                                },
                            }
                        }
                    }
                } else if (is_dump_mlir) {
                    if (!sink.hasErrors()) {
                        if (try lower(gpa, &settled.expanded, res, typing, disposals, &sink, purpose)) |lowered| {
                            const definitions = inspection.select(gpa, &settled.expanded, &lowered, inspect) catch |err| switch (err) {
                                error.OutOfMemory => return error.OutOfMemory,
                                else => |selection_error| {
                                    const description = inspection.selectionProblem(selection_error);
                                    try stderr_w.print("error: {s}: '{s}'\n", .{ description, inspect.function orelse "" });
                                    return exit_usage;
                                },
                            };
                            defer gpa.free(definitions);
                            const display_names = if (inspect.detail == .compact) try inspection.displayNames(gpa, &settled.expanded, &lowered) else null;
                            defer if (display_names) |names| inspection.deinitNames(gpa, names);
                            const stdout_file = std.Io.File.stdout();
                            var stdout: Out = .{};
                            const stdout_w = stdout.open(io, stdout_file);
                            defer stdout.flush() catch {};
                            if (inspect.target == .host) {
                                try inspection.writeHeader(stdout_w, &settled.expanded, &lowered, definitions);
                                if (try emitMlir(gpa, io, process.minimal.environ, stdout_w, &lowered, &table, &sink, .{ .definitions = definitions, .foreign_symbols = foreign_symbols, .display_names = display_names, .compact = inspect.detail == .compact, .locations = inspect.locations })) |status| emission_failure = status;
                            } else {
                                if (try dumpGpuInspection(gpa, io, &lowered, &sink, definitions, &settled.expanded, inspect, display_names, scratchDir(process.minimal.environ), stdout_w, stderr_w)) |status| return status;
                            }
                        }
                    }
                } else if (is_emit_mlir) {
                    // Generating code is not running it. A program whose result
                    // overflows traps where it runs rather than being refused
                    // here, so nothing at this point can report a failure that
                    // belongs to execution.
                    if (!sink.hasErrors()) {
                        // Check the complete library, then select the same roots
                        // as the test runner before discovering instances.
                        const selected = if (filter.len != 0) try runner.selectCases(gpa, res.tests, filter) else null;
                        defer if (selected) |cases| gpa.free(cases);
                        if (try @import("../mir/lower.zig").lowerProgramCases(gpa, &settled.expanded, res, typing, disposals, &sink, purpose, selected orelse res.tests)) |lowered| {
                            const stdout_file = std.Io.File.stdout();
                            var stdout: Out = .{};
                            const stdout_w = stdout.open(io, stdout_file);
                            defer stdout.flush() catch {};

                            const gpu_target = try toolchain.uniqueTarget(gpa, io, scratchDir(process.minimal.environ), "linea-gpu");
                            defer gpa.free(gpu_target);
                            var gpu = switch (try prepareGpu(gpa, io, &lowered, &sink, gpu_target, stderr_w, true)) {
                                .images => |images| images,
                                .stop => |status| return status,
                            };
                            defer gpu.deinit(gpa);
                            const gpu_images = gpu.images;
                            defer gpu_driver.removeRecordedInputs(io, gpu.files.paths.items);
                            if (try emitMlir(gpa, io, process.minimal.environ, stdout_w, &lowered, &table, &sink, .{ .gpu_images = gpu_images, .foreign_symbols = foreign_symbols })) |status| {
                                emission_failure = status;
                            }
                        }
                    }
                }
            }
        }
    }

    try report.emit(&table, &sink);

    if (emission_failure) |status| return status;
    if (defect) return exit_defect;
    return if (sink.hasErrors()) exit_diagnostics else exit_ok;
}

test "dumpTokens emits index, tag, span and escaped text" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const source: Source = .{ .path = "t.lin", .text = "let x // c\n" };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    var tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);

    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try lexer_dump.dumpTokens(&out.writer, source.text, tokens.slice(), 0, @intCast(tokens.len));

    try testing.expectEqualStrings(
        \\0 keyword_let 0..3 "let"
        \\1 identifier 4..5 "x"
        \\2 comment 6..10 "// c"
        \\3 eof 11..11 ""
        \\
    , out.written());
}

test "dumpTokens escapes newlines, tabs, quotes and backslashes" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try lexer_dump.writeEscaped(&out.writer, "a\nb\tc\"d\\e");
    try testing.expectEqualStrings("a\\nb\\tc\\\"d\\\\e", out.written());
}

test "semantic inspection is independent of debugging exposure" {
    try testing.expect(!isDebuggingAid("dump-mlir"));
    try testing.expect(spec.find("dump-mlir") != null);
}

test "inspection command owns its selection options" {
    const cmd = spec.find("dump-mlir");
    try testing.expect(cmd != null);
    for ([_][]const u8{ "--scope", "--target", "--stage", "--gpu-profile", "--function", "--detail", "--locations" }) |name| {
        if (std.mem.eql(u8, name, "--target") or std.mem.eql(u8, name, "--stage") or std.mem.eql(u8, name, "--gpu-profile") or std.mem.eql(u8, name, "--locations")) try testing.expectEqualStrings("dump-mlir", spec.declaredBy(name).?.name);
        for ([_][]const u8{ "emit-mlir", "check", "run", "build" }) |other| {
            var it: cli.Iterator = .{ .spec = spec, .command = spec.find(other).?, .args = &.{name} };
            try testing.expect(it.next() == null);
            try testing.expectEqualStrings(spec.declaredBy(name).?.name, it.problem.?.wrong_command.belongs_to);
        }
    }
}

test "run is listed as a command" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try spec.writeUsage(&out.writer);
    const usage_text = out.written();
    try testing.expect(std.mem.indexOf(u8, usage_text, "  run ") != null);
}

test "dump-ast is listed only when dumps are exposed" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try spec.writeUsage(&out.writer);
    const usage_text = out.written();

    if (expose_dumps) {
        try testing.expect(std.mem.indexOf(u8, usage_text, "dump-ast") != null);
    } else {
        try testing.expect(std.mem.indexOf(u8, usage_text, "dump-ast") == null);
    }
}

test "lsp help advertises no operand or options" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try spec.writeCommandUsage(&out.writer, spec.find("lsp").?);
    try testing.expect(std.mem.startsWith(u8, out.written(), "usage: linea lsp\n"));
}

test "init help and validation expose only its own options" {
    const cmd = spec.find("init").?;
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try spec.writeCommandUsage(&out.writer, cmd);
    try testing.expect(std.mem.indexOf(u8, out.written(), "--library") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "--yes") != null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "--color") == null);
    try testing.expect(std.mem.indexOf(u8, out.written(), "--error-format") == null);

    var own: cli.Iterator = .{ .spec = spec, .command = cmd, .args = &.{"--library"} };
    try testing.expectEqualStrings("--library", own.next().?.option.name);
    try testing.expect(own.problem == null);
    var diagnostic: cli.Iterator = .{ .spec = spec, .command = cmd, .args = &.{"--color=never"} };
    try testing.expect(diagnostic.next() == null);
    try testing.expectEqualStrings("--color", diagnostic.problem.?.unknown);
}

test "a command rejects an option that belongs to another" {
    var it: cli.Iterator = .{
        .spec = spec,
        .command = spec.find("check").?,
        .args = &.{ "main.lin", "--keep" },
    };
    while (it.next()) |_| {}
    try testing.expectEqualStrings("check", it.problem.?.wrong_command.used_with);
}

test "slow: library shards select every declared test in transcript order" {
    try slow_tests.skipUnlessRun();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const program = try loadFromDisk(gpa, testing.io, &table, &sink, &interner, "std", .tests, true, .entry);
    const settled = try checkProgram(gpa, testing.allocator, &program, &interner, &sink, .tests);
    try testing.expect(!sink.hasErrors());
    const selected = try runner.selectCases(gpa, settled.res.tests, "");
    const transcript = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/cmd/the_library_tests_itself.cmd", gpa, .unlimited);
    var lines = std.mem.splitScalar(u8, transcript, '\n');
    var next: usize = 0;
    for (0..192) |index| {
        const part = (runner.Shard{ .index = index, .count = 192 }).select(selected);
        try testing.expect(part.len != 0);
        for (part) |case| {
            while (lines.next()) |line| {
                const prefix = "  ok    ";
                if (!std.mem.startsWith(u8, line, prefix) and !std.mem.startsWith(u8, line, "  GPU   ")) continue;
                try testing.expectEqualStrings(line[prefix.len..], case.qualified_name);
                next += 1;
                break;
            } else return error.MissingLibraryTest;
        }
    }
    try testing.expectEqual(settled.res.tests.len, next);
    while (lines.next()) |line| {
        try testing.expect(!std.mem.startsWith(u8, line, "  ok    ") and !std.mem.startsWith(u8, line, "  GPU   "));
    }
}

test "a qualified payloadless variant records every namespace expression" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    var program = try loadFromMemory(gpa, &table, &sink, &interner, "m/main.lin", &.{.{
        .path = "m/main.lin",
        .text =
        \\import std.mem
        \\fn main() -> UInt8 {
        \\    let failure = mem.Oom.Exhausted
        \\    match failure { Exhausted => 0 }
        \\}
        ,
    }}, .program, true, .borrow);
    const settled = try checkProgram(gpa, testing.allocator, &program, &interner, &sink, .program);
    try testing.expect(!sink.hasErrors());
    const ast = &settled.expanded.ast;
    for (0..ast.exprCount()) |i| {
        const expression = @import("../syntax/node.zig").ExprId.at(@intCast(i));
        if (ast.fileOfExpr(expression) != program.primaryFile()) continue;
        try testing.expect(settled.typing.exprType(expression) != .poison);
    }
}

test "a call reaching a generic operation through a trait says both" {
    // The two notes land in different places, so a call that settles the
    // operation's own parameters and settles `Self` writes both. Not a
    // conformance case because an operation declaring type parameters of its
    // own is source the editor grammar does not yet parse, and the corpus is
    // swept with it.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var table: FileTable = .empty;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;

    var program = try loadFromMemory(gpa, &table, &sink, &interner, "m/main.lin", &.{.{
        .path = "m/main.lin",
        .text =
        \\struct Coins {
        \\    count: UInt8,
        \\}
        \\
        \\trait Measure {
        \\    fn of[U](x: Self, u: U) -> UInt8
        \\}
        \\
        \\impl Measure for Coins {
        \\    fn of[U](x: Self, _u: U) -> UInt8 {
        \\        x.count
        \\    }
        \\}
        \\
        \\fn main() -> UInt8 {
        \\    let c: Coins = .{ count = 3 }
        \\    let flag: Bool = true
        \\    Measure.of(c, flag)
        \\}
        \\
        ,
    }}, .program, true, .borrow);

    var settled = try checkProgram(gpa, testing.allocator, &program, &interner, &sink, .program);
    try testing.expect(!sink.hasErrors());

    var out: std.Io.Writer.Allocating = .init(gpa);
    try annotated.dumpInferred(gpa, &out.writer, &program.ast, &settled.res, &settled.typing, program.ownDeclarations());
    try testing.expect(std.mem.indexOf(
        u8,
        out.written(),
        "Measure[Coins].of[Bool](c, flag)",
    ) != null);
}

test "parseColor accepts the documented values" {
    try testing.expectEqual(ColorArg.always, parseColor("always").?);
    try testing.expectEqual(ColorArg.never, parseColor("never").?);
    try testing.expectEqual(ColorArg.auto, parseColor("auto").?);
    try testing.expect(parseColor("purple") == null);
}

test "driver compilation releases source storage before native action and retains test metadata" {
    var counted = std.testing.FailingAllocator.init(testing.allocator, .{});
    var frontend = Frontend.init(counted.allocator());
    defer frontend.deinit();
    const source = frontend.allocator();
    _ = try source.alloc(u8, 65536);
    const tests = try source.alloc(@import("../sema/resolve.zig").Resolution.Test, 1);
    tests[0] = .{ .decl = .at(7), .expects_trap = true, .qualified_name = try source.dupe(u8, "library.owned λ") };
    const native = try source.alloc([]const u8, 1);
    native[0] = try source.dupe(u8, "native/shim.c");
    const links = try source.alloc([]const u8, 1);
    links[0] = try source.dupe(u8, "sqlite3");
    const target = try source.dupe(u8, "/tmp/owned-test");
    const borrowed: NativeAction = .{
        .options = .{ .mid = try toolchain.Intermediates.of(source, target), .out_path = target, .runtime_path = try source.dupe(u8, "/tmp/runtime.a"), .opt = try source.dupe(u8, "0"), .sanitize = try source.dupe(u8, "address"), .native = native, .link = links },
        .gpu_inputs = try NativeAction.retainStrings(source, &.{"/tmp/owned-test.gpu-3.spv"}),
        .keep = false,
        .execution = .{ .tests = .{ .all = tests, .root = try source.dupe(u8, "library root"), .filter = try source.dupe(u8, "owned"), .benchmarks = true, .deny_skips = true } },
    };
    var owned = try borrowed.retained(testing.allocator);
    defer owned.deinit(testing.allocator);
    try testing.expect(counted.allocated_bytes > counted.freed_bytes);
    frontend.finish();
    // This is the production phase endpoint, before host tools or test children.
    try testing.expectEqual(counted.allocated_bytes, counted.freed_bytes);
    try testing.expectEqualStrings("library.owned λ", owned.execution.tests.all[0].qualified_name);
    try testing.expect(owned.execution.tests.all[0].expects_trap);
    try testing.expectEqualStrings("library root", owned.execution.tests.root);
    try testing.expectEqualStrings("owned", owned.execution.tests.filter);
    try testing.expect(owned.execution.tests.benchmarks);
    try testing.expect(owned.execution.tests.deny_skips);
    try testing.expectEqualStrings("native/shim.c", owned.options.native[0]);
    try testing.expectEqualStrings("sqlite3", owned.options.link[0]);
    try testing.expectEqualStrings("/tmp/runtime.a", owned.options.runtime_path.?);
    try testing.expectEqualStrings("/tmp/owned-test.mlir", owned.options.mid.ir);
    try testing.expectEqualStrings("address", owned.options.sanitize.?);
    try testing.expectEqualStrings("/tmp/owned-test.gpu-3.spv", owned.gpu_inputs[0]);
}

test "driver compilation retains run arguments and janitor paths past source release" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const scratch = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(scratch);
    var counted = std.testing.FailingAllocator.init(testing.allocator, .{});
    var frontend = Frontend.init(counted.allocator());
    defer frontend.deinit();
    const source = frontend.allocator();
    var output = try toolchain.RunOutput.create(source, io, scratch);
    var transferred = false;
    defer if (!transferred) output.remove(io);
    const args = try source.alloc([]const u8, 2);
    args[0] = try source.dupe(u8, "arg with spaces");
    args[1] = try source.dupe(u8, "λ");
    const borrowed: NativeAction = .{
        .options = .{ .mid = try toolchain.Intermediates.of(source, output.path), .out_path = output.path, .runtime_path = null, .opt = "0" },
        .gpu_inputs = &.{},
        .keep = false,
        .execution = .{ .program = .{ .args = args, .output = output } },
    };
    var owned = try borrowed.retained(testing.allocator);
    transferred = true;
    defer owned.deinit(testing.allocator);
    defer owned.cleanup(io);
    frontend.finish();
    try testing.expectEqual(counted.allocated_bytes, counted.freed_bytes);
    try testing.expectEqualStrings("arg with spaces", owned.execution.program.args[0]);
    try testing.expectEqualStrings("λ", owned.execution.program.args[1]);
    try testing.expect(std.mem.startsWith(u8, owned.execution.program.output.?.directory, scratch));
    try testing.expectEqualStrings(owned.options.out_path, owned.execution.program.output.?.path);
    try std.Io.Dir.cwd().access(io, owned.execution.program.output.?.directory, .{});
    owned.cleanup(io);
    try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, owned.execution.program.output.?.directory, .{}));
}

fn retainNativeFailureCase(gpa: std.mem.Allocator) !void {
    const all = [_]NativeAction.Test{.{ .decl = .at(9), .qualified_name = "module.case", .expects_trap = true }};
    const borrowed: NativeAction = .{
        .options = .{ .mid = .{ .ir = "a.mlir", .lowered = "a.mlir.llvm", .assembly = "a.ll" }, .out_path = "a", .runtime_path = "runtime.a", .opt = "0", .sanitize = "address", .native = &.{"source.c"}, .link = &.{"sqlite3"} },
        .gpu_inputs = &.{"a.gpu-3.spv"},
        .keep = true,
        .execution = .{ .tests = .{ .all = &all, .root = "root", .filter = "case" } },
    };
    const owned = try borrowed.retained(gpa);
    defer owned.deinit(gpa);
    try testing.expectEqualStrings("module.case", owned.execution.tests.all[0].qualified_name);
}

test "driver compilation retention settles independent allocation failures" {
    try testing.checkAllAllocationFailures(testing.allocator, retainNativeFailureCase, .{});
}

fn retainNativeProgramFailureCase(gpa: std.mem.Allocator, output: toolchain.RunOutput) !void {
    const borrowed: NativeAction = .{
        .options = .{ .mid = .{ .ir = "run.mlir", .lowered = "run.mlir.llvm", .assembly = "run.ll" }, .out_path = output.path, .runtime_path = "runtime.a", .opt = "0" },
        .keep = false,
        .execution = .{ .program = .{ .args = &.{ "arg with spaces", "λ" }, .output = output } },
    };
    const owned = try borrowed.retained(gpa);
    // These allocation probes do not transfer the janitor. The caller keeps
    // that handle until a successful action is handed to native execution.
    defer owned.deinit(gpa);
    try testing.expectEqualStrings("arg with spaces", owned.execution.program.args[0]);
    try testing.expectEqualStrings(output.directory, owned.execution.program.output.?.directory);
    try testing.expectEqualStrings(output.path, owned.execution.program.output.?.path);
}

test "driver compilation program retention failures preserve the original janitor" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(root);
    var output = try toolchain.RunOutput.create(testing.allocator, io, root);
    defer output.deinit(testing.allocator);
    defer output.remove(io);
    try testing.checkAllAllocationFailures(testing.allocator, retainNativeProgramFailureCase, .{output});
    try output.janitor.stdin.?.writeStreamingAll(io, "probe\n");
    try std.Io.Dir.cwd().access(io, output.directory, .{});
}

fn frontendFailureCase(gpa: std.mem.Allocator) !void {
    var frontend = Frontend.init(gpa);
    defer frontend.deinit();
    const source = frontend.allocator();
    _ = try source.alloc(u8, 1 << 20);
    const root = try source.dupe(u8, "retained root");
    const all = try source.alloc(NativeAction.Test, 1);
    all[0] = .{ .decl = .at(3), .qualified_name = try source.dupe(u8, "retained test"), .expects_trap = false };
    const borrowed: NativeAction = .{
        .options = .{ .mid = .{ .ir = "a.mlir", .lowered = "a.mlir.llvm", .assembly = "a.ll" }, .out_path = "a", .runtime_path = null, .opt = "0" },
        .keep = false,
        .execution = .{ .tests = .{ .all = all, .root = root, .filter = "" } },
    };
    const owned = try borrowed.retained(testing.allocator);
    defer owned.deinit(testing.allocator);
    frontend.finish();
    try testing.expectEqualStrings("retained test", owned.execution.tests.all[0].qualified_name);
}

test "driver compilation source allocation failures release its region" {
    try testing.checkAllAllocationFailures(testing.allocator, frontendFailureCase, .{});
}

test "driver compilation failed handoff settles test artifacts and preserves failed builds" {
    const io = testing.io;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", testing.allocator);
    defer testing.allocator.free(directory);
    const target = try std.fs.path.join(testing.allocator, &.{ directory, "artifact" });
    defer testing.allocator.free(target);
    const mid = try toolchain.Intermediates.of(testing.allocator, target);
    defer mid.deinit(testing.allocator);
    var paths: [7][]const u8 = .{ target, mid.ir, mid.lowered, mid.assembly, undefined, undefined, undefined };
    const suffixes = [_][]const u8{ ".gpu-7.mlir", ".gpu-7.checked.mlir", ".gpu-7.spv" };
    for (suffixes, 4..) |suffix, i| paths[i] = try std.mem.concat(testing.allocator, u8, &.{ target, suffix });
    defer for (paths[4..]) |path| testing.allocator.free(path);
    for ([_]bool{ true, false }) |is_test| {
        for (paths) |path| try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = "prepared" });
        const borrowed: NativeAction = .{
            .options = .{ .mid = mid, .out_path = target, .runtime_path = null, .opt = "0" },
            .gpu_inputs = paths[4..],
            .keep = false,
            .execution = if (is_test) .{ .tests = .{ .all = &.{}, .root = "test.lin", .filter = "" } } else .build,
        };
        var failing = testing.FailingAllocator.init(testing.allocator, .{ .fail_index = 0 });
        try testing.expectError(error.OutOfMemory, retainNativeAction(failing.allocator(), io, borrowed));
        for (paths) |path| {
            if (is_test) {
                try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().access(io, path, .{}));
            } else try std.Io.Dir.cwd().access(io, path, .{});
        }
    }
}

test "semantic inspection is available independently of compiler optimization mode" {
    for ([_][]const u8{ "dump-expanded", "dump-inferred", "dump-mono", "dump-mir", "dump-mlir", "dump-llvm", "dump-asm" }) |name| {
        try testing.expect(!isDebuggingAid(name));
        try testing.expect(spec.find(name) != null);
    }
    try testing.expect(isDebuggingAid("dump-tokens"));
    try testing.expect(isDebuggingAid("dump-ast"));
}
