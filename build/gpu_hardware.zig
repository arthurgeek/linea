const std = @import("std");

pub const Steps = struct {
    hardware: *std.Build.Step,
    shaders: *std.Build.Step,
};

const Shader = struct {
    bytes: std.Build.LazyPath,
    validation: *std.Build.Step,
};

const fp = @import("../src/backend/gpu/arithmetic.zig");
const matrix_product = @import("../src/backend/gpu/matmul.zig");
const reduction_kernel = @import("../src/backend/gpu/reduce.zig");
const templates = @import("../src/backend/gpu/templates.zig");
const Word = templates.Word;
const helpers = @embedFile("../src/backend/gpu/float32.mlir");
const pair_template = @embedFile("../runtime/tests/gpu_float32/pair.mlir");

fn pairSource(b: *std.Build, operation: []const u8, comparison: bool, profile: fp.Profile, witness: u64) []const u8 {
    const call = if (comparison)
        b.fmt(
            \\      %predicate = spirv.FunctionCall @linea_f32_{s}(%left, %right) : (i32, i32) -> i1
            \\      %result = spirv.Select %predicate, %one, %zero : i1, i32
        , .{operation})
    else
        b.fmt("      %result = spirv.FunctionCall @linea_f32_{s}(%left, %right) : (i32, i32) -> i32", .{operation});
    return pairKernel(b, call, profile, witness);
}

fn pairKernel(b: *std.Build, call: []const u8, profile: fp.Profile, witness: u64) []const u8 {
    var library = std.Io.Writer.Allocating.init(b.allocator);
    fp.writeHelpers(&library.writer, profile) catch @panic("OOM");
    var modes = std.Io.Writer.Allocating.init(b.allocator);
    fp.writeModes(&modes.writer, profile, "linea_map") catch @panic("OOM");
    const with_vce = std.mem.replaceOwned(u8, b.allocator, pair_template, "@VCE@", fp.capabilities(profile)) catch @panic("OOM");
    const with_modes = std.mem.replaceOwned(u8, b.allocator, with_vce, "@MODES@", modes.written()) catch @panic("OOM");
    const with_helpers = std.mem.replaceOwned(u8, b.allocator, with_modes, "@HELPERS@", library.written()) catch @panic("OOM");
    const with_profile = std.mem.replaceOwned(u8, b.allocator, with_helpers, "@PROFILE@", b.fmt("{d}", .{witness})) catch @panic("OOM");
    return std.mem.replaceOwned(u8, b.allocator, with_profile, "@OPERATION@", call) catch @panic("OOM");
}

fn numericalSource(b: *std.Build, reduction: ?[]const u8, extra: []const u8) []const u8 {
    const globals_source = if (reduction != null)
        @embedFile("../src/backend/gpu/reduce_globals.mlir")
    else
        @embedFile("../src/backend/gpu/matmul_globals.mlir");
    var globals = std.Io.Writer.Allocating.init(b.allocator);
    Word.narrow.write(&globals.writer, globals_source) catch @panic("OOM");
    var wrapper = std.Io.Writer.Allocating.init(b.allocator);
    if (reduction) |root| {
        reduction_kernel.write(&wrapper.writer, b.fmt("@{s}", .{root}), .standalone) catch @panic("OOM");
        const bindings = templates.Bindings.homogeneous(.narrow);
        for ([_][]const u8{ @embedFile("../src/backend/gpu/uniform_map.mlir"), @embedFile("../src/backend/gpu/zip.mlir") }, [_][]const u8{ "@linea_uniform", "@linea_zip" }) |source, symbol| {
            const body = std.mem.replaceOwned(u8, b.allocator, source, "ROOT", root) catch @panic("OOM");
            bindings.writeEntry(b.allocator, &wrapper.writer, body, symbol, "64") catch @panic("OOM");
        }
    } else {
        matrix_product.write(&wrapper.writer, .software) catch @panic("OOM");
    }
    const dispatch = @embedFile("../src/backend/gpu/dispatch.mlir");
    return b.fmt("spirv.module Logical GLSL450 requires #spirv.vce<v1.3, [Shader], []> {{\n{s}\n{s}\n{s}\n{s}\n{s}\n}}\n", .{ globals.written(), dispatch, helpers, extra, wrapper.written() });
}

