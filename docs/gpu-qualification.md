# Apple GPU Float32 qualification

## Native arithmetic probe, 2026-11-25

This records the native floating-point qualification that motivated the strict
integer implementation. It is historical evidence, not a claim about the current
production helper results. The original standalone probe was replaced by the
production compiler/runtime and is no longer a build target.

macOS 27.0; Apple M1 Pro, vendor `0x106b`; Vulkan API 1.1.350; loader
1.4.350; MoltenVK 1.4.1, driver value 10401; Zig 0.16.0; MLIR 21.1.8;
SPIRV-Tools v2026.2 (Nix package 1.4.350.0).

The driver advertises signed-zero/Inf/NaN preservation and round-to-nearest for
Float32, but not subnormal preservation. Profile 6 was selected.

| Workload | Cases | Mismatches |
| --- | --- | --- |
| Copy | lengths 0, 1, 1000, 1024, with output sentinels | 0 |
| Float32 identity | 18 bit patterns | 0 |
| Float32 negation | 18 bit patterns | 0 |
| Addition | 11 operand pairs | 2 |
| Subtraction | 6 operand pairs | 1 |
| Multiplication | 9 operand pairs | 3 |
| Division | 9 operand pairs | 2 |

All eight arithmetic differences involve subnormals:

| Operation | Left bits | Right bits | Actual bits | Linea expected bits |
| --- | --- | --- | --- | --- |
| Add | 00000001 | 00000001 | 00000000 | 00000002 |
| Add | 007fffff | 00000001 | 00000000 | 00800000 |
| Subtract | 00800000 | 00000001 | 00800000 | 007fffff |
| Multiply | 00800000 | 3f000000 | 00000000 | 00400000 |
| Multiply | 00000001 | 3fc00000 | 00000000 | 00000002 |
| Multiply | 007fffff | 40000000 | 00000000 | 00fffffe |
| Divide | 00800000 | 40000000 | 00000000 | 00400000 |
| Divide | 00000003 | 40000000 | 00000000 | 00000002 |

The standalone hardware target exited 1 for this result. Its native arithmetic
lost subnormals. Vulkan also permits division results less accurate than
Linea's scalar contract requires.

Authored MLIR arithmetic contains one operation per entry point, without
relaxed-precision or fast-math annotations, followed by computed-NaN
canonicalization. No fused arithmetic or reduction-order claim is made.

## Production qualification, 2026-12-02

On the eight-core Apple M1 Pro running macOS 27.0, the device selected the
guarded image for Float32 addition, subtraction, multiplication and comparisons.
Division used the integer implementation in every image. Both the software and
device-selected images matched the independent CPU oracle for every result bit:
1,048,937 operand pairs per arithmetic operation and 1,116,491 per comparison.
The subtraction cases include adjacent normal operands that yield the least
subnormal with either sign. [Hardware regression harness](../runtime/tests/gpu_float32/README.md)

Disassembly of the native-resolution guarded image traced the production
`zip` entry through `dev26` to the Mandelbrot recurrence in `dev35`.
The reached code used `OpFAdd`, `OpFSub`, `OpFMul` and `OpFOrdGreaterThan`,
with `NoContraction` on the arithmetic results. Each image had the same hash
at both resolutions. The image requesting `DenormPreserve` passed SPIR-V
validation. This machine could execute the software and guarded profiles;
execution on hardware advertising Float32 subnormal preservation remains
unverified.

The ordinary CPU and caller-selected `@simd` instances of the same functions
passed fixed result-bit checks at `-O0`, `-O2` and `-O3`. These cover normal
cancellation to subnormals, subnormal ties, negative zero, infinities, unordered
comparison, a signaling NaN and a product that rounds to one before subtracting
one. The production `-O3` LLVM has separate `fsub`, `fmul`, `fadd` and `fcmp`
on `float` and `<4 x float>`. The native dump has scalar instructions and NEON
`fsub.4s`, `fmul.4s`, `fadd.4s` and `fcmgt.4s`. Mandelbrot’s recurrence also
uses separate scalar and NEON arithmetic. Scalar code includes compares and
selects for computed NaNs. This audit found no CPU bit mismatch and did not
isolate the timing cost of those instructions. [CPU regression case](../tests/codegen/simd_float32_rounding.lin)

```sh
nix develop -c zig build test-gpu-float32
nix develop -c zig-out/bin/linea dump-llvm -O3 --scope=all --detail=full tests/codegen/simd_float32_rounding.lin
nix develop -c zig-out/bin/linea dump-asm -O3 --scope=all --detail=full tests/codegen/simd_float32_rounding.lin
```

### Complete RGBA generation

Each cell lists three independent `linea bench -O3` medians in milliseconds
per frame, followed by their median. These are the example’s unprofiled
benchmarks at its initial viewport, with a limit of 64 rounds, reused input
coordinates and the same palette. The GPU measurement includes synchronous
dispatch, download and coloring. Each software and guarded GPU rendered image
matched the scalar CPU byte for byte at both sizes (230,400 and 2,949,120 RGBA
pixels). A build from separate work was running on the machine during collection.
The historical 640 × 360 timings in the example’s README were collected in a
different run. [Benchmark functions](../examples/mandelbrot/benchmarks.lin)

| Drawable | Renderer | Before, runs 1 / 2 / 3 | Median | After, runs 1 / 2 / 3 | Median |
| --- | --- | ---: | ---: | ---: | ---: |
| 640 × 360 | GPU | 4.043 / 4.293 / 3.840 | 4.043 | 3.456 / 3.411 / 3.420 | 3.420 |
| | Parallel CPU | 2.154 / 2.099 / 2.084 | 2.099 | 2.131 / 2.067 / 2.088 | 2.088 |
| | SIMD | 1.122 / 1.141 / 1.124 | 1.124 | 1.121 / 1.121 / 1.136 | 1.121 |
| | Sequential CPU | 8.845 / 8.634 / 8.647 | 8.647 | 8.857 / 8.627 / 8.626 | 8.627 |
| 1920 × 1536 | GPU | 23.150 / 22.965 / 22.973 | 22.973 | 17.843 / 17.753 / 18.460 | 17.843 |
| | Parallel CPU | 21.663 / 21.175 / 20.931 | 21.175 | 21.274 / 20.927 / 20.743 | 20.927 |
| | SIMD | 2.638 / 2.541 / 2.451 | 2.541 | 2.475 / 2.443 / 2.457 | 2.457 |
| | Sequential CPU | 120.190 / 116.828 / 116.819 | 116.828 | 118.190 / 116.822 / 116.825 | 116.825 |

The GPU saved 0.623 ms (15.4%) at 640 × 360. It took 1.332 ms longer than
parallel CPU and 2.299 ms longer than SIMD. At native resolution the GPU saved
5.130 ms (22.3%), beat parallel CPU by 3.084 ms and took 15.386 ms longer than
SIMD.

### GPU window timings

Each entry is the median of three run medians in milliseconds. Each run opened
a fresh high-density SDL window, drew 66 frames without interaction, and used
frames 7–66. The first frames include pipeline creation and coordinate upload.
The dispatch interval includes the wait for completion. Presentation includes
the image and HUD draw and `SDL_RenderPresent`. The total comes from the frame
timer and includes host work between stages. Each column is summarized
independently. [Application timers](../examples/mandelbrot/main.lin) · [SDL timers](../examples/mandelbrot/sdl/shim.c)

| Drawable | GPU image | Dispatch + wait | Readback | Coloring | Texture upload | Presentation | Total |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 | Software | 5.393 | 0.070 | 0.383 | 0.160 | 2.584 | 8.491 |
| | Guarded | 2.939 | 0.070 | 0.383 | 0.157 | 5.087 | 8.587 |
| 1920 × 1536 | Software | 15.819 | 1.112 | 4.956 | 1.615 | 0.165 | 23.754 |
| | Guarded | 11.635 | 1.137 | 4.952 | 1.572 | 0.157 | 19.556 |

At 640 × 360 the guarded dispatch and wait alone exceeded the 2.088 ms
parallel CPU generation time. The reduction in dispatch time did not reduce
the median total for the small window, where more time elapsed in presentation.
At native size, dispatch and wait remained the largest stage, followed by
coloring. Total window time fell by 4.198 ms (17.7%).

### Reproduce the frame measurements

Build and install a compiler, target planner and runtime in each of two
checkouts, starting from `37af32a4` for the software baseline and `d276785d`
for the guarded implementation. Run the following from the repository root in
`nix develop`. Set `before` and `after` to the two absolute install prefixes
created with `zig build -p /absolute/prefix` in their respective checkouts.

```sh
set -e
work=$(mktemp -d)
for size in 640x360 1920x1536; do
    w=${size%x*}
    h=${size#*x}
    src="$work/$size/mandelbrot"
    mkdir -p "$work/$size"
    cp -R examples/mandelbrot "$src"
    sed -i.bak "s/width = 640, height = 360/width = $w, height = $h/" "$src/benchmarks.lin"
    sed -i.bak "s/width = 259, height = 29/width = $w, height = $h/" "$src/main.lin"
    # Logical window dimensions on the measured 2x Retina display.
    sed -i.bak "s/960, 768,/$((w/2)), $((h/2)),/" "$src/sdl/shim.c"
    awk '/var mode: sdl.RenderMode = .Simd/ {
             sub("[.]Simd", ".Vulkan"); print; print "    var frames = UInt64(0)"; next
         }
         { print }
         /&window.draw\(pixels.as_slice\(\).flatten\(\), width, height, mode, stats\)\?/ {
             print "        frames += 1"
             print "        if frames == 66 { break }"
         }' "$src/main.lin" > "$src/window.tmp"
    mv "$src/window.tmp" "$src/main.lin"
    for prefix in "$before" "$after"; do
        LINEA_RUNTIME="$prefix/lib/liblinea_rt.a" "$prefix/bin/linea" test -O3 --deny-skips \
            '--filter=Mandelbrot GPU matches the CPU frame bit for bit' "$src"
        LINEA_RUNTIME="$prefix/lib/liblinea_rt.a" "$prefix/bin/linea" build -O3 --keep \
            -o "$prefix/$size" "$src"
    done
done
for run in 1 2 3; do
    for size in 640x360 1920x1536; do
        set -- "$before" "$after"
        if [ "$run" = 2 ]; then set -- "$after" "$before"; fi
        for prefix do
            label=before
            if [ "$prefix" = "$after" ]; then label=after; fi
            log="$work/$run-$size-$label"
            LINEA_RUNTIME="$prefix/lib/liblinea_rt.a" "$prefix/bin/linea" bench -O3 \
                "$work/$size/mandelbrot" > "$log.bench" 2>&1 || exit 1
            "$prefix/$size" --profile > "$log.profile" 2>&1 || exit 1
            test "$(grep -c "$size drawable" "$log.profile")" = 66 || exit 1
        done
    done
done
```

The `.bench` files contain per-run medians. For the stage measurements, take
the median of the last 60 `GPU profile ns` and `SDL profile ns` entries for each
field, divide by one million for milliseconds, then take the median of those
three results. Retained `.spv` files from `build --keep` can be inspected with
`spirv-dis` in the same shell.

## Bounded guarded replay

The GPU language tests exercise a loop whose product of two normal operands
is a subnormal. A device may flush the speculative product to zero. The loop
takes its existing exit when that multiplication invalidates the replay,
and the fallback returns the exact subnormal. The shader transcript checks
that the emitted guarded image calls both paths.

Three matched Mandelbrot runs compared the compiler at `f4ec631c` with
the compiler containing bounded replay. All GPU outputs matched the CPU
frame bit for bit. The initial viewport uses the settings above. The
maximum-zoom boundary uses real center −0.743643887037151, imaginary center
0.13182590420533 and span 0.001. Repository tests were active during timing.

| Drawable and viewport | GPU before, ms | GPU replay, ms | SIMD in replay runs, ms |
| --- | ---: | ---: | ---: |
| 640 × 360 initial | 4.741 | 4.299 | 3.046 |
| 1920 × 1536 initial | 24.305 | 26.365 | 9.813 |
| 1920 × 1536 maximum-zoom boundary | 65.359 | 40.024 | 21.717 |

The complete frame measurements include allocation, download and RGBA
conversion. SIMD performance varied across runs despite unchanged host
code. An alternating measurement with retained inputs and outputs recorded
Vulkan timestamps around the dispatch, after four warmups for each image.
The median over 33 samples fell from 7.263 to 5.798 ms at the Retina initial
viewport and from 49.540 to 25.643 ms at the Retina boundary. The initial
viewport's device gain did not reduce the complete-frame median in these
runs. GPU generation remains slower than SIMD.

## Strict explicit FMA encoding

The M1 Pro's Vulkan driver translates ordinary `NoContraction` arithmetic
into Metal helpers marked `[[clang::optnone]]`. The optional SPIR-V image
uses correctly rounded `OpFmaKHR` to implement each written operation
separately. The driver translates those instructions to inline Metal
arithmetic. All original guards, software replay, nearest-even rounding and
denormal modes remain in effect.

The arithmetic hardware tests offer both FMA profiles to the production
selector and compare all 1,048,937 pairs for each of addition, subtraction
and multiplication. The guarded FMA profile on the M1 Pro returned zero
differences against the strict CPU oracle. The runtime fault tests cover
image selection when either extension or feature is missing, as well as
selection of the denormal-preserving profile.

In an alternating dispatch test of the same emitted replay kernel with
retained 1920 × 1536 inputs and outputs, changing the SPIR-V arithmetic
encoding reduced the median wait from 6.302 to 1.479 ms on reset and from
26.344 to 6.275 ms at the maximum-zoom boundary. Each median covers 33
samples after four warmups per image. Every escape count matched at both
viewports. These timings exclude output download, palette conversion and
presentation.

Three matched M1 Pro runs compared bounded replay at `f17d6afa` with
strict explicit FMA at `3f4d4233`. The table reports the median of each
run's median for the complete RGBA generation benchmark. The coordinate
uploads are outside the timer. Dispatch, download and palette conversion
are inside it.

| Drawable and viewport | GPU before, ms | GPU with FMA, ms | SIMD, ms |
| --- | ---: | ---: | ---: |
| 640 × 360 reset | 1.488 | 0.947 | 1.086 |
| 1920 × 1536 reset | 14.181 | 9.003 | 2.181 |
| 1920 × 1536 maximum-zoom boundary | 45.236 | 13.656 | 8.221 |

Every pixel matched the sequential CPU frame in separate runs at the same
dimensions and viewports. GPU generation beat SIMD at 640 × 360. SIMD
remained faster at both Retina viewports.

The window profile ran 66 frames per measurement, discarded the first six
and took medians across three runs. The Retina window measured exactly
1920 × 1536 physical pixels. Stage medians are independent, so they need
not sum to the total median.

| Viewport, with FMA | Dispatch and wait, ms | Download, ms | Palette, ms | SDL upload, ms | Present, ms | Total, ms | Total before, ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 640 × 360 reset | 0.918 | 0.102 | 0.548 | 0.224 | 5.828 | 7.767 | 8.061 |
| 1920 × 1536 reset | 4.492 | 1.197 | 4.957 | 1.551 | 0.155 | 12.642 | 16.883 |
| 1920 × 1536 maximum-zoom boundary | 6.979 | 1.157 | 4.949 | 1.540 | 0.161 | 15.021 | 45.518 |

Use the frame-measurement procedure above with the two prefixes for these
revisions. For the boundary, set the benchmark viewport, the pixel-equality
test viewport and the initial window viewport to the same center and span
listed under bounded replay. Keep the initial viewports at their defaults.
The retained Vulkan reset measurement separates shader execution from
allocation and dispatch overhead. At Retina size, the CPU spends about
5 ms converting the downloaded escape counts into RGBA in either viewport.

## Typed native working values

Qualified native images carry Float32 through ordinary functions, loop slots
and private arrays. The tensor ABI and exact arithmetic helpers still carry
bits. The emission transcript checks actual guarded images. The replay fixture
and the wide aggregate fixture check subnormals, signed zero and NaN payloads
on the M1 Pro.

A paired test of equivalent shaders used the same resident buffers, dispatch
shape, retained pipelines and input words. Each median covers 33 submissions.
The polynomial is an unrelated 16-step multiply/add recurrence. Results
matched bit for bit for all 2,949,120 elements in each comparison.

| Workload | Word representation, ms | Native Float32, ms |
| --- | ---: | ---: |
| Mandelbrot reset, 1920 × 1536 | 1.707 | 1.642 |
| Mandelbrot maximum-zoom boundary, 1920 × 1536 | 6.267 | 6.276 |
| Polynomial, 2,949,120 input pairs | 1.453 | 1.426 |

An isolated memory-to-register pass before structured lowering produced
Float32 phi instructions in the recurrence. The paired boundary measurement
rose from 6.206 to 7.227 ms despite matching all result bits. This pass is
excluded from the production pipeline pending analysis of that cost.

## Guard thresholds for literal multiplication

The guarded backend derives the minimum safe magnitude of the unknown operand
from a normal literal multiplier's exponent. A finite product on the fast path
is normal or signed zero. Inputs below the threshold use the existing exact
implementation. The replay regression checks both paths with the smallest
subnormal and the smallest normal input.

An ordinary kernel evaluating `left * 1.0e-20 + right * 1.0e-20` exercised the
proof independently of Mandelbrot. The median dispatch time fell from
0.787 to 0.542 ms across three paired runs on the M1 Pro. Each used the same
2,949,120 input pairs, retained buffers and workgroup shape, and all output
bits matched.

## Separating the exact replay body

A diagnostic built from the typed Float32 shader at `815cb37f` ran the guarded
candidate and exact repair as separate Vulkan dispatches. The candidate marked
replay requests, and the second dispatch checked every output position and
ran the exact body only for marked positions. Both implementations used the
same retained buffers and 64-thread groups. Timings include queue submission
and fence waits. The diagnostic used a reserved marker in the escape-count
output, which is valid for this benchmark's output domain.

| Viewport, 1920 × 1536 | Combined, ms | Two dispatches, ms | Replay requests |
| --- | ---: | ---: | ---: |
| Reset | 2.124 | 2.567 | 0 |
| Maximum-zoom boundary | 6.576 | 7.207 | 0 |
| Reset with one subnormal input pair per 1,024 pixels | 2.116 | 2.518 | 2,880 |

All 2,949,120 result words matched for each input set. The synthetic case
verified that the separate shader repaired actual requests. The extra
dispatch and full-grid scan cost more than keeping both paths in one shader
in these runs. The production pipeline uses combined replay. A compact
request list or device-side conditional dispatch has a different cost and
remains unmeasured.

## NaN canonicalization at observable boundaries

Native arithmetic omits NaN normalization when all uses of its result
preserve only the NaN classification. The hardware fixture stores arithmetic
results along two branches and negates the selected value. The comparison
kernel matches the CPU with no `OpIsNan` in its native image. The companion
kernel reinterprets the bits and retains normalization. Its raw results also
match the CPU, including the sign after negation of a computed NaN.

Three paired runs on the M1 Pro used the same resident inputs and outputs,
pipeline reuse and workgroups. Each run measured 33 submissions per variant
after four warmups. All 2,949,120 result words matched in every comparison.

| Workload | Before, ms | After, ms |
| --- | ---: | ---: |
| Mandelbrot reset, 1920 × 1536 | 2.245 | 1.966 |
| Mandelbrot maximum-zoom boundary, 1920 × 1536 | 7.220 | 6.182 |
| Branching classification, 2,949,120 pairs | 0.699 | 0.678 |


## Elementwise workgroup width

A width sweep on the M1 Pro changed only the workgroup width in the validated
strict FMA shaders and the corresponding group count. Each width was paired
with a 64-thread control using retained buffers, four warmups and 33 timed
submissions per variant. All 2,949,120 output words matched for each pair.
The table reports the median of three ratios to the paired control.

| Workload | 32 threads | 64 control repeated | 128 threads | 256 threads |
| --- | ---: | ---: | ---: | ---: |
| Mandelbrot reset | 1.022 | 1.023 | 0.985 | 0.998 |
| Mandelbrot maximum-zoom boundary | 1.026 | 0.998 | 0.989 | 1.020 |
| Branching classification | 1.019 | 1.005 | 1.005 | 0.992 |

The change with 128 threads was within the variation of the repeated control.
The runtime retains the 64-thread width and uses a two-dimensional grid when
needed to fit the device's workgroup count limits.

On the same device the reported X and Y limits were both 1,073,741,824. A
hardware check lowered the runtime's X limit to three and dispatched 257
items as a 3 × 2 grid. All results matched the normal one-row dispatch and
the CPU, and sentinel words beyond the logical output stayed unchanged.

With the new wrapper in one-row mode, the median of three paired timing
ratios against the original wrapper was 1.008 at reset, 0.985 at maximum zoom,
and 1.046 for branching classification. All 2,949,120 results matched in
every pair. The classification minimums were within 0.016 ms per pair.
Seven follow-up classification trials with 129 paired submissions per
variant put the median ratio at 1.011. All output words matched again.

## Typed native arithmetic calls

The guarded, replay and native arithmetic helpers now take Float32 operands
and return Float32 numerical results. The strict software path still takes
raw words, including in replay. The SPIR-V checks verify both signatures and
the use of explicit FMA. Hardware tests cover replay after underflow, exact
NaN bits, signed zero and the arithmetic and comparison oracles.

Three paired runs used the same 64-thread launch, resident buffers and 129
timed submissions per variant. Every result word matched. The median ratio
of typed to previous dispatch time was 1.019 at Mandelbrot reset, 0.991 at
maximum zoom, 1.012 for branching classification and 1.012 for the
16-step polynomial recurrence. These measurements isolate the arithmetic
representation change.

## Zero-sign observability

The compiler omits multiplication's zero-sign repair when the result cannot
expose that sign. The regression covers sign-insensitive comparison and a
reciprocal that observes the sign through a local slot and subtraction.
Both match the CPU bit for bit, including negative infinity from negative
zero. The emitted comparison kernel omits the repair. The reciprocal keeps
it while eliding NaN canonicalization on the intermediate product.

Three paired M1 Pro runs used 129 submissions per variant and retained the
same buffers, pipeline reuse and dispatch dimensions. Every pair matched all
2,949,120 output words. Median-of-medians dispatch times were:

| Workload | Before, ms | After, ms |
| --- | ---: | ---: |
| Mandelbrot reset, 1920 × 1536 | 2.579 | 2.173 |
| Mandelbrot maximum-zoom boundary, 1920 × 1536 | 5.657 | 4.752 |
| Branching classification, 2,949,120 pairs | 0.647 | 0.638 |

For complete RGBA frames, three runs of each Retina viewport reused the
coordinates and included dispatch, download, and CPU coloring. The source
was unchanged outside scratch copies for the 1920 × 1536 dimensions and
boundary coordinates. Both views matched the CPU pixel for pixel. These are
medians of the reported iteration times and exclude SDL upload and presentation.

| Viewport | GPU before, ms | GPU after, ms | SIMD after, ms |
| --- | ---: | ---: | ---: |
| Reset | 13.733 | 12.923 | 3.935 |
| Maximum-zoom boundary | 21.103 | 20.851 | 15.852 |

The complete-frame gains were smaller than the dispatch gains. The GPU
path remains slower than SIMD at both Retina viewports.

A separate offscreen profile timed each stage of 65 complete frames after
five warmups. The repository suite was running during this profile, so use
the matched complete-frame benchmark above for comparisons between renderers.

| Viewport | Dispatch and wait, ms | Download, ms | CPU coloring, ms | Host release, ms | Device release, ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Reset | 4.154 | 1.922 | 7.473 | 2.416 | 0.049 |
| Maximum-zoom boundary | 12.587 | 1.841 | 7.701 | 2.489 | 0.053 |

The optimized ARM64 release routine for the downloaded `Vec[Float32]` walks
all live slots. It checks their offsets and bounds before freeing storage.
The element release has no effects, and the loop contains no element loads
or stores. Reusing device buffers would target the much smaller device
release stage.

The M1 Pro exposed one host-visible memory type for these buffers. It was
both host-cached and host-coherent. In a separate 11.25 MiB buffer-copy
diagnostic, skipping the Vulkan cache-management calls changed the median
download from 0.282 to 0.283 ms and the median upload from 0.286 to 0.284 ms.
These are medians of three trials, each with 129 alternating measurements
per version. The copies matched byte for byte.

A scratch rewrite used a descending byte offset in the generic release
routine. LLVM unrolled its bounds checks but still emitted a traversal.
The production routine is unchanged. Removing the traversal requires a
proof that the selected element release is inert and that the checked
storage range covers every slot it would visit.

The vector's general release path now recognizes the selected empty release
body and checks the highest occupied slot once. The optimized LLVM regression
keeps only the initialization loop. A copyable element with an effectful
release still runs for every element in reverse order.

In three alternating profile runs per variant, median host release time
decreased from 2.573 to 0.003 ms at reset and from 2.467 to 0.003 ms at the
boundary. The unfiltered repository suite was active during these measurements.
The change applies to vectors with a proven empty element release regardless
of how their data was produced.

The guarded GPU path now reuses multiplication magnitude checks along
single-predecessor paths. It starts a fresh proof at control-flow joins and
loop headers. A subnormal regression exercises replay across a join where
only one predecessor establishes the bound.

Three paired M1 Pro trials used 129 submissions per variant with retained
buffers. The table reports median-of-medians dispatch times. All 2,949,120
output words matched in every pair. The repository suite was active during
measurement. These timings cover dispatch and completion without framebuffer
generation or presentation.

| Workload | Before, ms | After, ms |
| --- | ---: | ---: |
| Mandelbrot reset, 1920 × 1536 | 1.722 | 1.732 |
| Mandelbrot maximum-zoom boundary, 1920 × 1536 | 4.495 | 4.237 |
| Repeated guarded multiplication, 2,949,120 pairs | 0.741 | 0.707 |

## Native matrix accumulation

Native matrix products keep the accumulator as Float32 and canonicalize the
final sum once per output. Each product and addition still rounds separately.
The initial native version kept the denormal checks and multiplication's
zero-sign repair.

On the M1 Pro, three paired runs multiplied the same two resident 256 × 256
matrices. Each run alternated the two guarded explicit-FMA images over 129
submissions per image after four warmups. The median of run medians went from
1.601 to 1.554 ms for dispatch through completion. All 65,536 result words
matched in every pair, and the results matched an exact reference. The
repository suite overlapped part of the measurement.

## Unary map replay

The guarded replay profile also covers pure unary maps with eligible loops.
The emission test checks the map, uniform, zip and reduction entry points.
The GPU test checks subnormal inputs and results through the public tensor
operations.

An independent unary relaxation workload applied 64 polynomial iterations
to 1,048,576 inputs. Both compiler revisions matched the strict CPU result
for each of the 256 distinct inputs. Three alternating resident-input runs
reported medians of 2.618, 2.022 and 1.834 ms before replay and 2.679, 1.979
and 1.817 ms with replay. This test does not establish a repeatable speedup.

## Isolated Retina frame generation

Three runs of each mode on the M1 Pro used `12301197` and 1920 × 1536
offscreen frames. The timed GPU path includes dispatch, readback and CPU
palette conversion. The timed SIMD path writes the complete RGBA frame.
Both reuse coordinates and exclude SDL. The reported values are medians
of the three run medians and medians of their p90 values.

| Viewport | GPU median, ms | SIMD median, ms | GPU p90, ms | SIMD p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 9.043 | 2.852 | 10.150 | 3.601 |
| Maximum-zoom boundary | 11.692 | 10.590 | 14.019 | 11.633 |

The host Float32-to-integer conversion now classifies NaNs only after an
ordered range check fails. In the ARM64 palette loop this removed the
self-comparison and its branch from the successful path. Three alternating
65-frame profiles per variant showed median palette time falling from
6.408 to 6.098 ms at reset and 6.476 to 6.191 ms at the boundary. Each
pair improved. GPU qualification overlapped the profile, so these phase
times are separate from the isolated frame measurements above.

Combining the scaled slot offset and end overflow checks removed another
branch from the successful ARM64 palette loop. In three alternating paired
profiles, median palette time went from 6.195 to 5.828 ms at reset and from
6.180 to 5.853 ms at the boundary. Every pair improved. The source renderer
and the required live-index, storage-bound and alignment checks are unchanged.

The next lowering uses one scaled storage bound and classifies overflow only
on failure. ARM64 compares the index with the shifted byte length and uses
scaled addressing for the load and store. Three paired 65-frame profiles
put the palette pass at 5.202 ms on reset and 5.195 ms at the boundary, down
from 5.812 and 5.831 ms respectively. Both full frames matched the CPU pixel
for pixel with the storage-checking runtime.

Three isolated full-frame runs on `de932418` used the same M1 Pro,
viewports, dimensions and timing boundary as the earlier comparison.
These are medians of the run medians and medians of their p90 values.

| Viewport | GPU median, ms | SIMD median, ms | GPU p90, ms | SIMD p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 6.859 | 2.700 | 7.606 | 3.126 |
| Maximum-zoom boundary | 9.671 | 10.254 | 10.358 | 12.504 |

