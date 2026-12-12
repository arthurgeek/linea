const std = @import("std");

const compiled_pointwise = "runtime/tests/gpu_runtime/numerical_compiled_pointwise.lin";
const pointwise_chain = "runtime/tests/gpu_runtime/numerical_pointwise_chain.lin";

const cast_program = "runtime/tests/gpu_runtime/numerical_cast.lin";

const checked_wide_programs = [_][]const u8{
    "runtime/tests/gpu_runtime/numerical_checked_int64.lin",
    "runtime/tests/gpu_runtime/numerical_wide_intermediate.lin",
    "runtime/tests/gpu_runtime/numerical_wide_words.lin",
};

const required_device_programs = [_][]const u8{
    "runtime/tests/gpu_runtime/pending_batched_matmul.lin",
    "tests/tensor/owned_slice.lin",
    "tests/tensor/gather_rows.lin",
    "tests/tensor/scatter_add_rows.lin",
    "tests/tensor/scatter_add_rows_workgroups.lin",
    "tests/tensor/argmax_gpu.lin",
    "tests/tensor/concat_gpu.lin",
    "tests/tensor/pad_gpu.lin",
    "tests/tensor/max_pool_gpu.lin",
    "tests/tensor/mean_pool.lin",
    "tests/tensor/sort_axis_resident.lin",
    "tests/tensor/top_k_resident.lin",
    "tests/tensor/random_uniform_resident.lin",
    "runtime/tests/gpu_runtime/resident_convolution.lin",
};

const programs = [_][]const u8{
    "runtime/tests/gpu_runtime/resident_exclusive_scan.lin",
    cast_program,
    "runtime/tests/gpu_runtime/numerical_map.lin",
    "runtime/tests/gpu_runtime/numerical_bits.lin",
    "runtime/tests/gpu_runtime/numerical_words.lin",
    "runtime/tests/gpu_runtime/numerical_signed.lin",
    "runtime/tests/gpu_runtime/numerical_dependent_chain.lin",
    "runtime/tests/gpu_runtime/numerical_pending_zip.lin",
    "runtime/tests/gpu_runtime/numerical_pending_join.lin",
    "runtime/tests/gpu_runtime/numerical_deferred_reduce.lin",
    "runtime/tests/gpu_runtime/numerical_deferred_products.lin",
    "runtime/tests/gpu_runtime/numerical_deferred_matmul_join.lin",
    "runtime/tests/gpu_runtime/numerical_heterogeneous.lin",
    "runtime/tests/gpu_runtime/numerical_wide.lin",
    "runtime/tests/gpu_runtime/numerical_static_words.lin",
    "runtime/tests/gpu_runtime/numerical_count_conversion.lin",
    "runtime/tests/gpu_runtime/numerical_replay.lin",
    "runtime/tests/gpu_runtime/numerical_replay_guards.lin",
    "runtime/tests/gpu_runtime/numerical_replay_counted.lin",
    "runtime/tests/gpu_runtime/numerical_replay_invariant_operands.lin",
    "runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin",
    "runtime/tests/gpu_runtime/numerical_same_sign_replay.lin",
    "runtime/tests/gpu_runtime/numerical_unit_scales.lin",
    "runtime/tests/gpu_runtime/numerical_power_of_two_division.lin",
    "runtime/tests/gpu_runtime/numerical_zero_offsets.lin",
    "runtime/tests/gpu_runtime/numerical_nan_observation.lin",
    "runtime/tests/gpu_runtime/numerical_arena.lin",
    "runtime/tests/gpu_runtime/numerical_values.lin",
    "runtime/tests/gpu_runtime/numerical_irregular.lin",
    "runtime/tests/gpu_runtime/numerical_matmul.lin",
    "runtime/tests/gpu_runtime/numerical_control_flow.lin",
    "runtime/tests/gpu_runtime/numerical_pipeline.lin",
    "runtime/tests/gpu_runtime/numerical_composition.lin",
    compiled_pointwise,
    pointwise_chain,
    "runtime/tests/gpu_runtime/numerical_matrix_epilogue.lin",
    "runtime/tests/gpu_runtime/numerical_map_reduce.lin",
    "runtime/tests/gpu_runtime/numerical_entry_ranges.lin",
    "runtime/tests/gpu_runtime/numerical_failures.lin",
    "runtime/tests/gpu_runtime/numerical_tasks.lin",
    "runtime/tests/gpu_runtime/numerical_shared.lin",
    "runtime/tests/gpu_runtime/numerical_uniform.lin",
    "runtime/tests/gpu_runtime/numerical_identity.lin",
    "examples/gpu_readings.lin",
    "examples/gpu_matrix.lin",
    "examples/numerical_gpu.lin",
    "examples/tensor_pipeline.lin",
};