fn shader(b: *std.Build, checker: *std.Build.Step.Compile, name: []const u8, text: []const u8, barriers: usize) Shader {
    const source = b.addWriteFiles().add(b.fmt("{s}.mlir", .{name}), text);
    return shaderFile(b, checker, name, source, barriers, .portable);
}

fn shaderFile(b: *std.Build, checker: *std.Build.Step.Compile, name: []const u8, source: std.Build.LazyPath, barriers: usize, representation: enum { portable, native, int64 }) Shader {
    const opt = b.addSystemCommand(&.{ "mlir-opt", "--no-implicit-module", "--pass-pipeline=spirv.module(symbol-dce)" });
    opt.addFileArg(source);
    opt.addArg("-o");
    const checked = opt.addOutputFileArg(b.fmt("{s}.checked.mlir", .{name}));
    const translate = b.addSystemCommand(&.{ "mlir-translate", "--no-implicit-module", "--serialize-spirv" });
    translate.addFileArg(checked);
    translate.addArg("-o");
    const bytes = translate.addOutputFileArg(b.fmt("{s}.spv", .{name}));
    const validate = b.addSystemCommand(&.{ "spirv-val", "--target-env", "vulkan1.1" });
    validate.addFileArg(bytes);
    const disassemble = b.addSystemCommand(&.{"spirv-dis"});
    disassemble.addFileArg(bytes);
    disassemble.addArg("-o");
    const assembly = disassemble.addOutputFileArg(b.fmt("{s}.spvasm", .{name}));
    const inspect = b.addRunArtifact(checker);
    inspect.addFileArg(assembly);
    inspect.addArg(b.fmt("{d}", .{barriers}));
    if (representation != .portable) inspect.addArg(@tagName(representation));
    inspect.step.dependOn(&validate.step);
    return .{ .bytes = bytes, .validation = &inspect.step };
}

fn addPairProfiles(
    b: *std.Build,
    checker: *std.Build.Step.Compile,
    run: *std.Build.Step.Run,
    shaders: *std.Build.Step,
    operation: []const u8,
    comparison: bool,
    fma_probe: ?*std.Build.Step.Compile,
) void {
    var fma_images: [2]std.Build.LazyPath = undefined;
    for (std.enums.values(fp.Profile)) |tier| {
        const profile = if (std.mem.eql(u8, operation, "div")) .software else tier;
        const name = b.fmt("float32-{s}-{s}", .{ operation, @tagName(profile) });
        const witness = @intFromEnum(profile);
        const source = b.addWriteFiles().add(b.fmt("{s}.mlir", .{name}), pairSource(b, operation, comparison, profile, witness));
        const image = shaderFile(b, checker, name, source, 0, if (profile == .software) .portable else .native);
        run.addFileArg(image.bytes);
        run.step.dependOn(image.validation);
        shaders.dependOn(image.validation);
        if (fma_probe) |probe| {
            if (profile == .software) continue;
            // Apart from the witness, the encoder receives the same native
            // shader as the ordinary control above.
            const input_name = b.fmt("{s}-fma-input", .{name});
            const input_source = b.addWriteFiles().add(b.fmt("{s}.mlir", .{input_name}), pairSource(b, operation, comparison, profile, witness + 2));
            const input = shaderFile(b, checker, input_name, input_source, 0, .native);
            const encode = b.addRunArtifact(probe);
            encode.addFileArg(input.bytes);
            encode.step.dependOn(input.validation);
            const bytes = encode.addOutputFileArg(b.fmt("{s}-fma.spv", .{name}));
            const validate = b.addSystemCommand(&.{ "spirv-val", "--target-env", "vulkan1.1" });
            validate.addFileArg(bytes);
            run.step.dependOn(&validate.step);
            shaders.dependOn(&validate.step);
            fma_images[if (profile == .guarded) 0 else 1] = bytes;
        }
    }
    if (fma_probe != null) for (fma_images) |bytes| run.addFileArg(bytes);
}

