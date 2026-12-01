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

## Showcase: GPU Mandelbrot in an SDL window

The [Mandelbrot example](examples/mandelbrot/) opens in SIMD mode and renders
at the SDL3 window's physical pixel size, including on HiDPI displays.
Scroll at the cursor to zoom, drag to pan, and press **R** to reset.
Press **1** for CPU, **2** for Vulkan, or **3** for CPU with explicit SIMD.
The CPU modes select workers automatically and
write into disjoint regions of the next frame while SDL presents the previous
one. The HUD reports the active mode, drawable size, sample count, generation
and upload times, and the cadence of newly computed frames.

All three modes use the same escape-count palette and skip the recurrence inside
the main cardioid and period-2 bulb. SIMD lanes and GPU invocations can exit the
loop at different iterations. The escape-count benchmarks use the full recurrence.

![Mandelbrot rendered in CPU SIMD mode at 1920 × 1536, with the SDL3 controls and performance overlay](examples/mandelbrot/mandelbrot.png)

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

The window generates frames continuously while visible. Use `-- --headless` to render and verify one SIMD frame on an SDL
memory surface, or `-- --profile` for per-stage window diagnostics.

The [escape-count function](examples/mandelbrot/fractal/fractal.lin) uses
mutable local values and an ordinary early exit.

```linea
pub fn round_limit() -> Float32 {
    64.0
}

pub fn escape_rounds(real: Float32, imaginary: Float32) -> Float32 {
    var zr = Float32(0.0)
    var zi = Float32(0.0)
    var rounds = Float32(0.0)

    // Iterate z = z² + c until z leaves the radius-two disk.
    while rounds < round_limit() {
        let zr_squared = zr * zr
        let zi_squared = zi * zi
        if zr_squared + zi_squared > 4.0 {
            break
        }

        zi = 2.0 * zr * zi + imaginary
        zr = zr_squared - zi_squared + real
        rounds += 1.0
    }
    rounds
}
```

The [windowed application](examples/mandelbrot/main.lin) calls the ordinary
`shade` function across two device-resident coordinate grids. `shade` calls
`escape_color` and chooses a color on the GPU. The application downloads the
result, unpacks it to RGBA, and passes borrowed bytes through the example's
[SDL3 C binding](examples/mandelbrot/sdl/sdl.lin). The `defer let` bindings settle
the owned device and host buffers.

```linea
defer let image = real.zip_with(imaginary, shade)?
defer let colors = gpu.download(image)?
```

Mandelbrot was measured at `-O3` on an Apple M1 Pro with macOS 27.0
and Vulkan through MoltenVK on December 1, 2026 (checkout `ced7e523`).
Each sample generates a 640 × 360 escape-count frame with up to 64 rounds
per pixel and includes output allocation and release. The GPU cases reuse
uploaded coordinates and wait for computation to complete. The readback
case also allocates and downloads host output. The timings exclude coloring
and window presentation.

| Execution | Reported (ms) | Min (ms) | P90 (ms) |
| --- | ---: | ---: | ---: |
| CPU, one thread (nested rows) | 37.285 | 36.582 | 37.862 |
| CPU, four workers (nested rows) | 16.292 | 16.172 | 16.382 |
| CPU, one thread (contiguous) | 35.735 | 35.603 | 35.961 |
| CPU, one thread + SIMD | 2.694 | 2.654 | 2.817 |
| CPU, four workers (contiguous rows) | 16.882 | 16.135 | 18.868 |
| CPU, four workers + SIMD | 1.216 | 1.173 | 1.239 |
| GPU, device-resident output | 4.270 | 3.908 | 4.747 |
| GPU, with readback | 4.551 | 4.181 | 5.159 |

The contiguous CPU pairs share their renderer and output layout. Adding
`@simd` made the one-thread pair 13.26× as fast and the four-worker pair
13.88× as fast in this run. See the [native-resolution benchmark
results](examples/mandelbrot/README.md) for frame generation and presentation.

```sh
nix develop -c linea bench -O3 examples/mandelbrot
```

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

Library authors write ordinary functions. Library consumers choose SIMD.

This library uses an ordinary array signature, an indexed loop, and a scalar
helper. Neither function needs a SIMD-specific API:

```linea
import std.mem

fn compute(value: Float32) -> Float32 {
    value * 0.75 + (value * value) * 0.125
}

fn transform[let n: UInt64](values: [Float32; n]) -> [Float32; n] {
    var output: [Float32; n] = mem.filled(0.0)
    for i in UInt64(0)..n {
        output[i] = compute(values[i])
    }
    output
}

fn main() -> UInt8 {
    let values: [Float32; 8] = [-2.0, -1.0, -0.5, 0.0, 0.25, 0.5, 1.0, 2.0]
    let packed: @simd [Float32; 8] = copy(values)
    let ordinary = transform(values)
    let vectorized = transform(packed)
    if ordinary == vectorized { 0 } else { 1 }
}
```

Only the caller's `@simd` qualification changes. The compiler identifies independent
iterations and lifts their scalar computations and helper calls into vector
operations. It selects vector widths for the compilation target and handles
remaining elements without accessing memory outside the array.

