# Running the benchmarks

Build in the Nix development shell. Both Linea matrix programs require an
unsigned decimal seed. An optional second argument, `--verify-only`, runs
the exact-component checks and exits before timing. The programs print their
schema revision, seed and successful validation before measurements. Use the
same seed for every variant you compare. Each executable provides `--help`
and standard shell completions. Benchmark invocations retain the seed-first
protocol with at most one `--verify-only`; help and completion return before
validation or device creation.

```sh
nix develop
zig build
mkdir -p .scratch/matrix-benchmark
zig-out/bin/linea build -O 3 --keep bench/matrix_layout.lin -o .scratch/matrix-benchmark/cpu
zig-out/bin/linea build -O 3 --keep bench/matrix_values_gpu.lin -o .scratch/matrix-benchmark/gpu
.scratch/matrix-benchmark/cpu 17 --verify-only
.scratch/matrix-benchmark/gpu 17 --verify-only
```

Validation and performance inputs serve different purposes. The timed seeds
retain the original small dyadic patterns. CPU validation separately checks
rectangular and odd shapes using non-dyadic values, signed zeros, subnormals,
infinities and NaNs, against a cell-at-a-time reference with increasing
contraction order. Known answers distinguish reassociation and FMA contraction.
The finite `17×3` fixture has 51 distinct component bit patterns, checked by a
separate uniqueness property, so a repeating row pattern cannot hide a permutation.
GPU validation checks every component for all three implementations and exact
download lengths. A separate 23-pattern corpus includes exceptional values and
rounding-sensitive cancellation; a two-input identity kernel observes subnormals and
NaN payloads before arithmetic can hide them. None of these validation maps is
timed. This broader correctness coverage does not make the timed input pattern
representative of all matrix workloads.

The CPU-only validation tests need no GPU device:

```sh
zig-out/bin/linea test -O3 bench/matrix_layout.lin
zig-out/bin/linea test -O3 bench/matrix_values_gpu.lin
```

Keep source and binary identities with the figures. Record the device and
driver version as well as the active ICD. `--keep` retains each actual SPIR-V
binary beside the GPU executable. On macOS the selected ICD is available
inside the shell through `VK_DRIVER_FILES`.

```sh
git status --short
git rev-parse HEAD 'HEAD^{tree}'
shasum -a 256 bench/matrix_layout.lin bench/matrix_values_gpu.lin
shasum -a 256 zig-out/bin/linea .scratch/matrix-benchmark/cpu .scratch/matrix-benchmark/gpu .scratch/matrix-benchmark/*.spv
shasum -a 256 "${LINEA_RUNTIME:-zig-out/lib/liblinea_rt.a}"
zig version
mlir-opt --version
mlir-translate --version
spirv-val --version
cc --version
cat "$VK_DRIVER_FILES"
system_profiler SPDisplaysDataType
```

Record the exact build arguments and runtime archive actually used, including
any `LINEA_RUNTIME` or sanitizer override. Commit/tree IDs describe the committed
base; retain modified and untracked inputs or a complete source manifest for a
dirty build. The executable and compiler hashes identify the measured artifacts.
Keep the machine/OS description and timing conditions with the raw output.

## Automatic CPU view traversal

The view traversal probe measures a disjoint fill under automatic
partitioning. It starts each run both inside and outside a fiber loop, with
one, two, or four carriers. It allocates the view's storage before timing and
checks every element after each sample. The CSV includes the actual number of
ranges.

```sh
zig-out/bin/linea build -O3 bench/view_traversal.lin -o /tmp/linea-view-traversal
/tmp/linea-view-traversal > /tmp/linea-view-traversal.csv
```

The one-shot task probe separates preparation, start and completion. Variant
0 receives a `UInt64` over the session and joins. Variant 1 lends a result
slot to the worker and reads it after the join. Both check the same result.
The CSV gives cumulative nanoseconds at each boundary. Subtract consecutive
columns per sample to obtain the time spent in each phase.

```sh
zig-out/bin/linea build -O3 bench/task_fork_phases.lin -o /tmp/linea-task-fork-phases
/tmp/linea-task-fork-phases > /tmp/linea-task-fork-phases.csv
```

Both probes check their results with the production runtime. Build a
separate binary with `--check-storage` when comparing allocator costs.
The checking allocator protects pages around temporary buffers, which can
dominate short task timings.

`bench/view_granularity.lin` compares automatic traversal, cost-guided
traversal and one, two, four, eight and twelve ranges per carrier on an
eight-carrier loop. Cost-guided cases use exact estimates per element,
per 64-element block, or per eighth of the view. A fourth case shifts the
64-element estimates one eighth of the view backwards, moving the skewed
workload's estimated heavy region to the end. Estimates are built
before timing. Work
0 uses one checksum update per element. Work 1 uses 24. Work 2 uses 128
updates for the first eighth of the view and one for the rest. The CSV
uses batch count zero when the planner chooses the range count. Each
sample verifies the entire output against serial evaluation.