Combining the live-index predicate with the scaled storage predicate in one
branch increased median palette time from 5.187 to 5.807 ms at reset and
from 5.162 to 5.763 ms at the boundary in paired 65-frame profiles. In the
ARM64 output, the read changed from separate branches with a shifted compare
operand to an explicit shift and a dependent conditional compare. The compiler
retains the earlier lowering. The regression also checks that a dead index
reports a bounds error even when scaling it would overflow.

### Output buffer lifetime

An M1 Pro Vulkan timing probe alternated fresh and retained 11.25 MiB output
buffers for the same guarded FMA reset kernel. Inputs, command path and host
destination lifetime were held fixed. Each trial measured 129 submissions per
variant after four warmups. The median of the three run medians was:

| Output storage | Allocation, ms | Submit and wait, ms | Readback, ms | Release, ms |
| --- | ---: | ---: | ---: | ---: |
| Fresh | 0.446 | 1.147 | 1.167 | 0.016 |
| Retained | — | 1.149 | 0.287 | — |

The first and last paired readbacks in every run matched all 2,949,120
words. This probe excludes palette conversion and SDL. The submit-and-wait
cost was similar, while allocation and mapped readback accounted for the
measured difference.

Production now retains one idle, exactly sized tensor job output per device.
In three paired 65-frame profiles, median reset dispatch and wait fell from
2.557 to 1.905 ms, and readback fell from 1.184 to 0.366 ms. At the
maximum-zoom boundary those stages fell from 5.090 to 4.593 ms and 1.221 to
0.366 ms. The palette stage was essentially unchanged in both viewports.
Median profiled frame time fell from 9.019 to 7.507 ms at reset and from
11.599 to 10.171 ms at the boundary. These timings include instrumentation
and exclude SDL.

The complete-frame comparison on `ad2b3434` gave the following median of
three run medians and median of three p90 values at 1920 × 1536:

| Viewport | GPU median, ms | SIMD median, ms | GPU p90, ms | SIMD p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 5.224 | 2.719 | 5.996 | 3.208 |
| Maximum-zoom boundary | 8.521 | 10.447 | 16.185 | 11.797 |

Compiler work overlapped the first pair, whose GPU medians were 6.897 ms
at reset and 16.886 ms at the boundary. The other two GPU boundary medians
were 8.521 and 8.192 ms. The native fault, GPU and CPU-only gates passed.

### Reuse of one multiplication operand proof

Guarded replay uses the existing one-operand guard when only one operand
still needs checking. The SPIR-V regression checks this path and hardware
results cover subnormal inputs that must still trigger replay. Nine paired
dispatch trials on a separate 64-round affine recurrence matched all
2,949,120 result words in each pair. The median of run medians was 3.983 ms
before and 3.949 ms after, with individual differences in both directions.
This workload did not show a repeatable dispatch speedup.

### Exact multiplication by one

Multiplication by `1.0` or `-1.0` uses integer bits and does not enter the
denormal guard. The hardware regression covers signed zeros, infinities,
subnormals and signaling and quiet NaNs. It also verifies that a later
multiplication still replays when its operand needs exact subnormal handling.

Three paired M1 Pro trials mapped multiplication by `-1.0` over resident
inputs. After four warmups, each variant ran 129 times per trial. All
2,949,120 result words matched in every pair. Median dispatch time was
0.415 to 0.410 ms for normal inputs and 0.743 to 0.442 ms for subnormal inputs.

### Reset palette loop control

A scratch copy used an explicit unsigned counter in the same palette loop.
Three alternating pairs of 65-frame profiles reduced median palette time
from 5.155 to 4.558 ms. ARM64 assembly removed the iterator's per-element
stack stores and descending control path. This measures the potential of
counted-loop lowering for an unsigned range starting at zero. The renderer
still uses its original range loop.

The counted-range lowering converted eligible ordinary range loops to a
scalar counter.
Three alternating pairs of 65-frame profiles on the M1 Pro at 1920 × 1536
used identical source and retained storage. The median palette pass went
from 4.135 to 3.625 ms at reset and from 4.104 to 3.597 ms at the boundary.
The GPU frame phase total, including dispatch, readback and coloring but
excluding presentation, went from 6.621 to 5.732 ms and from 9.180 to
8.620 ms respectively. Both complete GPU frames matched the CPU pixel for
pixel with the storage-checking runtime.

### Exact addition and subtraction with zero

Adding or subtracting a literal zero uses the input word directly, with the
sign change and zero normalization required by the operation. The shader
still canonicalizes NaNs when their bits are observable. The device test
compares all six zero-sign and operand-position cases with CPU results,
including negative zero and both signs of the smallest subnormal.

On the M1 Pro, `0.0 - x` over 2,949,120 resident normal inputs took 0.373 ms
before and 0.380 ms after. On subnormal inputs, the medians were 0.458 and
0.368 ms. Each figure is the median of three runs of 129 timed submissions.
All result words matched in each pair.

### Palette bounds and descriptor probe

A temporary source copy acquired a `Slice` of the counts and a mutable
`View` of the pixels before entering the palette loop. The ARM64
loop no longer reloaded either descriptor or checked storage bounds on
each element. It retained the checked Float32 conversion and palette
lookup. Three alternating pairs of 65-frame reset profiles at 1920 × 1536
put median palette time at 1.896 ms with the view, down from 3.550 ms on
the same compiler. The profiled frame total fell from 5.597 to 3.786 ms.
The probe matched every reset pixel with the storage-checking runtime.
It isolates the benefit available to a compiler that can prove
loop-invariant storage bounds for the ordinary indexed loop.

The guarded counted loop at `60d152e1` realized that optimization with the
original renderer source. The ARM64 fast path advanced two pointers without
descriptor reloads or per-slot bounds checks. It retained the checked cast
and palette lookup. Failing the preflight executed the original loop.
The reset and maximum-zoom boundary frames matched every CPU pixel with the
storage-checking runtime.

Three alternating pairs of 65-frame profiles used the same M1 Pro,
1920 × 1536 viewports and retained storage. Presentation was excluded.

| Viewport | Palette before, ms | Palette after, ms | Frame before, ms | Frame after, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 3.554 | 1.888 | 5.582 | 3.736 |
| Maximum-zoom boundary | 3.572 | 1.913 | 8.490 | 6.864 |

A separate uninstrumented run measured offscreen RGBA generation at the
same size. Each mode was timed on its own. The GPU time includes readback
and coloring.

| Viewport | GPU, ms | SIMD, ms | GPU p90, ms | SIMD p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 3.836 | 2.226 | 4.001 | 2.448 |
| Maximum-zoom boundary | 6.779 | 8.564 | 6.937 | 9.303 |

### Replay facts for sums and comparisons

Once the replay flag has established that both operands are normal or zero,
a same-sign addition or opposite-sign subtraction uses native arithmetic.
Comparisons can use native arithmetic with any two normal-or-zero operands.
The hardware fixture checks both zero signs, infinity, NaN and a subtraction
whose normal inputs cancel to a nonzero subnormal. The latter still replays.

A separate 16-step recurrence on the M1 Pro used 2,949,120 resident input
pairs, the same retained pipeline and three paired runs of 129 submissions.
Median dispatch time fell from 1.516 to 1.287 ms and every output word
matched in all three runs. The guarded Mandelbrot shaders also matched every
CPU pixel at 1920 × 1536. Three paired 65-frame profiles put dispatch at
1.528 and 1.475 ms at reset, and 4.547 and 4.403 ms at the boundary. The
complete profiled frames were 3.752 and 3.813 ms at reset, and 6.794 and
6.804 ms at the boundary. This did not establish a complete-frame speedup.

### Checked lookup packet probe

An isolated host probe timed Float32 conversion and a fixed integer lookup
over 2,949,120 samples, including negative fractions that truncate to zero.
The middle of three 65-run medians was 1.939 ms for separate scalar checks,
1.931 ms for a combined scalar predicate, and 1.036 ms for four-lane checked
packets. All output words matched. The packet probe validates the full
packet before converting any lane and calls the scalar checks in source
order on failure.

### Checked lookup packet lowering

The packet lowering applied to eligible guarded slot loops. The test
verified both the scalar tail and original trap order when two lanes
failed in the same packet. The renderer reached the path from its
original source, and its 1920 × 1536 reset and maximum-zoom boundary frames
matched every CPU pixel using the storage-checking runtime.

Three alternating 65-frame profiles on the M1 Pro put reset palette time
at 1.982 ms before and 1.059 ms after, and the boundary at 1.983 and
1.048 ms. Dispatch time also varied between runs, so the isolated palette
figures are the direct comparison for this lowering.

Three separate uninstrumented reset pairs took 2.679, 2.647 and 2.571 ms on
GPU and 2.499, 2.239 and 2.415 ms on SIMD. The medians were 2.647 and 2.415
ms. The GPU figures include dispatch, readback and coloring. A single
offscreen boundary run took 5.550 ms on GPU and 11.658 ms on SIMD.

In a separate resident-buffer recurrence, the same GPU image ran twice
with alternating submission order across three trials of 129 frames.
Median time in the dispatch call, including host setup and queue submission,
was 0.037–0.038 ms. The wait after submission took 1.130–1.150 ms. Every
output word matched. Even eliminating the measured host setup would leave
most of the reset gap above.

### Exact integer counters in guarded replay

The guarded compiler image stores a proven exact Float32 counter as an
integer. Other uses reconstruct the original Float32 value. The proof
rejects negative-zero initializers, which can remain observable on an early
exit. The physical GPU fixture checks that boundary and a loop reaching
2²⁴, the highest consecutive integer representable in Float32.

Three alternating trials of 129 submissions on the M1 Pro compared the old
and new shaders for an independent bounded recurrence. Each trial compared
all 2,949,120 result words and found no mismatches. The median of trial
medians was 1.186 ms before and 1.184 ms after. Minimums were effectively
unchanged. The Retina frame comparisons matched every CPU pixel at reset
and at the maximum-zoom boundary.

Paired frame profiles reported 1.185 ms before and 1.182 ms after for
reset dispatch and completion. Boundary dispatch measured 4.103 ms in
both variants. The counter lowering simplifies the generated loop, with
no repeatable timing gain demonstrated by these trials.

Three uninstrumented reset pairs on the new compiler took 2.597, 2.590
and 2.555 ms on GPU and 2.282, 2.280 and 2.238 ms on SIMD. The 0.310 ms
difference between the medians excludes SDL presentation. The GPU
profiles put about 0.38 ms in readback and 1.02 ms in coloring.

An isolated host loop compared lookup packets of four, eight and sixteen
lanes. Every output matched. The median of three run medians was 1.044,
0.978 and 0.984 ms, respectively. The portable four-lane path is retained.

### Readback and host lookup locality

A diagnostic compared three ways of consuming a completed GPU buffer while
keeping the shader, dispatch, allocation lifetime and four-lane checked
lookup fixed. Every path invalidated the mapped range before reading it.
The first copied the entire range into retained CPU memory, the second
read directly from the scoped mapping, and the third copied and consumed
16 KiB at a time. The device exposed one host-visible memory type, which
was both coherent and cached.

Each of three trials per viewport rotated the three paths across 129 timed
frames after four warmups. All 2,949,120 lookup results matched in every
pair. Timings start after submission completion and exclude SDL. The table
reports the median of the three trial medians.

| Viewport | Full copy and lookup, ms | Mapped lookup, ms | Chunked copy and lookup, ms |
| --- | ---: | ---: | ---: |
| Reset | 1.314 | 1.026 | 1.247 |
| Maximum-zoom boundary | 1.338 | 1.038 | 1.257 |

The mapped path isolates a 0.288 ms saving at reset. A production lowering
would need to preserve the owned snapshot returned by `gpu.download`,
including behavior when the vector is modified or escapes its scope.
This diagnostic reads the mapping only while holding the runtime's buffer
access guard. No mapping escapes and the public API continues to return a
copy.

Three fresh paired boundary runs on the exact-counter compiler measured
5.488, 5.577 and 5.566 ms on GPU and 8.358, 8.649 and 8.768 ms on SIMD.
These are native 1920 × 1536 frame-generation timings with retained
coordinates and without SDL presentation. The medians were 5.566 and
8.649 ms. The medians of the p90 figures were 6.487 and 9.887 ms.

The exact-counter compiler passed `zig build test-gpu` and
`zig build test-cpu-only -Dgpu=false` inside the Nix shell.

### Replay checks in short counted loops

A compiler variant omitted the loop-header flag check when the exact integer
counter could advance at most 64 times and its increment dominated every
backedge. The wrapper still checked the flag before exposing the output. A
loop with a `continue` that bypasses the increment retained its header check.
Both Retina frames matched the CPU bit for bit. A physical GPU fixture also
verified the exact result of repeatedly scaling a subnormal.

Three alternating profile pairs reduced median dispatch and completion
from 1.177 to 1.142 ms at reset and from 4.070 to 4.017 ms at the boundary.
In a separate 16-step recurrence with retained device buffers, the median
of three paired runs moved from 1.177 to 1.218 ms on normal inputs and from
2.309 to 3.077 ms on subnormal inputs. Both variants returned identical
bits for all 2,949,120 outputs in each trial. Production keeps the header
check because it stops rejected candidates promptly.

### Single range comparison for nonnegative lookup packets

The host lowering uses one unsigned comparison for nonnegative Float32
lookup packets. At the first rejected packet it switches to the existing
ordered loop at the same index. Negative fractions and negative zero still
use the original conversion rules. An invalid ordered packet falls back to
the scalar loop, which reports the first failure in source order.

An isolated four-lane loop improved from 1.032 to 0.948 ms over 2,949,120
nonnegative lookups. With one negative fraction per three values, the
one-way fallback measured 1.037 ms against 1.033 ms for the ordered loop.
All result words matched. These are medians of three 65-frame trials.

Three alternating native Retina profiles put median reset coloring at
1.020 ms before and 0.927 ms after. Boundary coloring measured 1.029 and
1.024 ms, with individual pairs varying in both directions. Both complete
frames matched the CPU pixel for pixel with the storage-checking runtime.

Three uninstrumented reset pairs took 2.483, 2.494 and 2.492 ms on GPU and
2.291, 2.265 and 2.293 ms on SIMD. The 0.201 ms difference between the
medians excludes SDL presentation.

### Owned download allocation

A readback probe alternated zeroed, uninitialized and retained host
allocations while keeping the device shader, mapped buffer and checked
lookup fixed. All 2,949,120 output words matched in each trial. At reset,
the median of three 129-frame medians was 1.352 ms with zeroed allocation
and 1.235 ms with uninitialized allocation. At the boundary it was 1.391
and 1.283 ms. These timings include the host lookup and exclude dispatch.

The owned download now allocates and fills the host buffer in one runtime
operation. The native fault test checks that mutating the host snapshot
leaves the source unchanged, that the snapshot survives release of its
device, and that a failed invalidation produces an error. The checked
hardware tests preserve the exact byte representation and match every CPU
pixel on both Retina viewports.

Three alternating M1 Pro profiles put median reset readback at 0.387 ms
before and 0.274 ms after. Boundary readback fell from 0.382 to 0.273 ms.
Uninstrumented reset times were 2.377, 2.524 and 2.474 ms for GPU and
2.259, 2.271 and 2.709 ms for SIMD. These measurements exclude SDL.

### Native Metal reference and timing boundary

The standalone `mandelbrot-metal-control` renders seven fixed viewports
and checks all RGBA pixels against its scalar oracle. Three fresh
headless M1 Pro trials used 1920 × 1536, 64 rounds, eight warmups, 30
samples and 16 × 8 workgroups. Every viewport matched in each trial.
The median of the three medians was:

| Viewport | Metal device, ms | Metal complete RGBA, ms |
| --- | ---: | ---: |
| Reset | 0.289 | 0.550 |
| Maximum-zoom boundary | 1.508 | 1.803 |

Metal complete RGBA ends with the command buffer completed and the
shared RGBA allocation accessible to the CPU. Retained input axes and
palette lookup are part of the device path. The practical control uses
separate multiply and add rounding. Equivalent behavior for denormals
and observable NaN bits remains to be qualified independently.

The current production guarded FMA image was captured after MoltenVK
translated it to Metal. Its ordinary escape loop has Float32 working
state, an integer iteration bound and a flag check at the header. The
continuing path updates the flag at five arithmetic sites. The wrapper
can reexecute the full recurrence through individually guarded
arithmetic. The practical Metal control uses direct arithmetic over
axis values and writes the palette result in the same kernel. A source
comparison establishes these differences. Isolating their hardware
cost needs a strict control with matched inputs, outputs and dispatch.

### Paired Metal dispatch with the captured guarded recurrence

The scratch Metal control replaced its numerical helper with the captured
Linea guarded FMA recurrence and exact replay. Both controls used the
same axis buffers, device-side palette, host-visible RGBA output,
16 × 8 workgroups and Metal safe math mode. On the M1 Pro, three
alternating trials at 1920 × 1536 used eight warmups and 30 measured
submissions per viewport. All seven output images matched the scalar
oracle in every trial. These are medians of trial medians, in milliseconds.

| Viewport | Practical device | Captured device | Practical RGBA | Captured RGBA |
| --- | ---: | ---: | ---: | ---: |
| Reset | 0.318 | 0.630 | 0.596 | 0.938 |
| Boundary 4× | 0.315 | 0.540 | 0.533 | 0.762 |
| Boundary 16× | 0.589 | 0.891 | 0.816 | 1.128 |
| Boundary 100× | 0.853 | 2.004 | 1.086 | 2.288 |
| Boundary 2,400× | 1.508 | 3.565 | 1.781 | 3.896 |
| Interior 2,400× | 0.180 | 0.337 | 0.391 | 0.550 |
| Exterior 2,400× | 0.135 | 0.297 | 0.359 | 0.507 |

The boundary device time rises by 2.057 ms when the generated numerical
helper runs through the same direct Metal pipeline. This comparison
includes the generated recurrence's guards, control flow, legalization and
embedded replay together. It does not establish the minimum cost of
correct strict arithmetic. The transplanted helper retains Linea's
implementation and needs a separate raw-bit qualification under the Metal
control's compile options before serving as a strict reference.

### Replay flag and invariant guard cost

Three alternating native Metal trials changed only the captured helper's
replay flag representation or the placement of two additive guards. The
integer flag accumulates the same predicates without a short-circuit
update. The invariant variant checks the existing sufficient operand mask
once for each of two loop-invariant operands. It enters the original
recurrence if either proof fails and retains exact replay in both branches.

| Viewport | Captured device, ms | Integer flag, ms | Invariant guards, ms |
| --- | ---: | ---: | ---: |
| Reset | 1.048 | 1.004 | 1.312 |
| Boundary 100× | 2.004 | 1.905 | 1.497 |
| Boundary 2,400× | 3.565 | 3.385 | 2.641 |

A second alternating series tested delaying the specialization until
after four exact steps. It continued from the existing loop state. At the
maximum-zoom boundary, device medians were 3.565 ms for the capture,
2.641 ms for immediate specialization and 2.724 ms for delayed
specialization. At reset they were 1.239, 1.177 and 1.099 ms. Exterior
results varied substantially across the two series. Every RGBA frame
matched the scalar oracle in both series. The production compiler does
not yet apply either specialization.

Inspect the actual production SPIR-V for this analysis with:

```sh
linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma examples/mandelbrot
```

The same command accepts `software`, `guarded`, `preserve` and
`preserve-fma`. The regression compares the disassembly of each profile
with its corresponding validated image from `linea build --keep`.

### Native Retina presentation across seven viewports

The Linea presentation measurement used a scratch copy that selected Vulkan
and stepped through seven viewports. Each trial presented 66 frames per
viewport using the existing SDL upload, texture draw, HUD and present path.
The first six frames at each viewport were excluded. The measured interval
is the HUD's time between completed frames. Every recorded drawable was
1920 × 1536. A separate practical Metal control trial presented the same
viewports with VSync disabled, eight warmups and 30 measured frames. Its
total starts at command creation and ends after SDL presentation. The two
controls alternated across three trials. Every native Metal RGBA frame
checked by its oracle matched.

| Viewport | Linea cadence median, ms | Linea cadence p90, ms | Metal total median, ms |
| --- | ---: | ---: | ---: |
| Reset | 8.317 | 9.247 | 8.286 |
| Boundary 4× | 8.440 | 9.104 | 8.233 |
| Boundary 16× | 8.717 | 9.452 | 8.380 |
| Boundary 100× | 11.440 | 14.249 | 8.260 |
| Boundary 2,400× | 14.607 | 19.152 | 9.008 |
| Interior 2,400× | 8.256 | 9.027 | 8.384 |
| Exterior 2,400× | 8.387 | 8.925 | 8.286 |

Each entry is the median across trials of the named statistic. The Linea
window used its production render path with profiling enabled. The boundary
viewports share center (−0.743643887037151, 0.13182590420533) with spans
0.6, 0.15, 0.024 and 0.001. The two other 2,400× views have span 0.001 and
centers (0, 0) and (1, 1). The slowest Linea median corresponds to 68.5 FPS.
The 2,400× boundary p90 corresponds to 52.2 FPS, below the 60 FPS cadence
at that percentile.

### Production qualification of invariant additive operands

The guarded replay compiler now qualifies unchanged Float32 parameters
before entering an eligible counted helper. The qualified body uses native
sums and differences whose sufficient exponent predicates already hold.
The unqualified body and the exact replay path remain available. The
production specialization is an entry dispatch. The delayed version
measured above remains a scratch variant.

Three alternating Vulkan trials used the original and specialized shader
images with identical retained buffers and inputs. Each measured 129
submissions per image. The pairs matched all 2,949,120 raw output words.
These timings include submission and wait and exclude download, coloring
and SDL. Hardware conditions varied across runs, so both center and
minimum statistics are included.

| Workload | Before median, ms | After median, ms | Before minimum, ms | After minimum, ms |
| --- | ---: | ---: | ---: | ---: |
| Retina reset | 1.826 | 1.490 | 1.276 | 1.066 |
| Retina boundary 2,400× | 6.330 | 4.770 | 3.962 | 3.031 |
| Independent additive recurrence, ordinary inputs | 2.481 | 1.109 | 1.746 | 0.732 |
| Independent additive recurrence, subnormal inputs | 3.280 | 3.252 | 2.216 | 2.171 |

The shader regression checks both emitted paths and rejects qualification
of a loop-updated operand. The hardware fixture compares the raw results
of both recurrences with the CPU, including signed zero, cancellation to
subnormal values, infinities and NaNs. Both full Retina frames also matched
the CPU pixel for pixel with the storage-checking runtime.

### Raw-bit qualification of the captured Metal control

The native Metal capture was also run without palette conversion. A
shared input buffer carried 1,048,576 pairs of binary32 encodings. The
corpus included the Cartesian product of 27 special encodings, mixed
special and pseudorandom inputs, and pseudorandom pairs. The special
values covered both zeros, subnormals, neighboring normal values,
arithmetic guard thresholds, infinities and signaling and quiet NaNs.
The Metal invocation returned the original binary32 escape-count bits.
All words matched a separate strict CPU recurrence with the same
shortcuts and 64-round limit.

The check qualifies observable escape-count results of the captured
recurrence under the Metal control's safe math mode. The practical
throughput reference still uses its shorter native arithmetic path.
An independently optimized strict Metal implementation remains useful
for determining the achievable cost of the same guarantees.

### Presentation after invariant operand qualification

The full GPU and CPU-only gates passed for the invariant-addend revision.
The same seven-viewport scratch window then alternated three native
1920 × 1536 trials before and after compiler specialization. Each
viewport contributed 60 intervals after six warmups. The medians of the
trial statistics were:

| Viewport | Before median, ms | After median, ms | Before p90, ms | After p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 8.442 | 8.429 | 9.177 | 8.970 |
| Boundary 4× | 8.476 | 8.403 | 9.018 | 9.108 |
| Boundary 16× | 8.865 | 8.509 | 9.904 | 9.175 |
| Boundary 100× | 9.549 | 10.731 | 12.184 | 12.044 |
| Boundary 2,400× | 12.880 | 12.459 | 17.998 | 16.090 |
| Interior 2,400× | 4.397 | 8.187 | 5.042 | 9.037 |
| Exterior 2,400× | 5.600 | 8.399 | 7.222 | 8.883 |

The slowest post-change p90 corresponds to 62.2 FPS. SDL present
medians varied from 0.175 to 3.601 ms in the interior viewport while
dispatch medians were 0.635 and 0.700 ms. Exterior present medians
also rose while dispatch time fell. The presentation cadence includes
these host and compositor effects. The retained-buffer Vulkan trials
isolate the shader change independently.

### Production replay failure mask

Guarded replay now combines failed predicates with integer OR. Loop
headers and the publication check test for zero. This keeps the same
predicates and exact fallback while removing logical short-circuit
accumulation from generated shaders.

Three alternating Vulkan trials used the same retained buffers, with 129
submissions per image and exact equality across 2,949,120 raw output
words in each pair. Median submission-and-wait time moved from 1.585
to 1.508 ms at reset and from 5.159 to 5.035 ms at the maximum-zoom
boundary. The medians of the boundary minima were 3.058 and 3.029 ms,
so the effect was small. The independent recurrence moved from 1.615
to 1.560 ms on ordinary inputs and from 3.298 to 3.167 ms on subnormal
inputs. The shader and raw-bit regressions passed.

### Exact power-of-two division

For a binary32 divisor that is a signed power of two with a normal, exact
reciprocal, strict multiplication rounds the same real quotient. The
guarded shader uses the reciprocal's exponent to select native multiplication
or the exact path for values that may involve a subnormal. General division
keeps the correctly rounded software helper. SPIR-V inspection checks both
lowerings. The physical GPU oracle checks both zero signs, subnormal rounding
ties, the normal boundary, overflow, infinities and NaNs. A separate host
comparison matched 2,072,576 results across all eligible exponents and both
divisor signs.

On the M1 Pro, a 16-step recurrence repeatedly evaluated
`(value + right) / -2.0`. The same retained buffers and workgroups ran both
guarded FMA images in alternating order, 129 measured submissions per image
in each of three trials. Submission-and-wait medians went from 8.112 to
1.343 ms for normal inputs and from 7.277 to 1.303 ms for subnormal inputs.
All 2,949,120 output words matched in every pair. These timings exclude
readback. The Mandelbrot recurrence does not use division.

The full GPU qualification passed all 442 steps, including the new oracle.
The CPU-only qualification passed all 154 steps with GPU support disabled.

### Independent strict Metal recurrence and input layout

A scratch Metal control uses an independently written Float32 recurrence
and integer count. It checks the invariant coordinate operands once,
checks the orbit before squaring, and uses the square results to prove
that the following subtraction cannot require denormal support in the
native profile. It uses separate fused operations for separately rounded source
operations and calls the captured individually guarded implementation when
the proof fails. It shares the captured cardioid and bulb shortcut. It
matched all 1,048,576 raw escape-count results against the strict CPU
oracle used above, including exceptional input encodings.

Four controls alternated over three native 1920 × 1536 trials. Each uses
64 rounds, the same shortcut, resident buffers, a 16 × 8 workgroup, GPU
coloring, eight warmups and 30 measured submissions per viewport. Each
of the seven viewports matched the CPU pixel for pixel. Device times
are medians of trial medians, in milliseconds.

| Viewport | Practical Metal | Captured recurrence, axes | Independent strict recurrence, axes | Independent strict recurrence, grids |
| --- | ---: | ---: | ---: | ---: |
| Reset | 0.277 | 0.735 | 0.992 | 1.157 |
| Boundary 4× | 0.314 | 0.543 | 0.901 | 0.978 |
| Boundary 16× | 0.511 | 0.894 | 1.237 | 1.168 |
| Boundary 100× | 0.855 | 2.389 | 2.907 | 2.973 |
| Boundary 2,400× | 1.532 | 4.033 | 4.616 | 4.742 |
| Interior 2,400× | 0.265 | 0.440 | 0.259 | 0.519 |
| Exterior 2,400× | 0.136 | 0.297 | 0.704 | 0.750 |

At the deepest boundary, the simpler source with direct fallback checks
was slower than the captured recurrence on the same pipeline. This test
does not isolate instruction scheduling, register pressure or replay
frequency. Changing only resident inputs from full grids to axes reduced
the allocation from 22.5 MiB to 13.5 KiB while saving 0.126 ms of device
time on that viewport. The timing excludes coordinate upload and
presentation. This bounds neither the cost of a faster strict recurrence
nor the benefit of compact inputs when coordinates change each frame.

### Replay frequency, outlining, and a loop-wide numerical proof

The MoltenVK translation of the current guarded FMA shader uses the
integer failure mask and invariant-addend specialization. A diagnostic
recorded its mask beside each raw escape count. None of the 20,643,840
invocations across seven Retina viewports needed exact replay, and all
escape-count words matched the CPU. Exceptional values still require
the fallback. The inlined and outlined controls each matched 1,048,576
raw escape counts including those inputs.

Three alternating trials used the same compact input axes, 16 × 8
workgroups and resident RGBA output. Requesting that Metal outline
the exact body with `noinline` put maximum-zoom boundary device time
at 2.632 ms against 2.628 ms for the inline control. Also outlining
the generic speculative loop measured 2.665 ms. All seven RGBA frames
matched in each trial. These timings establish the effect of the source
attributes on the tested compilation path. They do not establish the
physical call layout or quantify register allocation.

