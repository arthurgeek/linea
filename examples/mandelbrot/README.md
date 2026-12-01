# Mandelbrot in an SDL window

One ordinary Linea function computes the escape count for every point. The
window renders at the drawable's physical pixel size during movement and at rest.
All three modes use the same 65-entry RGBA palette indexed by escape count.
The renderer uses analytical checks to skip the recurrence inside the main
cardioid and period-2 bulb.

- Scroll to zoom at the cursor, then drag with the left button to pan.
  Press **R** to reset the view.
- Press **1** for CPU, **2** for Vulkan, or **3** for CPU with explicit SIMD.
  The CPU modes select workers automatically. The viewport stays in place
  when you switch.
- Press **Escape** or close the window to quit.

The HUD reports the active backend, CPU worker limit, physical drawable size,
sample count, and generation and upload times. Render FPS measures the
interval between presentations of newly computed frames. At native resolution,
CPU rendering uses two framebuffers so workers can compute the next frame
while SDL uploads and presents the previous one. CPU workers write whole RGBA
pixels into disjoint row ranges of the next framebuffer at every viewport.
The window reads that same storage for upload.
The renderer generates native-resolution frames continuously while the
window is visible. Rendering pauses when minimized.

The development shell supplies SDL3 and the Vulkan tools. From the repository
root with a built Linea compiler, run:

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

Add `-- --once` to present one frame and exit, or `-- --headless` to render
the GPU frame into an SDL memory surface and verify the result without a
display. Use `-- --ascii` to draw the terminal view on the CPU.

Use `-- --simd` to start with the CPU SIMD renderer. The CPU
path can also present one frame with `-- --simd --once` or render to an SDL
memory surface with `-- --simd --headless`. Both modes use the same ordinary
escape function, including its per-pixel early exit. If Vulkan is unavailable,
the interactive window starts in CPU SIMD mode.

`--profile` reports CPU preparation, worker and palette timings, GPU grid
creation, transfer, compute and unpack timings, and SDL upload and
presentation timings. Worker sums measure time across all workers.

The application drains queued input before computing the next frame. The last
complete image stays on screen while the next one is prepared. The CPU path
prepares axis coordinates once per viewport and drawable size and uses a prepared
RGBA palette. CPU frames reuse the OS threads in a Linea fiber loop. Worker
fibers compute directly into disjoint mutable views of the next framebuffer and
join before upload. SDL reuses its streaming texture at the same drawable size.
On a viewport change, the native CPU renderer uses
Float32 bounds to check whether every pixel reaches the 64-round limit.
When the bounds prove it, workers fill the framebuffer with the limit color
and the HUD reports zero per-pixel samples. Other viewports use the regular
escape kernel.

The test suites work on headless machines. The SDL library test presents and
checks a known RGBA image in memory without requiring a GPU. The application
tests cover the CPU escape function, coordinates and the RGBA palette. The shader
test runs when a Vulkan device is available.

```sh
nix develop -c linea test examples/mandelbrot
nix develop -c linea test examples/mandelbrot/sdl
```

The escape-count benchmarks compute the same 640 × 360 frame. The ordinary
and SIMD contiguous CPU cases use the same renderer and storage. Their
callers differ only in the real-axis qualification. The matching four-worker
cases map rows across tasks and store fixed-size rows in one vector. They also
differ only in the real-axis qualification.
The original one-thread and four-worker CPU cases allocate each row separately.
The GPU cases measure device-resident output and output with readback.

```sh
nix develop -c linea bench -O3 examples/mandelbrot
```

The window benchmarks render at 1920 × 1536 with one sample per pixel.
The original window cases measure RGBA generation and assembly into a
vector. The framebuffer CPU and SIMD cases measure the tile-copy path with
`write_cpu_frame`. They retain the axes, palette, framebuffer and CPU
carriers between frames. They compute every row, including at the initial
viewport. In the tile-copy and retained-vector SIMD cases, the first chunk
of each worker retains the request. Later chunks arrive through a session
with an ordinary payload schema and use the scalar specialization.
The joined-framebuffer case passes qualified coordinate views to the workers
and measures the direct pixel writes the interactive renderer uses.
The boundary case uses the maximum-zoom viewport described below. The
period-3 bulb case covers another maximum-zoom viewport, where the benchmark
kernel executes all 64 recurrence steps for every pixel. Each framebuffer
case runs five warmups and 30 measured frames, with SDL upload and
presentation outside the benchmark.

