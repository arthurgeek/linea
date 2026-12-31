# Linea

Linea is a general-purpose systems programming language combining linear ownership,
mutable value semantics, typed concurrency, and explicit SIMD and GPU execution.
Write ordinary numerical functions once and use them in ordinary CPU code,
across SIMD lanes, in concurrent tasks, or on the GPU. Callers choose execution
without maintaining separate numerical implementations or weakening arithmetic
and ownership guarantees. GPU storage and transfers remain explicit in the
calling code, and device execution admits a supported numerical subset.

The compiler is written in Zig and produces native code through MLIR and LLVM,
with Vulkan compute for GPU execution. Linea is unreleased and changes without notice.

## Memory safety and resource ownership

What if memory bugs and resource leaks were impossible to express?

In Linea, resources are values with owners. When you release a resource, that value is consumed. You can't release it twice, and you can't keep using it afterwards:

#### Double free?

```linea
scores.release()
scores.release() // error[O-Move]: `scores` has already been moved
```

#### Use-after-free?

```linea
scores.release()
io.println("{scores.length()}")? // error[O-Move]: `scores` has already been moved
```

#### Resource leak?

```linea
fn worker() -> Result[(), io.IoError] {
    let scores: Vec[UInt64] = Vec.new()
    io.println("{scores.length()}")? // error[O-Leak]: `scores` is still owned when this path leaves
    .Ok(())
}
```

These aren't runtime checks, address sanitizer warnings, or garbage collector sweeps. The compiler rejects these programs outright before emitting native code.

Because the first call consumes `scores`, it no longer exists in that scope. And because `scores` is a linear resource, abandoning it without settlement is a compile error. You can settle it explicitly on every path, or ensure clean exit with `defer scores.release()`.

---

## Linear ownership and mutable value semantics

### Linear types: settle every resource

Numbers and `Bool` copy freely. A value of your own type moves from one owner to the next; declare its type `@copyable` and `copy(value)` duplicates it. Types that manage resources go further and declare themselves `@linear`.

A linear value **must be settled on every execution path**. Ownership can move
from one function or task to another; the old owner cannot reuse the value, and
the new owner inherits its obligation to settle it. Copyability is a separate
capability: a copy never silently removes that obligation.

This principle extends beyond memory:

- **Buffers and collections** must be released.
- **Files and sockets** must be closed.
- **Database connections** must be returned to the pool.
- **Transactions** must be explicitly committed or rolled back.

If any branch exits without settling an owned resource, the compiler refuses the program.

### Mutable value semantics: explicit mutation

Linea adopts **mutable value semantics (MVS)**:

- Variables own their data. There are no implicit shared mutable references.
- In-place mutation is explicit at the signature with `inout`, and marked with `&` at the call site.
- A consuming position transfers ownership; `sink` marks a consuming parameter.
- Read-only views may alias; mutation is checked against every live observation.

```linea
import std.io

fn add_tip(inout bill: UInt64) {
    bill += bill / 10
}

fn main() -> Result[UInt8, io.IoError] {
    var bill = UInt64(40)
    add_tip(&bill)
    io.println("Total: {bill}")?
    .Ok(0)
}
```

You get in-place mutation while the compiler prevents conflicting access to the
same storage. [Borrowing](docs/learn/06-borrowing.md) explains how views keep
their owners alive and how exclusive mutation composes with ownership.

---

## Typed concurrency

Concurrency uses ordinary functions, closures, and owned values. There is no
`async` function category or `await` syntax. For independent work, `task.map`,
`task.all`, `task.lazy_map`, and `task.join` start and join tasks for you.
Choose `.Sequential` to run on the caller or `.Threads(max)` to bound concurrent
work, without changing the function being called:

```linea
import std.io
import std.mem
import std.task

fn square(sink n: UInt64) -> UInt64 {
    n * n
}

fn main() -> Result[UInt8, io.IoError] {
    var items: mem.Vec[UInt64] = mem.Vec.new()
    for n in 1..=4 {
        &items.push(n).unwrap()
    }
    defer let squares = task.map(items, square)
    for squared in squares.as_slice() {
        io.println("{*squared}")?
    }
    .Ok(0)
}
```

