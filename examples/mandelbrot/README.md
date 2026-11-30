# Mandelbrot in an SDL window

One ordinary Linea function computes the escape count for every point. The
window renders at the drawable's physical pixel size during movement and at rest.
The palette interpolates colors using the distance beyond the escape radius.

- Scroll to zoom at the cursor, then drag with the left button to pan.
  Press **R** to reset the view.
- Press **1** for four CPU workers, **2** for Vulkan, or **3** for four CPU
  workers with explicit SIMD. The viewport stays in place when you switch.
- Press **Escape** or close the window to quit.

The overlay reports the active backend, render and drawable dimensions, sample
count, render time, and the rate of newly generated frames during interaction.
The renderer waits for input when the native-resolution frame is complete.

The development shell supplies SDL3 and the Vulkan tools. From the repository
root with a built Linea compiler, run:

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

Add `-- --once` to present one frame and exit, or `-- --headless` to render
the GPU frame into an SDL memory surface and verify the result without a
display. Use `-- --ascii` to draw the terminal view on the CPU.

Use `-- --simd` to start with the four-worker CPU SIMD renderer. The CPU
path can also present one frame with `-- --simd --once` or render to an SDL
memory surface with `-- --simd --headless`. Both modes use the same ordinary
escape function, including its per-pixel early exit. If Vulkan is unavailable,
the interactive window starts in CPU SIMD mode.

- `--supersample` averages four subpixel samples for each output pixel.
- `--profile` reports CPU preparation, worker, palette and assembly timings,
  GPU grid creation, transfer, compute and unpack timings, and SDL upload and
  presentation timings. Worker sums measure time across all workers.

The application drains queued input before computing the next frame. The last
complete image stays on screen while the next one is prepared. The CPU path
prepares axis coordinates once per viewport and sample size and uses a prepared
RGBA palette. Four workers return blocks of finished RGBA pixels. The assembly
step copies row spans into retained frame storage. SDL reuses its streaming
texture at the same drawable size.

The test suites work on headless machines. The SDL library test presents and
checks a known RGBA image in memory without requiring a GPU. The application
tests cover the CPU escape function, coordinates and RGB packing. The shader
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

The window benchmarks render the same initial viewport at 1920 × 1536, one
sample per pixel. They measure generation and RGBA assembly, with a separate
SIMD case that retains the axes, palette and output storage between frames.
Run them with:

```sh
nix develop -c linea bench -O3 --filter 'Mandelbrot window' examples/mandelbrot
```

The optimized renderer and the earlier full-resolution renderer measured these
median times on the same Apple Silicon machine. Both render 2,949,120 samples
at the initial viewport, with SDL upload and presentation outside the timed
interval.

| Renderer | Earlier frame | Current frame |
| --- | ---: | ---: |
| Four CPU workers | 196.989 ms | 195.597 ms |
| Four CPU workers with explicit SIMD | 95.059 ms | 76.849 ms |
| Vulkan | 78.981 ms | 67.966 ms |
| Four SIMD workers with retained output | | 75.929 ms |

`task.map` already lets each of up to four worker tasks take multiple items
during a frame. The retained-output timing was 74.791 ms for one row per work
item and 75.929 ms for four rows per item. Four rows keeps the number of work
items and coordinate copies smaller, with similar measured frame time.
