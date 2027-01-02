# Mandelbrot

Explore the Mandelbrot set at the window’s native resolution. The window
starts in SIMD mode by default. Scroll to zoom at the cursor, drag to pan, press **R**
to reset, and press **Esc** to quit.

```sh
nix develop -c linea run -O3 examples/mandelbrot
```

| Key | Renderer |
| --- | --- |
| **4** | Sequential CPU |
| **3** | Parallel CPU, using the available processors |
| **1** | SIMD, using the same CPU workers |
| **2** | GPU, using the requested backend or the configured default |

Select `-- --device cpu`, `gpu`, `metal`, `vulkan`, or `auto` to pick the
initial execution device. An explicit GPU request fails if unavailable;
`auto` tries Metal, then Vulkan, and then CPU. The ASCII and headless paths
accept the same device option. Pressing a renderer key changes the mode
without changing your viewport or reopening a selected GPU. The HUD shows the active renderer and
how many newly rendered frames the window presents per second. Add
`-- --profile` to print coordinate preparation and frame-generation timings
or `-- --headless` to verify a frame on an SDL memory surface. All modes
use the same escape and palette functions. The tensor outer map writes
directly into the next CPU frame or retains GPU coordinates until the
viewport changes. GPU profiling reports compute and readback separately.

## Benchmarks

```sh
nix develop -c linea bench -O3 examples/mandelbrot
```

Each mode generates the same 640 × 360 RGBA image at the initial viewport.
The benchmark reuses the coordinates and includes coloring and GPU readback.
The selected GPU shader computes both the escape count and the palette lookup.
SDL upload and presentation are outside the measurement.

| Renderer | Time per frame, median of three runs on an eight-core Apple M1 Pro |
| --- | ---: |
| Sequential CPU | 4.232 ms |
| Parallel CPU | 1.411 ms |
| SIMD | 1.249 ms |
| GPU (Vulkan via MoltenVK) | 0.477 ms |
