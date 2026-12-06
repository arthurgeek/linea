Run the strict Float32 hardware tests through the native Zig build graph:

```sh
nix develop --command zig build test-gpu-float32
```

`test-gpu-kernels` also runs these checks alongside reduction and matrix tests.
For shader validation and native checker unit tests without hardware, run
`nix develop --command zig build test-gpu-shaders`.
The build places the production arithmetic helpers inside a pairwise test
kernel, removes unreachable functions, serializes SPIR-V and validates each
image for Vulkan 1.1. The disassembly checks require 32-bit integer storage,
check workgroup barriers and call reachability, and restrict floating-point
types to binary32 in native images. Both harnesses run every pair through
the software image, then through the production device selector on the same
device. The selected shader writes a profile witness after its results, so the
harness reports which profile actually executed. A GPU without the optional
controls selects the software image in both runs.

To qualify native denormal preservation, require the preserving profile on
hardware that advertises it:

```sh
nix develop --command env LINEA_GPU_REQUIRE_FLOAT32_PROFILE=preserve zig build test-gpu-float32
```

This fails when any dispatched arithmetic or comparison with a preserving
image executes a different profile. Division continues to use the portable
correctly rounded implementation. Set the variable to `guarded` to require
the guarded profile, or to `software` to require the portable profile.
Use `guarded-fma` or `preserve-fma` to also require the explicit-FMA image
in the three FMA-eligible arithmetic runs. The ordinary arithmetic and
comparison runs require the corresponding denormal handling. Each
explicit-FMA image has a distinct witness.

Each kernel reads packed operand pairs at `2*i` and `2*i+1` from binding0 and
writes one result at `i` in binding1. A count push constant bounds the partial
last workgroup; local size is 64. Arithmetic writes raw result bits. Comparisons
return Boolean results encoded by a select as exactly 0 or 1.

The arithmetic harness checks all four operations against volatile CPU binary32
arithmetic under round-to-nearest, ties-to-even, canonicalizing computed NaNs.
It covers independently specified boundary answers, signed zeros, infinities,
both NaN kinds, all 256 × 256 exponent pairs at six significand edges and two
relative signs, and 262,144 deterministic random pairs: 1,048,937 pairs per
operation. Known answers first check that the CPU reference preserves subnormals.

The comparison harness covers `eq`, `ne`, `lt`, `le`, `gt`, `ge`: 1,048,576
random pairs plus 67,915 special/exponent/adjacency pairs per operation. It checks
signed-zero equality and unordered NaNs, preserves input signs/payloads by
comparing every input bit after dispatch, and pins independent expected truths
before trusting CPU comparisons. Each operation checks 1,116,491 pairs.

Both harnesses check the profile witness and 15 untouched trailing guard words.
A missing hardware device, runtime
failure, invalid image or numerical mismatch fails the target. These samples
provide regression coverage, not exhaustive coverage of all 2^64 operand pairs.
They run separately from the ordinary suite. No sanitizer result is claimed.