```sh
zig-out/bin/linea build -O3 bench/view_granularity.lin -o /tmp/linea-view-granularity
/tmp/linea-view-granularity > /tmp/linea-view-granularity.csv
```

`bench/view_cut_quality.lin` compares the estimated peak range cost
from the production planner with even splitting and exhaustive search.
It covers all cost vectors over 0, 1 and 4 for four through eight units,
two through four workers, and every feasible minimum range length. Each
case verifies the number and extent of the ranges observed by the worker.
It repeats each traversal with every estimate multiplied by `UInt64.max / 32`
and checks that the worker ranges match and the estimated peak scales exactly.
The CSV reports suboptimal plans and the largest gap above the exact
optimum in estimate units.

```sh
zig-out/bin/linea build -O3 bench/view_cut_quality.lin -o /tmp/linea-view-cut-quality
/tmp/linea-view-cut-quality > /tmp/linea-view-cut-quality.csv
```

## Deferred GPU maps

Run `bench/gpu_deferred.lin` on a Vulkan device with the release compiler
and production runtime. The CSV records alternating eager-dependent and
deferred runs with the same resident input. Timing includes describing and
submitting the chain and waiting for completion. The probe checks the length
and every result bit after timing.

```sh
zig-out/bin/linea build -O3 bench/gpu_deferred.lin -o /tmp/linea-gpu-deferred
/tmp/linea-gpu-deferred > /tmp/linea-gpu-deferred.csv
```

`bench/gpu_deferred_reduce.lin` runs the same prefix map and ordered
reduction through three paths. The CSV records an eager dependent fused
reduction as path 0, explicit dependent materialization as path 1, and
deferred planning as path 2. Warmups include all three paths, so this
compares warmed pipelines. The probe validates the scalar result after
timing.

`bench/gpu_deferred_join.lin` runs two branches of two maps each, then
a matrix product with an epilogue and a final encoding map. The CSV uses
path 0 for eager execution, 1 for a pending join and 2 for a deferred join.
Timing starts with resident inputs and ends when the result is ready.
All paths rotate through the same schedule. The probe verifies the shape
and compares every result bit with an integer oracle after timing. Its
inputs vary across rows, columns and the inner dimension.

```sh
zig-out/bin/linea build -O3 bench/gpu_deferred_join.lin -o /tmp/linea-gpu-deferred-join
/tmp/linea-gpu-deferred-join > /tmp/linea-gpu-deferred-join.csv
```

`bench/gpu_deferred_cartesian.lin` maps two resident axes and feeds them to a
Cartesian join and an encoding map. Path 0 runs the operations eagerly.
Path 1 submits one deferred plan. The timings end at completion. Shape and
bitwise agreement with an independent integer calculation are checked after
each timed frame.

```sh
zig-out/bin/linea build -O3 bench/gpu_deferred_cartesian.lin -o /tmp/linea-gpu-deferred-cartesian
/tmp/linea-gpu-deferred-cartesian > /tmp/linea-gpu-deferred-cartesian.csv
```

For a new run, `bench/capture.zig` records this provenance automatically
from an explicit JSON build manifest. It runs the existing executable with the
arguments after `--`, without a shell or any workload changes. All paths in the
manifest are relative to that manifest's directory. For example, place
`cpu-build.json` at the repository root, replacing the machine and tool paths
with the actual ones used for the build:

```json
{
  "version": 1,
  "executable": ".scratch/matrix-benchmark/cpu",
  "compiler": "zig-out/bin/linea",
  "runtime": "zig-out/lib/liblinea_rt.a",
  "sources": ["bench/matrix_layout.lin"],
  "shaders": [],
  "build_argv": ["zig-out/bin/linea", "build", "-O", "3", "--keep", "bench/matrix_layout.lin", "-o", ".scratch/matrix-benchmark/cpu"],
  "cwd": ".",
  "machine": {"description": "record actual CPU, memory and OS here"},
  "device": {"kind": "cpu", "description": "record actual CPU model here"},
  "tools": [{"path": "/absolute/path/to/cc", "version_argv": ["--version"]}],
  "conditions": "record power, load and measurement conditions here"
}
```

List every source dependency (including the embedded standard-library files),
actual build tool and retained shader, not just the example entries. Use the
archive actually linked, including a checked or sanitized archive when selected;
the capture helper cannot infer it from an executable. For GPU runs, `device`
must contain `kind: "gpu"`, a description, explicit `driver` facts and an `icd`
path to the selected ICD JSON; `shaders` must list the retained SPIR-V files.
Supply these facts using the discovery commands above before measurement.
The manifest records the exact build argument vector; the helper does not build
or modify the executable, discover a device, or verify a user-supplied machine
description. Complete source/dependency enumeration is the build author's
responsibility.

```sh
zig build-exe bench/capture.zig -femit-bin=.scratch/matrix-benchmark/capture
.scratch/matrix-benchmark/capture --manifest cpu-build.json --output .scratch/matrix-benchmark/cpu-run-17 -- 17
zig test bench/capture.zig
```

Build the capture executable before starting a quiet measurement window.
The helper also hashes its own executable; it streams the measured output directly
to files rather than retaining it in memory.