`map` consumes the inputs and returns owned results in input order. Jobs transfer
owned state, and values read by several tasks must satisfy `Shareable`; the
compiler prevents conflicting access across tasks as it does within one function.

For tasks that exchange messages, **typed sessions** describe the conversation.
A `Chan[Recv[UInt64, Send[UInt64, End]]]` receives a number, sends a number, then
closes; its peer follows the dual protocol. Each operation consumes the endpoint
and returns its next state. Sending the wrong type, receiving out of order, or
leaving an endpoint unsettled is a compile error. Closing the task's completed
handle joins it, so tasks cannot be silently detached. Protocol branches express
cooperative stopping, and wait sets let a task wait on several sessions or a timer.

The same task APIs run on **system threads or fibers**. The default system
execution context gives each task an operating-system thread. Explicitly open an
`io.Loop` to run fibers across a chosen number of carrier threads; socket,
session, and timer waits let other fibers run. Child tasks inherit the current
execution context. The task policy bounds concurrent jobs, while the loop's
carrier count bounds their CPU parallelism. A one-carrier loop overlaps waiting
work; it does not run two computations in parallel.

Read [Tasks and sessions](docs/learn/13-tasks-and-sessions.md), or explore
[delivery routes](examples/delivery_routes.lin) for bounded parallel work,
[the chat room](examples/chat_room.lin) for sessions and timers, and
[the guest book](examples/guest-book/main.lin) for HTTP fibers talking to a
system-thread SQLite owner.

## SIMD without rewriting your code

Add `@simd` to an array at the call site to ask the compiler to lower the
independent work to explicit SIMD. The numerical function keeps its ordinary
array signature, loops, and scalar semantics. The compiler reports a diagnostic
if it cannot preserve those semantics for the requested work.

See [SIMD arrays](examples/simd_arrays.lin) for a complete example and
[Working with numerical values](docs/learn/16-numerical-values.md) for the rules.

## Numerical values

Fixed arrays support componentwise arithmetic and swizzles such as
`point.xy = point.yx`. `num.Matrix` adds fixed dimensions, matrix products,
and matrix-vector products. These values use Linea's checked integer and
strict floating-point arithmetic.

## GPU execution

`std.tensor` provides Float32 tensors with CPU or GPU storage. The same
ordinary functions can run on either backend through `map`, `zip_with`,
reductions, and matrix operations. Upload and download are explicit.
Device tensors also support Int32, UInt32, Int64, UInt64 and Float64 elements.
With `gpu.map` and `gpu.zip_with`, the callable determines the result element
type. The compiler checks which functions the device can run. Float64
arithmetic requires a strict Float64 profile, and executing 64-bit integer
shaders requires the device’s Int64 capability. The GPU backend is Vulkan,
including Apple GPUs through MoltenVK.

The [shared tensor pipeline](examples/tensor_pipeline.lin) runs the same
algorithm on CPU and GPU. See the [tensor guide](docs/learn/15-gpu-tensors.md)
for the complete example and its storage and execution rules. Use
`gpu.prepare_map` to describe maps, products and ordered reductions before
submitting them together so the runtime can reuse intermediate storage.

## What Linea promises

- **No undefined behaviour**: Operations have defined results or defined failure,
  diagnosed at compile time or reported at runtime as an error or trap. The compiler
  never assumes undefined behaviour to justify an optimisation.
- **Explicit memory**: No garbage collector. Containers state their allocators;
  allocating APIs offer a system form and an `_in` form that takes the caller’s allocator.
- **Static ownership enforcement**: Ownership, borrowing, and settlement are
  checked before native code is emitted. Runtime bounds and arithmetic checks
  preserve defined behaviour where a static proof is unavailable.

## Get started

The Nix development shell supplies Zig 0.16.0, MLIR, and a C toolchain:

