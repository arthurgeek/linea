# Profiling an optimized program

A benchmark answers how long an operation takes. A profile helps locate the
work within a larger execution. Use an optimized build so the workload has
the same optimization level as the program you normally run.

## Record a first trace

Save this program as `work.lin`. It computes a sum of squares through an
ordinary function call.

```linea
import std.io

fn square(value: UInt64) -> UInt64 {
    value * value
}

fn sum_squares(count: UInt64) -> UInt64 {
    var total = UInt64(0)
    for i in UInt64(0)..count {
        total += square(i)
    }
    total
}

fn main() -> UInt8 {
    io.println("{sum_squares(10)}").unwrap()
    0
}
```

```text
285
```

Run it under the profiler from the directory where you saved it.

```sh
linea profile -O3 work.lin --trace trace.json
```

The program prints the same answer and the profiler writes `trace.json`.
Relative paths use the working directory at trace startup. The profiler
keeps the destination directory open, so a later directory rename or change
of working directory cannot redirect the trace. It publishes the completed
file with an atomic no-replace rename. If the destination already exists or
the filesystem cannot perform that rename, publication fails and the
profiler removes the staging file.
The file is a Chrome Trace Event JSON document. Open it in a trace viewer
such as Perfetto. Find the `host.call` lane and inspect a `square` or
`sum_squares` interval. Its arguments identify the original source file,
line, column and concrete function. The `program` interval spans execution
from profiler initialization through the program's return. Compilation is
outside that interval.

A fresh trace belongs to one execution. Choose a different filename for a
second run. The driver preserves the program's exit status. A program that
succeeds but cannot publish its trace returns a failure status.

Arguments after `--` go to the program. The link checker example requires a
file containing one URL per line. Supply that file when you profile it:

```sh
printf '%s\n' https://example.com > links.txt
linea profile -O3 examples/link-checker/ --trace links-trace.json -- links.txt
```

## Profile device work

A GPU program can record runtime dispatches as well as host calls. Reuse a
GPU workload from [GPU tensors](15-gpu-tensors.md) and add `--gpu`:

```sh
linea profile -O3 runtime/tests/gpu_runtime/profile_calibration.lin --gpu --trace device.json
```

This fixture checks the results of simple resident computations, issuing
independent and grouped dispatches with increasing input sizes. It requires
a physical GPU admitted by the runtime. The `gpu.dispatch` records carry the
source site, pipeline, submission, command-buffer identity, dispatch geometry
and actual shader identity. The trace's shader manifest links that identity
to the specialized function, compiled arithmetic variant and SHA-256 of the
shader image. The `linea.gpu_devices` footer associates each trace-local
`device_id` with the backend and physical device metadata. The Vulkan UUID
and Metal registry ID identify actual device selections where available. The
entry also records the requested matrix provider and resolved Float32 mode.
Preserve these records when pairing captures across processes on the same
host and OS configuration. A zero identifier means the corresponding
physical identity was unavailable. The device's storage record also reports
peak physical backing bytes, peak backing bytes with live owners, allocation
and reuse counts, and peak active submissions. These include Linea-owned
buffers and arena backing blocks; private driver or framework allocations
are outside the runtime's accounting. A complete storage record is published
when the device releases its final backing allocations.

The adjacent `host_access` record counts successful nonempty runtime buffer
reads and writes and their logical byte counts. These include internal
buffer accesses. Boolean buffers count their device words. They measure
host access to mapped storage, which can be shared memory. They do not
measure physical bus traffic, device copies or private framework transfers.

GPU commands can continue after the host has submitted them. A host call may
spend time preparing commands, waiting for another operation or transferring
results. Device timestamps describe intervals on the device clock. The
profiler retains those raw ticks and records host completion observations
separately. Consult `valid_ticks`, `timestamp_bits` and `timestamp_period_ns`
before interpreting the device values. Equal timestamps can arise from
limited effective measurement resolution. The device clock is not yet
calibrated to the host clock in this format, so a completion marker in the
viewer is a host observation rather than a calibrated kernel start or end.

A classified matrix product may submit a classifier and two indirect product
commands. The trace shows all three dispatch commands. An indirect command
can have no work selected. To inspect selection, repeat a diagnostic run with
`LINEA_PROFILE_CLASSIFIER=1` and a fresh trace filename. That opt-in readback
adds observation work; leave it disabled for ordinary timing comparisons.

When using an independent GPU capture, set `LINEA_PROFILE_TIMESTAMPS=0`
to retain dispatch identities and host observations while omitting Vulkan
timestamp counter commands. The resulting device ticks are marked invalid;
use the independent capture for device timing.

For long GPU executions that need checkpoint provenance without a command
timeline, set `LINEA_PROFILE_RUNTIME_SUMMARY` to a fresh output path. This
runtime-only mode forces classifier observation, retains bounded per-device
provider-stage counts and storage metadata, and omits per-command events.
It is mutually exclusive with `LINEA_PROFILE_RUNTIME_TRACE`. The recorded
counts distinguish unknown, rejected and admitted classifier outcomes. A
compact summary cannot establish an exclusive timing budget or replace a
full qualification trace. Record its overhead separately from acceptance
timings.

## Interpret measurements

Look at complete operation groups and the number of invocations. Nested
host calls overlap by design. GPU intervals may overlap or include scheduling
time, so summing every interval does not give exclusive elapsed work.
Compare repeated isolated benchmarks with the actual program duration before
attributing a slowdown to one operation.

Measure the uninstrumented optimized executable as well as the profiled
one. Instrumentation can change optimization and add recording overhead.
Host and GPU events have separate bounded buffers. The trace metadata reports
dropped host and device events independently. A truncated trace cannot
support a complete attribution. Increase the bounded buffers with
`LINEA_PROFILE_CAPACITY` when needed.

For the emitted optimized CPU code use `linea dump-llvm` or `linea dump-asm`.
For GPU shader inspection use `linea dump-mlir --scope=all --target=gpu --stage=image`
with an appropriate `--gpu-profile` and function selection. See the
[trace schema and calibration notes](../profiling.md) for field definitions.