/// Execute through the actual driver, with mandatory hardware discovery.
pub fn add(b: *std.Build, compiler: std.Build.LazyPath, runtime: std.Build.LazyPath) *std.Build.Step {
    const step = b.step("test-gpu-language", "Execute Linea tensor programs on a real GPU");
    const permutation = b.step("test-gpu-tensor-permutation", "Require resident tensor axis permutation on a real GPU");
    const permutation_tests = hardwareTests(b, compiler, runtime, "examples/tensor_axis_permutation.lin", "device tensor permutation", &.{
        "device tensor permutation copies wide integer bits and keeps arena row order",
        "device tensor permutation exchanges sequence and head axes bit for bit",
    });
    permutation.dependOn(&permutation_tests.step);
    step.dependOn(&permutation_tests.step);
    const axis_reduction = b.step("test-gpu-axis-reductions", "Require resident axis reductions on a real GPU");
    const axis_tests = hardwareTests(b, compiler, runtime, "examples/tensor_axis_reduction.lin", "resident axis reductions", &.{
        "resident axis reductions preserve group order and exact empty seeds",
    });
    const axis_shape = hardwareTests(b, compiler, runtime, "runtime/tests/gpu_runtime/axis_reduction_shape.lin", "resident axis reductions", &.{
        "resident axis reductions refuse a forwarded plan for a different storage length",
    });
    axis_tests.addArg("-O3");
    axis_shape.addArg("-O3");
    axis_reduction.dependOn(&axis_tests.step);
    axis_reduction.dependOn(&axis_shape.step);
    step.dependOn(&axis_tests.step);
    step.dependOn(&axis_shape.step);
    const broadcast_zip = b.step("test-gpu-broadcast-zip", "Require resident tensor broadcast zip on a real GPU");
    const broadcast_tests = hardwareTests(b, compiler, runtime, "std", "gpu.resident broadcast zip", &.{
        "gpu.resident broadcast zip aligns trailing axes and preserves operand order",
    });
    const broadcast_shape = hardwareTests(b, compiler, runtime, "runtime/tests/gpu_runtime/broadcast_plan_shape.lin", "resident broadcasting", &.{
        "resident broadcasting refuses a forwarded plan for a larger buffer",
    });
    broadcast_tests.addArg("-O3");
    broadcast_shape.addArg("-O3");
    broadcast_zip.dependOn(&broadcast_tests.step);
    broadcast_zip.dependOn(&broadcast_shape.step);
    step.dependOn(&broadcast_shape.step);
    const native_f64 = b.step("test-gpu-float64-native", "Require and exercise strict native Float64 tensor operations");
    const wide = command(b, compiler, runtime, "run", "runtime/tests/gpu_runtime/numerical_wide.lin");
    wide.addArgs(&.{ "--", "--require-native" });
    native_f64.dependOn(&wide.step);
    const wide_integer_float_cast = command(b, compiler, runtime, "run", cast_program);
    wide_integer_float_cast.addArgs(&.{ "--", "--int64-float64" });
    native_f64.dependOn(&wide_integer_float_cast.step);
    const direct_f64 = b.step("test-gpu-float64-direct", "Require strict Float64 execution without Int64 instructions");
    const direct = command(b, compiler, runtime, "run", "runtime/tests/gpu_runtime/numerical_heterogeneous.lin");
    direct.addArgs(&.{ "--", "--require-direct" });
    direct_f64.dependOn(&direct.step);
    const mixed = b.step("test-gpu-mixed-native", "Require strict mixed Float32 and Float64 tensor execution");
    const mixed_run = command(b, compiler, runtime, "run", "runtime/tests/gpu_runtime/numerical_heterogeneous.lin");
    mixed_run.addArgs(&.{ "--", "--require-mixed" });
    mixed.dependOn(&mixed_run.step);
    const wide_float_cast = command(b, compiler, runtime, "run", cast_program);
    wide_float_cast.addArgs(&.{ "--", "--float64" });
    mixed.dependOn(&wide_float_cast.step);
    const checked_int64 = b.step("test-gpu-checked-int64", "Require checked Int64 and UInt64 GPU execution");
    for (checked_wide_programs) |path|
        checked_int64.dependOn(&command(b, compiler, runtime, "run", path).step);
    const wide_integer_cast = command(b, compiler, runtime, "run", cast_program);
    wide_integer_cast.addArgs(&.{ "--", "--int64" });
    checked_int64.dependOn(&wide_integer_cast.step);
    for (required_device_programs) |path| {
        const run = command(b, compiler, runtime, "run", path);
        run.addArgs(&.{ "--", "--require-device" });
        step.dependOn(&run.step);
    }
    const wide_chain = command(b, compiler, runtime, "run", pointwise_chain);
    wide_chain.addArgs(&.{ "--", "--wide" });
    checked_int64.dependOn(&wide_chain.step);
    const wide_zip_map = command(b, compiler, runtime, "run", compiled_pointwise);
    wide_zip_map.addArgs(&.{ "--", "--zip-wide" });
    checked_int64.dependOn(&wide_zip_map.step);
    for (programs) |path| {
        const variants: usize = if (std.mem.endsWith(u8, path, "numerical_pipeline.lin")) 2 else 1;
        for (0..variants) |variant| {
            const run = command(b, compiler, runtime, "run", path);
            if (variant != 0) run.addArgs(&.{ "--", "another-argument" });
            step.dependOn(&run.step);
        }
    }
    // Example mains may intentionally succeed without a device. Qualification
    // separately requires specific authored GPU tests to pass, not merely a
    // successful process or an empty filter with no skipped tests.
    const library_tests = hardwareTests(b, compiler, runtime, "std", "gpu.", &.{
        "gpu.compiled maps preserve composition reduction and product order",
        "gpu.compiled zip maps the ordered difference and refuses unequal shapes",
        "gpu.deferred compiled matrix epilogue runs after the complete dot product",
        "gpu.deferred compiled matrix join applies its epilogue to both mapped inputs",
        "gpu.deferred compiled reduction applies the seed to mapped values",
        "gpu.deferred compiled zip joins both mapped branches in operand order",
        "gpu.deferred compiled zip maps the difference after its predecessor",
        "gpu.pending compiled matrix epilogue runs after the complete dot product",
        "gpu.pending compiled matrix join applies its epilogue to both mapped inputs",
        "gpu.pending compiled reduction applies the seed to mapped values",
        "gpu.pending compiled zip joins both mapped branches in operand order",
        "gpu.pending compiled zip maps the difference after its predecessor",
        "gpu.completed map preserves GPU subnormals and refuses unsupported ordinary bodies",
        "gpu.SIMD GPU Float32 operations and helper calls preserve raw component bits",
        "gpu.matrix dimensions follow nested array lengths",
        "gpu.opening a device reports unavailable capability or owns a device",
        "gpu.resident casts round integer ties to even and preserve shape",
        "gpu.pending batched products preserve batch order and reject oversized results",
        "gpu.pending maps publish the final result after dependent dispatch",
        "gpu.pending row gather stages host indices before a dependent map",
        "gpu.pending row scatter stages indices and accumulates in source order",
        "gpu.typed resident Boolean masks preserve logical values and device words",
        "gpu.upload preserves raw bits and checks zero dimensions before overflow",
        "gpu.resident batched matmul isolates batch offsets and initializes empty contractions",
        "gpu.resident batched matmul rejects mismatched storage and overflowing output bytes",
        "gpu.resident broadcast zip aligns trailing axes and preserves operand order",
        "gpu.an arena opens without committing bytes and rejects a zero budget reservation",
        "gpu.an arena handle copies rows directly without changing their bits",
        "gpu.reset permits another epoch after the last observation",
        "gpu.resident Float32 logarithm matches CPU bits and a decimal oracle",
    });
    step.dependOn(&library_tests.step);
    for ([_][]const u8{ "examples/gpu_readings.lin", "examples/gpu_matrix.lin", "examples/numerical_gpu.lin" }) |path| {
        const expected: []const []const u8 = if (std.mem.eql(u8, path, "examples/numerical_gpu.lin"))
            &.{ "GPU computation returns the expected values", "GPU empty fixed matrix products preserve every component bit" }
        else
            &.{"GPU computation returns the expected values"};
        const run = hardwareTests(b, compiler, runtime, path, "GPU", expected);
        step.dependOn(&run.step);
    }
    const benchmark = hardwareTests(b, compiler, runtime, "examples/benchmark_execution", "GPU", &.{"GPU uses the same computation"});
    step.dependOn(&benchmark.step);
    const mean_reference = "resident axis mean preserves shapes and canonicalizes empty groups";
    const mean = hardwareTests(b, compiler, runtime, "examples/tensor_axis_reduction.lin", mean_reference, &.{mean_reference});
    mean.addArg("-O3");
    step.dependOn(&mean.step);
    const scan_reference = "resident scans preserve strided prefixes across workgroups";
    const scan = hardwareTests(b, compiler, runtime, "examples/tensor_axis_reduction.lin", scan_reference, &.{scan_reference});
    scan.addArg("-O3");
    step.dependOn(&scan.step);
    const mandelbrot = hardwareTests(b, compiler, runtime, "examples/mandelbrot", "GPU", &.{
        "Mandelbrot GPU matches the CPU frame bit for bit",
        "Mandelbrot GPU overlap returns a complete frame",
        "the GPU shader selects the expected colors",
    });
    step.dependOn(&mandelbrot.step);
    const pipeline = hardwareTests(b, compiler, runtime, "examples/tensor_pipeline.lin", "GPU", &.{
        "GPU pipeline matches the complete host algorithm",
        "GPU arena pipeline preserves the result across reset epochs",
    });
    step.dependOn(&pipeline.step);
    const named_reductions = b.step("test-gpu-named-reductions", "Require resident named sum and max on a real GPU");
    const axes = hardwareTests(b, compiler, runtime, "examples/tensor_axis_reduction.lin", "resident named reductions", &.{
        "resident named reductions preserve strict sum order and maximum value bits",
        "resident named reductions fold nonadjacent axes and seed empty groups",
    });
    axes.addArg("-O3");
    named_reductions.dependOn(&axes.step);
    step.dependOn(&axes.step);
    if (b.graph.host.result.os.tag == .macos) {
        const fusion = b.step("test-gpu-pointwise-fusion", "Require one compiled pointwise dispatch with only input and output allocations on MoltenVK");
        for ([_][]const u8{ compiled_pointwise, pointwise_chain }) |path| {
            const build = command(b, compiler, runtime, "build", path);
            build.addArgs(&.{ "-O3", "-o" });
            const name = std.fs.path.stem(path);
            const binary = build.addOutputFileArg(name);
            const trace = pointwiseFusionTrace(b, binary, name, "--one-dispatch", "2");
            fusion.dependOn(&trace.step);
            if (std.mem.eql(u8, path, compiled_pointwise)) {
                const zip_trace = pointwiseFusionTrace(b, binary, name, "--zip-one-dispatch", "3");
                fusion.dependOn(&zip_trace.step);
            }
        }
    }
    return step;
}