```sh
nix develop
linea-update

linea init hello
linea run hello
linea test hello

linea test examples/numerical_gpu.lin
linea bench examples/benchmark_suite
```

The shell puts the checkout's `build/bin/linea` launcher first on `PATH`.
It checks the checkout and device configuration before executing the release
compiler in `zig-out/release/bin`. Run `nix develop -c linea-update` from the checkout to refresh it
after changing the compiler, runtime or bundled standard library. Zig reuses
unchanged build steps. Editing a Linea application only requires rebuilding
that application. Shell startup never triggers a compiler build.
`linea --build-info --json` reports the embedded revision, checkout and
source identities, optimization level, GPU support, tracing, target, runtime
ABI, arithmetic default and executable digest. The launcher checks the
compiler, runtime, bundled library and build inputs, including untracked
sources. It rejects changed inputs and symlinks, verifies both runtime archives
and checks that the target planner on PATH matches the installed copy.
An unrelated documentation commit can move HEAD without invalidating a
development launch. Ordinary launches compare the source list and file
identities, sizes and change times with the build receipt. A difference
triggers a full content check. Qualification always hashes the source inputs,
requires the exact revision and records the verified compiler and runtime.
If this checkout has no release compiler, `linea` tells you to run
`linea-update` and exits. This also applies to noninteractive commands
with another installation later on `PATH`.

Plain `zig build` writes the Debug compiler to `zig-out/bin/linea`. Use that
path explicitly when debugging the compiler. For the CPU-only toolchain,
`nix develop .#cpu -c linea-update` installs to `zig-out/release-cpu/bin`.

## Inspect generated code

`linea help` lists semantic inspection in released compilers too. Use
`linea dump-mir PATH` for materialized code, `linea dump-llvm PATH` for optimized
LLVM, or `linea dump-asm PATH` for the assembly produced at the build's default
O2. Native inspection compiles the complete Linea module before choosing what to
show. `--function=module.function` selects every concrete instance of a source
declaration; `--scope=all --detail=full` prints the exact native artifact.
A missing standalone native body is reported without guessing why it vanished.
The lower-level `emit-mlir` command retains its exact complete output contract.

## Profile an optimized program

`linea profile -O3 PATH --trace trace.json` builds and executes the program,
recording authored call sites and the host monotonic clock. Add `--gpu` to
collect Vulkan dispatch records and available timestamp query results. Pass
application arguments after `--`. A trace is written once and refuses to
replace an existing file. Ordinary builds and runs omit compiler-generated
profiling calls.

For example, the link checker requires a file containing one URL per line:

```sh
printf '%s\n' https://example.com > links.txt
linea profile -O3 examples/link-checker/ --trace links-trace.json -- links.txt
```

The trace uses Chrome Trace Event JSON with schema-versioned metadata. GPU
records carry device, submission, reusable command-buffer and pipeline IDs,
shader hashes, dispatch geometry, source sites and raw device ticks. Host
completion instants and device tick intervals have different clock domains;
until calibrated, they cannot establish an aligned GPU timeline. Query
availability, equal timestamps, dropped records and profiling overhead must
be assessed before interpreting individual kernel durations. See
[profiling](docs/profiling.md) for the format and calibration commands.

## Showcase: Interactive Mandelbrot

The [Mandelbrot example](examples/mandelbrot/) renders at native resolution
and lets you switch among CPU, Vulkan, and SIMD. The timings below measure a
640 × 360 RGBA frame at `-O3` on an eight-core Apple M1 Pro, before SDL presentation.
Each time is the median of three benchmark runs.

**Start on one CPU thread.** The renderer computes each pixel’s escape count
with `fractal.visible_escape_rounds(real[x], imaginary)`. One batch runs the
rows on the calling thread.

```linea
let execution = io.system()
let batches: UInt64 = 1
let timing = fill_frame_views(&target, axes, size, batches, kernel, execution)
```

**4.232 ms per frame** on one CPU thread.