fn harness(
    b: *std.Build,
    archive: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    sanitize: ?[]const u8,
    name: []const u8,
    source: []const u8,
    headers: []const []const u8,
) *std.Build.Step.Run {
    const compile = b.addSystemCommand(&.{
        "cc",             "-std=c99",          "-pedantic",       "-Wall", "-Wextra", "-Werror", "-UNDEBUG", "-O2",
        "-fno-fast-math", "-ffp-contract=off", "-frounding-math",
    });
    if (sanitize) |selected| compile.addArgs(&.{
        b.fmt("-fsanitize={s}", .{selected}), "-fsanitize=undefined", "-fno-sanitize-recover=all", "-g",
    });
    if (target.result.os.tag == .macos)
        compile.addArg(b.fmt("-mmacosx-version-min={f}", .{target.result.os.version_range.semver.min}));
    compile.addFileArg(b.path(source));
    for (headers) |header| compile.addFileInput(b.path(header));
    compile.addFileArg(archive);
    if (target.result.os.tag == .linux) compile.addArgs(&.{ "-lpthread", "-ldl", "-lm" });
    compile.addArg("-o");
    const executable = compile.addOutputFileArg(name);
    const run = std.Build.Step.Run.create(b, b.fmt("run {s}", .{name}));
    run.addFileArg(executable);
    run.has_side_effects = true;
    return run;
}

