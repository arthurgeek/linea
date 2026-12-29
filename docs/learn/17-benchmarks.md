# Measuring a workload

A benchmark runs the same operation many times so a clock can resolve the
batch. Start with a function that has a known answer. Check the answer outside
the timed region, then use a runtime input and observe the result inside it.
`bench.black_box(value)` returns the very same value, including its bits and
ownership. It asks the compiler to materialize the value. Pass an input through
it when constant folding would change the work you want to measure.

## Named benchmark cases

Run `linea bench examples/benchmark_suite` to measure both cases below. Use
`linea bench --filter table examples/benchmark_suite` to run only the table
lookup. Each case runs in its own process. The driver builds the benchmark
with the same default optimization level as `linea build`, currently `-O 2`.
Pass the same explicit `-O` level to both commands when comparing configurations.
`-O 0` disables optimization; `-O 3` requests level 3 for that benchmark run.

<!-- guide: excerpt examples/benchmark_suite/main.lin -->
```linea
bench "square an integer" {
    bench.iter(|i: UInt64| i * i)
}
```

<!-- guide: excerpt examples/benchmark_suite/main.lin -->
```linea
bench "read the squares table" {
    let table: [UInt64; 8] = [0, 1, 4, 9, 16, 25, 36, 49]
    bench.iter([table] |i: UInt64| table[i % 8])
}
```

The table is set up once per case. The closure observes it during each
iteration. `bench.iter` observes the returned scalar automatically. A
callback that obtains an owned resource can inspect and release it and return
`()`. For fallible callbacks, `bench.try_iter` preserves the workload error
in `SampleError.Work`, or reports a refused sample allocation in
`SampleError.Allocation`. An explicit benchmark result type can carry those
errors to the runner.

Automatic sampling starts with one iteration per batch. It observes the minimum
until a full second passes without a **strictly lower** reading. Equal readings
do not restart that quiet window. An expensive operation may correctly stay at
one iteration per batch: hundreds of measured batches still mean hundreds of
invocations, not one invocation in total.

The separate batch calibration target remains one millisecond, up to 1,048,576
iterations. A later faster reading can grow the batch after cold startup. When
that happens, earlier observations are discarded so all reported samples use
the same repetition count. A warmup batch precedes those samples. Calibration
and discarded samples still count toward the overall limits.

The default overall limit is thirty seconds, with a finite cap of 10,000
completed trials, including calibration and warmup. `bench.Automatic.new(quiet,
overall, max_trials)` accepts positive `time.Duration` values and a positive
trial cap whose maximum invocation count fits `UInt64`, returning `None` for
invalid limits. Pass the result with `automatic: .Some(options)` to `iter`,
`try_iter`, or their allocator variants. `Automatic.defaults()` returns the
defaults. An explicit `schedule: .Some(plan)` retains its fixed counts and takes
precedence over automatic options.

`Measurement.completion()` distinguishes `Fixed`, `Stable`, `TimeLimit`,
`SampleLimit` and `ClockLimit`. Only `Stable` establishes the quiet window.
Automatic limit exits return a valid partial measurement, clearly marked
**NOT stabilized**. If a limit is reached on the first trial, that completed
batch is retained rather than producing an empty summary. A clock that moves
backwards, or never advances before the trial cap, produces `ClockLimit`.
Limits are checked between batches; a batch already running is not interrupted.

Reports retain median, minimum and p90 per iteration, with readable units from
nanoseconds through minutes and fractions of a nanosecond. Automatic reports
also state the sample count, repetitions per batch, **total measured
iterations**, and total completed invocations including discarded calibration
and warmup work. The same counts are available through `measured_iterations()`
and `total_iterations()`. Statistics remain raw nanoseconds per batch. The
measured and failed case counts follow all selected cases. A failure prints
its original error and makes the command exit unsuccessfully.

## Warmup and raw samples

Run the following example with `linea run -O 3 examples/benchmark_samples.lin`.
It keeps one duration per measured round, in chronological order. Durations
vary from run to run, including zero on clocks too coarse to resolve a batch.

<!-- guide: excerpt examples/benchmark_samples.lin -->
```linea
    let schedule = bench.Schedule.new(warmups: 1, repetitions: 10000, samples: 3, cases: 1).unwrap()
```

`warmups` counts whole rounds. `repetitions` is the number of invocations
inside each timed batch. With three samples and one warmup this program runs
four batches. During a warmup `schedule.sample_index(round)` returns `None`.
It returns the zero-based sample number for each subsequent round.
`Schedule.new` returns `None` for zero repetitions, samples or cases, and
when warmups plus samples exceeds `UInt64.max`.

<!-- guide: excerpt examples/benchmark_samples.lin -->
```linea
        let elapsed = schedule.measure(
            inout [inout checksum] |iteration| {
                checksum += bench.black_box(iteration * iteration)
            },
        )
```

Each iteration receives an opaque index. The callback explicitly observes the
square and updates the checksum. Both operations count toward the elapsed
time. A fallible callback uses `schedule.try_measure`; an error returns
immediately with its original value and no time for a partial batch.
`bench.measure_once` times a single call and hands back its result, so a
caller can inspect or release a resource after the clock stops.

<!-- guide: excerpt examples/benchmark_samples.lin -->
```linea
    let stats = bench.summarize(&samples).unwrap()
```