SIMD is an execution choice, not a different collection type. Qualified and
ordinary arrays share their logical type, storage layout, alignment and calling
conventions. Indexed loops, lending loops, arithmetic and numerical helpers use
the same SIMD rules whether their source is the standard library or user code.

Requested data-parallel work lowers directly to vector operations, independently
of LLVM's automatic vectorizers. If the compiler cannot construct a vector
implementation that preserves scalar semantics, it reports the blocking operation.
Runtime bounds and alias guards can select the original scalar traversal. Checked
packet failures and speculative exhaustion can trigger ordered scalar replay.
Genuine sequential dependencies, uniform bookkeeping, remainder handling and
hardware legalization remain permitted.

Checked arithmetic, per-operation floating-point rounding, bounds, ownership and
exclusive mutation retain their ordinary meaning. Ordinary arrays can also
benefit from automatic vectorization; explicit SIMD does not promise a speedup
when ordinary code already compiles to equivalent instructions.

See [SIMD arrays](examples/simd_arrays.lin) for ordinary library loops,
numerical helpers, and caller-selected execution. [Mandelbrot](examples/mandelbrot/)
uses the same escape function for lane-dependent exits, SIMD across concurrent
workers, and GPU execution.

## Numerical values

Fixed arrays serve as small mathematical vectors, with componentwise arithmetic
and swizzles such as `point.xy = point.yx`. `num.Matrix` adds fixed dimensions,
matrix products, and matrix-vector products. These values live inline and use
the same checked integer and strict floating-point arithmetic as scalars.

These numerical operations work with ordinary and SIMD-qualified arrays.
Mathematical dimensions describe the computation, not the width of a hardware
vector register.

## GPU execution

For larger shaped computations, `std.tensor` provides Float32 tensors backed by
CPU or GPU storage. An algorithm can be generic over storage: the same `map`,
`zip_with`, reduction, and matrix operations select CPU computation or GPU dispatch.
The functions passed to them remain ordinary Linea functions:

```linea
import std.gpu

fn adjust(value: Float32) -> Float32 {
    if value < 0.0 { -value } else { value * 0.5 }
}

fn add(left: Float32, right: Float32) -> Float32 {
    left + right
}

fn main() -> Result[UInt8, gpu.GpuError] {
    let values: [Float32; 4] = [-2.0, 4.0, 6.0, 8.0]
    defer let device = gpu.Device.open()?
    defer let input = device.upload(values.as_slice(), [UInt64(4)])?
    defer let resident = input.map(adjust)?
    defer let scalar = resident.reduce(0.0, add)?
    defer let host = gpu.download(scalar)?
    .Ok(if host.length() == 1 && host[0] == 11.0 { 0 } else { 1 })
}
```

Here `adjust` and `add` compile ahead of time into SPIR-V for Vulkan compute;
they can also be called normally on the CPU. Device execution admits a checked
numerical subset of ordinary functions, including local Float32 arrays, fixed
matrices, and direct numerical helper calls. General application code stays on
the host. CPU and GPU arithmetic follow the same rules, including operation
order and separate rounding of multiplication and addition.

Device choice, uploads, and downloads are explicit. Intermediate tensors stay
resident, their allocations obey linear ownership, and operations return completed
results or errors. A missing device or unsupported function reports an error;
there is no implicit CPU fallback. The current hardware backend is Vulkan,
including Apple GPUs through MoltenVK.

Start with [numerical values](docs/learn/16-numerical-values.md) and
[CPU/GPU tensors](docs/learn/15-gpu-tensors.md). The
[shared tensor pipeline](examples/tensor_pipeline.lin) runs one algorithm on both
storage types; [numerical GPU work](examples/numerical_gpu.lin) uses local
vectors and matrices inside an ordinary mapped function. The
[Execution benchmark](examples/benchmark_execution/main.lin) runs one computation
on ordinary CPU arrays, SIMD-requested CPU arrays, CPU workers and the GPU.
[Measuring a workload](docs/learn/17-benchmarks.md) explains the timing
boundaries and how to compare results on your hardware.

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
zig build

linea init hello
linea run hello
linea test hello

linea test examples/numerical_gpu.lin
linea bench examples/benchmark_suite
```

## Inspect generated code

`linea help` lists semantic inspection in released compilers too. Use
`linea dump-mir PATH` for materialized code, `linea dump-llvm PATH` for optimized
LLVM, or `linea dump-asm PATH` for the assembly produced at the build's default
O2. Native inspection compiles the complete Linea module before choosing what to
show. `--function=module.function` selects every concrete instance of a source
declaration; `--scope=all --detail=full` prints the exact native artifact.
A missing standalone native body is reported without guessing why it vanished.
The lower-level `emit-mlir` command retains its exact complete output contract.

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
- [Language definition](docs/linea-semantics.md): every rule by its diagnostic name.

## Contribute

Read [AGENTS.md](AGENTS.md) for how changes are made and verified, and the [ADRs](docs/adr/README.md) for the technical decisions behind the language.

## Licence

[Apache License 2.0](LICENSE).