fn pointwiseFusionTrace(b: *std.Build, binary: std.Build.LazyPath, name: []const u8, mode: []const u8, buffer_count: []const u8) *std.Build.Step.Run {
    const verify = b.addSystemCommand(&.{
        "/bin/sh", "-c",
        \\trace=$("$1" "$2" 2>&1) || {
        \\    printf '%s\n' "$trace" >&2
        \\    exit 1
        \\}
        \\printf '%s\n' "$trace" | awk -v name="$0 $2" -v expected="$3" '
        \\    /^\[mvk-trace\] vkCmdDispatch(Indirect)?\(/ { dispatches++ }
        \\    /^\[mvk-trace\] vkQueueSubmit\(/ { submissions++ }
        \\    /^\[mvk-trace\] vkAllocateMemory\(/ { allocations++ }
        \\    /^\[mvk-trace\] vkCreateBuffer\(/ { buffers++ }
        \\    END {
        \\        printf "%s: %d dispatch, %d submission, %d allocations, %d buffers\n", name, dispatches, submissions, allocations, buffers
        \\        exit !(dispatches == 1 && submissions == 1 && allocations == expected && buffers == expected)
        \\    }'
        ,
        name,
    });
    verify.setEnvironmentVariable("MVK_CONFIG_TRACE_VULKAN_CALLS", "1");
    verify.addFileArg(binary);
    verify.addArgs(&.{ mode, buffer_count });
    verify.has_side_effects = true;
    return verify;
}

/// Build the same programs, including admitted device functions and embedded
/// images, without opening a device. The standard library's own tests cover
/// this driver path in the ordinary suite as well.
pub fn addCompile(b: *std.Build, compiler: std.Build.LazyPath, runtime: std.Build.LazyPath) *std.Build.Step {
    const step = b.step("test-gpu-compile", "Compile and embed Linea GPU programs without hardware");
    for (programs ++ checked_wide_programs ++ required_device_programs) |path| {
        const run = command(b, compiler, runtime, "build", path);
        run.addArg("-o");
        _ = run.addOutputFileArg(std.fs.path.stem(path));
        step.dependOn(&run.step);
    }
    return step;
}

fn hardwareTests(b: *std.Build, compiler: std.Build.LazyPath, runtime: std.Build.LazyPath, path: []const u8, filter: []const u8, expected: []const []const u8) *std.Build.Step.Run {
    if (expected.len == 0) @panic("GPU qualification requires named test outcomes");
    const run = command(b, compiler, runtime, "test", path);
    run.addArgs(&.{ "--deny-skips", "--filter", filter });
    run.expectExitCode(0);
    for (expected) |name| run.expectStdOutMatch(b.fmt("ok    {s}\n", .{name}));
    return run;
}

fn command(b: *std.Build, compiler: std.Build.LazyPath, runtime: std.Build.LazyPath, verb: []const u8, path: []const u8) *std.Build.Step.Run {
    const run = b.addSystemCommand(&.{"env"});
    run.addPrefixedFileArg("LINEA_RUNTIME=", runtime);
    run.addFileArg(compiler);
    run.addArg(verb);
    run.addFileArg(b.path(path));
    run.has_side_effects = true;
    return run;
}