```sh
nix develop -c linea bench -O3 --filter 'Mandelbrot window' examples/mandelbrot
nix develop -c linea bench -O3 --filter 'Mandelbrot window framebuffer' examples/mandelbrot
```

### Window frame rate

On an Apple M1 Pro, two `-O3` window runs per viewport measured the
1920 × 1536 drawable with the SIMD renderer, VSync disabled, and
`--profile` off. Each run presented 120 measured frames after five
warmups. The timing build used checkout `ced7e523` with a fixed starting
viewport and buffered frame timestamps.

| Viewport | Mean presented FPS | Per-pixel samples |
| --- | ---: | ---: |
| Reset | 119.7–120.0 | 2,949,120 |
| 4× boundary | 117.7–119.9 | 2,949,120 |
| 16× boundary | 119.7–120.0 | 2,949,120 |
| 100× boundary | 119.7–119.9 | 2,949,120 |
| 2,400× boundary | 88.1–90.1 | 2,949,120 |
| 2,400× interior | 119.9–120.1 | 0 |
| 2,400× exterior | 120.0–120.1 | 2,949,120 |
| 2,400× period-3 bulb | 120.0–120.1 | 0 |
| 2,400× cusp | 119.9–120.0 | 0 |

The interior, period-3 bulb and cusp used a proven uniform fill for the
entire drawable.
At the 2,400× boundary, median generation took 10.92–10.93 ms before SDL
upload and presentation.

### Frame generation benchmark

The `-O3` benchmark completed all 17 cases on an Apple M1 Pro running
macOS 27.0 on December 1, 2026 (checkout `ced7e523`). Nine cases measured
native-resolution frame generation, with SDL upload and presentation
outside the timed interval.

| Renderer at 1920 × 1536 | Reported (ms) | Min (ms) | P90 (ms) |
| --- | ---: | ---: | ---: |
| CPU vector output | 47.541 | 42.519 | 54.278 |
| CPU SIMD vector output | 19.535 | 19.023 | 19.913 |
| CPU SIMD retained vector output | 19.803 | 19.131 | 20.509 |
| CPU tile-copy framebuffer, initial | 28.754 | 25.777 | 30.858 |
| CPU SIMD tile-copy framebuffer, initial | 7.383 | 6.048 | 9.925 |
| CPU SIMD tile-copy framebuffer, 2,400× boundary | 63.101 | 45.235 | 72.304 |
| CPU SIMD tile-copy framebuffer, 2,400× period-3 bulb | 68.327 | 54.196 | 72.549 |
| CPU SIMD joined framebuffer, 2,400× boundary | 10.505 | 9.737 | 11.965 |
| Vulkan | 57.313 | 52.993 | 61.222 |

Earlier experiments measured individual compiler and renderer changes on the
same machine. Two interleaved runs with each schedule used the same
compiler build and workload. The single-packet control capped the planner's
interleave allowance at one. The timings measure frame generation.

| Viewport and mode | Single packet | Paired packets |
| --- | ---: | ---: |
| Initial CPU | 24.33–24.73 ms | 24.35–24.85 ms |
| Initial CPU SIMD | 6.67–6.75 ms | 6.02–6.08 ms |
| Maximum-zoom boundary CPU SIMD | 28.58–28.61 ms | 19.03–19.54 ms |

The exact escape-loop bound lets the compiler remove the paired countdown.
Four matched boundary runs per build ranged from 19.44–21.95 ms with the
countdown and 19.33–22.92 ms with the bound. These runs did not show a
repeatable frame-generation speedup from the countdown removal alone.

With shared scalar induction, two matched boundary runs took 18.65–18.87 ms,
compared with 19.59–22.15 ms for paired packets with separate vector counters.
The ordinary CPU control took 24.56–25.02 ms in the shared-induction runs and
25.49–28.28 ms in the controls, so these runs show the current frame time
more clearly than they isolate the size of the speedup.

The next paired-loop change counts each lane's completed steps with integer
arithmetic and checks the shared iteration limit once per loop step. Two
interleaved runs per build at 1920 × 1536 measured frame generation as follows.