`summarize` sorts the vector in place. Print or retain chronological samples
first. For a nonempty vector of length `n`, the median is element `n / 2`
and p90 is element `floor(9 * n / 10)`, counting from zero. The example
prints each time in nanoseconds **per batch**, including the summary. For
several cases, visit each turn of each round and call
`schedule.case_at(round, turn)` to rotate which case runs first. A full cycle
puts every case in every position once. Set up reusable inputs before timing.
If a device operation runs asynchronously, explicitly wait for completion
inside the callback to include execution.

## CPU, SIMD and GPU: one computation

`examples/benchmark_execution` maps one scalar computation over 65,536
Float32 values, using ordinary CPU arrays, SIMD-requested CPU arrays, CPU
workers and a resident GPU tensor. Import `num.Mappable` to use fixed-array
mapping; tensors already provide their storage-aware `map` operation.

Every path uses the same function. This expression follows ordinary Float32
rounding, and `four_steps` and `compute` compose it into 32 stages:

<!-- guide: excerpt examples/benchmark_execution/main.lin -->
```linea
fn step(value: Float32) -> Float32 {
    value * 0.75 + (value * value) * 0.125
}
```

The CPU array benchmarks differ only in the input's SIMD request:

<!-- guide: excerpt examples/benchmark_execution/main.lin -->
```linea
bench "CPU ordinary" -> Result[bench.Measurement, mem.Oom] {
    let values = bench.black_box(inputs())
    bench.iter(
        [values] |_| bench.black_box(values.map(compute)),
    )
}
```

<!-- guide: excerpt examples/benchmark_execution/main.lin -->
```linea
bench "CPU @simd" -> Result[bench.Measurement, mem.Oom] {
    let values: @simd [Float32; count] = bench.black_box(inputs())
    bench.iter(
        [values] |_| bench.black_box(values.map(compute)),
    )
}
```

Setup runs once, before sampling. `black_box` observes the complete input and
output arrays. Ordinary code can also be auto-vectorized at `-O3`; these labels
identify the source request rather than guaranteeing scalar machine instructions.
All four cases use the library's default automatic sampler: one second without
a strictly lower minimum, with the overall time and trial limits described
above. Each case adapts its own batch size; an expensive case can stay at one
invocation per batch while accumulating many measured invocations. Read the
reported measured total and completion status alongside per-iteration times.
The sampler's batches are separate from task scheduling batches.

The parallel case passes owned items to `task.map`. Its small closure adapts
item consumption to the same `compute` function. The default policy uses the
processors available to the process, and the task library distributes the
batches.

<!-- guide: excerpt examples/benchmark_execution/main.lin -->
```linea
bench "CPU parallel" -> Result[bench.Measurement, bench.SampleError[mem.Oom]] {
    let values = bench.black_box(inputs())
    bench.try_iter(
        [values] |_| -> Result[(), mem.Oom] {
            let items = mem.Vec.from_fn(count, [values] |index| values[index])?
            defer let output = bench.black_box(task.map(items, |sink value| compute(value)))
            .Ok(())
        },
    )
}
```

This case includes allocating and filling the input vector, worker setup,
result allocation and release. Array mapping needs no heap allocation. Those
are different application costs, so compare the measurements with their
boundaries in mind. Automatic scheduling batches do not themselves request
SIMD arithmetic.

The GPU benchmark makes capability acquisition and upload explicit. It maps
`compute` directly, and measures completed computation, output allocation and
release. Upload happens before timing:

<!-- guide: excerpt examples/benchmark_execution/main.lin -->
```linea
bench "GPU resident" -> Result[bench.Measurement, BenchmarkError] {
    let values = inputs()
    defer let device = gpu.Device.open()?
    defer let input = device.upload(values.as_slice(), [count])?
    .Ok(
        bench.try_iter(
            [input] |_| -> Result[(), gpu.GpuError] {
                // Timing includes output allocation, completed computation and release.
                defer let output = bench.black_box(input.map(compute)?)
                .Ok(())
            },
        )?,
    )
}
```

Run the comparison and its correctness tests with the compiler from your checkout:

```sh
nix develop -c zig build
zig-out/bin/linea bench -O3 examples/benchmark_execution
zig-out/bin/linea test -O3 --deny-skips examples/benchmark_execution
```

The tests check independently rounded CPU reference words and every downloaded
GPU result. Without a GPU, the GPU test reports a skip; `--deny-skips` makes that
qualification fail. The GPU benchmark reports an error and never substitutes
CPU work. To select only CPU work, add `--filter CPU` to either command.

One reported iteration processes the full input through all 32 stages. GPU
resident results include dispatch and waiting for completion; input upload and
output download are outside that benchmark's timer. These timings describe
those boundaries, not isolated GPU instruction throughput. SIMD or GPU execution
is not promised to win for every workload; use repeated quiet runs on your hardware.

The separate [execution-policy benchmark](../../bench/execution_policies/main.lin)
compares OS threads, fibers, batching and transfer costs. It is optional advanced
performance investigation, not setup needed to use SIMD or fibers.

The [Mandelbrot benchmarks](../../examples/mandelbrot/README.md#benchmarks)
measure the time to render the same image on one CPU thread, across CPU
workers, with SIMD, and on the GPU.

Continue with [Profiling an optimized program](18-profiling.md) to locate
where a larger application spends its execution time.
