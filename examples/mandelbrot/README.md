# Mandelbrot in an SDL window

An ordinary Linea function computes the escape count and selects the RGB color
for each pixel on a Vulkan device. The result is downloaded, unpacked to RGBA,
and shown in a resizable SDL window. Close the window or press Escape to quit.

The development shell supplies SDL3 and the Vulkan tools. From the repository
root with a built Linea compiler, run:

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

Add `-- --once` to present one frame and exit, or `-- --headless` to render
the GPU frame into an SDL memory surface and verify the result without a
display. Use `-- --ascii` to draw the terminal view on the CPU.

Use `-- --simd` to compute the same colors with explicit CPU SIMD. The CPU
path can also present one frame with `-- --simd --once` or render to an SDL
memory surface with `-- --simd --headless`. Both modes use the same ordinary
escape function, including its per-pixel early exit.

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