| Viewport and mode | Shared induction | Integer lane counts and shared limit |
| --- | ---: | ---: |
| Initial CPU | 26.31–29.51 ms | 25.74–28.35 ms |
| Initial CPU SIMD | 6.11–7.00 ms | 5.36–6.53 ms |
| Maximum-zoom boundary CPU SIMD | 20.27–20.58 ms | 17.62–20.67 ms |

The ranges overlap. A separate run of the new build measured 16.50 ms at
the boundary, with a p90 of 17.86 ms, before SDL upload and presentation.

The same build also ran seven viewports on the eight-worker M1 Pro at
1920 × 1536, with 64 iterations, analytical interior shortcuts, five warmups
and 30 measured frames. The renderer computed every row and reused its
coordinate axes. The additional views used the same framebuffer benchmark
function with temporary viewport cases. The table reports median frame
generation.

| Viewport | CPU SIMD generation |
| --- | ---: |
| Initial | 5.79 ms |
| Boundary 4× | 6.09 ms |
| Boundary 16× | 6.42 ms |
| Boundary 100× | 9.47 ms |
| Boundary 2,400× | 16.07 ms |
| Interior 2,400× | 5.30 ms |
| Exterior 2,400× | 5.34 ms |

The interior and exterior views give the shortest recurrence workloads. The
remaining generation time there includes tile preparation, dispatch, color
conversion and framebuffer copies. At the deepest boundary the Linea
generation p90 was 16.65 ms, before SDL upload and presentation.

Using an integer for the shared iteration guard improved complete frames at
the deepest boundary. Two interleaved runs per build used the physical
1920 × 1536 drawable, discarded five warmup frames and measured the next
120. The SIMD renderer computed all 2,949,120 samples per frame.

| Shared guard | Median generation | Median complete frame | Mean frame cadence |
| --- | ---: | ---: | ---: |
| Floating-point | 15.50–15.54 ms | 17.34–17.35 ms | 56.85–57.24 FPS |
| Integer | 15.02–15.29 ms | 16.83–17.09 ms | 57.62–59.00 FPS |

The complete-frame time includes SDL upload and presentation. Cadence counts
completed frames over elapsed wall time.

With 256-pixel-wide tiles, increasing a job from four to sixteen rows
reduced the off-axis work list from 3,072 entries to 768. Each retained-frame
run used the physical 1920 × 1536 drawable, discarded five warmup frames
and measured the next 120.

| Viewport | Four-row median generation | Sixteen-row median generation | Four-row cadence | Sixteen-row cadence |
| --- | ---: | ---: | ---: | ---: |
| Initial, mirrored | 3.87 ms | 2.81–2.99 ms | 120.00–120.03 FPS | 119.13–119.92 FPS |
| Maximum-zoom boundary | 15.06–15.13 ms | 14.28–14.87 ms | 58.27–58.64 FPS | 59.03–61.15 FPS |

The boundary median complete frame fell from 16.84–16.94 ms to
16.09–16.66 ms. The sixteen-row p90 ranged from 17.41 to 18.23 ms.

One native-window sweep with the sixteen-row renderer used five warmups and
120 measured frames per view. The opening and interior views reused
conjugate rows. The other views computed every drawable pixel.

| Viewport | Median generation | Median complete frame | Complete-frame p90 | Mean cadence |
| --- | ---: | ---: | ---: | ---: |
| Initial | 2.93 ms | 8.48 ms | 8.71 ms | 120.00 FPS |
| Boundary 4× | 4.68 ms | 8.05 ms | 9.14 ms | 118.97 FPS |
| Boundary 16× | 4.96 ms | 8.13 ms | 9.10 ms | 120.12 FPS |
| Boundary 100× | 8.30 ms | 10.04 ms | 10.61 ms | 98.13 FPS |
| Boundary 2,400× | 14.66 ms | 16.41 ms | 18.07 ms | 59.90 FPS |
| Interior 2,400× | 2.44 ms | 8.14 ms | 9.25 ms | 119.90 FPS |
| Exterior 2,400× | 3.37 ms | 8.00 ms | 9.05 ms | 120.00 FPS |

Forward-only row and column loops let LLVM remove six unsigned bounds
comparisons from the optimized color worker. In two matched runs, the
maximum-zoom boundary measured 61.29–61.40 FPS, compared with
60.93–60.95 FPS for the range-iterator loops. The opening view remained
near 120 FPS.

Row-band locking reduced the opening-view median generation from
2.70–2.86 ms to 2.04–2.05 ms in two matched runs per build. Window cadence
stayed near 120 FPS. The 100× and deepest boundary views showed no repeatable
cadence improvement from locking alone.