The output directory must be new. It holds byte-exact `stdout` and `stderr`,
the original manifest, and an atomically replaced `provenance.json` (version 1).
The record links output hashes and the command exit to source, compiler,
executable, runtime, shader, ICD and tool hashes, tool versions, Git identity and
status, host information, selected public build environment variables, and the
run's UTC interval. Identity discovery and version probes finish before the
child starts. Hashes are checked again after it exits; changed or missing inputs
make the capture fail even if the child succeeded. The child's nonzero exit is
preserved. A record left in `state: "running"` after interruption is incomplete
and must not be used as successful measurement evidence. Its outer elapsed time
includes program setup and output; benchmark durations remain those emitted by
the unmodified program. This capture format does not retroactively qualify
historical files.

Current output begins with `schema,matrix_layout,2` or
`schema,matrix_values_gpu,2`. CPU schema 2 adds complete-result observation;
both programs identify their independent validation corpus. This is a harness
revision, not a compiler version. Preserve these metadata rows when parsing the CSV. Earlier files without
these rows remain historical results and need a fresh run for comparisons using
the current timing boundary.

On a quiet machine, capture the nine measured rounds in new files. Each
workload emits a configuration row containing its actual warmups, samples,
cases and repetitions. CPU times
include input perturbation, observation of each complete typed result, checksum
and optimizer barriers. The complete result is observed before its checksum;
equal checksums alone are not the correctness oracle. GPU times
include three complete map calls, including allocation, pipeline creation,
waiting and release. Host verification and download take place outside the
timed batches. Each program compares its own implementations on the same
device. The original [matrix layout report](../docs/matrix-layout-measurements.md)
and its 2026-11-27 raw files describe the earlier benchmark revision.

```sh
.scratch/matrix-benchmark/cpu 17 > .scratch/matrix-benchmark/cpu.csv
.scratch/matrix-benchmark/gpu 17 > .scratch/matrix-benchmark/gpu.csv
```

`bench/tasks.lin` prints the duration of each measured batch, followed by
order statistics. The label preceding each group specifies nanoseconds per
batch, item, or session round trip. Each task benchmark uses the caller's
execution context.

## Execution policies

Start with `examples/benchmark_execution` for one computation on ordinary CPU
arrays, SIMD-requested arrays and the GPU. `bench/execution_policies` retains
the deeper comparison formerly shown in that example: matching 1,024-element
work batches under sequential, OS-thread and fiber policies, direct array
loads, tensor mapping and resident/transfer GPU costs. Batches expose task
granularity for this experiment; callers do not need a custom batch type to
use fibers or `@simd`.

The direct SIMD-block measurement includes output allocation and zero
initialization, input loading and bounded output stores in each iteration.

```sh
linea bench -O3 bench/execution_policies
linea test -O3 --filter CPU bench/execution_policies
linea test -O3 --deny-skips --filter GPU bench/execution_policies
```

The first command needs a supported GPU for its GPU cases. Keep comparisons
between matching policies and data-handling boundaries; changing granularity
also changes scheduling and copy overhead.

## Mandelbrot native SIMD control

On AArch64, run the control from the Nix development shell after building
the compiler and production runtime. The script builds in a temporary copy
of the renderer module. It uses the same coordinate axes, palette,
per-point analytic shortcuts, and separately rounded Float32 recurrence
as the Linea renderer. The timing excludes coordinate preparation,
framebuffer allocation, SDL upload and presentation. The benchmark turns
off whole-viewport and periodic shortcuts for the matched comparison.

```sh
LINEA_RUNTIME="$PWD/zig-out/lib/liblinea_rt.a" bench/build_mandelbrot_neon.sh /tmp/linea-mandelbrot-neon
/tmp/linea-mandelbrot-neon > /tmp/linea-mandelbrot-neon.csv
```

The ten paths rotate through each trial at all seven original viewports,
from reset through the 2,400× boundary, interior and exterior. Each path
uses 8 or 96 row ranges. The Linea paths use the renderer's task traversal
and the shared scoped traversal, respectively, with the same row function.
Each uses seven carriers and the caller. The native control also uses
seven persistent threads and the caller, advancing one, two or four independent four-lane NEON packets
per recurrence round. Every frame is checked against the serial renderer
after timing.

Pass `--direct` to include checked writes into the borrowed row view at
both partition counts. The `direct` paths use dynamic bounds on every tile.
The `fixed-direct` paths keep a static bound on full tiles and use the dynamic
loop for the tail. At width 1920 the last tile contains 128 pixels. Both paths
use the same scoped traversal and numerical function as the other Linea
paths. Compare the emitted packet widths and checks before interpreting the
timing as a measure of the tile copy.

```sh
/tmp/linea-mandelbrot-neon --direct > /tmp/linea-mandelbrot-direct.csv
```

Run `/tmp/linea-mandelbrot-neon --tail-check` to verify all paths on a
1932-pixel row. That width exercises the eight- and four-pixel remainder
paths in the four-packet control.
