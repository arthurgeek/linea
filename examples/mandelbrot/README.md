# Mandelbrot in an SDL window

One ordinary Linea function computes the escape count for every point. The
window renders at the drawable's physical pixel size and recomputes the
viewport when resized. Standard-density windows average four subpixel samples
per pixel. HiDPI windows sample every physical pixel. The palette interpolates
colors using the distance beyond the escape radius.

- Scroll to zoom at the cursor, then drag with the left button to pan.
  Press **R** to reset the view.
- Press **1** for four CPU workers, **2** for Vulkan, or **3** for four CPU
  workers with explicit SIMD. The viewport stays in place when you switch.
- Press **Escape** or close the window to quit.

The overlay shows the active mode, the measured rate of newly computed
full-resolution frames presented to SDL, and the last frame's generation
and presentation time. The loop pauses while the window is minimized.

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

The test suites work on headless machines. The SDL library test presents and
checks a known RGBA image in memory without requiring a GPU. The application
tests cover the CPU escape function, coordinates and RGB packing. The shader
test runs when a Vulkan device is available.

```sh
nix develop -c linea test examples/mandelbrot
nix develop -c linea test examples/mandelbrot/sdl
```

The benchmarks compute the same 640 × 360 escape-count frame. The ordinary
and SIMD contiguous CPU cases use the same renderer and storage. Their
callers differ only in the real-axis qualification. The matching four-worker
cases map rows across tasks and store fixed-size rows in one vector. They also
differ only in the real-axis qualification.
The original one-thread and four-worker CPU cases allocate each row separately.
The GPU cases measure device-resident output and output with readback.

```sh
nix develop -c linea bench -O3 examples/mandelbrot
```
