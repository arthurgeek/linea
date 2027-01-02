# 473. Typed elementwise operations share storage-polymorphic entry points

Status: Accepted, 2026-12-20. Extends
[0309](0309-tensors-separate-storage-from-numerical-operations.md),
[0310](0310-device-admission-is-sealed-from-public-callables.md),
[0329](0329-device-tensors-preserve-their-element-type.md) and
[0390](0390-paired-worker-views-write-direct-activation-results.md).

## Context

A numerical program may map floating-point coordinates into packed integer
pixels or combine predicates with integer values. The CPU expression API and
GPU typed operations could already express these computations, but a generic
tensor algorithm had no shared entry point for a type-changing map or zip.
Even the generic same-type map and zip admitted only floating-point GPU
function values. A Cartesian grid also required separate host and device
algorithms, despite the device runtime already supporting mixed-type outer
maps without expanding both axes into matrices.

## Decision

`tensor.map_to` and `tensor.zip_to` use the callable's return type to select
an associated output storage type. `tensor.outer_map` extends the same rule to
the Cartesian product of independently typed one-dimensional axes. Output
storage belongs to the input's (or left input's) allocation domain. The zip
requires equal shapes, while the outer map produces `[rows, columns]` in
row-major order. All three validate the returned storage count and settle a
malformed result through the shared tensor storage constructor. Existing CPU
methods and GPU-specific primitives remain available.

Extend sealed same-type map and zip admission to every resident integer and
Boolean type supported by the existing typed runtime. Zip has its own internal
admission operation so reduction, scan and uniform floating-point selection
retain their existing arithmetic contracts. Mixed-type functions derive native
admission directly from the same ordinary callable that computes the CPU
result. Unsupported operations continue to return UnsupportedFunction. Device
identity and lifetime checks remain inside the native runtime. No new shader
entry point or device storage representation is required. The existing wide
integer compiler admission permits checked comparisons and selections on
qualified Vulkan devices. UInt64 bitwise operations continue to be refused,
and native Metal currently reports Unavailable for admitted wide callbacks
without a native image.

`tensor.outer_map_tiles_into` and `tensor.outer_map_simd_tiles_into` provide
pre-sized direct output for CPU algorithms with repeated tiled axes. Both use
bounded worker views over disjoint row ranges. A statically named
`OuterMapKernel` retains its computation identity through a worker closure.
The SIMD variant explicitly qualifies full fixed arrays for vector lowering;
its partial last tile evaluates only valid columns, with scalar calls. The
scalar variant has no SIMD admission requirement. Neither variant expands
coordinate grids or creates a second output-sized temporary. Shape and worker
policy validation precede mutation.

## Consequences

- A CPU/GPU algorithm can share its numerical body, output type and shape.
  Explicit device-specific allocation and presentation APIs are still available
  for callers that need to overlap rendering with other work.
- Mandelbrot shares its pixel kernel, uses the tiled CPU writer and resident
  tensor Cartesian operation, and retains cached coordinates, worker scheduling
  and asynchronous double-buffered presentation.
- CPU allocators retain their original ownership and error contracts. Typed
  maps and zips reuse the existing host expression traversal.
- Explicit SIMD emission remains a property of the complete tile computation.
  Destination writes and partial tiles have ordinary scalar bounds checks.

## Alternatives considered

**Expand both axes to full matrices and zip them.** This incurs two additional
output-sized grids and unnecessary residency traffic in interactive rendering.

**Use an opaque runtime callable inside SIMD worker closures.** The compiler
cannot lift an indirect dynamically selected function into a vector region.
A statically named kernel keeps its identity while sharing the scalar equation.

**Make mixed output storage specific to CPU and GPU tensor methods.** That
forces a caller to choose its implementation before expressing the operation.
An associated output storage lets ordinary generic code express the same
computation for both placement domains.

**Widen all existing binary admission to every device element.** Reduction
and scan have additional numerical requirements. Separating zip admission
preserves those contracts and reuses the established float and uniform paths.