/// Hardware regressions use the exact runtime archive supplied by their build,
/// and retain every generated/validated shader as a build-owned LazyPath.
pub fn add(
    b: *std.Build,
    archive: std.Build.LazyPath,
    target: std.Build.ResolvedTarget,
    sanitize: ?[]const u8,
) Steps {
    const all = b.step("test-gpu-kernels", "Run production numerical GPU kernel hardware regressions");
    const float32 = b.step("test-gpu-float32", "Check strict Float32 arithmetic and comparisons on hardware");
    const float64 = b.step("test-gpu-float64-division", "Check exact binary64 division on an Int64 shader device");
    const numerical = b.step("test-gpu-numerical", "Check fixed-tree reduction and strict matrix multiplication on hardware");
    const shaders = b.step("test-gpu-shaders", "Validate portable and native numerical SPIR-V contracts without hardware");
    all.dependOn(float32);
    all.dependOn(numerical);
    const checker = b.addExecutable(.{
        .name = "gpu-spirv-check",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/gpu_spirv_check.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    const checker_tests = b.addTest(.{ .root_module = checker.root_module });
    const run_checker_tests = b.addRunArtifact(checker_tests);
    shaders.dependOn(&run_checker_tests.step);
    const divider_source = std.mem.replaceOwned(u8, b.allocator, @embedFile("../runtime/tests/gpu_float64/division.mlir"), "@HELPER@", @embedFile("../src/backend/gpu/float64_division.mlir")) catch @panic("OOM");
    const divider_file = b.addWriteFiles().add("float64-division.mlir", divider_source);
    const divider = shaderFile(b, checker, "float64-division", divider_file, 0, .int64);
    const division_cases = harness(b, archive, target, sanitize, "gpu-float64-division", "runtime/tests/gpu_float64/division.c", &.{"runtime/gpu.h"});
    division_cases.addFileArg(divider.bytes);
    division_cases.step.dependOn(divider.validation);
    float64.dependOn(&division_cases.step);
    const optional_division_cases = harness(b, archive, target, sanitize, "gpu-float64-division-if-supported", "runtime/tests/gpu_float64/division.c", &.{"runtime/gpu.h"});
    optional_division_cases.addFileArg(divider.bytes);
    optional_division_cases.addArg("--if-supported");
    optional_division_cases.step.dependOn(divider.validation);
    all.dependOn(&optional_division_cases.step);
    shaders.dependOn(divider.validation);
    // A transfer-only kernel needs none of the arithmetic library. Half uses
    // multiply and its transitive strict helpers, but no add/divide/comparisons.
    const identity = shader(b, checker, "identity", pairKernel(b, "      %result = spirv.BitwiseOr %left, %zero : i32", .software, 0), 0);
    shaders.dependOn(identity.validation);
    const half = shader(b, checker, "half", pairKernel(b,
        \\      %half = spirv.Constant 1056964608 : i32
        \\      %result = spirv.FunctionCall @linea_f32_mul(%left, %half) : (i32, i32) -> i32
    , .software, 0), 0);
    shaders.dependOn(half.validation);
    const headers: []const []const u8 = &.{ "runtime/gpu.h", "runtime/tests/gpu_float32/float_cases.h", "runtime/tests/gpu_float32/images.h" };
    const arithmetic = harness(b, archive, target, sanitize, "gpu-float32-arithmetic", "runtime/tests/gpu_float32/main.c", headers);
    const fma_probe = b.addExecutable(.{
        .name = "gpu-fma-probe",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/gpu_fma_probe.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
            .imports = &.{.{
                .name = "spirv_fma",
                .module = b.createModule(.{ .root_source_file = b.path("src/backend/gpu/spirv_fma.zig") }),
            }},
        }),
    });
    for ([_][]const u8{ "add", "sub", "mul", "div" }) |operation| {
        addPairProfiles(b, checker, arithmetic, shaders, operation, false, if (std.mem.eql(u8, operation, "div")) null else fma_probe);
    }
    float32.dependOn(&arithmetic.step);
    const comparisons = harness(b, archive, target, sanitize, "gpu-float32-comparisons", "runtime/tests/gpu_float32/compare.c", headers);
    for ([_][]const u8{ "eq", "ne", "lt", "le", "gt", "ge" }) |operation| {
        addPairProfiles(b, checker, comparisons, shaders, operation, true, null);
    }
    float32.dependOn(&comparisons.step);
    const matrices = harness(b, archive, target, sanitize, "gpu-numerical", "runtime/tests/gpu_numerical/main.c", &.{"runtime/gpu.h"});
    for ([_][]const u8{ "linea_f32_add", "linea_f32_sub" }) |operation| {
        const image = shader(b, checker, b.fmt("reduce-{s}", .{operation}), numericalSource(b, operation, ""), 7);
        matrices.addFileArg(image.bytes);
        matrices.step.dependOn(image.validation);
        shaders.dependOn(image.validation);
    }
    const matmul = shader(b, checker, "matmul", numericalSource(b, null, ""), 0);
    matrices.addFileArg(matmul.bytes);
    matrices.step.dependOn(matmul.validation);
    shaders.dependOn(matmul.validation);
    const layout = b.step("bench-matrix-layout-gpu", "Measure strict row/column matrix layouts on a real GPU");
    const layout_generator = b.addExecutable(.{
        .name = "gpu-matrix-layout",
        .root_module = b.createModule(.{
            .root_source_file = b.path("build/gpu_matrix_layout.zig"),
            .target = b.graph.host,
            .optimize = .ReleaseSafe,
        }),
    });
    const generate_layout = b.addRunArtifact(layout_generator);
    generate_layout.addFileArg(b.addWriteFiles().add("matmul-row-layout.mlir", numericalSource(b, null, "")));
    const column_source = generate_layout.addOutputFileArg("matmul-column-layout.mlir");
    const column_matmul = shaderFile(b, checker, "matmul-column-layout", column_source, 0, .portable);
    const layout_run = harness(b, archive, target, null, "matrix-layout-gpu", "bench/matrix_layout_gpu.c", &.{"runtime/gpu.h"});
    layout_run.addFileArg(matmul.bytes);
    layout_run.addFileArg(column_matmul.bytes);
    layout_run.step.dependOn(matmul.validation);
    layout_run.step.dependOn(column_matmul.validation);
    layout.dependOn(&layout_run.step);
    const counted = shader(b, checker, "reduce-count-calls", numericalSource(b, "linea_count_add", @embedFile("../runtime/tests/gpu_numerical/count_calls.mlir")), 7);
    matrices.addFileArg(counted.bytes);
    matrices.step.dependOn(counted.validation);
    shaders.dependOn(counted.validation);
    numerical.dependOn(&matrices.step);
    return .{ .hardware = all, .shaders = shaders };
}
