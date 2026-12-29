const std = @import("std");

const compiled_pointwise = "runtime/tests/gpu_runtime/numerical_compiled_pointwise.lin";
const pointwise_chain = "runtime/tests/gpu_runtime/numerical_pointwise_chain.lin";

const cast_program = "runtime/tests/gpu_runtime/numerical_cast.lin";

const checked_wide_programs = [_][]const u8{
    "runtime/tests/gpu_runtime/numerical_checked_int64.lin",
    "runtime/tests/gpu_runtime/numerical_wide_intermediate.lin",
    "runtime/tests/gpu_runtime/numerical_wide_words.lin",
    "runtime/tests/gpu_runtime/numerical_mixed_wide_float.lin",
};

const required_device_programs = [_][]const u8{
    "runtime/tests/gpu_runtime/pending_batched_matmul.lin",
    "runtime/tests/gpu_runtime/selected_matrix_adjoints.lin",
    "tests/tensor/owned_slice.lin",
    "tests/tensor/gather_rows.lin",
    "tests/tensor/scatter_add_rows.lin",
    "tests/tensor/scatter_add_rows_workgroups.lin",
    "tests/tensor/argmax_gpu.lin",
    "tests/tensor/matrix_arithmetic_policy_gpu.lin",
    "tests/tensor/matrix_medium_policy_gpu.lin",
    "tests/tensor/finite_pair_gpu.lin",
    "tests/tensor/finite_collection_gpu.lin",
    "tests/tensor/ordered_axis_sum_gpu.lin",
    "tests/tensor/recorded_relu_fusion_gpu.lin",
    "tests/tensor/uniform_zip_gpu.lin",
    "tests/tensor/adamw_fused_gpu.lin",
    "tests/tensor/native_map_gpu.lin",
    "tests/tensor/map_split_gpu.lin",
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
    "runtime/tests/gpu_runtime/numerical_softmax.lin",
    "runtime/tests/gpu_runtime/resident_exclusive_scan.lin",
    "runtime/tests/gpu_runtime/resident_associative_scan.lin",
    "runtime/tests/gpu_runtime/resident_compaction.lin",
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
    "runtime/tests/gpu_runtime/numerical_homogeneous_records.lin",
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
    const strided_copy = hardwareTests(b, compiler, runtime, "std", "gpu.resident strided copy", &.{
        "gpu.resident strided copy preserves large tiled packed and fallback layouts",
    });
    const scalar_collection = hardwareTests(b, compiler, runtime, "std", "gpu.resident scalar collection", &.{
        "gpu.resident scalar collection writes ordered slots and reuses its buffer",
    });
    broadcast_tests.addArg("-O3");
    broadcast_shape.addArg("-O3");
    strided_copy.addArg("-O3");
    scalar_collection.addArg("-O3");
    broadcast_zip.dependOn(&broadcast_tests.step);
    broadcast_zip.dependOn(&broadcast_shape.step);
    broadcast_zip.dependOn(&strided_copy.step);
    broadcast_zip.dependOn(&scalar_collection.step);
    step.dependOn(&broadcast_shape.step);
    step.dependOn(&strided_copy.step);
    step.dependOn(&scalar_collection.step);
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
    const softmax_reference = "gpu.resident row softmax matches host bits and handles exceptional values";
    const dropout_names = [_][]const u8{
        "gpu.dropout queued forward and backward share one mask or bypass both",
        "gpu.dropout queued backward rejects a different shape even on bypass",
        "gpu.dropout queued attention retains original probabilities for score gradients",
    };
    const pullback_names = [_][]const u8{
        "gpu.resident matrix pullback splits and rejoins two causal heads on device",
        "gpu.resident matrix pullback reverses packed column gathers and scatters in an arena",
        "gpu.resident matrix pullback combines tied lookup and projection gradients for repeated tokens",
        "gpu.resident matrix pullback validates arena labels before queuing row losses",
        "gpu.resident matrix pullback rebinds class labels and scales a transposed mean loss",
        "gpu.resident matrix pullback rebinds affine normalization and skips detached statistics",
        "gpu.resident matrix pullback reuses a fresh attention dropout mask in both passes",
        "gpu.resident matrix pullback excludes nonfinite seeds across two softmax axes",
        "gpu.resident matrix pullback replays causal attention with shared queries and keys",
        "gpu.resident matrix pullback rebinds weights and computes the shared residual derivative",
        "gpu.resident matrix pullback reduces a broadcast bias after exact GELU",
    };
    const dropout = hardwareTests(b, compiler, runtime, "std", "gpu.dropout queued", &dropout_names);
    dropout.addArg("-O3");
    b.step("test-gpu-dropout", "Require queued dropout and masked attention gradients on a real GPU").dependOn(&dropout.step);
    const pullback = hardwareTests(b, compiler, runtime, "std", "gpu.resident matrix pullback", &pullback_names);
    pullback.addArg("-O3");
    b.step("test-gpu-matrix-pullback", "Require resident matrix program replay on a real GPU").dependOn(&pullback.step);
    const optimizer_names = [_][]const u8{
        "gpu.queued optimizer publishes a complete group only after the last download validates",
        "gpu.queued optimizer rejects incompatible clocks shapes rates and rules before publication",
        "gpu.queued optimizer detects invalid moments without replacing the CPU checkpoint",
        "gpu.queued optimizer follows all six CPU rules through schedule and restoration",
    };
    const optimizer = hardwareTests(b, compiler, runtime, "std", "gpu.queued optimizer", &optimizer_names);
    optimizer.addArg("-O3");
    b.step("test-gpu-optimizer", "Require queued optimizer parity and restoration on a real GPU").dependOn(&optimizer.step);
    const batch_names = [_][]const u8{
        "gpu.target accumulation consumes invalid pending inputs without publishing a mean",
        "gpu.target accumulation queues an uneven mean before one resident step",
    };
    const batches = hardwareTests(b, compiler, runtime, "std", "target accumulation", &batch_names);
    batches.addArg("-O3");
    b.step("test-gpu-accumulation", "Require target-weighted microbatch updates on a real GPU").dependOn(&batches.step);
    const library_tests = hardwareTests(b, compiler, runtime, "std", "gpu.", &(dropout_names ++ pullback_names ++ optimizer_names ++ batch_names ++ [_][]const u8{
        softmax_reference,
        "gpu.shared uniform zip preserves both independently rounded results",
        "gpu.dependent uniform zip preserves the rounded intermediate and weight",
        "gpu.uniform zip program preserves three published rounded results",
        "gpu.grouped gradient means preserve order shape and independently rounded values",
        "gpu.softmax adjoint rejected rows preserve exact ordered rounding",
        "gpu.queued AdamW preserves two resident moments across consecutive steps",
        "gpu.queued AdamW rejects invalid settings and inconsistent shapes",
        "gpu.queued AdamW resolves gradients around epsilon against a Float64 reference",
        "gpu.queued saved maps leave the producer available for advancement",
        "gpu.queued cross entropy stages one index per row and preserves single class failures",
        "gpu.queued retained branches preserve the source and scatter duplicate rows in order",
        "gpu.queued retained broadcasts read the saved row across rank changes",
        "gpu.queued retained invalid permutations and indices leave the producer usable",
        "gpu.pending broadcast expands an embedding row before a resident map",
        "gpu.pending reshape returns the same operation on a shape error",
        "gpu.queued retained reductions branch without consuming the original chain",
        "gpu.queued retained reduction rejects repeated axes and leaves the producer usable",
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
        "gpu.resident queued clipping handles empty zero and invalid groups",
        "gpu.resident queued clipping preserves a normal product with a tiny factor",
        "gpu.resident queued clipping shares one multiplier across independent shapes",
        "gpu.pending batched products preserve batch order and reject oversized results",
        "gpu.selected preparation skips exclusive binding transposes and preserves pinned ones",
        "gpu.selected transposed product outputs preserve rounded rectangular contractions",
        "gpu.pending left transposed products preserve rectangular batched layouts and fallback",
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
    }));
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
    const softmax = hardwareTests(b, compiler, runtime, "examples/tensor_softmax.lin", "GPU", &.{"GPU softmax reproduces host class probabilities"});
    softmax.addArg("-O3");
    const softmax_check = hardwareTests(b, compiler, runtime, "std", softmax_reference, &.{softmax_reference});
    softmax_check.addArg("-O3");
    const softmax_hardware = b.step("test-gpu-softmax", "Verify resident softmax and its reference on a real GPU");
    softmax_hardware.dependOn(&softmax.step);
    softmax_hardware.dependOn(&softmax_check.step);
    const tensor_foundation = b.step("test-gpu-tensor-foundation", "Verify resident exponential, reductions, broadcasting, and softmax on a real GPU");
    tensor_foundation.dependOn(softmax_hardware);
    tensor_foundation.dependOn(axis_reduction);
    tensor_foundation.dependOn(named_reductions);
    tensor_foundation.dependOn(broadcast_zip);
    const exp_reference = "resident Float32 exponential matches CPU bits and the reference";
    const exp = hardwareTests(b, compiler, runtime, "examples/float32_exp.lin", exp_reference, &.{exp_reference});
    exp.addArg("-O3");
    tensor_foundation.dependOn(&exp.step);
    const queued_fold = "queued axis reduction folds a transformed tensor before a single wait";
    const queued = hardwareTests(b, compiler, runtime, "examples/tensor_axis_reduction.lin", queued_fold, &.{queued_fold});
    queued.addArg("-O3");
    tensor_foundation.dependOn(&queued.step);
    step.dependOn(tensor_foundation);
    const canonical = "canonical decoder shares effective updates on CPU and GPU";
    const profile = "canonical decoder profiles both residual branches on GPU";
    const mini_gpt = hardwareTests(b, compiler, runtime, "examples/mini-gpt", "on CPU and GPU", &.{canonical});
    const observations = hardwareTests(b, compiler, runtime, "examples/mini-gpt", "residual branches on GPU", &.{profile});
    const accumulated = "nn.indexed GPU microbatches publish one clipped effective update at either replay depth";
    const replay = hardwareTests(b, compiler, runtime, "std", "indexed GPU microbatches", &.{accumulated});
    const tape = hardwareTests(b, compiler, runtime, "examples/mini-gpt", "canonical resident decoder tape", &.{
        "canonical resident decoder tape matches every CPU adjoint across dropout replays",
    });
    const cached = hardwareTests(b, compiler, runtime, "std", "resident decoder", &.{
        "nn.cached resident decoder composes two heads over an independent model definition",
        "nn.packed tied resident decoder preserves cached append and rolling position reset",
    });
    const generation = hardwareTests(b, compiler, runtime, "std", "autoregressive resident generation", &.{
        "nn.autoregressive resident generation agrees with repeated full-prefix inference",
    });
    const evaluation = hardwareTests(b, compiler, runtime, "std", "resident indexed window scoring", &.{
        "nn.resident indexed window scoring excludes nonfinite padding but refuses scored rows",
    });
    const tape_gate = b.step("test-gpu-decoder-tape", "Verify accumulated adjoints and dropout replay on hardware");
    const gpu_training = b.step("test-gpu-mini-gpt", "Verify canonical MiniGPT training, evaluation and generation on hardware");
    for ([_]*std.Build.Step.Run{ mini_gpt, observations, replay, tape, cached, generation, evaluation }) |fixture| {
        fixture.addArg("-O3");
        gpu_training.dependOn(&fixture.step);
    }
    tape_gate.dependOn(&tape.step);
    tape_gate.dependOn(&replay.step);
    step.dependOn(gpu_training);
    if (b.graph.host.result.os.tag == .macos) {
        const native = b.step("test-gpu-native-metal-map", "Require native Metal resident maps, chained dependencies and arena reuse");
        for ([_][]const u8{ "tests/tensor/native_map_gpu.lin", "tests/tensor/map_split_gpu.lin" }) |path| {
            const run = command(b, compiler, runtime, "run", path);
            run.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
            run.addArgs(&.{ "-O3", "--", "--require-device" });
            native.dependOn(&run.step);
        }
        const explicit_build = command(b, compiler, runtime, "build", "tests/tensor/explicit_device_gpu.lin");
        explicit_build.setEnvironmentVariable("LINEA_GPU_BACKEND", "vulkan");
        explicit_build.addArgs(&.{ "-O3", "-o" });
        const explicit_binary = explicit_build.addOutputFileArg("explicit-device");
        for ([_][]const u8{ "metal", "vulkan" }) |backend| {
            const run = b.addSystemCommand(&.{ "/bin/sh", "-c", "exec \"$1\" \"$2\"", "explicit-device" });
            run.addFileArg(explicit_binary);
            run.addArg(backend);
            run.setEnvironmentVariable("LINEA_GPU_BACKEND", if (std.mem.eql(u8, backend, "metal")) "vulkan" else "metal");
            run.has_side_effects = true;
            native.dependOn(&run.step);
        }
        step.dependOn(native);
        const native_tensors = b.step("test-gpu-native-metal-tensors", "Require native Metal tensor operations and recorded adjoints");
        native_tensors.dependOn(native);
        for ([_][]const u8{
            "runtime/tests/gpu_runtime/numerical_softmax.lin",
            "runtime/tests/gpu_runtime/numerical_deferred_reduce.lin",
            "runtime/tests/gpu_runtime/numerical_deferred_products.lin",
            "tests/tensor/batched_matmul_transposed_gpu.lin",
            "tests/tensor/pad_gpu.lin",
        }) |path| {
            const tensor_run = command(b, compiler, runtime, "run", path);
            tensor_run.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
            tensor_run.addArgs(&.{ "-O3", "--", "--require-device" });
            native_tensors.dependOn(&tensor_run.step);
        }
        const native_random = b.step("test-gpu-native-metal-random", "Require exact native Metal Philox uniforms and dropout masks");
        const uniform = command(b, compiler, runtime, "run", "tests/tensor/random_uniform_resident.lin");
        uniform.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
        uniform.addArgs(&.{ "-O3", "--", "--require-device" });
        native_random.dependOn(&uniform.step);
        for ([_][]const u8{
            "gpu.dropout offsets retain all lanes across a workgroup and high counter carry",
            "gpu.dropout device matches exact masks for extreme probabilities",
        }) |name| {
            const random_test = hardwareTests(b, compiler, runtime, "std/gpu", name, &.{name});
            random_test.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
            random_test.addArg("-O3");
            native_random.dependOn(&random_test.step);
        }
        native_tensors.dependOn(native_random);
        const native_matrix = b.step("test-gpu-native-metal-matrix", "Require native SIMD and MPS matrix admission and ordered fallback on hardware");
        const matrix_build = command(b, compiler, runtime, "build", "tests/tensor/matrix_arithmetic_policy_gpu.lin");
        matrix_build.addArgs(&.{ "-O3", "-o" });
        const matrix_binary = matrix_build.addOutputFileArg("native-matrix");
        const provider_build = command(b, compiler, runtime, "build", "build/qualification/numerical-bench-summary.lin");
        provider_build.addArgs(&.{ "-O3", "-o" });
        const provider_binary = provider_build.addOutputFileArg("provider-verifier");
        for ([_][]const u8{ "generated", "auto", "mps" }, [_][]const u8{ "linea_metal_matrix_product", "linea_mps_matrix_product", "linea_mps_matrix_product" }) |provider, expected| {
            const verify = b.addSystemCommand(&.{
                "/bin/sh",       "-c",
                \\directory=$(mktemp -d) || exit 1
                \\trap 'rm -f "$directory/trace.json" "$directory/mixed.json"; rmdir "$directory"' EXIT
                \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json"
                \\export LINEA_PROFILE_CAPACITY=16384 LINEA_PROFILE_TIMESTAMPS=0
                \\"$1" --require-device --native-fixtures || exit 1
                \\"$2" --matrix-provider-fixture "$LINEA_PROFILE_RUNTIME_TRACE" metal "$3" packed || exit 1
                \\jq '([.traceEvents[] | select(.cat=="gpu.metal.command") | .args.submission_id] | first) as $first | .traceEvents |= map(if .cat=="gpu.metal.command" then .args.device_id = (if .args.submission_id==$first then 2 else 1 end) else . end)' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/mixed.json" || exit 1
                \\if "$2" --matrix-provider-fixture "$directory/mixed.json" metal "$3" packed; then exit 1; fi
                ,
                "native-matrix",
            });
            verify.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
            verify.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", provider);
            verify.addFileArg(matrix_binary);
            verify.addFileArg(provider_binary);
            verify.addArg(expected);
            verify.has_side_effects = true;
            native_matrix.dependOn(&verify.step);
        }
        const medium_build = command(b, compiler, runtime, "build", "tests/tensor/matrix_medium_policy_gpu.lin");
        medium_build.addArgs(&.{ "-O3", "-o" });
        const medium_binary = medium_build.addOutputFileArg("medium-matrix-policy");
        const medium_verify = b.addSystemCommand(&.{
            "/bin/sh",              "-c",
            \\directory=$(mktemp -d) || exit 1
            \\trap 'rm -f "$directory/trace.json"; rmdir "$directory"' EXIT
            \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json"
            \\export LINEA_PROFILE_CAPACITY=16384 LINEA_PROFILE_TIMESTAMPS=0 LINEA_PROFILE_CLASSIFIER=1
            \\"$1" --require-device || exit 1
            \\"$2" --matrix-medium-provider-fixture "$LINEA_PROFILE_RUNTIME_TRACE"
            ,
            "medium-native-matrix",
        });
        medium_verify.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
        medium_verify.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", "mps");
        medium_verify.addFileArg(medium_binary);
        medium_verify.addFileArg(provider_binary);
        medium_verify.has_side_effects = true;
        native_matrix.dependOn(&medium_verify.step);
        const native_strided_copy = b.step("test-gpu-native-metal-strided-copy", "Require specialized native strided-copy execution and portable fallback");
        const strided_verify = b.addSystemCommand(&.{
            "/bin/sh",             "-c",
            \\directory=$(mktemp -d) || exit 1
            \\trap 'rm -f "$directory/trace.json" "$directory/test.log"; rmdir "$directory"' EXIT
            \\export LINEA_RUNTIME="$2" LINEA_GPU_BACKEND=metal
            \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json" LINEA_PROFILE_CAPACITY=16384 LINEA_PROFILE_TIMESTAMPS=0
            \\"$1" test "$4" --deny-skips --filter "resident strided copy preserves large tiled packed and fallback layouts" > "$directory/test.log" || exit 1
            \\grep -Fxq 'ok    gpu.resident strided copy preserves large tiled packed and fallback layouts' "$directory/test.log" || exit 1
            \\"$3" --strided-copy-fixture "$LINEA_PROFILE_RUNTIME_TRACE" || exit 1
            ,
            "native-strided-copy",
        });
        strided_verify.addFileArg(compiler);
        strided_verify.addFileArg(runtime);
        strided_verify.addFileArg(provider_binary);
        strided_verify.addFileArg(b.path("std/gpu"));
        strided_verify.has_side_effects = true;
        native_strided_copy.dependOn(&strided_verify.step);
        native_tensors.dependOn(native_strided_copy);
        const native_finite = b.step("test-gpu-native-metal-finite", "Require native paired finite reduction and complete provider evidence");
        const finite_build = command(b, compiler, runtime, "build", "tests/tensor/finite_pair_gpu.lin");
        finite_build.addArgs(&.{ "-O3", "-o" });
        const finite_binary = finite_build.addOutputFileArg("native-finite-pair");
        const finite_verify = b.addSystemCommand(&.{
            "/bin/sh",            "-c",
            \\directory=$(mktemp -d) || exit 1
            \\trap 'rm -f "$directory/trace.json" "$directory/missing.json"; rmdir "$directory"' EXIT
            \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json" LINEA_PROFILE_CAPACITY=16384
            \\"$1" --require-device || exit 1
            \\"$2" --finite-pair-fixture "$LINEA_PROFILE_RUNTIME_TRACE" || exit 1
            \\jq '(.traceEvents | map(.name=="linea_finite_pair") | index(true)) as $i | del(.traceEvents[$i])' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/missing.json" || exit 1
            \\if "$2" --finite-pair-fixture "$directory/missing.json"; then exit 1; fi
            ,
            "native-finite-pair",
        });
        finite_verify.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
        finite_verify.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", "mps");
        finite_verify.addFileArg(finite_binary);
        finite_verify.addFileArg(provider_binary);
        finite_verify.has_side_effects = true;
        native_finite.dependOn(&finite_verify.step);
        const collection_build = command(b, compiler, runtime, "build", "tests/tensor/finite_collection_gpu.lin");
        collection_build.addArgs(&.{ "-O3", "-o" });
        const collection_binary = collection_build.addOutputFileArg("native-finite-collection");
        const collection_verify = b.addSystemCommand(&.{
            "/bin/sh",                  "-c",
            \\directory=$(mktemp -d) || exit 1
            \\trap 'rm -f "$directory/trace.json" "$directory/missing.json" "$directory/forged.json"; rmdir "$directory"' EXIT
            \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json" LINEA_PROFILE_CAPACITY=16384
            \\"$1" --require-device || exit 1
            \\"$2" --finite-collection-fixture "$LINEA_PROFILE_RUNTIME_TRACE" || exit 1
            \\jq '(.traceEvents | map(.name=="linea_finite_accumulate") | index(true)) as $i | del(.traceEvents[$i])' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/missing.json" || exit 1
            \\if "$2" --finite-collection-fixture "$directory/missing.json"; then exit 1; fi
            \\jq '(.traceEvents | map(.name=="linea_finite_accumulate") | index(true)) as $i | .traceEvents[$i].args.shader_hash="abcdef0123456789"' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
            \\if "$2" --finite-collection-fixture "$directory/forged.json"; then exit 1; fi
            ,
            "native-finite-collection",
        });
        collection_verify.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
        collection_verify.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", "mps");
        collection_verify.addFileArg(collection_binary);
        collection_verify.addFileArg(provider_binary);
        collection_verify.has_side_effects = true;
        native_finite.dependOn(&collection_verify.step);
        const collection_portable = std.Build.Step.Run.create(b, "check the portable finite collection");
        collection_portable.addFileArg(collection_binary);
        collection_portable.addArg("--require-device");
        collection_portable.setEnvironmentVariable("LINEA_GPU_BACKEND", "vulkan");
        collection_portable.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", "vulkan");
        collection_portable.has_side_effects = true;
        native_finite.dependOn(&collection_portable.step);
        native_tensors.dependOn(native_finite);

        const ordered_sum = b.step("test-gpu-native-metal-ordered-sum", "Require the ordered native Float32 sum and both physical outputs");
        const ordered_sum_build = command(b, compiler, runtime, "build", "tests/tensor/ordered_axis_sum_gpu.lin");
        ordered_sum_build.addArgs(&.{ "-O3", "-o" });
        const ordered_sum_binary = ordered_sum_build.addOutputFileArg("native-ordered-axis-sum");
        const ordered_sum_verify = b.addSystemCommand(&.{
            "/bin/sh",                 "-c",
            \\directory=$(mktemp -d) || exit 1
            \\trap 'rm -f "$directory/trace.json" "$directory/missing.json" "$directory/forged.json"; rmdir "$directory"' EXIT
            \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json" LINEA_PROFILE_CAPACITY=16384
            \\"$1" --require-device || exit 1
            \\"$2" --ordered-sum-fixture "$LINEA_PROFILE_RUNTIME_TRACE" || exit 1
            \\jq '(.traceEvents | map(.name=="linea_ordered_sum") | index(true)) as $i | del(.traceEvents[$i])' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/missing.json" || exit 1
            \\if "$2" --ordered-sum-fixture "$directory/missing.json"; then exit 1; fi
            \\jq '(.traceEvents | map(.name=="linea_ordered_sum") | index(true)) as $i | .traceEvents[$i].args.shader_hash="abcdef0123456789"' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
            \\if "$2" --ordered-sum-fixture "$directory/forged.json"; then exit 1; fi
            ,
            "native-ordered-axis-sum",
        });
        ordered_sum_verify.setEnvironmentVariable("LINEA_GPU_BACKEND", "metal");
        ordered_sum_verify.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", "mps");
        ordered_sum_verify.addFileArg(ordered_sum_binary);
        ordered_sum_verify.addFileArg(provider_binary);
        ordered_sum_verify.has_side_effects = true;
        ordered_sum.dependOn(&ordered_sum_verify.step);
        const ordered_sum_portable = std.Build.Step.Run.create(b, "check the portable ordered axis sum");
        ordered_sum_portable.addFileArg(ordered_sum_binary);
        ordered_sum_portable.addArg("--require-device");
        ordered_sum_portable.setEnvironmentVariable("LINEA_GPU_BACKEND", "vulkan");
        ordered_sum_portable.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", "vulkan");
        ordered_sum_portable.has_side_effects = true;
        ordered_sum.dependOn(&ordered_sum_portable.step);
        native_tensors.dependOn(ordered_sum);

        const adamw_fusion = b.step("test-gpu-adamw-fusion", "Require four resident AdamW operations and exact state on both GPU backends");
        const adamw_build = command(b, compiler, runtime, "build", "tests/tensor/adamw_fused_gpu.lin");
        adamw_build.addArgs(&.{ "-O3", "-o" });
        const adamw_binary = adamw_build.addOutputFileArg("fused-adamw");
        for ([_][]const u8{ "metal", "vulkan" }, [_][]const u8{ "mps", "vulkan" }) |backend, provider| {
            const adamw_verify = b.addSystemCommand(&.{
                "/bin/sh",     "-c",
                \\directory=$(mktemp -d) || exit 1
                \\trap 'rm -f "$directory/trace.json" "$directory/missing.json" "$directory/forged.json"; rmdir "$directory"' EXIT
                \\export LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json" LINEA_PROFILE_CAPACITY=16384
                \\"$1" --require-device || exit 1
                \\"$2" --adamw-fusion-fixture "$LINEA_PROFILE_RUNTIME_TRACE" "$3" || exit 1
                \\jq '(.traceEvents | map(.name=="linea_zip") | index(true)) as $i | del(.traceEvents[$i])' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/missing.json" || exit 1
                \\if "$2" --adamw-fusion-fixture "$directory/missing.json" "$3"; then exit 1; fi
                \\jq '(.traceEvents | map(.name=="linea_zip") | index(true)) as $i | .traceEvents[$i].args.shader_hash="1111111111111111"' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
                \\if "$2" --adamw-fusion-fixture "$directory/forged.json" "$3"; then exit 1; fi
                \\jq '(.traceEvents | map(.name=="linea_zip") | index(true)) as $i | .traceEvents[$i].args.push[1] += 1' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
                \\if "$2" --adamw-fusion-fixture "$directory/forged.json" "$3"; then exit 1; fi
                \\if [ "$3" = metal ]; then
                \\    jq '(.traceEvents | map(.name=="linea_zip" and .args.stage==1) | index(true)) as $i | .traceEvents[$i].args.submission_id as $s | (.traceEvents | map(.name=="linea_zip" and .args.submission_id==$s and .args.stage==2) | index(true)) as $j | .traceEvents[$i].args.stage=2 | .traceEvents[$j].args.stage=1' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
                \\    if "$2" --adamw-fusion-fixture "$directory/forged.json" "$3"; then exit 1; fi
                \\    jq '(.traceEvents | map(.name=="linea_zip" and .args.stage==1) | index(true)) as $i | .traceEvents[$i].args.command_id += 100000' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
                \\    if "$2" --adamw-fusion-fixture "$directory/forged.json" "$3"; then exit 1; fi
                \\    jq '(.traceEvents | map(.name=="linea_zip" and .args.stage==1) | index(true)) as $i | .traceEvents[$i].args.stage=0' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
                \\    if "$2" --adamw-fusion-fixture "$directory/forged.json" "$3"; then exit 1; fi
                \\    jq '.traceEvents |= (to_entries | map(if .value.name=="linea_zip" then .value.args.stage=0 | .value.args.metal_command_stage_count=1 | .value.args.submission_id=(100000+.key) | .value.args.command_id=(100000+.key) else . end | .value))' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/forged.json" || exit 1
                \\    if "$2" --adamw-fusion-fixture "$directory/forged.json" "$3"; then exit 1; fi
                \\fi
                ,
                "fused-adamw",
            });
            adamw_verify.setEnvironmentVariable("LINEA_GPU_BACKEND", backend);
            adamw_verify.setEnvironmentVariable("LINEA_GPU_MATRIX_PROVIDER", provider);
            adamw_verify.addFileArg(adamw_binary);
            adamw_verify.addFileArg(provider_binary);
            adamw_verify.addArg(backend);
            adamw_verify.has_side_effects = true;
            adamw_fusion.dependOn(&adamw_verify.step);
        }
        native_tensors.dependOn(adamw_fusion);

        step.dependOn(native_tensors);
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

/// Keep the historical native row gate attached to gpu-runtime, but run the
/// actual compiler-generated shader through the resident API and trace verifier.
pub fn addNativeRowSoftmax(b: *std.Build, compiler: std.Build.LazyPath, runtime: std.Build.LazyPath) *std.Build.Step {
    const step = b.step("test-native-row-softmax", "Qualify generated native Metal masked row softmax against ordered rows");
    const build_fixture = command(b, compiler, runtime, "build", "runtime/tests/gpu_runtime/native_row_softmax.lin");
    build_fixture.addArgs(&.{ "-O3", "-o" });
    const fixture = build_fixture.addOutputFileArg("native-row-softmax");
    const build_verifier = command(b, compiler, runtime, "build", "build/qualification/numerical-bench-summary.lin");
    build_verifier.addArgs(&.{ "-O3", "-o" });
    const verifier = build_verifier.addOutputFileArg("numerical-bench-summary");
    const run = b.addSystemCommand(&.{
        "/bin/sh",            "-c",
        \\directory=$(mktemp -d) || exit 1
        \\trap 'rm -f "$directory/trace.json" "$directory/missing.json" "$directory/fallback.json"; rmdir "$directory"' EXIT
        \\export LINEA_GPU_BACKEND=metal LINEA_PROFILE_RUNTIME_TRACE="$directory/trace.json" LINEA_PROFILE_CAPACITY=4096
        \\"$1" --require-device || exit 1
        \\"$2" --native-row-softmax-fixture "$LINEA_PROFILE_RUNTIME_TRACE" || exit 1
        \\jq '(.traceEvents | map(.name=="linea_row_softmax") | index(true)) as $i | del(.traceEvents[$i])' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/missing.json" || exit 1
        \\if "$2" --native-row-softmax-fixture "$directory/missing.json"; then exit 1; fi
        \\jq '(.traceEvents | map(.name=="linea_row_softmax") | index(true)) as $i | .traceEvents[$i].name="linea_zip"' "$LINEA_PROFILE_RUNTIME_TRACE" > "$directory/fallback.json" || exit 1
        \\if "$2" --native-row-softmax-fixture "$directory/fallback.json"; then exit 1; fi
        ,
        "native-row-softmax",
    });
    run.addFileArg(fixture);
    run.addFileArg(verifier);
    run.has_side_effects = true;
    step.dependOn(&run.step);
    return step;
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
