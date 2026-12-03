# Mandelbrot

Explore the Mandelbrot set at the window’s native resolution. The window
starts in SIMD mode. Scroll to zoom at the cursor, drag to pan, press **R**
to reset, and press **Esc** to quit.

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

| Key | Renderer |
| --- | --- |
| **4** | Sequential CPU |
| **3** | Parallel CPU, using the available processors |
| **1** | SIMD, using the same CPU workers |
| **2** | GPU, using Vulkan |

Switching modes keeps your viewport. The HUD shows the active renderer and
how many newly rendered frames the window presents per second. Add
`-- --profile` to print rendering timings or `-- --headless` to verify a
frame on an SDL memory surface.

## Benchmarks

```sh
nix develop -c linea bench -O3 examples/mandelbrot
```

Each mode generates the same 640 × 360 RGBA image at the initial viewport.
The benchmark reuses the coordinates and includes coloring and GPU readback.
The Vulkan shader computes both the escape count and the palette lookup.
SDL upload and presentation are outside the measurement.

| Renderer | Time per frame, median of three runs on an eight-core Apple M1 Pro |
| --- | ---: |
| Sequential CPU | 8.333 ms |
| Parallel CPU | 1.871 ms |
| SIMD | 1.110 ms |
| GPU (Vulkan via MoltenVK) | 0.361 ms |