**Distribute the rows across CPUs.** Open a pool sized to the available
processors and give it row batches. The render call stays the same.

```diff
- let execution = io.system()
- let batches: UInt64 = 1
+ let workers = env.available_parallelism()
+ let execution = io.Loop.open(carriers: workers)?
+ let batches = workers * batches_per_worker
  let timing = fill_frame_views(&target, axes, size, batches, kernel, execution)
```

**1.411 ms per frame** with parallel CPU, **3.00× as fast** as one thread.

**Add SIMD.** Borrow the same coordinates with an `@simd` request.

```diff
- let timing = fill_frame_views(&target, axes, size, batches, kernel, execution)
+ let requested: borrow Coordinates[CoordinateTile[@simd [Float32; tile_width]]] = borrow axes
+ let timing = fill_frame_views(&target, *requested, size, batches, kernel, execution)
```

The parallel renderer gained a **1.13× speedup** just by adding `@simd`,
going from **1.411 ms to 1.249 ms per frame**. Together, parallelism and SIMD
delivered a **3.39× speedup** over sequential CPU.

**Move the same calculation from CPU to GPU.** With one real and one
imaginary coordinate per pixel, the CPU tensor version reads:

```linea
let storage = mem.system()
defer let real = tensor.from_slice_in(storage, x.as_slice(), shape)?
defer let imaginary = tensor.from_slice_in(storage, y.as_slice(), shape)?
defer let image = real.zip_with(imaginary, fractal.visible_escape_rounds)?
let counts = image.values()
```

Choose device storage to run that same `zip_with` call on Vulkan. The download
makes the escape counts available to the host.

```diff
- let storage = mem.system()
+ defer let storage = gpu.Device.open()?
  defer let real = tensor.from_slice_in(storage, x.as_slice(), shape)?
  defer let imaginary = tensor.from_slice_in(storage, y.as_slice(), shape)?
  defer let image = real.zip_with(imaginary, fractal.visible_escape_rounds)?
- let counts = image.values()
+ defer let host = gpu.download(image)?
+ let counts = host.as_slice()
```

The interactive renderer uses the same escape function in a palette lookup
and downloads finished RGBA pixels from Vulkan. The same 640 × 360 image
took **0.477 ms per frame**, including GPU readback.

![Mandelbrot running in CPU SIMD mode at 1920 × 1536](examples/mandelbrot/mandelbrot.png)

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

See the [Mandelbrot example README](examples/mandelbrot/README.md) for
controls, benchmark results, and measurement details.

## Featured examples

- [SIMD arrays](examples/simd_arrays.lin): caller-selected vector execution through ordinary arrays, loops and scalar helpers, without SIMD-specific library interfaces.
- [notes](examples/notes/main.lin): CLI note-taking app with subcommands, tabular rendering, and atomic JSON persistence.
- [guest-book](examples/guest-book/main.lin): full-stack web application combining SQLite, C FFI, concurrent HTTP routing, cookies, and HTML templating.
- [delivery routes](examples/delivery_routes.lin): bounded task mapping, streaming results, and fibers on a shared loop.
- [Execution benchmark](examples/benchmark_execution/main.lin): a simple comparison of one scalar computation on ordinary CPU arrays, SIMD-requested arrays, CPU workers and the GPU.
- [All examples](examples/README.md): complete programs from introductory scripts to network services.

## Learn

- [Learn Linea](docs/learn/README.md): the guide, one chapter per topic.
- [Standard library](std/README.md): modules, collections, I/O, and allocators.
- [Application authoring skill](skills/linea/SKILL.md) for offline API lookup,
  examples and diagnostics. Each install includes the skill, guide, language
  rules and matching library sources under `share/linea`.
- [Language definition](docs/linea-semantics.md): every rule by its diagnostic name.

## Contribute

Read [AGENTS.md](AGENTS.md) for how changes are made and verified, and the [ADRs](docs/adr/README.md) for the technical decisions behind the language.

## Licence

[Apache License 2.0](LICENSE).