A separate strict control qualifies finite coordinate magnitudes at
entry. Magnitudes at least 2⁻²⁶ imply that adding a coordinate to a
binary32 value produces zero or a magnitude of at least 2⁻⁵⁰. For
near cancellation, the smallest gap is the spacing immediately below
2⁻²⁶. Farther from cancellation, the result has a larger magnitude.
Thus the initialized and updated orbit components are zero or large
enough that their squares and product cannot underflow. Each nonzero
square is at least 2⁻¹⁰⁰, so subtracting the squares cannot require
subnormal support either. The independent control keeps separate
rounding, the original shortcut, and the guarded route when the
entry proof fails. The 1,048,576-word CPU oracle found no differences.

Three additional alternating trials held the dispatch and timing
boundary fixed. All seven viewports matched the CPU pixel for pixel.
Device medians of medians, in milliseconds:

| Viewport | Captured current shader | Entry-qualified recurrence |
| --- | ---: | ---: |
| Reset | 0.654 | 0.699 |
| Boundary 4× | 0.694 | 0.949 |
| Boundary 16× | 0.678 | 0.432 |
| Boundary 100× | 1.490 | 0.879 |
| Boundary 2,400× | 2.628 | 1.512 |
| Interior 2,400× | 0.325 | 0.360 |
| Exterior 2,400× | 0.252 | 0.189 |

At the deepest boundary, submission and wait fell from 2.894 to
1.778 ms. The deepest device time is close to the earlier practical
control's 1.532 ms, but the two medians came from separate trials.
The result motivates a compiler proof that establishes loop-carried
bounds from invariant additive operands and checks those bounds at
entry. The timings include no production compiler change.

### Production loop-bound qualification and matched completion times

The guarded compiler now proves a floor on each applicable loop slot by
checking every store. It uses the stronger entry predicate when the
bound removes at least two additional arithmetic guards from the loop.
The shader regression checks that the qualified recurrence sheds guards
and that an unproved seed still requires them. The physical GPU fixture
checks the stronger entry boundary, observable positive and negative
subnormal differences, signed zeros, infinities and NaNs.

Alternating Vulkan runs used retained resources, the same 64-thread
groups, and 129 measured submissions per image in each of three trials.
The medians of submission-to-completion medians were:

| Workload | Before, ms | After, ms |
| --- | ---: | ---: |
| Reset, ordinary recurrence | 0.861 | 0.725 |
| Boundary 100×, ordinary recurrence | 1.862 | 1.420 |
| Boundary 100×, periodicity variant | 3.778 | 3.392 |
| Boundary 2,400×, ordinary recurrence | 3.013 | 2.224 |

The paired readbacks matched all 2,949,120 raw words in every trial. The
original images for reset and the deepest boundary were byte-identical
from the replay-mask commit through the power-of-two division commit.

A separate strict Metal control used the entry proof, full row-major
coordinate grids, UInt32 words containing the raw escape results, and
the same linear 64-thread groups as Vulkan. Both timing boundaries ran
from host submission preparation through completion, before reading
the outputs. The native control matched the CPU raw counts on all
seven viewports. In three alternating trials the reset medians were
0.582 ms for Metal and 0.723 ms for Linea. The deepest boundary took
1.771 ms and 2.223 ms respectively. Linea took about 24% and 26% longer
on these matched recurrence tests. These figures cover dispatch and
completion. The common output has no palette or presentation work.

### Sustained completed-frame cadence with synchronization off and on

A scratch copy used the original rendering path and HUD in a 1920 × 1536
SDL window, recorded completed presentations to a fixed buffer, and
printed the buffer after all frames finished. It required exactly one
successful `SDL_RenderPresent` per newly computed frame and verified the
physical drawable. Per-frame profiling output was disabled. SDL confirmed
the requested synchronization setting and reported a 120 Hz display in
both modes. Each viewport contributed 60 timed frames after six warmups.
Rates divide those 60 completed presentations by their summed elapsed
intervals, then take the median of three alternating trial pairs.

| Viewport | Sync off before, FPS | Sync off after, FPS | Sync on before, FPS | Sync on after, FPS |
| --- | ---: | ---: | ---: | ---: |
| Reset | 120.04 | 120.02 | 119.86 | 120.04 |
| Boundary 4× | 119.84 | 119.98 | 119.87 | 120.11 |
| Boundary 16× | 119.41 | 120.01 | 119.73 | 119.93 |
| Boundary 100× | 115.84 | 115.87 | 115.46 | 116.88 |
| Boundary 2,400× | 119.64 | 117.58 | 119.72 | 117.39 |
| Interior 2,400× | 120.01 | 119.92 | 120.08 | 119.99 |
| Exterior 2,400× | 119.94 | 120.00 | 119.86 | 119.92 |

The deepest viewport's p90 interval rose from 9.037 to 9.286 ms with
synchronization off, and from 8.922 to 9.188 ms with it on. The same ordinary
recurrence was selected at both 100× and 2,400×, so a periodicity-path
switch cannot account for these window measurements. Another instrumented
run put deepest-view texture upload medians around 1.8–1.9 ms and color
conversion around 1 ms. With synchronization disabled, deepest-view
compute p90 rose from 4.291 to 5.210 ms in the window despite the
isolated improvement. With synchronization enabled, compute p90 fell
from 5.029 to 3.812 ms, while presentation p90 rose from 1.458 to
2.437 ms. Even the inexpensive interior viewport stayed
near the refresh cadence with synchronization disabled, where SDL
presentation accounted for about 4.7 ms. The measurements count successful
application submissions and include rendering, transfer, and presentation
time. Physical scanout was not independently measured. Sustained 120 FPS
across the tested viewports remains unmet.

A pacing control linked the same SDL version and used the same Metal
renderer, Retina drawable and 120 Hz display. It either drew a different
solid color directly every frame, or generated and uploaded a new full-size
RGBA buffer every frame. After 30 warmups, each trial counted 240 successful
presentation calls. Across three alternating trials the direct control
ran at medians of 119.01 presentations per second with synchronization
off and 119.01 with it on. The upload control ran at 119.97 and 119.98
respectively. These controls isolate pacing in this window stack even
without a fractal workload. They do not measure another display or window
configuration.

The revision passed all 444 steps of the full GPU gate and all 154 steps
of the CPU-only gate with GPU support disabled.

### GPU rendering and presentation overlap

The interactive GPU renderer now alternates the same two CPU framebuffers
used by the CPU renderer. A structured worker computes, reads back, and
colors one frame while the main thread uploads and presents the previous
completed frame. The worker is joined before its buffer can be presented
or reused. A mode mismatch or resize suppresses presentation of the
old buffer. If the worker cannot start, generation proceeds serially.
The first frame after a mode change or resize seeds the pipeline.

The checked hardware test compares the worker's entire result against the
scalar renderer while the presentation callback reads the previous buffer.
Separate serial and overlapping window runs wrote uncompressed RGBA
snapshots after warmup. All seven 1920 × 1536 frames matched byte for byte.
No snapshot writes were enabled during timing. A checked-runtime interactive
smoke run completed 85 HUD draws while switching between SIMD, GPU and CPU,
resizing, zooming, resetting the view, and exiting. Both the full GPU
gate (444 steps) and the GPU-disabled CPU gate (154 steps) passed.

Three alternating pairs used the production pipeline and the serial
baseline, the same compiler and runtime, a verified 120 Hz SDL drawable,
and 60 actual presentations after six warmups per viewport. Each rate
uses the elapsed time for successful presentations of newly computed
frames. The table shows medians of those rates.

| Viewport | Sync off serial, FPS | Sync off overlap, FPS | Sync on serial, FPS | Sync on overlap, FPS |
| --- | ---: | ---: | ---: | ---: |
| Reset | 119.77 | 119.94 | 120.01 | 120.12 |
| Boundary 4× | 119.95 | 119.87 | 120.04 | 119.87 |
| Boundary 16× | 120.06 | 120.07 | 119.97 | 120.01 |
| Boundary 100× | 118.91 | 120.04 | 118.60 | 119.92 |
| Boundary 2,400× | 117.18 | 119.96 | 116.17 | 119.87 |
| Interior 2,400× | 119.95 | 120.00 | 120.05 | 119.90 |
| Exterior 2,400× | 119.95 | 120.02 | 119.97 | 119.93 |

At maximum zoom the presentation-interval p90 improved from 9.218 to
8.553 ms with synchronization off and from 9.500 to 8.550 ms with it on.
In a separate 360-frame-per-viewport run, synchronization on sustained
119.99–120.04 FPS across all seven views. With synchronization off, six
views sustained 119.97–120.04 FPS and the deepest boundary averaged
117.24 FPS. Its longest presentation interval was 15.498 ms and two
intervals exceeded 10 ms. The deepest unsynchronized view still missed
the sustained cadence target.
The SDL pacing control above describes the ceiling of this configuration.

### Where the matched GPU completion gap remains

The entire current MoltenVK-translated Metal shader, including its
argument-buffer layout and entry point, was run directly through Metal.
The direct harness copied the recorded shader options and kept both
coordinate grids, raw escape-count output, 64-thread groups and
submission-to-completion timing. A separate strict Metal recurrence
used the same storage layout and measured work. The controls matched
all raw CPU escape counts across seven viewports. The same-production
Vulkan image returned identical words in each paired readback.

Three alternating trials used 129 measured dispatches per viewport.
The table reports the median of trial medians in milliseconds.

| Viewport | Independent strict Metal, device | Captured shader, Metal device | Strict Metal, completion | Captured shader, Metal completion | Linea Vulkan, completion |
| --- | ---: | ---: | ---: | ---: | ---: |
| Reset | 0.346 | 0.413 | 0.576 | 0.631 | 0.685 |
| Boundary 2,400× | 1.505 | 1.859 | 1.748 | 2.109 | 2.174 |

At the deepest boundary, about 0.36 ms of the 0.43 ms gap follows the
captured shader into the direct Metal dispatch. The remaining difference
includes API and runtime effects between the capture and Vulkan. At reset
the two contributions were both about 0.05 ms. These controls isolate the
shader's contribution for this recurrence. Equivalent results across other
kernels and the exact source of the shader-side difference remain open.

### Isolating the qualified-loop replay check

The current translated shader polls the replay mask at each header of
its qualified recurrence. That particular body calls only native
arithmetic and never changes the mask. One scratch variant checks the
mask once at function entry and keeps the generated loop. Another uses
the same entry check and a structured counted loop with the same
arithmetic operations. The remainder of the captured shader and the
direct Metal harness stayed identical. Both variants matched the CPU
on 1,048,576 raw escape counts across exceptional and ordinary Float32
encodings, and every Retina viewport matched exactly.

Three alternating trials used the same 64-thread groups and 129 measured
dispatches per viewport. Median device milliseconds were:

| Viewport | Captured shader | One replay check | Counted loop with one check |
| --- | ---: | ---: | ---: |
| Reset | 0.413 | 0.344 | 0.346 |
| Boundary 4× | 0.366 | 0.303 | 0.304 |
| Boundary 16× | 0.537 | 0.427 | 0.421 |
| Boundary 100× | 1.081 | 0.829 | 0.781 |
| Boundary 2,400× | 1.858 | 1.397 | 1.288 |
| Interior 2,400× | 0.165 | 0.167 | 0.165 |
| Exterior 2,400× | 0.223 | 0.210 | 0.205 |

Deepest-view completion time fell from 2.112 ms to 1.641 ms with one
check, and to 1.529 ms with the counted loop. These are scratch controls.
Production removal of repeated checks requires an effect proof that no
reachable operation or call in the qualified loop can change the mask.

### Entry polling in a qualified replay loop

The guarded compiler now checks the replay flag at dispatch when the
qualified body and its callees leave the flag unchanged. Generic loops
and qualified loops with an unproved operation keep polling at the
header. The exact wrapper still discards every flagged result. The
shader regression checks the poll location, continued polling for an
unproved seed and a mask-writing call, and entry through a verified
constant-returning callee. The hardware oracle exercises a failure
before entering the specialized function and requires recovery of the
original subnormal result.

Three alternating retained-buffer trials used 129 dispatches per
image, with all 2,949,120 raw words matching in every pair.

| Workload | Before, dispatch and wait (ms) | After, dispatch and wait (ms) |
| --- | ---: | ---: |
| Mandelbrot reset | 0.687 | 0.609 |
| Mandelbrot 100× boundary | 1.387 | 1.119 |
| Mandelbrot 2,400× boundary | 2.176 | 1.697 |
| Independent 64-step relaxation, normal inputs | 1.471 | 1.471 |
| Independent 64-step relaxation, subnormal inputs | 25.357 | 25.342 |

The relaxation kernel iterates two updates of the form
`state = ((state * state) * 0.125) + input` and returns their sum. It
emits the same entry-poll transformation. The subnormal-heavy workload
continues to exercise the expensive exact fallback. A separate CPU
oracle agreed on raw results for ordinary and exceptional inputs.

A separate matched comparison used identical full coordinate grids,
64-thread groups, and raw result buffers. Three alternating trials
measured submission through completion before readback.

| Viewport | Strict Metal (ms) | Linea Vulkan (ms) | Relative time |
| --- | ---: | ---: | ---: |
| Reset | 0.563 | 0.610 | 8.3% longer |
| Boundary 100× | 1.119 | 1.119 | Equal at reported precision |
| Boundary 2,400× | 1.750 | 1.697 | 3.0% shorter |

The native reference matched all seven CPU escape-count frames. A
separate window run with the checked runtime compared all seven
1920 × 1536 RGBA buffers against the serial renderer byte for byte.

The current double-buffered application was also run with both
compilers, verified synchronization off and on, and 360 presentations
per viewport after six warmups. Both compilers averaged about 120
newly computed, successfully presented frames per second across
all seven viewports on this 120 Hz window. With the optimization,
the lowest measured rates were 119.98 FPS with synchronization off
and 119.97 FPS with it on. At the deepest boundary the paired
sustained rates were 120.05 and 119.99 FPS with synchronization off,
and 120.00 and 119.99 FPS with it on. The deepest p90 interval rose
from 8.588 to 8.730 ms with synchronization off and from 8.578 to
8.745 ms with it on. This run shows compute headroom at the display
ceiling. It does not establish better presentation tails or
eliminate the previously observed unsynchronized dip.

The revision passed the full GPU gate (444 steps) and the GPU-disabled
CPU gate (154 steps).

### Exact bit scan in software Float32 normalization

The software arithmetic helper uses `FindUMsb` to find the high bit.
Subtracting that index from 31 preserves the previous leading-zero
count for every word, including 32 for zero. This is an integer
instruction in both the portable and guarded profiles. The serialized
shader regression checks each profile.

An unrelated 64-step relaxation used the same two resident inputs,
64-thread groups, raw output and submission-to-completion boundary on
Vulkan and strict Metal. Its normal workload alternated the sign of
one input. Its subnormal workload supplied subnormal words on both
inputs, so the tiny results remained directly observable. Independent
CPU arithmetic matched all 2,949,120 result words in each trial.

Three alternating trials used 33 timed dispatches per image for
relaxation. The Retina recurrence comparisons used 129 dispatches.
The table shows median completion times, in milliseconds.

| Workload | Before bit scan | Production bit scan | Strict Metal with bit scan |
| --- | ---: | ---: | ---: |
| Normal relaxation | 1.486 | 1.482 | 0.757 |
| Subnormal relaxation | 46.014 | 37.510 | 37.288 |
| Mandelbrot reset | 0.634 | 0.636 | — |
| Mandelbrot 2,400× boundary | 1.708 | 1.703 | — |

For normal relaxation the capture of the generated shader took
1.404 ms directly through Metal, with device time 1.162 ms. The
handwritten strict control took 0.512 ms of device time in the same
series. Most of the normal-workload gap follows the generated shader.
The strict Metal subnormal path uses the same individually guarded
arithmetic and an equivalent native bit scan, which keeps the
comparison after the optimization on the same numerical footing.

The normalized revision passed the full GPU gate (444 steps) and the
GPU-disabled CPU gate (154 steps). The 360-frame presentation run on this
revision measured 119.97–120.01 FPS with synchronization off and
119.99–120.01 FPS with it on across all seven views. The deepest view
measured 120.00 and 119.99 FPS respectively. These rates include
successful presentation of newly computed frames. The checked-runtime
RGBA snapshots matched the serial renderer byte for byte in all seven
viewports.

### Isolating the normal relaxation gap

Three direct Metal controls changed only the qualified body of the
captured shader. A conventional counted loop retained all arithmetic
helpers. A second kept the emitted loop and omitted its multiplication
sign repair. A third replaced that repair with an absolute value for
the products in this recurrence, which are squares or positive scales
of squared values. All raw outputs matched the CPU on the normal
workload in each of three alternating trials.

| Variant | Median device time (ms) | Median completion time (ms) |
| --- | ---: | ---: |
| Captured shader | 1.162 | 1.409 |
| Conventional counted loop | 1.162 | 1.406 |
| Multiplication sign repair omitted | 0.539 | 0.790 |
| Absolute value for nonnegative products | 0.539 | 0.789 |

The general-purpose sign repair accounts for most of the remaining
shader cost on this workload. These are direct Metal controls. The
production compiler still requires a sign-bit proof, including zero,
before choosing the simpler repair.

### Proven product signs in native Float32

The device compiler tracks a product's sign bit independently of operand
magnitude facts. Squaring proves a positive sign, including for negative
zero. Multiplying a value with a proven sign by a signed literal can keep
or flip that sign. Older native images set the known bit directly. The
strict explicit-FMA images use positive zero as the addend for a product
whose sign is proven positive. They round each written multiplication
once and keep the existing denormal guards and NaN canonicalization.

An absolute-value instruction after multiplication accelerated the normal
recurrence, but it also slowed the subnormal workload even when used only
in the magnitude-qualified replay arm. Running the translated shaders
directly on Metal reproduced the penalty. Substituting positive-zero FMA
in that arm preserved the normal improvement and brought subnormal
device time from 43.374 ms back to 37.055 ms. Changing the representation
of the normalization bit scan did not remove the absolute-value penalty.

The production comparison used three alternating trials with the same
64-thread workgroups and 2,949,120 elements. Times are the medians of
each trial's median from submission through GPU completion. All result
words matched the CPU oracle or the preceding production shader as
applicable.

| Workload | Before (ms) | After (ms) | Matched strict Metal (ms) |
| --- | ---: | ---: | ---: |
| Normal relaxation | 1.474 | 0.843 | 0.808 |
| Subnormal relaxation | 37.503 | 36.984 | 37.299 |
| Mandelbrot reset | 0.621 | 0.617 | — |
| Mandelbrot 2,400× boundary | 1.686 | 1.682 | — |

The normal Metal completion medians ranged from 0.754 to 0.928 ms.
The Vulkan specialization measured 0.842–0.846 ms. The throughput
comparison applies to this M1 Pro and workload. The preserving
explicit-FMA image was validated as SPIR-V. Hardware execution of that
profile still needs a device exposing the requisite denormal mode.

The same compiler sustained 119.90–120.02 newly computed presentations
per second with display synchronization off and 119.97–120.01 with it
on. This used 360 measured frames in each of seven native 1920 × 1536
viewports on the 120 Hz window. The maximum-zoom boundary measured
119.97 FPS and 120.00 FPS respectively. These are presentation
measurements, including generation, upload and presentation. They do not
measure the ceiling on a faster display.

All seven RGBA captures matched the serial renderer byte for byte with
the checked allocator. The six focused shader transcripts passed.
The GPU gate completed all 444 steps and the GPU-disabled CPU gate
completed all 154 steps.

### Zero-product signs in ordered matrix multiplication

The matrix accumulator starts at positive zero. Adding two binary32 values
under nearest-even can produce negative zero only when both are negative
zero. Cancellation produces positive zero, and a nonzero exact sum is at
least one subnormal unit. Replacing a product's negative zero with positive
zero therefore cannot change the ordered dot product. The native shaders
omit that sign repair and retain separately rounded operations, denormal
guards and canonical NaN storage.

The M1 Pro comparisons reused input and output buffers at both sizes.
Vulkan alternated the baseline and candidate per submission after four
warmups, with 129 measured submissions per image and three trials. The
direct Metal control computed one output per thread with the same ordered
operations and exact fallback, using 64 threads per workgroup. It took 57
samples per trial after eight warmups. The reported times are medians of
the three trial medians from submission through completion. The normal
inputs repeated the values 1/16 through 8/16 in row-major storage. The
mixed input replaced regularly spaced words with positive and negative
zero, the smallest subnormal and normal values of both signs, the
largest finite values, infinities, and quiet and signaling NaNs. Every
result word matched an independent, separately rounded CPU oracle in
each trial. The baseline and candidate images came from building
`runtime/tests/gpu_runtime/numerical_matmul.lin` with `-O3 --keep` and
selecting the emitted guarded explicit-FMA matrix image.

| Matrix input | Baseline Vulkan (ms) | Candidate Vulkan (ms) | Matched one-output Metal (ms) |
| --- | ---: | ---: | ---: |
| 256 × 256, normal | 0.570 | 0.538 | 0.459 |
| 256 × 256, mixed | 0.588 | 0.562 | 0.480 |
| 512 × 512, normal | 2.481 | 2.273 | 2.203 |
| 512 × 512, mixed | 2.388 | 2.319 | 2.262 |

At 512 × 512, rewriting the captured Metal loop as a conventional counted
loop left normal device time essentially unchanged at 2.164 ms versus
2.165 ms. Omitting product-sign repair alone reduced it to 1.937 ms.

A strict Metal control then computed four independent outputs per thread,
sharing loaded inputs and preserving the original order within each dot
product. The 512 × 512 normal case measured 1.724 ms through completion,
with trial p90s of 1.741–1.849 ms. Shared workgroup tiles measured
1.753 ms. In a mixed-input trial the respective completion times rose to
3.581 and 3.867 ms, versus 2.262 ms for the one-output control. All
262,144 outputs matched the CPU in each case. The one-output comparison
isolates lowering overhead. The four-output comparison still shows a
normal-input gap, with a workload-dependent tradeoff for exceptional data.

The emitted matrix regression and the hardware signed-zero case passed.
The GPU gate completed all 444 steps and the GPU-disabled CPU gate
completed all 154 steps.

### Device-side magnitude checks for tiled matrix multiplication

A matrix pair can enter an unguarded native loop when every finite nonzero
operand has magnitude at least (2^{-50}). Zeros, infinities and NaNs also
pass the classifier. A finite nonzero product has mathematical magnitude
at least (2^{-100}). Correct rounding keeps that lower bound, so every
finite rounded product is an integer multiple of (2^{-123}), the spacing
at (2^{-100}). The accumulator starts at zero. Its exact sum with another
such product is a multiple of the same unit and cannot be subnormal.
Rounding preserves the multiple because finer spacings represent the sum
exactly and coarser spacings are multiples of the unit. This gives the
whole ordered loop a denormal proof, including cancellation. Separate
rounding and canonical NaN storage still apply.

The Metal prototype read both resident matrices before their multiplication,
with one thread per pair of input words. A SIMD-group vote reduced failures
to one atomic update. The GPU wrote two indirect dispatch sizes, enabling
either the four-output register-tiled kernel or the original guarded
one-output kernel. Both dispatches were encoded in the same command buffer,
and only one could do work. There was no CPU inspection of the input
values or of the result of the scan. The comparable one-output control
used the same Metal safe math mode, ordered arithmetic and resident buffers.

Three trials alternated the two controls at each size, with eight warmups
and 57 measured submissions per trial. Each row gives the median of trial
medians and the median of trial p90s from submission to completion. The
classified timing includes flag initialization, the input scan, the
dispatch-size calculation and matrix multiplication. The matrices and
mixed input schedule matched the preceding matrix comparison.

| Matrix input | One-output median (ms) | Classified median (ms) | One-output p90 (ms) | Classified p90 (ms) |
| --- | ---: | ---: | ---: | ---: |
| 256 × 256, normal | 0.523 | 0.680 | 0.987 | 0.697 |
| 256 × 256, mixed | 0.551 | 0.506 | 0.717 | 1.048 |
| 512 × 512, normal | 2.202 | 1.074 | 2.244 | 1.112 |
| 512 × 512, mixed | 2.261 | 2.299 | 2.303 | 2.334 |
| 1024 × 1024, normal | 14.064 | 6.968 | 14.397 | 7.024 |
| 1024 × 1024, mixed | 14.622 | 14.687 | 14.658 | 14.726 |

The 256 × 256 results varied across trials and do not establish a
profitable crossover. The improvement was repeatable at 512 × 512 and
1024 × 1024. An alternative kept both paths in a single matrix shader
and gave each thread four outputs even on fallback. In the initial
512 × 512 trial it took 2.983 ms for mixed inputs. Indirect dispatch
retained the original work assignment for those inputs and took 2.298 ms
in the same trial.

A second prototype initialized both dispatch sizes and let the classifier
update them directly. This saves the dispatch-size kernel and removes
the need for a separate classification result. For 512 × 512 it measured
1.068 ms on normal inputs and 2.306 ms on mixed inputs. All variants
matched the CPU oracle word for word. Both indirect prototypes also
matched an ordered CPU accumulation on matrices constructed to cancel at
the admitted exponent boundary. A second cancellation case at (2^{-52})
selected the exact path. A qualified special-value case included zeros of
both signs, adjacent values at (2^{-50}), infinities and both kinds of NaN.

These are direct Metal controls. At this stage Linea used the guarded
one-output kernel. The Metal control covered square shapes and 64-thread
workgroups on the M1 Pro.

### Classified matrix multiplication through production Vulkan

The guarded explicit-FMA image carries the classifier, the tiled matrix
entry and the guarded matrix entry. In this historical comparison the
runtime selected the plan for all dimensions at least 512 and output
dimensions divisible by 16. The planner below replaces that threshold.

The classifier scans just the two logical input extents. It writes the
indirect arguments only when a workgroup finds a value below the magnitude
bound. Transfer-to-compute and compute-to-indirect barriers connect
argument initialization, classification and the selected dispatch on the
same queue submission. Active jobs retain their matrix buffers, private
argument buffer and all three pipelines until completion.

Three M1 Pro trials alternated the preceding Vulkan shader and the new
plan on the same resident matrices. Each used four warmups and 129
measured submissions per image. Measurements include creation of private
arguments, command recording, submission and fence completion. The
reported medians and p90s are the medians of the corresponding trial
statistics. Metal comparison times come from the classified controls above.