Storing tile escape counts as bytes moved the checked conversion into the
SIMD packet and kept four lanes per packet. In four matched runs per build,
the 100× boundary rose from 96.97–98.50 FPS to 99.13–100.38 FPS. The
deepest-boundary cadence ranges overlapped.

Keeping proven escape counts as integers through the paired helper and
palette lookup removed both floating-point casts from the packed path. In
two matched runs at 1920 × 1536, opening cadence held at 120 FPS. The 100×
boundary measured 96.65–99.62 FPS, and the deepest boundary measured
61.80–63.40 FPS with a complete-frame p90 of 17.42–17.75 ms. The paired
controls measured 99.77–100.03 FPS and 60.62–61.68 FPS at those two
boundary views. These short runs did not establish a repeatable cadence gain.

The paired SIMD loop can test its active lanes using the cheaper reduction
reported by LLVM's target cost model. On this ARM64 run, unsigned maximum
replaced the bitwise OR reduction. In three matched LLVM-level trials, the
100× boundary improved from 96.55–100.96 FPS to 101.58–102.52 FPS. The
deepest-boundary cadence ranges overlapped at 61.09–62.77 FPS and
62.42–63.12 FPS respectively.

Two retained CPU framebuffers let SDL upload and present one completed
frame while the workers compute the next. At 1920 × 1536, two matched
runs per build measured the interval between presentations of freshly
computed frames.

| Viewport | Serial mean cadence | Overlapped mean cadence | Overlapped interval p90 |
| --- | ---: | ---: | ---: |
| Initial | 119.89–119.94 FPS | 119.89–120.02 FPS | 8.87–8.94 ms |
| Boundary 100× | 101.54–102.12 FPS | 119.90–120.16 FPS | 8.75–9.01 ms |
| Boundary 2,400× | 62.11–62.71 FPS | 68.67–69.91 FPS | 16.57–16.85 ms |

The deepest view still takes about 14 ms to generate each frame. The
overlap reduces the time between frames by moving most of the upload
off that interval.

Checking activity every two bounded SIMD steps improved mean cadence at
the deepest boundary from 69.17–70.40 FPS to 71.54–72.26 FPS over three
quiet runs per build at 1920 × 1536. The two-step build's frame intervals
measured 16.03–16.58 ms at p90. In the matched pair that also covered the
opening and maximally zoomed exterior views, both builds held 120 FPS.

The retained CPU framebuffer submits nearby tiles from each row band
together and alternates between distant bands. This spreads expensive
boundary regions across the task map's initial chunks. The order of pixel
writes can change because each tile owns a distinct destination rectangle.

When LLVM reports capacity for four packets, the compiler can use it for
the proved bounded integer counts in this renderer. In two matched runs
per build at 1920 × 1536 on the M1 Pro, the 100× boundary went from
111.23 FPS to 119.96–120.00 FPS. At the 2,400× boundary, median frame
generation fell from 15.20–15.21 ms to 10.76–10.77 ms. Actual frame
cadence rose from 63.99–64.71 FPS to 91.93–92.14 FPS, with frame
intervals of 12.13–12.33 ms at p90. The initial, 4×, 16×, maximum-zoom
interior and maximum-zoom exterior views each measured about 120 FPS
in a single run. A separate compiler suite was running on the machine
during the comparison.

The maximum-zoom period-3 bulb fills the drawable with a full 64-step
workload. In two runs at the same resolution and with the compiler suite
still active, generation took 12.53–12.79 ms and frame cadence was
76.90–77.25 FPS. The same build measured 89.32–92.30 FPS at the
maximum-zoom boundary in the runs immediately before and after.

The interactive CPU SIMD renderer checks 16 samples when the viewport
or drawable changes. It tries cycle detection when at least 12 samples
repeat and fall outside the regions covered by the analytical shortcut.
Each pixel must separately prove that both Float32 components repeat
bit for bit at steps eight and eleven and that the orbit has stayed in
the escape disk. A proven cycle yields the 64-step color. Other points
use the usual escape calculation.

In two matched native-resolution runs, the interactive cycle check reduced
period-3 generation from 12.32–12.68 ms to 6.53–6.61 ms. Actual window
cadence rose from 76.92–80.31 FPS to approximately 120 FPS. The boundary
probe kept using the usual escape calculation and measured 92.03–92.83 FPS
on the same build. A separate compiler suite was active during these
measurements.