| Matrix input | Previous median (ms) | Classified median (ms) | Previous p90 (ms) | Classified p90 (ms) | Classified Metal median (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 512 × 512, normal | 2.273 | 1.209 | 2.290 | 1.248 | 1.074 |
| 512 × 512, mixed | 2.334 | 2.452 | 2.356 | 2.479 | 2.299 |
| 1024 × 1024, normal | 14.104 | 7.110 | 14.436 | 7.177 | 6.968 |
| 1024 × 1024, mixed | 14.677 | 14.923 | 14.713 | 14.977 | 14.687 |

Normal inputs benefited from tiling. Mixed inputs selected the exact
one-output dispatch and paid the input scan and the extra setup. A
dense-rejection input used adjacent values around 2^-52 to exercise
subnormal intermediate sums. Per-lane global atomics took 8.669 ms in
the initial implementation. Combining failures in each workgroup took
8.113 ms, compared with 7.874 ms in the corresponding baseline.
All benchmark outputs matched the preceding image and the ordered CPU
oracle. The authored device test also checks a 512 × 512 by 512 × 528
product with cancellation around the threshold, signs on alternating
rows and columns, and canonical NaNs.

### Scoped host access to Vulkan storage

A Vulkan mapping can keep its address after device loss while its
contents become poison. Vulkan also applies this rule to imported and
exported memory objects. The runtime exposes an owned host snapshot or
fills an exclusive caller-owned destination. A stable typed host view
requires a backend guarantee that preserves the observed bytes across
the view's lifetime. [Vulkan Lost Device](https://docs.vulkan.org/spec/latest/chapters/devsandqueues.html#devsandqueues-lost-device)

### Elementwise workgroup selection and dependent execution

Runtime fault tests drive the planner through all three legal widths,
then exercise selection on a device limited to 32 threads. The Vulkan
shader transcript checks each entry's local size and strict Float32
execution modes. On the M1 Pro, all three entries matched the CPU
oracle for 101,577 output words in linear and packed two-dimensional
dispatches.

The pending-map Vulkan test queues two ordinary numerical functions and
checks the final result. Native fault tests permit the dependent fence to
report success before a preceding failure, then check that waiting on the
dependent submission returns the earlier failure. The arena ownership
case refuses resetting storage while a pending dependent result still
observes it.

### Measured Vulkan matrix planning

The runtime separates device and shape legality from profitability. A
bounded timing record per device, concrete pipeline and shape compares
three samples on each recording, after one warmup per recording. This
policy applies across independently allocated inputs. Each sample is a
requested operation that includes command preparation through fence
completion. The host calibration scan and classifier outcome readback
qualify samples outside that interval. Overlap discards timing. The
runtime observes regular pipeline preparation and defers candidate
warmup until regular work covers the startup budget. It also compares
the estimated setup cost with the maximum savings across a full
calibration window at the measured regular speed. When the cost
exceeds that opportunity, regular requests update the estimate without
preparing the candidate. A fresh incumbent median reopens calibration
when it reaches the previously measured median for the alternative.

A separate cache retains classifier outcomes for exact input-generation
pairs. Rejected generations use regular execution. Host and device writes
and storage reuse invalidate the old evidence. The device classifier
checks the actual inputs on every tiled submission, including those
chosen through a learned shape recommendation. A stream of rejected
inputs spaces subsequent probes farther apart until an eligible sample
succeeds.

The earlier planner kept separate measurements for each resident input
pair. Three M1 Pro trials alternated forced regular and selected execution,
with eight planning calls and 31 measured calls per variant. Each output
matched the ordered CPU oracle bit for bit. Times are medians of the
trial medians through result completion, in milliseconds.

| Shape and input | Regular | Selected | Plan |
| --- | ---: | ---: | --- |
| 16 × 7 × 32, normal | 0.283 | 0.282 | Regular |
| 512 × 512 × 528, normal | 2.113 | 1.306 | Classified |
| 528 × 511 × 512, normal | 2.150 | 1.332 | Classified |
| 512 × 512 × 512, normal | 2.261 | 1.367 | Classified |
| 1024 × 1024 × 1024, normal | 14.461 | 7.434 | Classified |
| 1024 × 1024 × 1024, mixed | 29.444 | 29.626 | Regular |

All mixed inputs used regular after classification, and the unaligned
511 × 512 × 528 shape used regular by legality. There were 12,730,272
output-word comparisons per path across the three trials, with zero
differences.

The first shape-keyed planner was measured with new input allocations and
uploads for every operation. Three M1 Pro trials alternated forced regular
and production planning with compiler and guide builds idle. The regular pipeline and
worker were warmed once.
Cold wall time includes input allocation, upload, any host calibration
scan, submission, completion and input release. Output readback and
comparison took place after timing. Each run executed eight calibration
requests on eligible streams and measured 25 more requests per path.
The table reports medians across the three trials in milliseconds. The
two steady columns show median and p90 within each trial.

| Shape | First forced / planned | First eight forced / planned | Steady forced median / p90 | Steady planned median / p90 | Classified selections |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16 × 7 × 32 | 0.345 / 0.314 | 3.082 / 12.795 | 0.321 / 0.547 | 0.325 / 0.456 | 0 / 3 |
| 512 × 512 × 528 | 5.283 / 4.684 | 34.079 / 35.576 | 3.082 / 3.765 | 2.184 / 2.852 | 2 / 3 |
| 512 × 512 × 512 | 2.809 / 3.246 | 25.702 / 30.862 | 4.179 / 6.768 | 2.875 / 4.568 | 3 / 3 |
| 1024 × 1024 × 1024 | 19.140 / 21.370 | 150.733 / 139.628 | 18.869 / 21.699 | 10.335 / 11.948 | 3 / 3 |

The internal regular and classified sample medians for the small shape
were 0.266 and 0.401 ms. For the 1024 cube they were 16.440 and
8.209 ms. The small shape gained no steady throughput from calibration
and incurred more wall time during its first eight calls, which include
candidate pipeline preparation. The rectangular shape chose regular in one trial.

A separate 512-cube stream started with 24 new pairs containing a
subnormal, then switched to new eligible pairs. Planning converged on
classified execution ten requests after the switch in all three trials.
The first 34 calls totaled 124.846 ms forced regular and 120.947 ms
with planning. The ten calls after the switch totaled 38.395 and
41.383 ms, respectively. Steady medians were 3.278 and 2.783 ms,
with p90s of 4.880 and 5.498 ms. The forced and planned outputs
across all cold trials made 405,949,440 word comparisons against the
CPU result with zero mismatches. The generated hardware matrix fixture
also passed with the current runtime.

Three further M1 Pro trials measured the startup screen with fresh inputs
at commit `0c82fbc1`. The regular image and worker were warmed once per
shape, and the forced and planned requests alternated. Wall time includes
input allocation, uploads, the calibration scan, dispatch, settlement
and input release. Result comparison ran after timing. Entries are
milliseconds and steady results are median / p90.

| Shape | First forced / planned | First eight forced / planned | Steady forced | Steady planned | Calibrated request |
| --- | ---: | ---: | ---: | ---: | ---: |
| 16 × 7 × 32 | 0.337 / 0.337 | 2.643 / 2.484 | 0.277 / 0.307 | 0.286 / 0.306 | — |
| 512 × 512 × 528 | 2.472 / 2.656 | 19.081 / 24.344 | 2.354 / 2.397 | 1.469 / 1.566 | 9 |
| 528 × 511 × 512 | 2.424 / 2.633 | 19.235 / 22.135 | 2.379 / 2.409 | 1.445 / 1.476 | 8–9 |
| 512 × 512 × 512 | 2.492 / 2.696 | 19.727 / 21.964 | 2.449 / 2.480 | 1.397 / 1.439 | 8 |
| 1024 × 1024 × 1024 | 14.936 / 16.391 | 120.125 / 102.915 | 14.983 / 15.238 | 7.958 / 8.156 | 8 |

For the smallest shape, all three runs used regular execution for all 128
requests. A preceding diagnostic with startup budgeting alone prepared
the candidate for that shape at request 24 and spent 85.597 ms compiling
its two extra pipelines on that cold run. The later screen deferred
that work entirely. In the irregular 512 × 512 × 528 case the full
nine-call calibration window totaled 21.424 ms forced and 25.807 ms
planned. The 528 × 511 × 512 case measured 19.259 and 22.135 ms over
its calibration window.

The mixed stream switched from 24 subnormal-containing pairs to
eligible pairs and selected tiling 10–11 requests later. Its steady
median went from 2.460 to 1.411 ms. Every paired output matched the
CPU oracle across 462,454,784 comparisons. Minor changes in incumbent
timing reopened calibration in the screened series. A subsequent
deterministic regression checks that the plan now persists through
such variation and refreshes when the incumbent loses its measured
time advantage.

The runtime's local fault suite passed 388 cases, with 177 in the focused
reuse and concurrency suite. These cover a worker accepting its next job
while the prior completion still holds a submission reference, last-device
release, rejected submissions, recording eviction, and resetting an arena
while another submission holds storage. The transfer fault cases cover
device loss while invalidating or flushing host memory as a separate fence
reports successful completion. Linux sanitizer CI runs the focused suite.
On macOS 27.0 both Apple and Nix Clang ThreadSanitizer binaries exited
139 before a standalone pthread smoke test entered application code.

The GPU runtime at signed commit `64b708ac` passed five reuse-stress runs
and the full fault suite under ThreadSanitizer and UndefinedBehaviorSanitizer
on AArch64 Ubuntu 24.04 with kernel `6.8.0-134-generic`. The five stress runs
passed 177 cases each, for 885 total. The full suite passed 388 cases,
including same-carrier CPU progress. Neither suite reported a sanitizer
failure.

The preceding offline Nix shell probe exceeded 25 seconds while building
uncached dependencies. This rerun used the same direct build with cached
Zig 0.16.0 for runtime objects, Clang 21.1.8 for the harness and link,
pinned Vulkan headers, and the repository's thread, undefined, integer,
implicit-conversion, local-bounds and nullability sanitizer flags with
`LINEA_SANITIZED=1`. The run verified both sanitizer runtimes in the binary
and enabled halt on error for each. It invoked the same test binary and
arguments as `test-gpu-reuse` and `test-gpu-runtime`.

The same runtime revision passed the 885 reuse cases, 388 fault cases
and native math reference tests under AddressSanitizer and
UndefinedBehaviorSanitizer on the same Linux kernel. The binaries used
the pinned toolchain and enabled leak detection and halt-on-error.
They reported no sanitizer failures. On macOS 27.0, samples of the
Nix AddressSanitizer binaries showed a spin lock in sanitizer
initialization before application code.

With the earlier threshold-based runtime, the native 1920 × 1536 Mandelbrot window
presented 119.85–120.02 newly computed frames per second with display
synchronization off and 119.98–120.04 with it on. Each rate covers 360
measured frames in one of seven viewports. The maximum-zoom boundary
measured 120.00 and 120.01 FPS respectively. These runs exercised a
120 Hz display and include presentation.

All seven checked Retina captures matched the serial renderer byte for
byte. The focused shader transcripts passed, as did the GPU gate
(444 steps) and GPU-disabled CPU-only gate (154 steps). The GPU gate
included 195 fault and lifetime cases, including the two indirect
dispatch outcomes and failed classifier resource construction.

### Load prefetch in ordered reductions

The 64 logical lanes still fold the same strided sequence and combine in
the same widths 32 through 1. The native kernel loads four consecutive
words of a lane before applying the callback four times in that order.
The scalar tail handles counts where the last packet is partial. The
length of the input prefix also determines presence in the halving tree,
so the shader no longer needs a shared array of flags. The right subtree
at width w has minimum source index i+w for lane i. When it is present,
the left subtree is present as well. The initial value still participates
exactly once at the end, and empty inputs return its original bits.

The M1 Pro capture showed that putting four scalar loads ahead of their
callbacks in SPIR-V alone was insufficient. The Metal translation
forwarded them into nested calls, and the million-input Vulkan median
remained about 5.34 ms. Keeping the four words in a private four-component
register value forced the translated Metal shader to read the packet
before the dependent arithmetic. A handwritten Metal loop with the same
ordered callback and exact arithmetic helpers reproduced the benefit.

The weighted benchmark used the callback `left * 0.5 + right`. Normal
inputs were dyadic values between -15/16 and 15/16. The mixed run
inserted zeros, subnormals, infinities and NaNs among the same values.
There were three trials with five warmups and 33 measured submissions
per image, alternating the Vulkan images on resident input and output.
Metal used the same sample count and completion boundary. Timings below
are medians of trial medians or, for tails, medians of trial p90s.

| Weighted reduction | Previous Vulkan median (ms) | Prefetched Vulkan median (ms) | Previous Vulkan p90 (ms) | Prefetched Vulkan p90 (ms) | Strict prefetched Metal median (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 73 normal words | 0.277 | 0.278 | 0.307 | 0.302 | — |
| 65,539 normal words | 0.595 | 0.472 | 0.646 | 0.492 | 0.394 |
| 65,539 mixed words | 0.601 | 0.472 | 0.651 | 0.518 | 0.392 |
| 1,048,576 normal words | 5.378 | 3.101 | 5.458 | 3.164 | 3.000 |
| 1,048,576 mixed words | 5.386 | 3.098 | 5.460 | 3.129 | 2.994 |

Changing the callback to plain addition gave 5.399 → 2.714 ms on
1,048,576 normal words and 5.219 → 2.502 ms on mixed words. The
CPU oracle folded every lane and the tree independently using separately
rounded operations. Every measured result matched its raw word. The
authored hardware regression also exercises the first complete packet,
partial packets, empty input with a raw initial NaN, and subnormal values.

The GPU gate passed all 444 steps and the GPU-disabled CPU gate passed
all 154 steps. At native 1920 × 1536, the 120 Hz Mandelbrot window
presented 119.99–120.03 newly computed FPS with synchronization off and
119.96–120.03 with it on across seven viewports, measured over 360 frames
per view. All seven checked captures matched the serial renderer byte
for byte.

### Reusing completed Vulkan submissions

For a weighted reduction with 73 resident input words on the M1 Pro,
an instrumented build spent about 225 µs inside the Vulkan fence wait.
That interval includes driver scheduling and device execution. A
separate strict Metal run reported about 25 µs of device execution for
the same reduction. The Vulkan trace also measured about 9 µs starting a
completion thread, 7 µs setting up descriptors and recording commands,
and 8 µs retiring the submission. The trace was gathered separately
from the comparison timings.

Four scratch variants used the same packed reduction image, input words
and resident output storage. Four rotated trials per input size each
used 20 warmups and 129 samples per image. The table shows medians of
the trial medians from submission through wait and release.

| Normal input words | Fresh resources (ms) | Reused recording (ms) | Reused waiter (ms) | Both reused (ms) |
| --- | ---: | ---: | ---: | ---: |
| 73 | 0.289 | 0.297 | 0.274 | 0.252 |
| 65,539 | 0.488 | 0.468 | 0.464 | 0.449 |
| 1,048,576 | 3.089 | 3.069 | 3.066 | 3.053 |

The runtime retains at most one completed single-set recording and one
idle waiter per device. It resets the fence and records fresh commands
with all descriptors rewritten on reuse. Concurrent submissions retain
independent waiters and exclusive recordings. The fault test holds one
fence pending while another finishes, checks that its arena can reset
independently, and injects a fence-reset failure before retrying.

The production comparison linked the old and new installed runtime
archives and rotated their order with the strict Metal prefetch control
described above. Vulkan used the same guarded-FMA image in both builds.
Each normal-input comparison used four trials with 20 warmups and 129
samples per image. The single mixed-input run used the same warmup and
sample counts. All checked output words matched the ordered CPU oracle.

| Weighted reduction | Previous Vulkan median (ms) | Reuse Vulkan median (ms) | Previous p90 (ms) | Reuse p90 (ms) | Strict Metal median (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| 73 normal words | 0.284 | 0.269 | 0.314 | 0.299 | 0.229 |
| 65,539 normal words | 0.486 | 0.447 | 0.504 | 0.459 | 0.397 |
| 65,539 mixed words | 0.489 | 0.450 | 0.508 | 0.462 | 0.407 |
| 1,048,576 normal words | 3.091 | 3.051 | 3.113 | 3.112 | 3.003 |

The measured Vulkan completion overhead versus strict Metal was 17%
for 73 words, 13% for 65,539 normal words, and 2% for 1,048,576
normal words. At 73 words the individual Vulkan reuse medians ranged
from 0.248 to 0.311 ms. Metal's ranged from 0.227 to 0.256 ms.
The measured comparison therefore includes run-to-run variation in
device and host wakeup time.

With reuse enabled, the native 1920 × 1536 window presented
119.95–120.02 newly computed FPS with synchronization off and
119.97–120.04 with it on on the 120 Hz display. Each of the seven
viewports contributed 360 measured frames. The maximum-zoom boundary
measured 119.99 and 120.01 FPS respectively, with p90 intervals of
8.820 and 8.801 ms. All seven checked RGBA captures matched the serial
renderer byte for byte. The full GPU gate passed 444 steps and the
GPU-disabled CPU gate passed 154 steps. The runtime fault suite passed
197 cases, including the warmed paths through independent arena
completion, reuse failure, and command-pool teardown.

### General Float32 division against strict Metal

The Vulkan image used the production `linea_f32_div` helper, with 26
restoring steps after the leading quotient bit. The strict Metal control
used the same integer quotient algorithm, including sticky remainder,
ties-to-even rounding, subnormal results, signed zeros, infinities and
canonical NaNs. Both read interleaved operand pairs and produced resident
raw result words in 64-thread groups. Each control matched the separately
rounded CPU oracle at all sampled indices.

A single process held the Vulkan and Metal devices, pipelines and
buffers alive. After 20 warmups per path it measured 140 submissions
per path in alternating groups of four, changing the leading path on
each group. The timed region starts before command preparation and ends
at completion, with Vulkan submission release included. Transfers for
validation are outside the timing. Table entries are medians of the
corresponding statistics from three trials on the M1 Pro.

| Input pairs | Vulkan median (ms) | Metal median (ms) | Vulkan p90 (ms) | Metal p90 (ms) |
| --- | ---: | ---: | ---: | ---: |
| 65,539 normal | 0.300 | 0.264 | 0.334 | 0.289 |
| 65,539 mixed | 0.273 | 0.253 | 0.305 | 0.271 |
| 1,048,576 normal | 0.378 | 0.342 | 0.397 | 0.358 |
| 1,048,576 mixed | 0.376 | 0.342 | 0.397 | 0.356 |

Operands came from xorshift32, initialized to `0x8d31e73f`, with
successive shifts 13 left, 17 right and 5 left. The normal run kept
the sign and fraction and set the biased exponent to 127. The mixed
run kept the full random word and substituted edge cases at indices
divisible by 17 for the first operand and by 11 for the second. The
case order was positive and negative zero, least positive and negative
subnormal, greatest subnormal, least normal, positive and negative
infinity, `0x7f812345`, `0xffc54321`, `0x4b800000`, and `0xcb800000`.
Each operand cycles independently through that list.

Direct Metal `precise::divide`, with computed NaNs canonicalized, took
0.309 ms on the million normal pairs with zero mismatches in a separate
diagnostic. On the million mixed pairs it took 0.314 ms and differed
from the CPU oracle at 62,507 indices. Differences included flushed
subnormal inputs and results. Safe math and precise functions were
enabled in both Metal controls.

A second Metal diagnostic used hardware division only for a guess.
It normalized operands, then checked the guess against the adjoining
ties-to-even rounding boundaries with fused residuals. It fell back to
integer division if it could not accept the result. The million-pair
device medians with that diagnostic were about 0.113 ms for normal
inputs and 0.114 ms for mixed inputs, versus 0.115 ms with the strict
integer control. There were no mismatches in these samples. This is a
timing and differential-correctness result for the diagnostic.

Paired Vulkan experiments also tried non-restoring division, two-bit
digits, and a short restoring reciprocal estimate with exact
correction. The best improvements after device warmup were roughly 2%
on the million-pair map. A separate reciprocal prototype seeded by a
full-width unsigned divide produced a mixed-input mismatch. Production
continues to use the existing restoring quotient.

### Float32 observation in composed device functions

A whole device image now follows representation demand through named
calls. A comparison-only consumer leaves its Float32 argument's raw
bits unobserved, even across a local slot and a Boolean helper return.
A bitcast, an observable result or a division that uses the sign of
zero applies the corresponding demand through the same call edges.
A helper used by both an observer and a comparison emits one body
with the stronger demand. The emitter still lowers each operation
with its own rounding.

The production shader regression checks those three call patterns.
The checked hardware program compares all four device functions with
their ordinary CPU definitions on signed zeros, subnormals, infinities,
signalling NaNs and operands that distinguish separately rounded
multiplication and subtraction from contraction.

A separate composed numerical workload counted samples above a
threshold while evolving a Float32 signal over 32 steps. Each step
compared the result of a named multiplication helper with 0.75 and
updated the signal using `value * 0.875 + 0.0625`. Both images used the
same resident input and output buffers and the same runtime archive.
The Vulkan harness alternated images within the same process over
146 measured dispatches per image and repeated the comparison three
times. Transfers and the independent CPU result check were outside
the timing. The normal and mixed generators use the same seed and
distribution as the division workload above. All checked words matched.

| Input pairs | Previous Vulkan median (ms) | After analysis median (ms) | Previous p90 (ms) | After analysis p90 (ms) |
| --- | ---: | ---: | ---: | ---: |
| 65,539 normal | 0.328 | 0.318 | 0.380 | 0.368 |
| 65,539 mixed | 0.460 | 0.441 | 0.478 | 0.458 |
| 1,048,576 normal | 0.770 | 0.655 | 0.787 | 0.676 |
| 1,048,576 mixed | 3.004 | 2.730 | 3.055 | 2.783 |

In a same-process Metal comparison, both paths used resident buffers
and 64-thread workgroups. Three trials measured 140 submissions per
path after 20 warmups, alternating in groups of four. The strict
mixed-input control used per-operation magnitude guards and the
integer Float32 fallback. The normal-input control used ordinary
separately rounded arithmetic. On that tested domain the signal
begins on a 2^-23 grid, refining at most three bits per update, and
the gain has magnitude at least one. Subnormal differences cannot
arise in the 32 iterations. Both controls matched the same CPU oracle.

| Input pairs | Linea Vulkan median (ms) | Strict Metal median (ms) | Linea Vulkan p90 (ms) | Strict Metal p90 (ms) |
| --- | ---: | ---: | ---: | ---: |
| 65,539 normal | 0.284 | 0.231 | 0.351 | 0.283 |
| 65,539 mixed | 0.415 | 0.370 | 0.465 | 0.412 |
| 1,048,576 normal | 0.624 | 0.304 | 0.703 | 0.359 |
| 1,048,576 mixed | 2.780 | 2.577 | 2.974 | 2.956 |

Using the guarded Metal control on the normal inputs increased its
device median from 0.091 to 0.430 ms. Using a Float32 counter instead
of an integer counter gave 0.084 ms without guards and 0.431 ms
with them. All four controls agreed with the CPU. The guarded Metal
completion medians were 0.650–0.663 ms, close to Linea's 0.638–0.641 ms
in those trials. The remaining normal-input gap is therefore dominated
by checking general Float32 inputs in the loop. The GPU image used
in those trials did not specialize the loop to this input domain.

The focused composition and NaN-observation transcripts passed. The
full GPU gate passed 446 steps and the GPU-disabled CPU gate passed
154. All seven Retina framebuffer captures matched the serial
renderer byte for byte.

At 1920 × 1536 the window presented 119.30–120.02 newly computed FPS
with synchronization off and 119.83–120.00 with it on over seven
viewports. The maximum-zoom boundary measured 119.30 and 119.92 FPS,
respectively. In a back-to-back unsynchronized rerun, the preceding
binary ranged from 119.26 to 120.00 FPS and the updated binary ranged
from 117.93 to 119.88 FPS. The two binaries' Mach-O sections,
including machine code, embedded shaders and data, were byte-identical.
The runtime archives also had identical hashes. The measured cadence
variation occurred with identical renderer instructions and shaders.

### Entry range proof for counted device loops

The compiler can prove that qualifying inputs stay on a Float32 lattice
coarse enough to exclude subnormal operands and results throughout a
bounded loop. One check per input selects a native body that retains
separate rounding and the required NaN and signed-zero behavior. Other
inputs use the existing guarded and exact replay bodies. The proof
requires the counter update to dominate every backedge.

The same composed threshold workload, inputs and timing boundaries
were used for three paired Vulkan trials and three matched strict
Metal trials. The Vulkan pairs held the buffers and runtime fixed and
alternated shader images. The table reports medians across trials.
Every measured image matched the CPU oracle at every index.

| Input pairs | Prior Vulkan median (ms) | Qualified Vulkan median (ms) | Qualified Vulkan in Metal comparison (ms) | Strict Metal median (ms) |
| --- | ---: | ---: | ---: | ---: |
| 65,539 normal | 0.308 | 0.276 | 0.273 | 0.240 |
| 65,539 mixed | 0.459 | 0.453 | 0.426 | 0.373 |
| 1,048,576 normal | 0.673 | 0.420 | 0.397 | 0.319 |
| 1,048,576 mixed | 2.758 | 2.839 | 2.932 | 2.671 |

For one million normal pairs, the qualified shader cut median
completion time by 38%, with a p90 of 0.751 ms vs. 1.197 ms in
the paired trials. The million-pair mixed case paid about 3% more
at the median and p90. In the strict Metal comparison, Linea's
median overhead was 24% for the million normal pairs and 10% for
the million mixed pairs. The threshold shader grew from 15,628 to
17,660 bytes. The Mandelbrot window's machine code and embedded
shader data were byte-identical before and after the change.

The old and new Retina presentation harness executables and their
runtime archives were byte-identical. Two trials per build and
synchronization setting ran in old–new–new–old order on the 120 Hz
panel. For each viewport, 360 successful presentations of newly
computed frames were timed after six warmups. Profiling was off.

| SDL synchronization | Old range (FPS) | New range (FPS) | Old maximum-zoom boundary (FPS) | New maximum-zoom boundary (FPS) |
| --- | ---: | ---: | ---: | ---: |
| Off | 112.08–120.02 | 118.89–120.03 | 120.00–120.01 | 119.96–120.00 |
| On | 117.51–120.03 | 113.31–120.03 | 117.58–120.03 | 119.27–119.34 |

The lowest unsynchronized trial came from the old executable at an
intermediate zoom. The same executable reached 120.02 FPS at that
viewport in its other trial. Its lower result included eight
presentation intervals above 16.67 ms, with a longest interval of
49.9 ms. These trials show that presentation stalls can change the
reported cadence with identical executable code.

All seven 1920 × 1536 framebuffer captures matched the serial
reference byte for byte. The focused shader transcript passed, as
did the full GPU gate (448 steps) and GPU-disabled CPU gate (154
steps).

### Early signed zero in exact GPU multiplication

The exact product can skip significand normalization and multiplication
when the effective biased exponents sum to at most 102. The exponent
for a zero or subnormal is treated as 1 for this bound. Each operand is
strictly below 2^(effective exponent − 126), so the product magnitude
is below 2^−150 and rounds to zero. The result uses the XOR of the operand
sign bits. Encodings of NaNs and infinities lie outside the bound.

The same M1 Pro Vulkan process alternated prior and candidate shader
images, with resident buffers, 64-thread groups, four warmups and
33 measured dispatches per image. Each dispatch ran the 64-step
relaxation on 2,949,120 pairs. At index `i` the subnormal case uses
magnitude bits `i + 1` and `1`, with the first operand's sign
alternating. The normal case uses the same sign pattern and magnitude
1.0 for both operands. Both images matched the CPU oracle at every
index. The table shows medians of three trial medians from submission
through completion.

| Workload | Prior (ms) | Early signed zero (ms) |
| --- | ---: | ---: |
| Normal inputs, guarded-FMA | 0.831 | 0.825 |
| Subnormal inputs, guarded-FMA | 36.952 | 21.395 |

Another three paired guarded-FMA trials recorded the upper tail.
Subnormal p90 fell from 36.982 to 21.423 ms. Normal p90 measured
0.853 and 0.856 ms. The paired portable shader trials had the
following medians across trials, with zero word mismatches.

| Portable inputs | Prior median (ms) | Early zero median (ms) | Prior p90 (ms) | Early zero p90 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Normal | 54.636 | 55.062 | 54.687 | 55.111 |
| Subnormal | 42.807 | 27.075 | 42.847 | 27.126 |

A mixed input alternated normal and subnormal pairs within every
workgroup, alternating the first operand's sign independently.
Its guarded-FMA median fell from 37.633 to 22.235 ms, with p90
falling from 37.684 to 22.287 ms. Its portable median increased
from 54.625 to 55.088 ms, with p90 increasing from 54.683 to
55.153 ms. All compared words matched.

An alternative replaced the four partial significand products with
one `OpUMulExtended` while preserving all 48 bits. It also matched
every oracle word, but increased the subnormal completion median from
36.952 to 40.022 ms in its paired trials, about 8%. The generated
binary was smaller and took longer to run on the measured GPU. The
exact path retains the partial products for cases that need them.

The Metal sources translated by MoltenVK were captured and compiled
directly with the recorded math mode, precision and language version.
They retained the argument buffers and launch geometry. Three
alternating direct Metal trials matched the CPU oracle and measured
36.527 to 20.968 ms on device, and 36.900 to 21.335 ms from host
submission preparation through completion. Most of the improvement
therefore follows the shader to direct Metal. The optimized Vulkan
and direct Metal completion medians were 21.395 and 21.335 ms.

The unprofiled 1920 × 1536 window presented 119.958–120.006 newly
computed FPS across the seven viewports with SDL synchronization off
and 119.965–120.012 FPS with it on. Each viewport contributed 360
successful presentations after six warmups on the 120 Hz panel.
At maximum zoom the boundary measured 119.958 and 119.982 FPS, with
presentation interval p90 values of 9.211 and 9.131 ms, respectively.

All seven RGBA captures matched the serial renderer byte for byte.
The focused shader transcript and the full GPU and GPU-disabled CPU
gates passed (448 and 154 build steps). The software and selected
arithmetic tests each checked 1,048,937 multiplication pairs with
zero mismatches.

### Exact addition and subtraction of subnormal Float32 values

Two operands with zero exponent fields already share a spacing of
2^−149. The exact helper adds their signed integer counts. The
magnitude is below 2^24, so the same count encodes both a subnormal
result and a carry into the first normal exponent. The sign preserves
−0 for −0 plus −0 and gives +0 on cancellation. Subtraction reaches
the same helper after changing the second sign. A shader transcript
checks the branch in the portable profile and guarded-FMA fallback.

Three alternating trials reused the relaxation workload, data,
64-thread groups, runtime archive, four warmups and 33 samples from
the preceding section. Each workgroup in the mixed case alternated
normal and subnormal pairs. Each image matched all 2,949,120 result
words against the CPU oracle. These are the medians of the trial
statistics, in milliseconds from submission through completion.

| Profile and inputs | Prior median | Integer sum median | Prior p90 | Integer sum p90 |
| --- | ---: | ---: | ---: | ---: |
| Guarded-FMA, normal | 0.809 | 0.808 | 0.840 | 0.835 |
| Guarded-FMA, subnormal | 21.366 | 8.452 | 21.397 | 8.482 |
| Guarded-FMA, mixed | 22.233 | 9.343 | 22.260 | 9.381 |
| Portable, normal | 55.051 | 57.216 | 55.102 | 57.289 |
| Portable, subnormal | 27.065 | 13.735 | 27.096 | 13.771 |
| Portable, mixed | 55.084 | 57.609 | 55.124 | 57.649 |

The guarded image reduced median completion time by 60% for
subnormal pairs and 58% for mixed workgroups. The portable image
reduced it by 49% for subnormal pairs. Its extra branch increased
the normal and mixed medians by about 4–5% on the M1 Pro.

The captured Metal shaders ran directly with the recorded compiler
options, argument buffers and launch geometry. Across three alternating
trials, device time for the subnormal workload fell from 20.969 to
8.052 ms and completion time from 21.332 to 8.405 ms. Each run
matched the CPU oracle. The measured gain follows the shader to
direct Metal. The optimized Vulkan completion median was 8.452 ms.

The unprofiled 1920 × 1536 window presented 119.729–120.040 newly
computed FPS with SDL synchronization off and 119.979–120.035 with
it on. Each viewport contributed 360 successful presentations after
six warmups on the 120 Hz panel. The maximum-zoom boundary reached
119.971 and 120.009 FPS respectively, with presentation interval p90
values of 9.163 and 9.159 ms.

All seven RGBA captures matched the serial renderer byte for byte.
The full GPU gate (448 steps) and GPU-disabled CPU gate (154 steps)
passed. The software, selected, and FMA-eligible arithmetic tests
each compared 1,048,937 addition pairs and 1,048,937 subtraction
pairs with zero mismatches.

### Matched complete RGBA generation and recording reuse

The controlled runner used the ordinary guarded-FMA escape image from
the production Mandelbrot executable. A second image added only an
indexed read from the 65-word palette after that same escape call.
SPIR-V validation passed, and the translated Metal put the palette in
constant storage. Both images used resident full coordinate grids and
64-thread workgroups. The application continues to select its usual
viewport shortcuts, including the uniform and periodic kernels. This
comparison fixes the ordinary escape kernel across all seven views.

Three trials per configuration used six warmups and 65 measured frames
per view and path. In a steady trial, consecutive frames used the same
path. In an alternating trial, the order rotated between paths every
frame. The diagnostic used the production runtime and a checked
four-lane CPU palette lookup. The timed boundary starts before output
reservation and ends when the caller's reusable host RGBA buffer is
ready. It includes completion, invalidation, any readback or lookup,
and output release. Direct Metal compiled the captured fused shader
with the recorded math options and copied its shared RGBA output to an
equivalent caller-owned buffer before ending the timer. All three
Vulkan paths matched the independently captured serial frames across
the seven views. Direct Metal also matched its scalar RGBA oracle.

The table reports medians of trial medians in milliseconds. Vulkan
columns use consecutive frames per path with the two-entry recording
cache. The Metal runs used consecutive dispatches of the fused shader.

| Viewport | Owned counts and CPU color | Scoped mapped counts and CPU color | Fused Vulkan with RGBA readback | Direct Metal with RGBA copy |
| --- | ---: | ---: | ---: | ---: |
| Reset | 1.889 | 1.650 | 0.897 | 0.874 |
| Boundary 4× | 1.885 | 1.655 | 0.878 | 0.842 |
| Boundary 16× | 1.972 | 1.738 | 0.977 | 0.940 |
| Boundary 100× | 2.375 | 2.133 | 1.383 | 1.351 |
| Boundary 2,400× | 2.950 | 2.717 | 1.989 | 1.970 |
| Interior 2,400× | 1.784 | 1.540 | 0.772 | 0.754 |
| Exterior 2,400× | 1.784 | 1.547 | 0.779 | 0.743 |

At reset and the maximum-zoom boundary, the owned count snapshots
took 0.228 ms to read back. CPU lookup and release took 0.970 and
0.974 ms. Scoped mapping saved about 0.24 ms at reset and 0.23 ms at
the boundary. The fused path saved 0.992 and 0.961 ms through host RGBA
availability, and its medians were 1–5% above direct Metal across the
seven views. At the maximum-zoom boundary, the steady fused p90 was
2.009 ms on Vulkan and 1.988 ms on Metal. At reset those p90 values were
0.919 and 1.077 ms. The fused image is a diagnostic for typed output
and checked device lookup. Production still colors on the host.

Alternating the raw and fused kernels previously made the one-entry
recording cache discard a completed recording on a pipeline mismatch.
The runtime now admits at most two idle recordings, keyed by exact
pipeline. Acquisition removes the matching slot and resets its fence.
A completed submission can publish one recording per pipeline,
evicting the oldest idle entry when full. Eviction and failed-reset
teardown release Vulkan resources outside the cache lock.

| Fused Vulkan timing | One entry median (ms) | Two entries median (ms) | One entry p90 (ms) | Two entries p90 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Alternating reset, dispatch and completion | 0.744 | 0.708 | 1.158 | 1.112 |
| Alternating 2,400× boundary, dispatch and completion | 1.813 | 1.761 | 2.210 | 2.147 |
| Steady reset, dispatch and completion | 0.640 | 0.641 | 0.660 | 0.660 |
| Steady 2,400× boundary, dispatch and completion | 1.714 | 1.711 | 1.730 | 1.729 |

The runtime change removes repeated Vulkan resource construction when
two pipelines alternate. The fused dispatch still varies more under
alternation than in the steady run. The test suite verifies reuse,
bounded eviction, independent fence-reset recovery and final device
cleanup. All of these timings precede texture upload and presentation.

On the 120 Hz display, the updated production window presented
119.949–120.036 newly computed FPS with SDL synchronization off and
119.959–120.007 FPS with it on. These rates cover 360 successful
presentations after six warmups in each native 1920 × 1536 viewport.
At the maximum-zoom boundary the updated window presented 119.978
and 119.969 FPS, with p90 intervals of 9.169 and 9.174 ms. The prior
runtime measured 119.986 and 119.991 FPS at that viewport.
All seven checked-runtime GPU captures matched the serial renderer
byte for byte. The full GPU gate passed 448 steps and the
GPU-disabled CPU gate passed 154. The runtime fault and lifetime
suite passed all 198 cases.

### Typed word results from binary device functions

`gpu.zip_with_words` admits an ordinary two-argument Float32 function that
returns UInt32. Its resident result preserves the input shape.
`gpu.download_words` returns an owned snapshot. The checked hardware case
exercises signed zero, subnormals, a computed NaN, all bits set in a replayed
loop, empty output, mismatched shapes and unsupported host effects. The
ownership case rejects resetting an arena with a live resident word tensor.

Three alternating trials compared Float32 and UInt32 output for the same
64-step relaxation over 2,949,120 input pairs. Each path had four warmups
and 33 measured dispatches per trial. Normal-input dispatch and completion
medians were 0.799–0.812 ms for Float32 and 0.795–0.808 ms for UInt32.
Subnormal-input medians were 8.442–8.448 ms and 8.440–8.450 ms respectively.
Every result matched the scalar oracle bit for bit in all six trials.
Mandelbrot still needs a proved conversion from its Float32 escape counts
to index the device table qualified below.

All seven checked-runtime Mandelbrot captures matched the serial renderer
byte for byte. The GPU qualification passed 450 steps, including the 198
runtime failure and lifetime cases. The GPU-disabled CPU gate passed 154
steps.

### Checked device word tables

An unrelated calibration kernel mapped 2,949,120 pairs of raw 32-bit input
words through a 65-entry UInt32 table. It took the remainder of each
input modulo 65, then the remainder of their sum, and indexed the table.
Both implementations used 64-thread workgroups, resident inputs and reusable
output buffers. Timing starts before submission and ends when the same
caller-owned host buffer holds the completed output. Six warmups preceded
65 measured frames per path and trial. The order of Vulkan and direct Metal
rotated across trials. Every warmup and measured frame matched an independent
CPU calculation.

| Implementation | Median across three trials (ms) | Trial p90 range (ms) |
| --- | ---: | ---: |
| Linea, local table initialized by each invocation | 4.320 | 4.341–5.183 |
| Linea, module constant table | 0.845 | 0.860–0.996 |
| Matched direct Metal constant table | 0.779 | 0.799–0.866 |

The module constant uses the checked MIR static layout as a shader initializer.
The captured MoltenVK shader accessed that table in Metal constant storage.
The static lookup was 5.1× faster than the local table, and its matched
end-to-end median was 8.5% above Metal's. It used only bit reinterpretation
and integer arithmetic, so the comparison required no floating-point
approximation. The validation case also checks a nested table lookup and an
independent subarray copy on hardware. The dynamic lookup cases exercise
all arithmetic profiles and reject a function with an unproved index.

These measurements omit upload to a display texture and presentation.
At this point Mandelbrot consumed Float32 counts on the host.
The existing renderer emitted the same 11 SPIR-V images byte for byte and
all seven 1920 × 1536 captures matched the serial renderer. Over 360 newly
computed presentations per viewport on the 120 Hz display, the rate was
119.785–120.016 FPS with SDL synchronization off and 119.705–120.030 FPS
with it on. The maximum-zoom boundary reached 119.974 and 119.960 FPS,
respectively. The GPU gate passed 452 steps and the GPU-disabled CPU gate
passed 154.

### Fused Mandelbrot coloring

The production Vulkan path calls the existing escape functions and reads
the same packed RGBA palette on the device. The compiler proves the
Float32 count fits the integer conversion and independently proves the
table index. Its replay path can read the table even when a speculative
loop exits early. The application downloads one owned snapshot of the
finished RGBA bytes and hands it to SDL.

A matched test at 1920 × 1536 held each viewport fixed and selected the
same ordinary escape body with analytic interior shortcuts for all paths.
Inputs stayed resident. Timing starts before output reservation and ends
with RGBA in a reusable caller-owned host buffer. Each viewport and path
had six warmups and 65 consecutive measured frames in each of three trials.
Vulkan and direct Metal alternated order across trials. Metal ran the
captured strict arithmetic shader with the same recurrence and palette.
Both paths matched the independent serial RGBA reference at all seven
viewports. Texture upload and presentation are outside this comparison.

| Viewport | Vulkan counts and host coloring (ms) | Fused Vulkan median / p90 (ms) | Matched Metal median / p90 (ms) |
| --- | ---: | ---: | ---: |
| Reset | 1.883 | 0.905 / 0.920 | 0.870 / 0.931 |
| Boundary 4× | 1.901 | 0.880 / 0.898 | 0.848 / 0.924 |
| Boundary 16× | 1.974 | 0.981 / 1.002 | 0.941 / 1.014 |
| Boundary 100× | 2.382 | 1.393 / 1.437 | 1.392 / 1.424 |
| Boundary 2,400× | 2.955 | 1.988 / 2.014 | 1.968 / 1.989 |
| Interior 2,400× | 1.799 | 0.772 / 0.788 | 0.739 / 0.878 |
| Exterior 2,400× | 1.805 | 0.782 / 0.797 | 0.746 / 0.763 |

The table reports medians across trials. The fused medians were 0.1–4.8%
above matched Metal. At reset and the maximum-zoom boundary, eliminating
the host coloring path saved 0.978 ms and 0.967 ms, respectively.

The production window was measured separately at the same native size on
the 120 Hz display. Two alternating trials per synchronization setting
counted 360 completed presentations of newly computed frames after six
warmups per viewport and build. This includes texture upload and SDL
presentation. All seven checked-runtime captures matched the serial
renderer byte for byte.

| SDL synchronization | Previous build, all views (FPS) | Fused build, all views (FPS) | Fused build, 2,400× boundary (FPS) |
| --- | ---: | ---: | ---: |
| Off | 119.800–120.023 | 119.224–120.039 | 119.860–120.005 |
| On | 117.352–120.032 | 119.581–120.004 | 119.997–120.004 |

The fused boundary presentation interval p90 was 9.02–9.18 ms with
synchronization off and 9.07–9.13 ms with it on. At 640 × 360 the public
application benchmark measured 0.361 ms median for the Vulkan renderer
with owned RGBA readback, before texture upload and presentation.
The focused conversion and device image checks passed. The GPU gate
passed 454 steps, the GPU-disabled CPU gate passed 154, and all 18
Mandelbrot package tests passed with checked storage and skips disabled.

### Reusing a host destination for GPU readback

Mandelbrot now gives the completed word tensor an exclusive lend of the
next host frame slot. The download keeps that slot's allocation while it
has enough capacity. A larger result replaces the slot only after the new
allocation has been filled. The runtime fault test checks that failed
invalidation leaves the destination bytes untouched. The hardware test
checks empty, regrown and same-size downloads from both word and Float32
tensors.

The native-resolution comparison alternated owned and reusable host
destinations using the same fused shader. Both paths retained two host
frame slots. There were six warmups and 65 timed samples per viewport in
each of three trials. Each pair agreed bit for bit and matched the serial
frames. In milliseconds, medians of trial medians were:

| Viewport | Allocate and read | Reuse and read | Complete frame, allocate | Complete frame, reuse |
| --- | ---: | ---: | ---: | ---: |
| Reset | 0.264 | 0.262 | 0.967 | 0.969 |
| Boundary 2,400× | 0.262 | 0.259 | 2.041 | 2.031 |

The copy-stage savings were 0–3 microseconds across the seven
viewports. Reuse eliminates the extra live host allocation during a
same-size replacement, an 11.25 MiB allocation at this resolution.
The completed-presentation trials measured 119.16–120.03 FPS with SDL
synchronization off and 119.82–120.03 FPS with it on. The maximum-zoom
boundary sustained 119.99 and 120.00 FPS respectively. All seven
checked-runtime window captures matched the serial renderer.

A second run reversed the build order at each synchronization setting.
The reusable path sustained 119.65–120.03 completed presentations per
second across the seven viewports. The paired complete-generation medians
were 0.980 and 0.974 ms at reset, and 2.049 and 2.041 ms at the 2,400×
boundary, for allocated and reusable destinations respectively.

### Coordinate axes diagnostic

A separate SPIR-V diagnostic kept the exact same guarded recurrence and
palette. It used the flattened invocation index divided by the width to
load an imaginary coordinate and the remainder to load a real coordinate.
The two resident inputs occupied 13.5 KiB at 1920 × 1536, compared with
22.5 MiB for the expanded grids. The scratch runner checked both input
extents before dispatch, used identical Float32 coordinates, reused host
destinations, and compared all seven outputs with the serial renderer
byte for byte.

Over three alternating trials, the median full generation and RGBA
readback was 0.960 ms with grids and 1.014 ms with axes at reset. At
2,400× boundary it was 2.033 ms and 2.076 ms. In the scratch preparation
and upload loop, per-viewport medians were 1.57–4.46 ms for the expanded
grids and 0.002–0.005 ms for the axes. Those preparation figures describe
the diagnostic's coordinate formulas and transfers. The renderer's
coordinate preparation also serves the CPU modes. The diagnostic
isolates the tradeoff between much smaller uploads on viewport changes
and the cost of deriving the two indices on every invocation.

### Rectangular dispatch for two resident axes

A second diagnostic used a 30 by 1,536 grid of 64 by 1 workgroups at
1920 × 1536. It used the two invocation coordinates directly to load the
axes and kept the guarded recurrence, RGBA output, and readback boundary
from the first diagnostic. Three alternating trials used six warmups
and 65 measured frames per viewport and checked every output against
the serial frame.

| Viewport | Expanded grids median, ms | Resident axes median, ms | Expanded grids p90, ms | Resident axes p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 0.952 | 0.928 | 0.986 | 0.981 |
| Boundary 4× | 0.941 | 0.888 | 0.968 | 0.921 |
| Boundary 16× | 1.049 | 1.020 | 1.075 | 1.055 |
| Boundary 100× | 1.457 | 1.444 | 1.489 | 1.475 |
| Boundary 2,400× | 2.021 | 2.006 | 2.059 | 2.048 |
| Interior 2,400× | 0.813 | 0.702 | 0.843 | 0.738 |
| Exterior 2,400× | 0.826 | 0.781 | 0.853 | 0.816 |

The production operation, `gpu.outer_map_words`, keeps only the axes
resident and supplies the same ordinary callable ABI used by word zip.
Its two entries share the callable and numerical legalization. It uses
the rectangular entry when the device can dispatch the row grid. The
linear entry handles an axis that exceeds that geometry's limits when
the flattened product still fits. The fault harness exercises both
launch geometries and checks overflow and storage-extent refusals.
The device fixture checks row order, raw Float32-derived result bits,
an empty axis, a tall output, and both traversals with one callable.

The application now uses the operation with its existing real and
imaginary coordinates. At 1920 × 1536 the resident inputs fell from
22.5 MiB to 13.5 KiB. Two paired trials, with build order reversed at
each SDL synchronization setting, measured coordinate preparation and
GPU upload on each of seven viewport changes. The median across 28
changes per build fell from 20.656 to 0.610 ms. The 2,400× boundary
median fell from 17.919 to 0.652 ms. These timings include preparing the
two GPU inputs from the renderer's precomputed coordinates.

Each window trial counted 360 completed presentations of newly computed
frames per viewport after six warmups. The two-axis build sustained
119.96–120.05 FPS with synchronization off and 119.97–120.04 FPS with
it on, on the 120 Hz display. At the 2,400× boundary both runs measured
120.00–120.02 FPS with synchronization off and 119.99–120.04 FPS with it
on, with p90 intervals between 8.96 and 9.06 ms. The checked-runtime
captures of all seven frames matched the serial renderer byte for byte.

### Matched Metal generation with resident axes

The direct Metal control compiled the current MoltenVK-translated
rectangular entry with the captured safe math mode, precise floating-point
functions, and Metal language version. Both used the same 64 by 1 local
size, resident axes, guarded Float32 body, palette and row-major RGBA
output. The three trial pairs alternated the leading backend. Each path
ran six warmups and 65 measured frames per viewport. The timing ended
when its reusable host RGBA destination was complete. Vulkan includes
result-buffer reservation and release, and Metal uses a retained buffer.
Both controls checked every viewport's output against a serial oracle.

| Viewport | Linea Vulkan median, ms | Direct Metal median, ms | Linea Vulkan p90, ms | Direct Metal p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 0.949 | 0.909 | 1.164 | 1.362 |
| Boundary 4× | 0.838 | 0.823 | 0.852 | 1.066 |
| Boundary 16× | 0.951 | 0.948 | 0.970 | 1.028 |
| Boundary 100× | 1.402 | 1.398 | 1.426 | 1.454 |
| Boundary 2,400× | 1.969 | 1.969 | 1.993 | 1.981 |
| Interior 2,400× | 0.634 | 0.656 | 0.671 | 0.919 |
| Exterior 2,400× | 0.709 | 0.697 | 0.729 | 0.712 |

The medians differ by at most 4.4% on this M1 Pro. These figures exclude
SDL texture upload and presentation. The separate window trial above
includes both.

### NaN exclusion in qualified device arithmetic

The counted entry proof tracks whether an arithmetic result can be NaN
in addition to tracking its lattice and magnitude. It preserves
canonicalization when any call site or loop iteration can produce a NaN,
and retains the existing signed-zero rules. The shader fixture checks
the observable accumulator and the addition of potentially opposite
infinities. A checked device run compares both outputs with the ordinary
CPU functions, including subnormal inputs, signed zero and signaling NaN.

For the composed threshold workload, the generated guarded-FMA assembly
changed one call. The qualified Float32 tally uses the native add helper
without canonicalization. The guarded replay and exact paths are identical.
A diagnostic that changed the qualified tally to a branchless integer
accumulator took 0.368 ms versus 0.365 ms for the Float32 tally with the
check removed, as medians of four paired trials on 1,048,576 normal pairs.

The production comparison used five alternating trials with identical
resident buffers, current runtime, and compiled numerical source.
Each paired Vulkan trial measured 146 submissions per image. Each
matched Metal trial measured 140 submissions per backend, including
command preparation and completion. The same raw-word CPU oracle
checked every input pair for both backends. All comparisons agreed.

| Input pairs | Prior Vulkan median, ms | Qualified Vulkan median, ms | Prior p90, ms | Qualified p90, ms | Qualified Vulkan in Metal pair, ms | Strict Metal, ms | Median overhead |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 65,539 normal | 0.2780 | 0.2680 | 0.3080 | 0.2980 | 0.2742 | 0.2498 | 9.8% |
| 65,539 mixed | 0.4410 | 0.4390 | 0.4560 | 0.4550 | 0.4430 | 0.3953 | 12.1% |
| 1,048,576 normal | 0.3800 | 0.3540 | 0.4100 | 0.3800 | 0.3560 | 0.3217 | 10.7% |
| 1,048,576 mixed | 2.8820 | 2.8580 | 2.9390 | 2.9090 | 2.8627 | 2.5390 | 12.7% |

The native-resolution Mandelbrot executable's Mach-O sections, including
the machine code and embedded shaders, were byte-identical. In the
retest, SDL completed 119.970–120.003 newly computed FPS with
synchronization off and 119.968–120.013 FPS with it on. The 2,400×
boundary measured 120.003 and 120.004 FPS respectively. Each sample
included 360 successful presentations after six warmups. All seven
checked-runtime images matched the serial frames byte for byte.
The shader transcript, full GPU gate (454 steps), and GPU-disabled
CPU gate (154 steps) passed.

### Current-branch comparison across numerical workloads

The following hold for compiler commit `4aff5530` on the M1 Pro.
The current compiler produced the matrix, ordered reduction and
division images, and the Vulkan runners linked the current runtime.
The direct Metal controls used the same input generators, resident
buffers, operation order and result format. Both backends timed command
preparation through completion. CPU oracle checks and readback were
outside that interval. Each of three alternating matrix trials measured
129 Vulkan submissions after four warmups and 57 Metal submissions after
eight warmups. Reduction and division used five alternating trials with
20 warmups and 129 or 140 measured submissions per backend respectively.
All output words matched the corresponding CPU oracle.

| Workload | Vulkan median, ms | Metal median, ms | Vulkan p90, ms | Metal p90, ms | Median overhead |
| --- | ---: | ---: | ---: | ---: | ---: |
| 512 × 512 matrix, edge | 2.432 | 2.300 | 2.456 | 2.316 | 5.7% |
| 512 × 512 matrix, normal | 1.186 | 1.078 | 1.265 | 1.118 | 10.0% |
| 1,024 × 1,024 matrix, edge | 14.930 | 14.681 | 14.970 | 14.709 | 1.7% |
| 1,024 × 1,024 matrix, normal | 7.100 | 6.973 | 7.161 | 7.010 | 1.8% |
| 73-value reduction, mixed | 0.258 | 0.227 | 0.294 | 0.237 | 13.7% |
| 73-value reduction, normal | 0.254 | 0.227 | 0.284 | 0.241 | 11.9% |
| 65,539-value reduction, mixed | 0.450 | 0.405 | 0.463 | 0.427 | 11.1% |
| 65,539-value reduction, normal | 0.450 | 0.408 | 0.464 | 0.429 | 10.3% |
| 1,048,576-value reduction, mixed | 3.053 | 3.006 | 3.110 | 3.053 | 1.6% |
| 1,048,576-value reduction, normal | 3.054 | 3.005 | 3.109 | 3.053 | 1.6% |
| 65,539 divisions, mixed | 0.278 | 0.250 | 0.303 | 0.271 | 11.1% |
| 65,539 divisions, normal | 0.278 | 0.248 | 0.304 | 0.272 | 12.2% |
| 1,048,576 divisions, mixed | 0.386 | 0.348 | 0.406 | 0.365 | 11.0% |
| 1,048,576 divisions, normal | 0.389 | 0.346 | 0.408 | 0.359 | 12.3% |

The matrix and ordered reduction use the ordinary standard library
entry points exercised by
[`numerical_matmul.lin`](../runtime/tests/gpu_runtime/numerical_matmul.lin)
and [`numerical_irregular.lin`](../runtime/tests/gpu_runtime/numerical_irregular.lin).
Division applies `left / right` through tensor zip with two resident
input arrays. Its native control uses the same restoring algorithm
described in the strict division comparison above.

The same revision also ran the application SIMD and GPU generation paths
at all seven native-resolution viewports. Both retained their coordinate
and host frame storage. The SIMD path used the available CPU workers, and
the GPU path included the download of finished RGBA pixels. Each path used
the application's usual viewport-dependent shortcuts. Five paired trials
used six warmups followed by 65 measured frames per path and viewport.
Both paths were compared pixel by pixel at the end of each viewport and
agreed in every trial. Texture upload and presentation were outside the
generation timer.

| Viewport | SIMD median, ms | GPU median, ms | SIMD p90, ms | GPU p90, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 2.177 | 1.237 | 2.264 | 1.443 |
| Boundary 4× | 1.935 | 1.162 | 2.016 | 1.357 |
| Boundary 16× | 2.621 | 1.309 | 2.709 | 1.599 |
| Boundary 100× | 4.867 | 1.931 | 4.992 | 2.320 |
| Boundary 2,400× | 8.011 | 2.468 | 8.182 | 4.425 |
| Interior 2,400× | 1.120 | 0.956 | 1.215 | 1.074 |
| Exterior 2,400× | 1.634 | 1.065 | 1.726 | 1.236 |

Order affected the paired generation runs. At reset the GPU median was
1.006 ms immediately after GPU work and 1.373 ms immediately after SIMD.
At the 2,400× boundary those medians were 2.407 and 2.771 ms, with p90
of 4.250 and 4.609 ms. This comparison correlates the delay with the
preceding renderer. It does not isolate the hardware cause. The
GPU-only window measurements above include actual presenter pacing.

### Sustained native-resolution presentation retest

The generation retest used the same M1 Pro binary, retained buffers, seven
1920 × 1536 views and alternating renderer order as the paired runs above.
It repeated five trials of 65 measured frames after six warmups. The test
runner was suspended during measurement and resumed afterward. GPU and
SIMD output agreed pixel for pixel in every trial. GPU generation medians
differed from the earlier measurements by −1.1% to +3.5%. Reset measured
1.234 ms versus 1.237 ms previously. The 2,400× boundary measured 2.442 ms
versus 2.468 ms, and its p90 was 4.297 ms versus 4.425 ms.

The window retest counted 1,200 successful presentations of freshly
computed frames after six warmups at each viewport and synchronization
setting. SDL reported a 120 Hz display at 1920 × 1536 and confirmed each
requested synchronization setting. The application ran with profiling
disabled. The probe retained timing samples in memory and wrote them
after the last viewport. Intervals span consecutive completed frame
presentations, including the effects of computation, synchronization,
texture upload and presentation. The application overlaps generation
and presentation, so their individual durations are measured separately.

| Viewport | Sync off, FPS | Sync on, FPS | Sync off interval p99, ms | Sync on interval p99, ms |
| --- | ---: | ---: | ---: | ---: |
| Reset | 120.004 | 119.989 | 9.289 | 9.411 |
| Boundary 4× | 119.996 | 119.995 | 9.276 | 9.349 |
| Boundary 16× | 120.002 | 119.998 | 9.361 | 9.359 |
| Boundary 100× | 119.993 | 119.988 | 9.419 | 9.387 |
| Boundary 2,400× | 120.006 | 119.943 | 9.489 | 9.449 |
| Interior 2,400× | 119.988 | 120.009 | 9.362 | 9.406 |
| Exterior 2,400× | 119.986 | 119.999 | 9.388 | 9.377 |

Across 16,800 measured presentations, one interval exceeded 12.5 ms.
At the 2,400× boundary with synchronization enabled, an interval of
12.631 ms coincided with 9.467 ms of SDL drawing and presentation. The next
presentation completed 3.675 ms later. The longer capture sustained
the approximately 120 FPS cadence measured by the SDL pacing control
with both synchronization settings.

### Iterator MIR compatibility

Lowering a zero-based range directly to a counter removed the iterator
calls that the existing lane-induction and dynamic-staging proofs need.
Lowering now retains those calls. The host lookup packet emitter that
depended on the early rewrite was also removed. Device rendering already
produces finished RGBA pixels.

Six alternating pairs ran the earlier and canonical-iterator compilers
using the same 1920 × 1536 generation harness and runtime. Every trial's
GPU and SIMD pixels agreed at all seven viewports. SIMD median generation
times varied by −1.3% to +0.8%, and GPU medians by −5.6% to +3.2%. Reset GPU
generation measured 1.226 ms before and 1.220 ms after. The 2,400× boundary
measured 2.636 ms before and 2.487 ms after, with p90 of 4.338 ms and
4.476 ms respectively. Removing the host lookup emitter from the repaired
compiler left the renderer's executable code and data sections byte-identical.

The repaired compiler also emitted byte-identical SPIR-V for the
Mandelbrot renderer, matrix multiplication, ordered reduction, division,
and the composed threshold workload used in the matched Metal comparisons.

The repaired renderer repeated the 1,200-presentation capture at each
viewport, with six warmups and profiling disabled. On the 120 Hz display
it averaged 119.559–120.000 FPS with synchronization off and
119.927–120.013 FPS with it on. The 2,400× boundary averaged 119.991
and 120.005 FPS respectively, with interval p99 of 9.460 and 9.468 ms.
The 16× boundary with synchronization off had the lowest average. Its
slowest interval was 11.986 ms, during which the upload call took
11.277 ms. The longest interval across both runs was 16.308 ms at the
2,400× exterior with synchronization off, during which SDL drawing and
presentation took 12.887 ms.

On the repaired revision `ae0d31ef`, the GPU gate passed 454 build
steps, the GPU-disabled CPU gate passed 154, and the release sweep passed
101. A narrowed conformance walk passed all 32 changed or directly
affected cases and transcripts, including Mandelbrot.

### Independent Metal frame control

The independent Metal control implements the Float32 recurrence separately
from the generated shader. It uses separately rounded operations, the same
coordinate axes and packed palette, and the existing strict exceptional
fallback and interior tests. The captured Metal control instead compiles
the translated production shader directly through Metal. Both use retained
storage, a 64 × 1 workgroup, and a host-visible copy of the RGBA results.
Both returned the same pixel words as the CPU reference across all tested
viewports. These controls compare generation through readback. They exclude
SDL upload and presentation.

Three alternating trials used six warmups and 65 samples per viewport at
1920 × 1536. The Vulkan run used the typed renderer from `86aa4953` and
required exact agreement with its CPU renderer in each viewport. The table
reports the median of the three per-trial medians.

| Viewport | Independent Metal | Captured Metal | Linea Vulkan |
| --- | ---: | ---: | ---: |
| Reset | 1.783 ms | 1.710 ms | 1.705 ms |
| Boundary, 4× | 1.665 ms | 0.930 ms | 1.308 ms |
| Boundary, 16× | 2.127 ms | 1.554 ms | 1.152 ms |
| Boundary, 100× | 2.450 ms | 1.683 ms | 1.693 ms |
| Boundary, 2,400× | 3.110 ms | 2.995 ms | 2.987 ms |
| Interior, 2,400× | 0.779 ms | 0.849 ms | 0.706 ms |
| Exterior, 2,400× | 0.875 ms | 0.886 ms | 1.160 ms |

The 2,400× boundary Vulkan trial medians were 2.922–3.017 ms. At the
2,400× exterior, the Vulkan median was 33% above the independent control,
with trial medians of 0.755–1.183 ms. Earlier control trials also gave
a 2.128 ms median for the independent 2,400× boundary. The variation makes
the comparison hardware- and run-specific. The captured control reuses an
earlier production shader so it provides an additional dispatch reference.

### Native Float64 capability follow-up

A Vulkan capability query on this machine enumerated one adapter, the
Apple M1 Pro reporting Vulkan 1.2.350. It returned
`shaderFloat64 = false` and `shaderDenormPreserveFloat64 = false`.
The signed-zero, infinity and NaN preservation property and the
round-to-nearest-even property for Float64 both reported true.

Strict Float64 execution requires `shaderFloat64`, round-to-nearest-even,
denormal preservation, and signed-zero, infinity and NaN preservation.
Elementwise, reduction and matrix images use native floating-point storage
when their callables need no Int64 operations. Division and bit-exact
Float64 negation still need `shaderInt64`.
Each typed tensor binding declares its own element width. Native precision
conversions require the preserving Float32 profile and use the same
rounding and denormal modes at both widths. The fake Vulkan capability
matrix accepts that shared mode under all three independence settings,
including coupled modes, and rejects conversion when Float32 preservation
is unavailable. Offline validation checks the emitted modes at each entry.
Unsupported devices
report `.Unavailable` for numerical dispatch. Float64 tensor allocation,
transfer and raw readback use the storage layout independently of the
numerical profile. [Vulkan floating-point mode requirements](https://docs.vulkan.org/spec/latest/appendices/spirvenv.html)

Division uses a separately rounded integer implementation. On the M1 Pro,
`zig build test-gpu-float64-division` executed its production helper in an
Int64 shader and matched the binary64 CPU oracle on all 420,418 input pairs,
with no writes beyond the requested output. The validated image declares
no floating-point types. This qualifies the divider on the local device.
The general `zig build test-gpu-kernels` gate runs this comparison on devices
with `shaderInt64` and prints a skip when the selected device lacks it.
The dedicated division gate requires the feature. Offline shader validation
still checks the division image on any host.
Use `zig build test-gpu-float64-native` on a physical device with the full
set of capabilities. This gate requires actual native execution of the
typed arithmetic fixture and treats a capability refusal as a failure.
The fixture compares 465,143 device results with separately executed scalar
results as raw bits. It covers all six comparisons, exact sign changes,
normal and subnormal operands, NaN payloads, cancellation, and a
multiply/subtract expression sensitive to contraction. Internal aggregate
arguments and results exercise eight-byte private storage. Edge cases in
reductions and matrix products have explicit expected bits. The M1 Pro
validated these images and exercised the transfer and capability-refusal
paths. The native differential execution still needs a capable device.
Use `zig build test-gpu-mixed-native` to require execution of mixed-precision
unary maps, binary maps and Cartesian maps. The general language gate always
builds those images and reports a skip when the selected device lacks their
arithmetic capabilities. Use `zig build test-gpu-float64-direct` to require
native Float64 elementwise execution on a device with strict Float64
capabilities, independently of Int64 and the Float32 preserving profile.
[Vulkan device features](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceFeatures.html)
[Vulkan floating-point controls](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceFloatControlsProperties.html)

### Physical profile availability on M1 Pro

The Apple M1 Pro reported the same relevant capabilities through MoltenVK
1.4.1 (Vulkan 1.2.350) and 1.4.2 (Vulkan 1.2.363). Float32 round-to-nearest
and signed-zero, infinity and NaN preservation were available. Float32
subnormal preservation and `shaderFloat64` were unavailable. The runtime
enabled guarded Float32 with explicit FMA support and `shaderInt64`.
MoltenVK 1.4.2 also printed a SPIRV-Cross serialization diagnostic during
device opening. The differential rerun used 1.4.1 and the proof
consolidation candidate based on `a7706b12`.

The selected Float32 images and their software controls had zero
mismatches across 24,936,199 arithmetic and comparison results. The
Int64 binary64 divider matched all 420,418 operand pairs and preserved
its output guards. Those runs do not qualify native Float64 arithmetic.
Requiring `preserve` failed with the shader witness reporting `guarded`.
The required native Float64, direct Float64 and mixed-precision fixtures
all exited with `Unavailable`. Each missing capability therefore
prevents a passing result in its required gate. Repeating all four gates
at signed tip `fcbcc152` gave the same refusals. The Float32 arithmetic
and comparison harnesses reported zero mismatches for the profiles they
executed.

The arithmetic fixtures now distinguish `guarded-fma` and `preserve-fma`
from the corresponding ordinary images. With
`LINEA_GPU_REQUIRE_FLOAT32_PROFILE=guarded-fma`, the M1 Pro reported
`guarded-fma` for add, subtract and multiply. All 3,146,811 results matched
the CPU oracle. Requiring `preserve-fma` failed with the same
`guarded-fma` witnesses. The preserving path still requires a different
physical device.

At signed commit `541b7cee`, the kernel, language, offline SPIR-V and GPU
runtime gates passed 430 build steps and three checker tests. The language
run exercised the available profiles, the GPU comparison and overlap
tests in Mandelbrot, and dependent map chains of 2, 16, 128 and 1,024
stages. It reported the direct Float64 and mixed-precision skips. The
separate `test-cpu-only -Dgpu=false` gate passed 154 steps.

Run these independent gates on a physical device that exposes the
corresponding capabilities:

```sh
nix develop -c env LINEA_GPU_REQUIRE_FLOAT32_PROFILE=preserve zig build test-gpu-float32
nix develop -c zig build test-gpu-float64-native test-gpu-float64-direct test-gpu-mixed-native
```

### Vulkan 1.1 loader and executed arithmetic profile

The Float32 hardware harness records a profile word written by the actual
shader. `LINEA_GPU_REQUIRE_FLOAT32_PROFILE=preserve` requires the preserving
shader wherever the suite offers one. The M1 Pro passes with `guarded` and
fails with `preserve`, with the witness reporting `guarded` in each refusal.
Both passes compare results against the CPU oracle and retain unwritten
trailing guard words. [Hardware harness](../runtime/tests/gpu_float32/README.md)

The Apple M1 Pro also ran the arithmetic and comparison executables through
the Khronos Vulkan 1.1.130 loader built for arm64 from `1830f45e904b685a6f8c7137409890df9f349f8`.
The loader reported instance version 1.1.130. MoltenVK 1.4.1 advertised Vulkan
1.1 via `MVK_CONFIG_API_VERSION_TO_ADVERTISE=11` and its driver manifest was
provided through `VK_ICD_FILENAMES`. The dynamic loader traced both test
executables loading the Khronos 1.1.130 library. With `guarded` required,
all 23 arithmetic and comparison runs had zero mismatches. This exercised
the older loader and Vulkan 1.1 extension path on the physical M1 Pro.
[Khronos Vulkan Loader release source](https://github.com/KhronosGroup/Vulkan-Loader/tree/v1.1.130)

### Native SIMD code for packed output

Optimized LLVM IR and ARM64 assembly were regenerated for the same
1920 × 1536 maximum-boundary harness with 64 iterations. The earlier
renderer creates a 16-byte vector of escape counts and applies the
palette afterward. The packed renderer applies two eight-lane UInt32
table lookups to each visible packet group, then stores a 16-word
color vector. LLVM lowers the lookups for the target.

Both full-width recurrence loops advance four ARM64 packets through two
steps at a time. Each uses 24 vector multiplications, 32 vector additions,
eight vector subtractions, eight escape comparisons, and a single
horizontal activity reduction per continuing traversal. The older loop's
assembly spans 100 instructions with three folded vector reloads. The
packed loop spans 101 instructions with four folded vector reloads, while
the palette accesses remain in the epilogue. These are static counts.
Complete frame measurements also include that epilogue and framebuffer
stores.

A fresh set of three alternating trials on the M1 Pro measured the
previous renderer and the packed renderer after the matrix review.
Both use the same coordinates, shortcuts, and number of iterations for
each viewport. Medians below are medians of the per-trial results.
The timings end after frame generation, including any readback.

| Viewport and mode | Previous median | Packed median |
| --- | ---: | ---: |
| 640 × 360 reset, sequential CPU | 11.109 ms | 4.187 ms |
| 640 × 360 reset, parallel CPU | 2.308 ms | 1.419 ms |
| 640 × 360 reset, SIMD | 1.231 ms | 1.286 ms |
| 640 × 360 reset, GPU | 0.649 ms | 0.565 ms |
| 1920 × 1536 maximum boundary, SIMD | 10.600 ms | 10.878 ms |

At the maximum boundary, individual SIMD trial medians ranged from
9.925 to 13.059 ms before and from 10.238 to 11.285 ms after. The
median of the per-trial p90s was 11.428 ms before and 11.809 ms
after. The overlapping ranges limit attribution of the small median
difference to any particular instruction or memory operation.

### Completed presentations after the typed renderer changes

The production GPU window, instrumented in a scratch copy after
`86aa4953`, ran at 1920 × 1536 on the 120 Hz M1 Pro display. It counted
360 newly rendered presentations after 16 warmup frames per viewport and
synchronization mode. Timing includes generation, texture upload and SDL
presentation. The harness checked the drawable dimensions and completion
of each frame before recording its interval.

| Viewport | Sync off FPS | Sync on FPS | Sync off p99 | Sync on p99 |
| --- | ---: | ---: | ---: | ---: |
| Reset | 119.902 | 120.036 | 9.378 ms | 9.178 ms |
| Boundary, 4× | 119.842 | 120.001 | 9.310 ms | 9.406 ms |
| Boundary, 16× | 120.004 | 119.715 | 9.191 ms | 9.669 ms |
| Boundary, 100× | 119.976 | 119.757 | 9.254 ms | 9.487 ms |
| Boundary, 2,400× | 120.026 | 119.984 | 9.149 ms | 9.369 ms |
| Interior, 2,400× | 120.016 | 119.716 | 9.196 ms | 9.470 ms |
| Exterior, 2,400× | 119.981 | 119.892 | 9.179 ms | 9.459 ms |

The largest observed interval was 14.477 ms, at the 100× boundary with
synchronization off. Disabling synchronization left the window near the
same presentation cadence.

### Interactive renderer stress

With a physical GPU and an SDL-capable display, run:

```sh
nix develop --command zig build
nix develop --command sh runtime/tests/gpu_runtime/mandelbrot_interaction.sh
```

The harness copies the example and drives its SDL event queue for two minutes.
It changes renderer mode and window size, zooms to the viewport limit,
zooms out, pans, and resets. It checks actual completed presentations in all
four renderer modes and observes the changed drawable sizes. The baseline
completed 1,472 view changes and 1,472 resize presentations on the M1 Pro.
At `f34cb064`, it completed 2,366 of each. The latter run recorded 3,552
presentations each in GPU, SIMD and parallel CPU modes, and 3,546 in
sequential CPU mode.

### Small and irregular typed tensor shapes

The [irregular shape fixture](../runtime/tests/gpu_runtime/numerical_irregular.lin)
checks exact result bits for 35 public GPU operations. Typed zip and outer map
use the same Float32 arithmetic and return UInt32 words. Ordered reduction
compares a Float32 result with an independent scalar implementation of the
specified tree. The cases cover empty axes in either position, one element,
partial 64-lane workgroups, odd rectangular shapes, and an outer map with
65,537 rows. Empty reduction also checks that storing the initial value
preserves its signaling NaN bits.

Three M1 Pro runs used the production runtime and the same optimized fixture.
Each shape retained its uploaded inputs, discarded eight warmups, and stored
31 timing samples before printing. Stage medians and p90 are medians of the
three per-run statistics, in microseconds. Completion starts at the public
operation call and includes allocation, dispatch and the wait. Readback
includes allocation of the owned host snapshot. CPU reference calculations
and output comparisons are outside both intervals. The first warmup and
last sample of each case matched the host word for word in every trial.

| Operation and input shape | Completion median | Completion p90 | Readback median |
| --- | ---: | ---: | ---: |
| Zip, 1 × 1 | 266 | 411 | 1 |
| Zip, 63 × 1 | 244 | 344 | 1 |
| Zip, 64 × 1 | 270 | 336 | 1 |
| Zip, 65 × 1 | 275 | 320 | 1 |
| Zip, 17 × 19 | 275 | 362 | 1 |
| Outer, 1 × 1 | 248 | 312 | 1 |
| Outer, 65 × 3 | 273 | 356 | 1 |
| Outer, 5 × 257 | 277 | 335 | 1 |
| Outer, 3 × 65,537 | 678 | 865 | 20 |
| Reduce, 0 values | 269 | 320 | 1 |
| Reduce, 65 values | 285 | 358 | 1 |
| Reduce, 257 values | 302 | 369 | 1 |
| Reduce, 65,539 values | 801 | 894 | 1 |

Empty zip and outer maps submit no work and measured at most 1 µs at p90.
Reduction still dispatches to produce its scalar output on an empty input.
The 63-, 64-, and 65-element cases vary by tens of microseconds, with
overlapping trial tails. The results characterize completed operations on
these shapes without establishing a threshold for choosing a GPU backend.

Run the fixture with `--profile` to capture both timings as CSV. Its default
invocation runs each correctness case once.

```sh
work=$(mktemp -d)
linea build -O3 runtime/tests/gpu_runtime/numerical_irregular.lin -o "$work/irregular"
for trial in 0 1 2; do
    "$work/irregular" --profile > "$work/trial-$trial.csv"
done
```

## Post-review qualification, 2026-12-03

The Apple M1 Pro renderer and numerical comparisons used compiler source
`772631ec`. Commit `1e8d33a3` subsequently reused the production entry
substitution in the standalone shader tests. It emits the same production
entry text and fixes the standalone test module's names and workgroup widths.
The standalone test then passed 11,448 checks, including 129 tree reductions,
6 reductions with counted calls, 29 elementwise operations and 22 matrix
products. Offline shader validation passed.

The portable UInt32-to-Float32 image executed 1,048,579 conversions on
the M1 Pro with zero bit differences against the CPU under round-to-nearest,
ties-to-even. The samples included zero, the limits of exact integer
representation, halfway cases and the upper end of the UInt32 range.
The same device executed 420,418 binary64 divisions through the exact
integer implementation with zero mismatches or output guard writes.
The native Float64, mixed Float32/Float64 and Float32 denormal-preserving
profiles still require a capable physical device for execution qualification.

### Matched renderer generation

The GPU comparison measures complete host-visible RGBA generation at
1920 × 1536, including completion and readback. Each implementation used
the same coordinate axes, iteration limit, color table and viewport shortcuts.
Three alternating trials per implementation measured 65 frames per viewport
after 16 warmups. The independent strict Metal control and Linea both
matched the scalar renderer's RGBA in every viewport. The reported
medians exclude SDL upload and presentation.

| Viewport | Strict Metal (ms) | Linea (ms) | Linea overhead |
| --- | ---: | ---: | ---: |
| Reset | 0.932 | 0.895 | −4.0% |
| Boundary 4× | 0.831 | 0.886 | +6.6% |
| Boundary 16× | 0.967 | 1.012 | +4.7% |
| Boundary 100× | 1.442 | 1.427 | −1.0% |
| Boundary 2,400× | 2.116 | 2.009 | −5.1% |
| Interior 2,400× | 0.651 | 0.687 | +5.5% |
| Exterior 2,400× | 0.708 | 0.778 | +9.9% |

At the exterior viewport, a separate Linea stage probe measured median
dispatch and completion of 0.455–0.462 ms across three runs and readback
of 0.265–0.267 ms. The separately instrumented medians describe that
probe's stages. The matched table measures the full frame independently.

For the SIMD comparison, both implementations used eight available workers,
the same coordinate axes and palette, and the same per-point analytic tests.
Whole-viewport shortcuts and cycle detection were disabled to compare
equivalent work. The direct-write comparison used an ordinary checked
borrowed writer for complete tiles. All three implementations matched every
RGBA byte at all seven viewports in three alternating trials. This table
reports complete generated frame medians from 65 samples per trial.

| Viewport | SIMD control (ms) | Linea SIMD (ms) | Checked direct writes (ms) |
| --- | ---: | ---: | ---: |
| Reset | 1.530 | 2.427 | 2.137 |
| Boundary 4× | 1.485 | 2.177 | 1.912 |
| Boundary 16× | 2.635 | 2.903 | 2.604 |
| Boundary 100× | 6.117 | 5.202 | 4.917 |
| Boundary 2,400× | 11.299 | 8.508 | 8.352 |
| Interior 2,400× | 0.337 | 1.402 | 1.217 |
| Exterior 2,400× | 0.528 | 1.867 | 1.590 |

The direct-write variant ran in a qualification copy. Production continues
to use the same rendering code. The compiler can write proven complete SIMD
results into fresh return storage. Automatically forwarding an existing,
caller-owned framebuffer requires a proof of the destination extent and
write effects through the call, including partial tiles.

### Strict numerical workloads

Matched Metal controls ran the same matrix classification and fallbacks,
ordered reduction tree, and correctly rounded Float32 division. Timings run
from submission through completion with resident inputs and reused pipelines.
Host readback and the independent CPU comparisons are outside the timed
interval. The matrix comparison used three alternating trials. Reduction
and division used five. Every checked output matched the CPU. Times are in
milliseconds. Overhead compares the completion medians.

| Configuration | Linea median | Metal median | Linea p90 | Metal p90 | Median overhead |
| --- | ---: | ---: | ---: | ---: | ---: |
| Matrix 512, edge | 2.261 | 2.282 | 2.311 | 2.319 | −0.9% |
| Matrix 512, normal | 1.192 | 1.079 | 1.231 | 1.290 | +10.5% |
| Matrix 1,024, edge | 14.643 | 14.660 | 14.724 | 14.725 | −0.1% |
| Matrix 1,024, normal | 7.083 | 6.950 | 7.159 | 7.014 | +1.9% |
| Reduction 73, mixed | 0.253 | 0.225 | 0.279 | 0.240 | +12.4% |
| Reduction 73, normal | 0.257 | 0.228 | 0.285 | 0.247 | +12.7% |
| Reduction 65,539, mixed | 0.450 | 0.414 | 0.466 | 0.470 | +8.7% |
| Reduction 65,539, normal | 0.451 | 0.407 | 0.465 | 0.430 | +10.8% |
| Reduction 1,048,576, mixed | 3.058 | 3.001 | 3.117 | 3.050 | +1.9% |
| Reduction 1,048,576, normal | 3.056 | 3.007 | 3.104 | 3.053 | +1.6% |
| Division 65,539, mixed | 0.277 | 0.251 | 0.308 | 0.271 | +10.2% |
| Division 65,539, normal | 0.277 | 0.254 | 0.304 | 0.275 | +8.7% |
| Division 1,048,576, mixed | 0.388 | 0.347 | 0.410 | 0.366 | +11.8% |
| Division 1,048,576, normal | 0.387 | 0.347 | 0.408 | 0.360 | +11.6% |

### Completed presentations

The window rendered 720 newly computed frames after 16 warmups for each
viewport and synchronization setting, at the native 1920 × 1536 drawable
size. SDL reported the requested synchronization setting and a 120 Hz
display in every run. Cadence came from consecutive completed
presentations. It includes GPU work, host readback, texture upload and
presentation, with the application's normal overlap.

| Viewport | Sync off FPS | Sync on FPS | Sync off p99 (ms) | Sync on p99 (ms) |
| --- | ---: | ---: | ---: | ---: |
| Reset | 119.986 | 119.878 | 9.404 | 9.467 |
| Boundary 4× | 119.896 | 119.999 | 9.452 | 9.367 |
| Boundary 16× | 119.997 | 119.985 | 9.460 | 9.464 |
| Boundary 100× | 119.990 | 119.998 | 9.374 | 9.403 |
| Boundary 2,400× | 119.994 | 120.000 | 9.475 | 9.477 |
| Interior 2,400× | 119.933 | 119.892 | 9.382 | 9.398 |
| Exterior 2,400× | 119.875 | 119.769 | 9.427 | 9.432 |

The longest interval was 11.652 ms, at the exterior viewport with
synchronization enabled. The texture upload took 11.145 ms in that
interval. Disabling SDL synchronization retained the same display
cadence. Presentation at 200–300 FPS needs a setup that permits it.

## Dependent execution and measured planning

The signed runtime `f579b9f3` uses the same timing and profitability
policy for matrix and elementwise candidates. A cold plan warms each
eligible candidate once and takes three measurements per candidate.
Optional preparation requires a measured regular cost that could recover
the preparation within the sampling window and enough completed regular
work to pay that cost. Cache residency is checked again for each decision.
An evicted optional pipeline must be funded again even for a calibrated
winner. If the budget is short, the regular path keeps running and an
isolated regular request contributes to the budget. Cache residency is a
snapshot because a concurrent preparation can change the cache before
acquisition. An overlapping reservation invalidates the sample.
The runtime reopens calibration when the sampled incumbent loses its
previously measured advantage. Matrix numerical evidence remains specific
to input generations and is verified independently of timing.

The cache-eviction regression trains a workgroup choice, evicts its
pipeline, and checks that four ordinary requests replenish the budget
before exactly one rebuild. The mock failure and reuse suites passed
490 and 261 cases under UBSan. The local M1 Pro numerical gate passed
11,448 checks including reductions, elementwise kernels and matrix products.

A recoverable optional recording or fence-preparation failure reuses the
buffer reservation and prepares one ordinary dispatch. Queue submission
is a single attempt. A terminal failure prevents reuse.

One native worker settles a dependent chain in queue order. The Vulkan
fault harness held the head of each chain of 2, 16, 128 and 1,024 maps
pending and checked that a different worker could finish an unrelated
submission. The chain cases covered rejected submissions, early and late
device loss, abandonment and arena teardown. The 1,024-stage mock held
5,129 live mock Vulkan objects while all its commands were queued.
The reworked runtime used 2,055 host allocations, down from 3,078 in
the comparable former-runtime run. The real M1 Pro also returned exact
downloaded values for all four depths using arena-backed tensors through
the public pending map API.

On AArch64 Ubuntu 24.04, kernel `6.8.0-134-generic`, the signed runtime
passed 436 fault cases and five 207-case reuse runs under each of
ThreadSanitizer plus UBSan and leak-enabled AddressSanitizer plus UBSan.
Both runs used pinned Zig 0.16.0, Clang 21.1.8 and Vulkan headers.
They reported zero sanitizer failures.

On the M1 Pro, the proof consolidation candidate based on `a7706b12`
passed 443 GPU fault and lifetime cases and 214 recording and worker
reuse cases with the default undefined-behavior sanitizer traps. The
AddressSanitizer harness stalled during shadow-memory initialization
before entering the test program. A minimal program linked against
Apple Clang's AddressSanitizer also stalled before its main function.
The local run therefore provides no AddressSanitizer result for this
candidate.

On the same M1 Pro running macOS 27.0 (26A428), the signed tip `a37a47d3`
built both GPU runtime harnesses with ThreadSanitizer. Both runs exited
with `SIGSEGV` before any test output. A standalone C program that writes
a marker at the start of `main` also exited with `SIGSEGV` before writing
the marker with either Nix Clang or Apple Clang and `-fsanitize=thread`.
The uninstrumented control reached `main` and exited successfully. The
results repeated outside the sandbox. This host produced no
ThreadSanitizer qualification result for the current runtime.

### Explicit fusion against eager execution

Three paired M1 Pro trials used pre-uploaded Float32 tensors and the same
ordinary functions. Each trial measured 31 completed results after 12
warmups, alternating the order of the two implementations on each sample.
The timed region includes job creation, device dispatch, synchronization,
and intermediate release. It ends before readback. Every result matched
the exact scalar oracle at the bit level.

| Workload | Shape | Eager (ms) | Fused (ms) | Eager/fused |
| --- | --- | ---: | ---: | ---: |
| Mapped reduction | 73 | 0.604 | 0.284 | 2.13× |
| Mapped reduction | 65,539 | 0.990 | 0.636 | 1.56× |
| Mapped reduction | 1,048,576 | 3.022 | 2.555 | 1.18× |
| Matrix epilogue | 16 × 7 × 32 | 0.562 | 0.273 | 2.06× |
| Matrix epilogue | 128 × 128 × 128 | 0.675 | 0.363 | 1.86× |
| Matrix epilogue | 512 × 512 × 512 | 2.668 | 2.836 | 0.94× |

The 512-square paired trials ranged from 0.70× to 1.17×. In that revision,
the eager product could use a classified tiled kernel and the fused product
used the ordinary ordered kernel with the epilogue at its output. Less
dispatch work does not establish a benefit for every matrix shape.

### Eager and dependent map chains

An additional paired run released each eager intermediate as soon as its
successor completed, so the eager path could reuse storage. The dependent
path queued the same maps and waited for the last result. Inputs stayed
resident. Three alternating trials measured 15 results after eight
warmups per shape. The timer covers enqueue through completion, with
intermediate release. Downloads and bit comparisons are outside that
interval. Every output matched the expected value.

| Elements × stages | Eager (ms) | Dependent (ms) | Eager/dependent |
| --- | ---: | ---: | ---: |
| 73 × 2 | 0.586 | 0.329 | 1.78× |
| 73 × 16 | 4.386 | 1.037 | 4.23× |
| 73 × 128 | 30.836 | 6.044 | 5.10× |
| 65,539 × 16 | 3.985 | 1.051 | 3.79× |

The same dependency queue accepts a heterogeneous binary map through
`Pending.then_zip`. Its shape must match the pending result and both
inputs must belong to the same device. The right tensor's arena stays
borrowed while the chain is pending. Waiting releases the right arena's
borrow and returns the result in the left allocation domain.
Physical tests cover mixed types, empty inputs, shape and device errors
and a right-arena reset before reading the completed result.
Runtime `33ab4d78` passed all 439 fault cases and 1,050 reuse cases under
each of Linux TSan plus UBSan and leak-enabled ASan plus UBSan, with zero
reports.

Ordinary function composition inside an elementwise entry, mapped
reduction and matrix epilogue each eliminate intermediate tensors at
their respective boundaries. Queued map and zip stages preserve
intermediate device storage and separate dispatches. A pipeline that
crosses a matrix or ordered reduction boundary outside the explicit
fused operations still completes that operation before building its
consumer. Arbitrary eager calls expose allocation and failure boundaries.

### Heterogeneous composition across a reduction

A matched M1 Pro probe combined two resident Float32 tensors through a
map to UInt32 bits, a heterogeneous zip back to Float32, a Float32 map
and an ordered subtraction reduction. It ran three ways through the
public API. The eager version completed four operations. The dependent
version queued the first three with `submit_map`, `then_zip` and
`then_map`, then waited before reducing. Both materialized three
intermediate tensors. The composed version used an ordinary lambda in
`zip_with` and then `reduce_map`. It dispatched twice and materialized
only the zip output.

Each of three runs measured 19 samples per strategy and shape after
three warmups, rotating the strategy order. Times cover dispatch through
completion with resident inputs, excluding upload and download. An
independent CPU implementation followed the specified 64-lane reduction
tree and matched the result bits on every trial. Inputs included negative
zero and the smallest positive subnormal.

| Elements | Eager | Dependent | Composed |
| ---: | ---: | ---: | ---: |
| 73 | 1.208 ms | 0.725 ms | 0.616 ms |
| 65,539 | 1.704 ms | 1.128 ms | 1.409 ms |
| 1,048,576 | 4.390 ms | 4.284 ms | 6.631 ms |

The table shows medians of the three run medians. With one million
elements, a separate stage-timed run measured 0.662 ms for the composed
zip and 6.813 ms for the mapped reduction through completion. The
dependent prefix took 0.926 ms and the plain reduction took 3.379 ms.
The emitted reduction uses one workgroup of 64 invocations. Mapping in
that workgroup puts extra work in each lane's ordered fold. A separate
elementwise dispatch spreads the map across the device. A more general
deferred pipeline needs the freedom to materialize a stage when fusing
it would restrict parallelism, while preserving the specified reduction
order. The measured pending implementation queued the elementwise prefix
and waited before reducing. The subsequent dependent reduction and matrix
methods retain one submission boundary per stage.

### SIMD work partition

A qualification copy held SIMD code, worker count (eight), coordinate
generation and output extent fixed. It changed only the maximum number
of row batches per worker. The three batch counts ran in rotating order
across three trials with 65 generation measurements per viewport.
Every configuration matched every RGBA byte from the original
qualification. Whole-viewport shortcuts and cycle detection were disabled
as in that comparison. The medians include worker scheduling and balancing,
coordinate preparation, numerical execution and framebuffer writes.

| Viewport | 1 batch/worker (ms) | 4 batches/worker (ms) | 12 batches/worker (ms) |
| --- | ---: | ---: | ---: |
| Reset | 3.775 | 2.967 | 3.204 |
| Boundary 4× | 3.745 | 2.733 | 2.842 |
| Boundary 16× | 4.926 | 3.735 | 3.774 |
| Boundary 100× | 8.814 | 7.119 | 6.935 |
| Boundary 2,400× | 14.273 | 11.528 | 11.189 |
| Interior 2,400× | 1.605 | 1.394 | 1.680 |
| Exterior 2,400× | 2.729 | 2.226 | 2.406 |

Relative to 12 batches, four saved 7.4% at reset, 17.0% in the interior
and 7.5% in the exterior. Four increased maximum-boundary generation time
by 3.0%. The row partition affects lightweight frames measurably, and more
batches can help balance the expensive boundary. The broader gap on cheap
frames includes other work. The production partition remains unchanged.

Compiler commit `781e6361` removed an explicit 1,024-byte tile-join copy
from each generated CPU rendering path. All seven viewports matched every
RGBA byte in three paired trials. Reset improved in all three pairs, by
2.1–13.0%. The maximum-boundary pairs ranged from a 2.1% improvement to
a 14.1% slowdown. The timing variation prevents attributing a consistent
deep-zoom change to removing the copy. The production tile-to-framebuffer
write still uses its checked consumer.

### Native-resolution retest after the runtime review

The production compiler and runtime at `b0a7d170` were retested on the Apple
M1 Pro. The two following commits changed conformance fixtures and the
conformance rewriter. Renderer and numerical binaries used the same source
algorithms and exact-output checks as the earlier qualification. Frame
medians cover generation through host-visible pixels at 1920 × 1536 and
exclude SDL upload and presentation.

| Viewport | Strict Metal (ms) | Linea GPU (ms) | Matched SIMD control (ms) | Linea SIMD (ms) |
| --- | ---: | ---: | ---: | ---: |
| Reset | 1.031 | 0.939 | 1.860 | 2.857 |
| Boundary 4× | 0.906 | 0.947 | 1.777 | 2.571 |
| Boundary 16× | 1.060 | 1.116 | 3.153 | 3.427 |
| Boundary 100× | 1.481 | 1.522 | 7.307 | 6.242 |
| Boundary 2,400× | 2.104 | 2.104 | 13.522 | 10.169 |
| Interior 2,400× | 0.690 | 0.695 | 0.392 | 1.595 |
| Exterior 2,400× | 0.702 | 0.807 | 0.621 | 2.189 |

The 14 strict matrix-product, reduction, and division configurations ranged
from 7.2% faster to 14.2% slower than Metal at the median. The generated
shader images for these workloads were byte-identical to the previous
qualification. The application measured 720 completed presentations per
viewport and synchronization mode, with cadence from 119.978 to 120.008 FPS.
The deepest viewport measured 119.983 FPS with synchronization off and
119.993 FPS with synchronization on, with p99 intervals of 9.495 and
9.486 ms. SDL reported a 120 Hz display in every run.

The fault harness held each dependent chain's head while queuing the rest.
One native worker settled the chain, and an unrelated submission finished
on a second worker. The physical M1 Pro timing uses one warm pass and five
measured passes over three Float32 inputs in an arena per chain. The timer
ends at `wait()` before download, and every output matched the scalar value.

| Stages | Live mock Vulkan objects | Live host allocations in fault harness | M1 Pro median enqueue through completion (ms) | M1 Pro median terminal wait (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 2 | 17 | 10 | 0.390 | 0.279 |
| 16 | 87 | 38 | 1.245 | 0.865 |
| 128 | 647 | 262 | 8.312 | 1.732 |
| 1,024 | 5,129 | 2,055 | 53.124 | 2.601 |

The retained objects and allocations grow with queued dispatches. The fault
harness verifies teardown and rejection paths while holding completion and
scans its mock objects during pool destruction. Its wall times include those
checks.

### Resource bounds and submission batching

Each nonempty map in the held-head fixture retains five Vulkan objects
for its recording: a descriptor pool and set, a command pool and buffer,
and a fence. It also retains one host submission record and reserves one
arena view. The fixed cost is two device-management objects, three shared
pipeline objects, and two objects per arena block. Host allocations include
the device, arena, pipeline, worker, initial view, and one record per block.
With `N` stages and `B` blocks this gives `5N + 5 + 2B` mock objects and
`2N + 5 + B` tracked host allocations. Each four-byte tensor begins at a
64-byte cache-atom boundary in the mock. The 1,025 views at depth 1,024
therefore need two blocks, accounting for the measured 5,129 and 2,055.

A bounded recording pool could retain one synchronous queue acceptance and
one fence per `then_map` or `then_zip` while limiting the number of live
recordings. At capacity the caller would park until a slot retires. Credit
must be acquired before allocating a job record or taking buffer pins.
Pre-submit rejection returns it after cleanup. An accepted job returns it
after fence settlement and resource teardown permit reuse. Even an empty
dependent stage can hold a host submission record. A per-chain share and
capacity reserved for independent submissions would preserve the unrelated-progress case
when one chain's head is held. Sharing descriptor and command pools among
slots can reduce constructor calls. Whole-pool reset requires every command
buffer or descriptor set in that pool to finish, so pool pages must retire
as a unit or reuse slots individually after completion.
[Vulkan command pool reset](https://docs.vulkan.org/refpages/latest/refpages/source/vkResetCommandPool.html),
[Vulkan descriptor pool reset](https://docs.vulkan.org/refpages/latest/refpages/source/vkResetDescriptorPool.html).

This bounds in-flight job records and recordings. Completed job records
can still be held by callers. Arena views remain charged to the current
allocation epoch and their metadata survives until reset. System buffers
likewise need a separate byte bound if tensor sizes vary. Queue admission
still happens separately for each nonempty append. Each append can return
its own allocation, preparation and submission errors, and a caller may
wait on any prefix. One Vulkan submit with several commands has one return
status and one terminal fence. Later calls from a
sequential caller cannot contribute commands before an earlier append has
returned its acceptance.
[Vulkan queue submission](https://docs.vulkan.org/refpages/latest/refpages/source/vkQueueSubmit.html).

An explicit deferred pipeline could expose separate append and submit
boundaries. Appends can validate types, dimensions, device identity and
admitted kernels as the pipeline is assembled. Submit can allocate scratch
and prepare or queue bounded batches. Each batch could record several
dispatches and the required barriers in one primary command buffer, with
one fence per submission and separate bindings whenever stages differ.
A batch queue failure has a batch-level status. Already accepted batches
keep their pins through confirmed completion or device loss, including
when the caller drops the pending result or a later batch fails.

For a deferred linear chain, two suitably sized private storage ranges
can alternate across map and zip stages. A general pipeline needs the last
consumer of each intermediate before reusing its range. External inputs
remain borrowed and pinned as required, including right operands from
other arenas. Rank and element widths must follow every stage, and the
published result must remain in its specified allocation domain. The
current AOT backend can batch existing admitted kernels even when the
caller assembles a pipeline at runtime. Generating a single shader across
several stages requires the compiler to establish the participating
functions at build time and preserve stage rounding, conversions and any
ordered reduction or matrix accumulation. Eager operations expose their
allocation and error boundaries, so storage reuse and omitted intermediate
allocations belong in an explicit composition contract.

#### Bounded chains and batched dispatch on M1 Pro

Two probes ran 1,024 dependent maps that each add one to a Float32 element.
Both used the same 73- and 4,099-element inputs. Each configuration had
one warmup and nine measured trials with rotated configuration order.
Every trial compared every downloaded word with the expected bit pattern,
outside the timed interval. Timings include recording, submission and
waiting. The compiler regression suite was running on the same host.

The production probe uploaded the input into a fresh arena before timing.
It chained up to the specified number of maps with `then_map` before
waiting, then started the next segment from the completed output. It
still made 1,024 Vulkan submissions. The segment size bounds the chain
depth presented to the runtime between waits. Arena storage stays
charged until the arena resets, so this does not bound arena bytes.

The direct Vulkan probe reused the compiled guarded explicit-FMA
`linea_map` shader with 64 threads per workgroup. It alternated two
private buffers and reused two descriptor sets, one command buffer and
one fence. It recorded all dispatches in a batch with compute barriers
between stages and used a single queue submit and wait per batch.
Pipeline and buffer allocation were outside the interval. This probe
isolates batching with reusable storage. It bypasses public operation
ownership and failure handling.

| Maps per segment or batch | Vulkan submits in batching probe | Production 73 | Production 4,099 | Batched Vulkan 73 | Batched Vulkan 4,099 |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1,024 | 211.125 ms | 221.422 ms | 232.493 ms | 234.365 ms |
| 16 | 64 | 58.324 ms | 58.862 ms | 37.230 ms | 37.074 ms |
| 64 | 16 | 50.007 ms | 49.921 ms | 28.770 ms | 28.441 ms |
| 256 | 4 | 44.125 ms | 45.778 ms | 30.205 ms | 30.116 ms |
| 1,024 | 1 | 40.671 ms | 41.210 ms | 29.821 ms | 29.803 ms |

At 64 maps per production segment, median time rose by 23% for 73
elements and 21% for 4,099 compared with one unbounded segment. That
limits the chain to 64 dispatches between waits. The direct probe's
64-map batches were 8.08× and 8.24× faster than its single-map
submissions. Its absolute times omit the runtime's ownership and failure
handling, so they cannot predict the speedup of a public deferred
pipeline. The fastest batch size is a result for this workload and
device.

### Rectangular fused products and signed conversions

The classified Float32 matrix image now supports a callable epilogue for
four-byte outputs. The emitted-image check follows the value written at
each output store back to the epilogue call. It covers the four tiled
stores and the ordinary store in each guarded image. The M1 Pro fixture
matched the signed output bits for repeated 512 × 512 by 512 × 528
products, including exceptional rows and inputs above and below the
classifier's magnitude bound. The fixture checks the returned words
independently of which recording the planner selects.

A matched 512-square probe used resident inputs, the production runtime
and the same negation epilogue. Every trial compared all 262,144 output
words before timing. Two trials per compiler alternated eager and fused
requests and measured 65 of each after 16 warmups per path. The earlier
fused medians were 2.309 and 2.241 ms. The new fused medians were 3.196
and 2.375 ms. The eager medians also varied by trial, from 1.667 to
3.777 ms across both compilers. These timings do not establish a throughput
improvement.

A recording-level probe on the M1 Pro isolated the source of the difference.
It used one emitted guarded explicit-FMA shader for a Float32-to-UInt32
negation epilogue. A temporary copy of the runtime selected one of the two
production recordings while retaining geometry checks and the device
classifier. The classifier's indirect arguments verified whether it ran
the tiled or regular entry. The timer covered dispatch preparation through
fence completion. Classifier witness and output readback followed the
timed interval.

Each of three runs alternated both recordings with four warmups and 15
timed requests per recording and shape. Every output matched the bits
from the CPU's independently rounded dot product and negation. The
inputs in the rejection case included the smallest positive subnormal.

| Rows × inner × columns | Classifier outcome | Regular | Classified recording |
| --- | --- | ---: | ---: |
| 512 × 512 × 512 | Tiled | 3.136 ms | 1.706 ms |
| 512 × 511 × 528 | Tiled | 2.679 ms | 1.426 ms |
| 512 × 512 × 512 | Regular | 2.225 ms | 2.352 ms |

These medians of run medians show a 1.84–1.88× speedup for admitted
inputs and a 5.7% cost for classification when inputs are rejected.
The production planner's selection and warmup costs are outside this
comparison.

The GPU signed-conversion fixture matched CPU Float32 bits on the M1 Pro,
including both signs at halfway points and both Int32 limits. The shader
inspection checked the portable magnitude conversion, the guarded signed
conversion and the Float64 conversion image without Int64 capability.
Float64 execution of this conversion still requires a capable GPU.

### Borrowed destination overlap and alignment

The expanded native harness swept 545 offsets, from −272 to +272 bytes,
across the complete 256-byte producer result. Three seeded passes ran
against both the scalar and SIMD entries at `-O0` and `-O3`, for
6,540 invocations. The independent reference rounded the product before
adding the bias and canonicalized computed NaNs. Inputs included signed
zeros, subnormals, infinities and NaNs, along with generated Float32
bit patterns.

All invocations matched the entire backing allocation, including bytes
outside the destination. The instrumented SIMD entry used direct
forwarding only for aligned disjoint ranges. The transcript also
matched scalar and SIMD diagnostics for short destinations, oversized
indices, and failures before, during and after private production.

The indexed candidate with these changes also passed the ownership
soundness gate. The 1,989 matrix cells and 35 part-move cells all
refused the live observation and ran clean after the observation
ended. All 16 generated storage programs agreed across six
optimization levels, and all 60 generated mutations were refused.
The standalone signed tip `3befcaa2` passed all eight GPU range
analysis unit tests under ReleaseSafe.

### Default-viewport SIMD after the aggregate lifetime fix

Two alternating comparisons used the same 640 × 360 Mandelbrot SIMD
benchmark and production runtime. The first conservative lifetime proof
restored a 1,024-byte tile copy at the conditional result join. In that
comparison the earlier medians were 1.187 and 1.199 ms and the medians
with the conservative proof were 1.273 and 1.278 ms.

Commit `5e3ee7fe` bounds each captured observation by a synchronous
closure call. Both emitted framebuffer writers share the two slots and
omit the tile copy. In a fresh alternating comparison, the conservative
compiler measured 1.254 ms in both runs and the scoped proof measured
1.241 and 1.224 ms. These runs cover the 640 × 360 reset viewport only.

### CPU partition and framebuffer costs

An offscreen 1920 × 1536 probe ran on the eight-core M1 Pro with six
performance and two efficiency cores. The executable used `-O3` and
the production runtime. The probe retained the coordinate axes and output
storage, disabled whole-frame shortcuts and periodic detection in the
renderer, and made no thread-affinity assignments. The current unfiltered
compiler suite ran concurrently, so these measurements reflect a shared
machine.

All four modes use the same view splits and task tree. The partition mode
observes each leaf's length without writing pixels. The contiguous fill
writes a constant pixel across each leaf. Cached tiles reuse one fixed
256-pixel tile and exercise the renderer's per-row and per-tile traversal
and destination writes. Render computes the tile colors normally. The
cached tile stays hot and has no per-tile numerical producer. These are
separately timed modes. Their medians are not additive components of a
render time.

The four viewports were reset, the analytic interior centered at
`(0, 0)`, an exterior view centered at `(2.8, 0)`, and a long-orbit
interior centered at `(-0.1225611668766536, 0.7448617666197442)`. The
last three used span `0.001`. Three process rounds rotated the 1-, 4-,
and 8-carrier order. Within each process, three trials rotated batch
limits and modes. Each trial used 16 warmups and 33 timed frames per
setting. The probe checked the entire output after each measured series
against the scalar frame, the expected fill or tile pattern, or the
unchanged buffer, as appropriate. The median of nine trial medians is
reported below.

| Carriers | Batches/carrier | Reset render (ms) | Analytic interior (ms) | Exterior (ms) | Long-orbit interior (ms) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 12.318 | 5.254 | 6.546 | 58.839 |
| 1 | 4 | 9.396 | 3.987 | 4.947 | 44.345 |
| 1 | 12 | 11.771 | 4.953 | 6.127 | 54.223 |
| 4 | 1 | 3.265 | 1.398 | 1.722 | 15.195 |
| 4 | 4 | 3.443 | 1.463 | 1.787 | 15.082 |
| 4 | 12 | 3.435 | 1.583 | 1.915 | 15.197 |
| 8 | 1 | 3.113 | 1.409 | 1.735 | 14.792 |
| 8 | 4 | 2.651 | 1.290 | 1.505 | 11.480 |
| 8 | 12 | 2.887 | 1.576 | 1.790 | 11.406 |

The eight-carrier probe separated the following costs. Each range spans
the four viewport medians for that mode.

| Batches/carrier | Partition (ms) | Contiguous fill (ms) | Cached tiles (ms) |
| ---: | ---: | ---: | ---: |
| 1 | 0.139–0.150 | 0.568–0.586 | 0.565–0.580 |
| 4 | 0.446–0.460 | 0.637–0.669 | 0.647–0.657 |
| 12 | 1.115–1.156 | 1.186–1.217 | 1.174–1.211 |

At eight carriers, raising the batch factor from four to twelve more than
doubled the partition-only median at every viewport. Cached-tile and
contiguous-fill medians were close at the same partition. At the exterior
viewport, four batches per carrier rendered in 1.505 ms, compared with
1.790 ms for twelve. The nine trial medians ranged from 1.469 to 1.699 ms
for four and from 1.723 to 2.412 ms for twelve. In the long-orbit viewport,
four and twelve had similar render medians, 11.480 and 11.406 ms, with
overlapping trial ranges. At four carriers, one batch per carrier gave the
lowest median at reset, analytic interior, and exterior. The results support
using carrier count and expected work together when selecting granularity.
The production default was held fixed during qualification.


### Parallel checksum granularity

A second M1 Pro probe used `task.map` on 65,536 modular checksums with
one, four or eight carriers. Each job computed one contiguous chunk.
The uniform workloads used one or 64 updates per element. The skewed
workload used 253 updates per element in the first quarter and one in
the remainder, the same total updates as the 64-update uniform case.

Each of three rounds rotated carrier counts, chunk factors and
workloads. It used four warmups and 15 timed runs per configuration.
All 1,215 timed runs checked every chunk against its sequential
checksum, after timing. The timed interval includes `task.map` setup,
execution and collection. The input work list was allocated beforehand.
Compiler qualification ran concurrently on the host.

| Carriers | Chunks/carrier | One update (ms) | Uniform 64 updates (ms) | Skewed 64-update average (ms) |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 1 | 0.158 | 22.086 | 25.529 |
| 1 | 4 | 0.158 | 25.116 | 24.916 |
| 1 | 12 | 0.159 | 22.182 | 26.834 |
| 4 | 1 | 0.262 | 15.799 | 26.715 |
| 4 | 4 | 0.323 | 16.147 | 20.947 |
| 4 | 12 | 0.519 | 13.073 | 23.691 |
| 8 | 1 | 0.616 | 11.587 | 15.206 |
| 8 | 4 | 0.639 | 12.631 | 14.029 |
| 8 | 12 | 0.410 | 11.927 | 14.283 |

The values are medians of round medians. Parallel assignment cost more
than it saved for the one-update workload. With four carriers, splitting
the skewed work into 16 chunks reduced its median by 21.6% relative to
four chunks. The uniform 64-update case on those carriers saw its lowest
median at 48 chunks. Total operation count alone missed the effect of
where the work fell in the input. This probe and the renderer both show
why a general granularity decision needs the cost of a job and the
distribution of work across its partitions.

### Cost-guided disjoint CPU traversal

An offscreen 1920 × 1536 probe at `f0b60210` compared the production
12-batch SIMD renderer, even row partitioning, and `task.reduce_view_costed`
with either fresh or retained row estimates. All 680 timed frames matched the
scalar packed pixels. With eight carriers, sampling 12 columns per row
reduced the heaviest partition's measured recurrence-work proxy from
1.350 to 1.047 times ideal at reset and from 1.130 to 1.057 at the detail
viewport. Two samples per row increased those ratios to 1.596 and 1.783.

Compiler qualification ran concurrently. At eight carriers on the detail
viewport, the production median was 15.194 ms, the retained-estimate median
was 18.814 ms, and the fresh-estimate median was 22.040 ms. Building the
fresh estimates took a median 3.132 ms. Denser sampling improved the
recurrence-work balance in these probes. Elapsed time still favored the
production partitioner, which remains the renderer default.

### Automatic CPU traversal on fiber loops

The `bench/view_traversal.lin` probe timed a disjoint fill of 256 or
65,536 UInt32 elements on the M1 Pro. Each process preallocated its
destination for each case and checked every element after every sample.
Six processes alternated the old and new implementations in
old/new/new/old/old/new order. Each case used 32 warmups and 31 timed
calls. The numbers are medians of three process medians and cover
partitioning, worker preparation, writes, reduction and join.

| Carriers | Caller | Ranges before → after | 256 elements (µs) | 65,536 elements (µs) |
| ---: | --- | ---: | ---: | ---: |
| 1 | On the loop | 8 → 1 | 158 → 2 | 220 → 62 |
| 1 | Outside | 8 → 2 | 184 → 30 | 240 → 85 |
| 2 | On the loop | 8 → 2 | 178 → 24 | 215 → 85 |
| 2 | Outside | 8 → 3 | 190 → 57 | 211 → 98 |
| 4 | On the loop | 8 → 4 | 265 → 110 | 276 → 128 |
| 4 | Outside | 8 → 5 | 282 → 157 | 291 → 170 |

The small fills isolate scheduling cost. At two carriers with the caller
on the loop, the 256-element trial medians were 174–179 µs before the
change and 23–32 µs afterward. The probe does not measure framebuffer
generation or SIMD arithmetic throughput.

A follow-up isolated native fiber stack allocation in the same probe. One
instrumented run performed 1,392 maps, protections and unmaps. The calls took
0.89 ms, 1.02 ms and 5.35 ms in total, respectively. These are summed syscall
times, which may overlap across carriers. The runtime now retains a small
loop-local cache of idle default-size mappings with their guards intact.

With the planner and checked-storage probe held constant, six runs of each
runtime alternated in pairs. Each run checked all outputs and recorded 31
samples per configuration following 32 warmups. For a caller on four
carriers, the median of run medians moved from 107.5 to 90.0 µs for 256
elements and from 142.5 to 119.0 µs for 65,536. For a caller outside four
carriers, the same cases moved from 159.5 to 137.0 µs and from 174.5 to
163.0 µs. The timings cover a warmed cache on the M1 Pro. Native task
qualification was still in progress during the timing run.

The offscreen sampler also ran four paired trials per runtime at 1920 × 1536
with eight carriers and checked storage. All 2,240 frames including warmups
matched the serial image. Median automatic-even generation time moved from
0.694 to 0.657 ms in the analytic interior, 1.727 to 1.724 ms in the exterior,
and 3.095 to 3.073 ms at reset. The corresponding explicit 12-batch traversal
took 5.159 to 5.147 ms, 5.732 to 5.636 ms, and 6.062 to 5.956 ms. Most of the
gap between the two traversal policies remained with warmed mappings.

The `bench/task_fork_phases.lin` probe isolated a one-shot worker's result
handoff on the same M1 Pro. Inside a four-carrier loop, the median of six
process medians was 29 µs with a queued `UInt64` result and 16 µs with an
exclusive result slot lent to the worker. Preparation and start took about
1 and 8 µs in either case. Completion took 19 and 7 µs, respectively.
Outside that loop, total time was 34.25 versus 21 µs. The probe alternated
paths after 64 warmups and checked the result of each of 18,432 timed
invocations. Release-compiler qualification was active during the run.

The lent slot works for the probe's `UInt64`, which is `Shareable`.
A reduction only requires `R: Owned`, so its result may cross by move
through a session even when it cannot be written into a lent
`Option[R]` under [O-Cross]. The experiment isolates the completion cost
and leaves the existing reduction contract intact.

The checked traversal then used a combined final receive and join. The
result remains an owned session payload. The caller waits for both the
payload and worker completion, so an early send does not wake the joiner.
In six interleaved process pairs with the same checked runtime, a
256-element fill from outside a two-carrier loop moved from 64.5 to 45.0 µs
and from outside a four-carrier loop from 146.0 to 134.5 µs. Inside the
four-carrier loop the same fill took 88.0 and 87.5 µs. Native qualification
was active and process medians varied widely. Repeating six process pairs
after the standard-library suite finished gave 51.5 to 47.0 µs and 141.5 to
139.0 µs from outside the two- and four-carrier loops. On the four-carrier
loop the 256-element fill took 90.5 and 89.0 µs. Each run verified every
result. The quieter run puts the measured benefit at a few microseconds
for the small fill. The 2,031 standard-library tests also passed,
including the reduction that moves an owned, unshareable result.

The allocator control rebuilt both probes at `-O3` with the same compiler
and alternated production and checked storage in six process pairs on the
M1 Pro. Both builds checked their numerical results at the source level.
For a caller inside a four-carrier loop, the medians of process medians
were:

| Probe | Production (µs) | Checked storage (µs) |
| --- | ---: | ---: |
| One-shot worker with queued result | 6.0 | 30.0 |
| One-shot worker with lent result slot | 6.0 | 16.5 |
| Automatic traversal, 256 elements | 15.0 | 92.5 |
| Automatic traversal, 65,536 elements | 54.0 | 115.5 |

The checked-storage allocator protects each small allocation with virtual
memory and validates releases under a shared lock. A queued scalar result
uses an extra temporary on each end. The production timing did not
resolve a difference between the two one-shot return paths. The earlier
result-handoff gap therefore describes checked-storage performance. GPU
qualification was finishing during these trials.

A separate allocator control held the offscreen source, eight carriers
and `-O3` constant at 1920 × 1536. Six paired process runs checked all
3,360 frames, including warmups, against the serial renderer. The table
shows median generation time in milliseconds for the renderer's explicit
12 batches per carrier and the probe's automatic, evenly split traversal.

| Viewport | Explicit, production | Explicit, checked | Automatic, production | Automatic, checked |
| --- | ---: | ---: | ---: | ---: |
| Reset | 2.385 | 5.576 | 2.684 | 2.747 |
| Analytic interior | 1.135 | 4.722 | 0.477 | 0.607 |
| Exterior | 1.536 | 5.215 | 1.402 | 1.523 |
| Boundary detail | 5.126 | 7.373 | 6.313 | 6.450 |

Production storage changes the traversal ranking at reset and boundary
detail. The automatic traversal still leads in the interior and
exterior. Use the production results to assess work granularity. These
trials compare Linea traversal policies with the same inputs and do not
include a fresh native SIMD control.

The next production-only sweep rotated five explicit batch counts and
the automatic and retained-cost traversals at the same extent. The
analytic interior favored one batch per carrier (0.538 ms versus
1.183 ms for twelve). Boundary detail favored eight (6.954 ms versus
7.683 ms for one). Reset favored four (2.993 ms versus 3.145 ms for
twelve). These are medians of four process medians. Guide checks ran
concurrently. Every frame matched the serial reference.

The same policy contrast appeared in the unrelated checksum probe
`bench/view_granularity.lin`. On eight carriers, the single-update
workload took 0.140 ms with one range per carrier and 0.500 ms with
four. With work concentrated in the first eighth of the view, the same
choices took 4.449 and 1.537 ms. Automatic used eight ranges and took
0.145 and 4.447 ms, respectively. All four runs verified every element.
An execution-lane count alone cannot pick the useful granularity for
both kinds of work.

The checksum probe also timed the cost-guided planner with exact update
counts, supplied per element or in groups of 64. The estimates were built
before timing. The timed traversal still computed its cuts. On the skewed
workload, per-element and grouped estimates took 1.262 and 1.191 ms,
respectively, with eight ranges. Automatic even splitting took 4.449 ms.
Four explicit batches per carrier took 1.516 ms with 32 ranges. For the
cheap uniform workload, the grouped and per-element cases took 0.145
and 0.211 ms, while automatic took 0.146 ms. Grouping reduced the number
of estimates scanned from 65,536 to 1,024. Each of four runs verified all
outputs against serial evaluation. Guide checks were active.

A second control changed only the estimate resolution or placement on
the same skewed checksum. Exact 64-element estimates took 1.232 ms and
even splitting took 4.447 ms. Eight exact estimates could not split the
heavy eighth, and took 4.452 ms. Rotating the 64-element estimates by an
eighth put the estimated heavy region at the opposite end of the view
and took 4.575 ms. Four explicit batches per carrier took 1.518 ms. All
eight-range paths produced identical checksums. These medians of four
process medians show that estimate placement and the smallest splittable
unit both affect balance. Guide checks were active.

Six subsequent production-only process runs, after the guide walk
stopped, found 0.483 ms for one batch versus 1.144 ms for twelve at the
analytic interior. At reset and boundary detail, four batches took
2.215 and 5.011 ms, versus 2.370 and 5.139 ms for twelve. Those are medians
of process medians. Every output matched the scalar reference. The checksum
probe likewise favored one batch on cheap work (0.128 ms) and more batches
on skewed work (1.476 ms at eight versus 4.333 ms at one). This validates
the workload dependence with the production allocator and without competing
guide work.

An exhaustive check of the production traversal used
[`bench/view_cut_quality.lin`](../bench/view_cut_quality.lin). It verified
legal contiguous coverage and a peak estimated cost at most that of even
splitting for all 71,280 inputs. With a one-unit minimum, 2,193 of 29,403
plans exceeded the exact optimum, by at most two estimate units. With
larger minima, 930 of 41,877 plans exceeded it, by at most four estimate
units. The oracle enumerates legal boundaries independently of the planner.
It measures the quality of the cuts for known estimates.

A separate one-unit-minimum Linea experiment computed prefix sums, searched
for the smallest feasible peak, and reconstructed the cuts. At a given peak,
a binary search finds the farthest boundary reachable from each start. Taking
that boundary minimizes the number of ranges needed because the estimates are
nonnegative. Reconstruction leaves one unit for each remaining range. The
prototype matched the exhaustive optimum and preserved coverage in all
29,403 one-unit-minimum cases. A C feasibility probe also matched the optimal
peak for all 41,877 cases with larger minima, using reachable boundaries for
each range count. That probe computed the peak only.

The timing experiment ran both strategies through the same scoped task
traversal, with the public receive and close operations. Each configuration
ran six processes with 28 measured traversals per process and verified
every checksum against serial evaluation. The figures are medians of
process medians, in milliseconds. They include planning, dispatch and
completion. Guide verification was running concurrently.

| Checksum workload | Estimate units | Workers | Even | Weighted | Exact |
| --- | ---: | ---: | ---: | ---: | ---: |
| Skewed | 1,024 | 8 | 4.512 | 1.249 | 1.268 |
| Skewed | 65,536 | 8 | 4.512 | 1.326 | 1.427 |
| Four-range witness | 6 | 4 | 4.962 | 4.439 | 3.362 |
| Four-range witness | 49,152 | 4 | 4.962 | 3.044 | 3.116 |

The coarse witness assigned the six blocks estimates `[4, 4, 0, 4, 1, 1]`.
Its weighted cut peaked at six estimate units and the exact cut at four.
Each block contained 8,192 elements. The actual per-element work was
24 checksum updates per estimate unit. A control multiplied each coarse
estimate by the same factor and the weighted cut then matched the exact
peak. The weighted planner rounds cumulative targets to estimate units,
so the scale can change its cuts even when relative costs agree.

Exact planning reduced end-to-end time when the supplied cut boundaries
and estimate scale exposed a large error. It added work on dense estimates
and gave no consistent benefit with already well-balanced cuts. This
experiment supports keeping the linear weighted planner for one-shot
traversals. Reusing a prepared exact split would move the search out of a
repeated traversal's timed path, provided the estimates still describe its work.

The offscreen frame sampler from the cost-guided experiment was also built
with checked storage at `-O3` against `4d50a144` and `f56e3373`. Only the
probe's even and weighted traversals selected `.Automatic`. Its production
renderer served as an unchanged control. At 1920 × 1536 on the M1 Pro,
the caller ran outside a two- or four-carrier loop. The earlier planner
requested eight ranges in both cases. The new planner requested three or
five, counting the caller's local range. There were six paired process runs
per carrier count, with order alternating in each pair, two warmups and
nine measured calls per variant and viewport in each process. All 4,320
timed frames matched independently generated scalar packed pixels.

| Loop carriers | Viewport | Even before → after (ms) | Retained cost before → after (ms) | Production control before → after (ms) |
| ---: | --- | ---: | ---: | ---: |
| 2 | Reset | 6.130 → 4.257 | 6.111 → 4.332 | 6.272 → 6.284 |
| 2 | Interior | 1.094 → 0.746 | 1.090 → 0.750 | 1.379 → 1.384 |
| 2 | Exterior | 3.240 → 2.220 | 3.248 → 2.223 | 3.458 → 3.460 |
| 2 | Detail | 14.962 → 10.628 | 14.733 → 10.487 | 15.062 → 15.191 |
| 4 | Reset | 3.490 → 2.885 | 3.357 → 2.679 | 3.995 → 3.966 |
| 4 | Interior | 0.692 → 0.548 | 0.702 → 0.554 | 2.082 → 2.062 |
| 4 | Exterior | 1.762 → 1.429 | 1.762 → 1.433 | 2.655 → 2.675 |
| 4 | Detail | 7.869 → 6.692 | 7.652 → 6.478 | 8.301 → 8.300 |

The table gives the median of process medians. At four carriers, reusing
the sampled row costs brought reset from 2.885 to 2.679 ms relative to the
new even split. Recomputing the estimates each frame took 2.966 ms in total.
At detail those respective medians were 6.692, 6.478 and 7.736 ms. These
comparisons qualify the carrier cap for constrained loops and show why
estimate preparation needs its own profitability decision. Native SIMD
parity and the best granularity with all host carriers still need matched
measurements.

### Deferred map batching

`zip_deferred` adds a join to a description before submitting either branch.
The checked M1 Pro fixture nests two joins, maps between them, resets a
separate right arena before the final wait and compares the final bits.
It also covers empty inputs and rejection of the join description
allocation. In the rejected case both host allocators report that every
description allocation was released.

A paired M1 Pro probe compared six synchronized eager operations with one
deferred submit followed by a wait. Both forms applied two maps to each
resident Float32 input, zipped the results with subtraction, and mapped
each output to its UInt32 bits. The deferred form batches each two-map
arm and uses dependent submissions for the zip and final map. Three
processes alternated both cases within each trial, with 12 warmups and 21
timed calls per case and length. The timer covered plan construction,
submission and completion. All 378 timed results agreed bit for bit.

| Elements | Eager (ms) | Deferred (ms) |
| ---: | ---: | ---: |
| 73 | 1.855 | 0.471 |
| 65,539 | 2.173 | 0.493 |
| 1,048,576 | 3.805 | 0.955 |

These are medians of process medians. At 1,048,576 elements the eager
trial medians ranged from 2.611 to 3.855 ms and deferred medians ranged
from 0.888 to 0.966 ms.

The deferred matrix join was measured using
[`bench/gpu_deferred_join.lin`](../bench/gpu_deferred_join.lin) at
`b6a0643a`. Both branches begin with resident Float32 matrices and apply
two maps. The product applies an epilogue, then a separate map encodes
each result as UInt32. All paths use the same inputs, arithmetic, output
shape and timing boundary. The deferred path batches each branch. The
pending path queues its operations individually. The eager path waits
after each operation. Timing includes plan construction, submission and
completion. Upload, readback and bit checks sit outside the timed interval.

Six M1 Pro processes ran after the GPU and guide jobs exited. Each process
rotated the three paths, with 32 warmups and 21 measured invocations per
path and shape. Every result matched the integer oracle in all 1,134
timed invocations. The table gives the median of process medians.

| Rows × inner × columns | Eager (ms) | Pending (ms) | Deferred (ms) |
| ---: | ---: | ---: | ---: |
| 16 × 7 × 32 | 1.771 | 0.532 | 0.464 |
| 128 × 128 × 128 | 2.031 | 0.537 | 0.490 |
| 512 × 512 × 528 | 4.803 | 2.689 | 2.407 |

The 512 × 512 × 528 process medians ranged from 4.644 to 5.927 ms for
eager execution, 2.549 to 2.717 ms for pending execution and 2.403 to
2.469 ms for deferred execution.

The GPU language and checked Int64 gates passed 178 build steps at
`4bd57ab0`, including the deferred matrix failure fixtures. Direct
Float64 and mixed precision reported explicit skips on the M1 Pro.
The earlier full GPU and guide run passed 532 build steps at
`48bc0346`, with zero guide failures.

A scratch-pressure regression offers eight stages with two four-byte
intermediate ranges. The final stage would make an eight-byte intermediate
occupy scratch and exceed the budget after Vulkan's allocation charge.
The fault driver verifies that the runtime accepts the first seven stages,
returns the eight-byte intermediate extent and records the remaining stage
as a dependent submission. It checks a single arena reservation for the
accepted prefix. Other fault cases cover an indivisible materialized
reduction whose first stage cannot fit and verify that it cannot publish
a result or consume its predecessor.

A checked physical probe on the M1 Pro processed 5,700,001 UInt32 elements
through six narrow maps, a widening map and a final narrowing map. An
eight-stage recording would need at least 68,400,012 bytes of scratch, above
the 64 MiB budget. Every final element matched the integer reference.

Starting a deferred pipeline from an input observation lets a zip, matrix
product or ordered reduction be its first dispatch. Checked M1 Pro fixtures
covered those three entry points, an empty reduction with a raw NaN seed,
discarding an empty plan and rewinding the host description arena after
submitting a multi-recording plan.

An offscreen reduction probe alternated the same mapped ordered sum with
and without a leading identity map. Each of three processes used 40 warmups
and 21 timed samples per variant and compared every timed result bit.
Preparation, submission and completion were timed. The median of process
medians was 0.448 → 0.445 ms for 73 elements, 0.993 → 0.911 ms for 65,539
and 6.850 → 6.072 ms for 1,048,576. CPU qualification ran concurrently.
The small-case trial ranges overlapped and the large-case absolute timings
varied, so the timings are exploratory.

Another paired M1 Pro probe gave the same deferred reduction a different
seed on every call. The mapper added its Float32 input to a zero accumulator
16 times and the reducer added the mapped results in source order. The
resident input held 0.5 in every position. Invocation `i` used seed
`Float32(i)` and checked the downloaded bits against
`Float32(8 * elements + i)`. Both binaries used the compiler at `a90e2b38`
with `-O3 --check-storage`. One linked that revision's runtime and the
other linked the runtime that shares timing history across pushed scalar
values. Three process pairs alternated order. Each process ran 48 warmups
and 24 timed calls per length. Preparation, submission and completion were
timed, and all 432 timed results matched the expected bits.

| Elements | Timing keyed by seed (ms) | Shared timing history (ms) |
| ---: | ---: | ---: |
| 73 | 0.312 | 0.308 |
| 65,539 | 2.944 | 0.453 |
| 1,048,576 | 41.553 | 2.596 |

These are medians of process medians. At 1,048,576 elements, the trial
medians were 41.545–41.562 ms before the change and 2.505–2.600 ms afterward.
The fault suite separately checks that the planner trains across distinct
seeds, selects the faster materialized recording and pushes the actual seed
on every invocation.

A paired M1 Pro probe also compared deferred map chains before and after
adding workgroup alternatives to batch planning. Both binaries used the
same compiler and `-O3 --check-storage`, with the runtime from `06e480bb`
as the baseline. Three process pairs alternated order. Each case used 40
warmups and 21 timed calls per process, with plan construction, submission
and completion timed. All 756 timed calls matched the expected bits for
every output. GPU and CPU-only qualification ran concurrently.

| Elements | Stages | Ordinary width (ms) | Measured alternatives (ms) |
| ---: | ---: | ---: | ---: |
| 73 | 2 | 0.307 | 0.298 |
| 73 | 8 | 0.448 | 0.460 |
| 65,539 | 2 | 0.314 | 0.330 |
| 65,539 | 8 | 0.494 | 0.501 |
| 1,048,576 | 2 | 0.491 | 0.490 |
| 1,048,576 | 8 | 1.018 | 1.018 |

These medians of process medians show no repeatable improvement for the
paired map chains. The deterministic fault tests exercise different device
costs, so they verify the planner tries all legal candidate widths, selects
the measured winner and re-records at the ordinary width on a preparation
failure. Those tests also check the workgroup counts for every dispatch and
one arena reservation and queue submission during the retry.

The planner also compares width variants of materialized reductions and
classified matrix recordings. A deterministic fault case makes the
128-thread materialized mapper faster than the fused reduction and the
32- and 64-thread materialized versions. All four choices calibrate, the
materialized 128-thread choice wins, and an injected recording failure
falls back to a single fused dispatch using the existing arena reservation.

A paired M1 Pro rerun used the same changing-seed reduction workload,
compiler, checked storage and warmup schedule. All 432 timed outputs
matched the integer reference. Qualification ran concurrently. The
million-element median of process medians was 2.531 ms with the preceding
planner and 2.505 ms with the additional options. One preceding-planner
process still spent 41.733 ms at its median, while the other two took
2.531 and 2.506 ms. The new process medians ranged from 2.501 to 2.516 ms.
The width-selection evidence comes from the deterministic fault case.

On the M1 Pro with MoltenVK, `bench/gpu_deferred.lin` alternated
eager-dependent and deferred map chains over the same resident Float32
input. Each case used four warmups and 15 measured runs for each form.
The timer covered plan construction, submission and completion. The
probe downloaded and checked every result bit after timing. Compiler
qualification was running concurrently, so these are exploratory medians
from a shared machine.

| Elements | Stages | Eager-dependent (ms) | Deferred (ms) | Speedup |
| ---: | ---: | ---: | ---: | ---: |
| 73 | 2 | 0.459 | 0.400 | 1.15× |
| 73 | 16 | 1.158 | 0.855 | 1.35× |
| 73 | 128 | 11.527 | 4.103 | 2.81× |
| 73 | 1,024 | 67.532 | 23.297 | 2.90× |
| 65,539 | 16 | 1.473 | 0.903 | 1.63× |

The checked hardware fixture also covered a uniform map, heterogeneous
results, empty input, a chain crossing the recording limit and reclamation
of the host stage allocator before waiting for the device.

A second paired comparison ran the same probe in baseline, pooled, pooled,
baseline process order on the M1 Pro. For 73 elements and 1,024 stages, the
two deferred baseline medians were 30.530 and 28.732 ms. Device-retained
scratch gave 25.163 and 28.167 ms. For 65,539 elements and 16 stages, they
were 1.357 and 1.313 ms before pooling and 0.876 and 0.853 ms with pooling.
Other qualification ran concurrently with these exploratory measurements.

### Deferred reduction planning

`bench/gpu_deferred_reduce.lin` compared the same prefix map and ordered
mapped reduction on the M1 Pro through MoltenVK. Each shape used 40
alternating warmups and 21 recorded trials per path. Inputs stayed resident,
and every run checked the exact scalar bits after timing. Other compiler
qualification was running on the host.

| Elements | Dependent fused (ms) | Dependent materialized (ms) | Deferred planner (ms) |
| ---: | ---: | ---: | ---: |
| 73 | 0.564 | 0.609 | 0.501 |
| 65,539 | 1.155 | 1.271 | 1.243 |
| 1,048,576 | 6.337 | 4.783 | 5.181 |

A separate instrumented run stayed fused at 73 elements, selected fused
after calibration at 65,539, and selected materialization at 1,048,576.
Warmup dispatches from the explicit paths populated the pipeline cache.
The first device run exposed a setup charge for already cached candidates.
The planner now charges the estimated creation cost only for additional
entries outside the cache, and still measures recording and execution costs.

### Classified matrix in a deferred batch

An instrumented M1 Pro run submitted a map, a 512 × 512 by 512 × 528
matrix product with an epilogue, and a second map in one recording.
The test started with a cold device and submitted no standalone matrix
operations. After calibration, the device reported 36 classified
recordings with 1,056 tiled groups and zero ordered groups. A later input
containing a subnormal selected zero tiled groups and 4,224 ordered
groups. All downloaded output words matched the scalar reference.
The instrumentation read indirect arguments after the fence and was
used only to establish which path executed.

A follow-up cold graph used a 1,024 × 1,024 product with a UInt32
epilogue and an ordered mapped minimum. Across 100 regular-input
requests, the trace recorded 4 classified batches with an in-reduction
mapper and 87 classified batches with a separate map. The latter path
used 4,096 tiled groups and zero ordered groups. One later subnormal
case used zero tiled groups and 16,384 ordered groups with the
separate map. Each reduction result matched its independent reference.
The corresponding 512 × 512 by 512 × 528 graph returned the expected
result through the ordinary recording in this run.

With preparation charged to each candidate individually, the rerun
also calibrated the 512 × 512 by 512 × 528 graph. The trace recorded
4 classified batches with an in-reduction mapper and 87 with a
separate map. The subnormal case used the ordered matrix dispatch
with the separate map. Both shapes again matched every reference
reduction result. These traces establish selection and correctness
for the measured requests.

An uninstrumented paired run compared the original preparation budget with
candidate-specific budgeting. For each shape, each process used 80 warmup
requests and 31 timed requests. Timing covered plan construction through
completion and checked each result after timing. Six processes alternated
the implementations in old/new/new/old/old/new order. The medians of the
three process medians were 2.403 ms and 2.430 ms for the smaller graph,
and 11.478 ms and 11.299 ms for the larger graph. Machine load from other
qualification and overlapping process medians make these exploratory
results. They do not establish a repeatable latency improvement.

A native fault case offered 16 logical stages with 17 physical dispatches.
The first recording accepted 15 stages and reported its eight-byte
output. The dependent recording executed the remaining two-dispatch
reduction and returned a four-byte result. An injected submission
failure left all three caller output fields untouched. A separate
instrumented M1 Pro run forced a 15-dispatch limit and offered all 16
stages from the long deferred-chain fixture. The library resumed at
stage 15 and the fixture checked every final value.

### Runtime-bounded SIMD writes

Four M1 Pro process pairs alternated compilers before and after
runtime-bound pairing, using the same offscreen
[SIMD benchmark](../bench/mandelbrot_neon.lin.in). The script built each
renderer at `-O3` with the production runtime. The timing covered framebuffer
generation at 1920 × 1536 on eight carriers, excluding coordinate preparation
and presentation. Each process compared its output against the serial renderer.
All 6,720 measured frames matched. The table reports medians of process medians
for the eight-range paths.

| Viewport | Dynamic writes before | Dynamic writes with pairing | Native NEON |
| --- | ---: | ---: | ---: |
| Reset | 7.442 ms | 2.115 ms | 2.521 ms |
| Detail | 28.275 ms | 5.889 ms | 13.104 ms |
| Interior | 1.395 ms | 0.710 ms | 0.422 ms |
| Exterior | 2.530 ms | 1.031 ms | 0.710 ms |

The earlier runtime-bounded tile emitted two-lane packets. The paired
compiler emitted two eight-lane packets with one 16-pixel store. Production
Mandelbrot still uses its existing renderer path. The NEON control uses a
persistent native worker pool, so the table compares complete traversals and
includes their respective scheduling and storage costs.

### Deferred Cartesian joins

Four M1 Pro processes ran the
[Cartesian benchmark](../bench/gpu_deferred_cartesian.lin) at `-O3`.
Both paths started with resident axes. Timing ended at GPU result completion.
Shape and every output element were checked against an independent integer
oracle after timing. All 504 measured results matched. The table reports
medians of process medians.

| Columns × rows | Eager | Deferred |
| --- | ---: | ---: |
| 7 × 16 | 2.183 ms | 0.481 ms |
| 65 × 129 | 2.207 ms | 0.483 ms |
| 528 × 512 | 2.445 ms | 0.514 ms |

The deferred description keeps the two axis pipelines until submission.
Each branch can batch its maps. The Cartesian join depends on both branch
results, and the final encoding reads the joined matrix.

### Review retest with the original C++ and Metal controls

The M1 Pro retest used the production code at `cafd452f`, 1920 × 1536 pixels, 64 iterations, the same palette and the same
per-point analytic shortcut. The runs omitted whole-viewport and periodic
shortcuts from the offscreen comparison. The original C++ reference was
rebuilt against SDL 3.4.12 with Metal safe math and separate rounding.
Four paired process runs alternated which implementation went first.
The Linea SIMD benchmark used eight carriers and let the caller render
one range. The NEON benchmark used seven native threads and the caller.
The original C++ renderer used eight persistent workers. These runs
compare the production traversal and worker-pool designs.
Each SIMD path checked all 21 measured frames per viewport against the
scalar renderer. All 8,232 measured SIMD frames matched. The Linea Vulkan,
native Metal and original C++ SIMD frame hashes agreed in every
viewport and process pair. The table gives medians of process medians in
milliseconds. Offscreen timing excludes texture upload and presentation.
Metal returns a CPU-accessible shared RGBA buffer. The Linea path includes
a download into its reusable owned framebuffer.

| Viewport | Linea GPU | Metal shared RGBA | Linea SIMD, 96 ranges | Original C++ SIMD | NEON 1 packet, 96 ranges | NEON 2 packets, 96 ranges | NEON 4 packets, 96 ranges | Linea direct writes, 96 ranges |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Reset | 0.998 | 0.587 | 2.829 | 1.835 | 2.625 | 1.990 | 1.700 | 2.406 |
| Boundary 4× | 1.010 | 0.771 | 2.556 | 1.800 | 2.589 | 1.849 | 1.497 | 2.217 |
| Boundary 16× | 1.053 | 0.637 | 3.406 | 3.181 | 4.909 | 3.243 | 2.469 | 3.027 |
| Boundary 100× | 1.454 | 1.098 | 6.184 | 7.307 | 12.308 | 7.723 | 5.463 | 5.784 |
| Boundary 2,400× | 2.029 | 1.761 | 9.976 | 13.447 | 23.029 | 14.269 | 9.605 | 9.560 |
| Interior 2,400× | 0.849 | 0.450 | 1.567 | 0.419 | 0.384 | 0.382 | 0.365 | 1.348 |
| Exterior 2,400× | 0.893 | 0.677 | 2.175 | 0.624 | 0.831 | 0.788 | 0.800 | 1.714 |

The [SIMD probe](../bench/mandelbrot_neon.lin.in) also measured the eight-range
variants. Dynamic direct writes at eight ranges took 0.845 ms for the
interior and 1.576 ms for the exterior. The optimized LLVM contains
a bounded dynamic loop and a separate scalar remainder for the checked
borrowed writes. Both the full and partial tile paths issue a 16-word
vector store in the packet loop. In AArch64 assembly the dynamic loop
loads the palette lanes individually and stores the resulting 64 bytes
to the row view through two paired NEON stores. The production tile
producer still emits an intermediate 1,024-byte copy in its optimized
row function. The direct-write numbers describe the isolated probe.

The equal-worker rerun gave Linea seven carriers and the caller, matching
the native pool's eight participants. Three production-runtime runs and
one checked-storage run exercised all seven viewports. All 8,232 measured
frames matched the serial output. The table reports production medians
of process medians and the checked-storage process median, in
milliseconds. All columns use 96 ranges.

| Viewport | Linea production | Linea checked storage | NEON 1 packet | NEON 2 packets | NEON 4 packets | Linea direct writes, production |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Reset | 2.915 | 6.071 | 2.621 | 1.994 | 1.696 | 2.446 |
| Boundary 4× | 2.639 | 5.916 | 2.585 | 1.845 | 1.500 | 2.249 |
| Boundary 16× | 3.545 | 6.291 | 4.903 | 3.245 | 2.465 | 3.150 |
| Boundary 100× | 6.476 | 8.591 | 12.253 | 7.725 | 5.433 | 6.023 |
| Boundary 2,400× | 10.524 | 12.362 | 23.005 | 14.274 | 9.590 | 10.064 |
| Interior 2,400× | 1.565 | 5.467 | 0.382 | 0.383 | 0.365 | 1.303 |
| Exterior 2,400× | 2.182 | 5.800 | 0.828 | 0.792 | 0.801 | 1.696 |

Direct writes at eight ranges took 0.836 ms in the interior and 1.575 ms
in the exterior. The separate 1932-pixel tail check matched all 14
paths, including the native four-packet path's eight- and four-pixel
cleanup. The largest remaining SIMD gaps are the inexpensive frames,
even when production storage and equal worker counts are used.

In three separate paired trials, the Metal control copied its shared
output into a reused host allocation. The Linea probe separately timed
dispatch through completion and download into a reused host allocation.
All frame hashes matched again. This uses the same host result boundary
for both paths and keeps the Metal copy outside its dispatch timer.
All times in the table are milliseconds. Metal copy is the median
difference between the host-ready and dispatch medians per process.
The paired totals show Linea/Metal in run order.

| Viewport | Linea dispatch and wait | Linea download | Metal dispatch and wait | Metal copy | Paired host-ready totals | Median paired Linea overhead |
| --- | ---: | ---: | ---: | ---: | --- | ---: |
| Reset | 0.886 | 0.256 | 0.545 | 0.318 | 1.738/1.494, 1.142/0.855, 0.980/0.863 | +16.3% |
| Boundary 4× | 0.736 | 0.263 | 0.906 | 0.264 | 1.020/1.201, 0.931/1.215, 0.996/0.926 | −15.0% |
| Boundary 16× | 0.809 | 0.263 | 0.675 | 0.282 | 1.035/0.935, 1.107/1.002, 1.074/0.957 | +10.7% |
| Boundary 100× | 1.200 | 0.263 | 1.131 | 0.284 | 1.445/1.415, 1.477/1.462, 1.462/1.414 | +2.1% |
| Boundary 2,400× | 1.763 | 0.264 | 1.788 | 0.285 | 2.028/2.089, 2.040/2.073, 2.024/2.077 | −2.6% |
| Interior 2,400× | 0.592 | 0.272 | 0.457 | 0.314 | 0.839/0.771, 0.866/0.616, 0.855/0.790 | +8.9% |
| Exterior 2,400× | 0.637 | 0.266 | 0.477 | 0.244 | 0.911/0.681, 0.889/0.721, 0.901/0.808 | +23.4% |

The exterior keeps a dispatch-and-completion gap even with matching
copies. The deepest boundary's paired generation samples favor Linea.
These finite viewport comparisons leave the earlier exceptional-value
qualification as a separate requirement.

The SDL probe called the application's overlap renderer and recorded
timestamps immediately after each successful presentation, checking the
1920 × 1536 drawable and the requested synchronization setting. It
counted 720 presentation intervals per viewport and setting after warmup.
Across 10,080 measured intervals, rates were 119.926–120.018 FPS and p99
intervals were 9.328–9.490 ms. At maximum-zoom boundary, the display
presented 119.997 FPS with synchronization disabled and 120.005 FPS with
it enabled. SDL reported a 120 Hz display in both runs.

### Signed revision GPU retest

The release compiler and production runtime at `28f469da` rebuilt the
same probes. A compiler unit runner was active during these runs. Three
alternating pairs used the same 12 warmups, 30 measured frames and
reused host output as above. All 21 viewport hashes matched the
independent Metal control. The median paired Linea overhead was 17.7%
at reset, 23.5% at boundary 4×, 14.4% at boundary 16×, 59.1% at boundary
100×, 88.1% at maximum boundary, 41.5% at interior and 34.4% at exterior.
Maximum boundary took 5.24–5.26 ms for Linea and 2.76–2.80 ms for Metal.

The earlier Linea executable also took 4.36–4.78 ms at maximum boundary
when alternated with the rebuilt one. All 327,608 bytes covering the
embedded GPU images agreed between those two executables. A second
control linked identical final renderer code against the two archived
runtimes. The archive members differed only in `gpu.o` and the symbol
index. Maximum-boundary times were 5.306, 4.471 and 4.375 ms with the
earlier runtime and 4.318, 5.355 and 4.294 ms with the current one. Frame
hashes agreed in all six processes. These samples do not attribute the
earlier-to-later timing shift to the runtime change. The variation was in
dispatch through completion, with downloads taking 0.244–0.271 ms.

The presentation probe recorded another 10,080 intervals across all
seven viewports and both synchronization settings. On the 120 Hz
display, rates were 119.984–120.015 FPS with p99 intervals of
9.365–9.470 ms. Maximum boundary sustained 119.998 FPS with
synchronization off and 120.006 FPS with it on.

Three more alternating pairs ran after the qualification jobs had
stopped, using the same executables and inputs. All 21 viewport hashes
again agreed. The table gives the paired host-ready times in milliseconds
as Linea/Metal and the median paired overhead.

| Viewport | Pair 1 | Pair 2 | Pair 3 | Linea overhead |
| --- | ---: | ---: | ---: | ---: |
| Reset | 1.703/0.834 | 0.931/0.837 | 0.944/0.828 | +14.1% |
| Boundary 4× | 0.891/0.691 | 0.889/0.711 | 0.879/0.693 | +26.8% |
| Boundary 16× | 1.012/0.848 | 1.019/0.847 | 1.027/0.878 | +19.4% |
| Boundary 100× | 1.403/1.418 | 1.421/1.410 | 1.417/1.424 | −0.5% |
| Maximum boundary | 1.992/2.053 | 1.988/2.028 | 1.998/2.052 | −2.7% |
| Interior | 0.760/0.651 | 0.776/0.694 | 0.784/0.635 | +16.7% |
| Exterior | 0.808/0.715 | 0.815/0.608 | 0.843/0.712 | +18.5% |

### Exact weighted cuts and fixed-range scheduling

The partition probe repeated all 71,280 original cost cases at scale
`UInt64.max / 32`. Every range matched and every peak scaled exactly.
The exact proportional midpoint cut exceeded the exhaustive optimum in
830 of 29,403 minimum-one cases, with a gap of at most two estimate units.
It exceeded the optimum in 382 of 41,877 larger-minimum cases, with a
gap of at most four units. The checked regression verifies that worker
preparation failure preserves the balanced tree with a nonassociative
combiner and writes each element exactly once.

The structured CPU traversal already lets idle carriers steal eligible
queued ranges. Claiming queued work cannot split a range after its
callback starts. In the skewed checksum case with eight carriers, the
heaviest of eight fixed ranges contains 1,048,576 updates, 7.59 times the
ideal per-carrier work. With 32 fixed ranges the maximum is 262,144, or
1.90 times ideal. The range callback sees the contents and extent of its
view, and the ordered combiner can observe the reduction tree. Cheaper
claiming for a fixed set of ranges can preserve both. Choosing different
logical ranges automatically would require a contract for that change.