Two quiet window runs of the earlier tile-copy renderer measured 102.68–102.78
FPS at the 2,400× boundary, with 9.54–9.56 ms median generation and a
10.99–11.24 ms p90 between frame log arrivals. A prototype that lent disjoint framebuffer
regions directly to workers measured 108.76–108.98 FPS with four row batches
per available worker. Median generation was 9.16–9.18 ms and the
p90 between frame log arrivals was 12.49–13.35 ms. Both paths stayed near 120 FPS at the
100× boundary and at the 2,400× period-3 bulb.

Two matched runs after integrating whole-pixel stores into the window
measured 107.45–113.26 FPS at the 2,400× boundary, with 8.79–9.04 ms median
generation. The tile-copy controls measured 100.76–102.84 FPS and
9.51–9.63 ms median generation. The p90 between frame log arrivals increased from
11.12–11.95 ms to 13.45–14.03 ms. Both other tested views remained near
120 FPS.

A scheduling experiment measured one fixed 2,400× boundary viewport at
1920 × 1536, centered at `(-0.743643887037151, 0.13182590420533)`. Each
trial discarded five warm-up frames and timed the next 120 using the
intervals between SDL presentation returns. Four row batches per available
worker measured 112.00–112.42 FPS in two trials, with a presentation-interval
p90 of 9.17–9.21 ms. Twelve batches measured 113.97–114.38 FPS in two trials,
with a p90 of 8.89–9.00 ms. The 100× boundary stayed near 120 FPS in that
experiment.

With local compiler tests also running, four trials on checkout `4b4bd8f2`
measured 63–81 FPS on the same 2,400× boundary viewport and 116–120 FPS at
100×. These results describe the selected viewports and machine load.
Sustained 120 FPS at the deepest boundary remains a target.

In two matched scheduling pairs at the boundary, the existing task map
measured 32.06–32.84 ms, and handing out its existing smaller chunks from
the start measured 33.63–33.71 ms. In a second comparison, dispatching
four rows at a time measured 30.91–31.22 ms against a 28.87–29.54 ms control.
The experiments used the retained framebuffer path and the same task
transport throughout.

At that size, the retained-output SIMD case on the eight-worker M1 Pro took
21.49 ms with per-frame OS threads and 14.07 ms with reused fiber carriers.
Both runs used the integer palette and interior shortcuts. The timings
exclude SDL upload and presentation.

In a continuous CPU SIMD run at 1920 × 1536 on the physical Retina display,
the median over 120 steady-state frames fell from 26.14 ms with serial tile
assembly to 15.63 ms with worker tile writes, about 64 FPS. These runs used
the initial viewport and `--profile` and included SDL upload and presentation.
With conjugate row reuse and only SDL timing enabled, the opening viewport
took 8.36 ms per frame, about 120 FPS.

At maximum zoom, the off-axis boundary viewport centered at
`(-0.743643887037151, 0.13182590420533)` computes all 2,949,120 samples.
Across two pairs of 120-frame runs at `-O3`, omitting unobservable NaN
canonicalization in lifted SIMD helpers reduced median frame time from
61.48–62.08 ms (16 FPS) to 33.00–33.91 ms (29–30 FPS). The measurements
include SDL upload and presentation.
In a second matched pair of runs, full-width loop masks reduced the median
from 33.35–34.55 ms to 29.21–30.75 ms (33–34 FPS). The full RGBA frame
matched byte for byte.

The earlier fractional-color renderer measured these median times on Apple
Silicon before and after pixel assembly was changed. Both render 2,949,120 samples
at the initial viewport, with SDL upload and presentation outside the timed
interval.

| Renderer | Before assembly change | After assembly change |
| --- | ---: | ---: |
| Four CPU workers | 196.989 ms | 195.597 ms |
| Four CPU workers with explicit SIMD | 95.059 ms | 76.849 ms |
| Vulkan | 78.981 ms | 67.966 ms |
| Four SIMD workers with retained output | | 75.929 ms |

The fixed four-worker run let each `task.map` worker take multiple items
during a frame. The retained-output timing was 74.791 ms for one row per work
item and 75.929 ms for four rows per item. Four-row jobs reduced the number
of work items and coordinate copies, with similar measured frame time.
