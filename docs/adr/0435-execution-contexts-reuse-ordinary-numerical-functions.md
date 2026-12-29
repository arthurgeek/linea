# 435. Execution contexts reuse ordinary numerical functions

Status: Accepted, 2026-12-20. Extends
[0473](0473-typed-elementwise-operations-share-storage-polymorphic-entry-points.md)
and [0474](0474-execution-device-requests-select-a-backend-per-instance.md).

## Context

The typed CPU and GPU pointwise compilers already accept the same ordinary
scalar function. A dynamically selected execution device otherwise requires
an application to choose between the two compiled values, maintain separate
input types and manage readback. Static allocation-domain polymorphism is
still useful when the caller already knows its storage type.

## Decision

The `std.tensor.execution` leaf depends on both existing implementations.
`Context.open` accepts the existing typed device request, with automatic
selection by default. A context owns its selected device and matrix arithmetic
policy. `input` explicitly copies values into owned storage in that domain.
`compile[Input, Output]` wraps the existing compiled pointwise traversal or
resident kernel. `run` accepts the same or changed arrays, including a
changed rank, and produces owned results in the selected domain. `snapshot`
explicitly returns an independently owned host vector. `matmul` delegates to
the existing matrix operations with the context's matrix policy. Arrays
expose permutations, stable Float32 softmax, axis means and broadcast binary operations by
delegating to the existing selected storage. Unary operations preserve the
array's identity, and broadcast binary operands are checked against each
other before dispatch. No new
numerical algorithm, kernel image or native allocation strategy is introduced.

A compiled device plan borrows its context so the native device instance
cannot be released and its address reused while the plan exists. A resident
array retains its native resource. The plan and matrix operations compare the
originating process-local device instance before submitting. Foreign device
arrays and mixed host and device operands return DeviceMismatch. The physical
execution identity remains a separate diagnostic, and identical physical
identities need not identify the same opened resource.

## Consequences

The application can prepare a reusable immutable input once, invoke an
ordinary function repeatedly with it or with replacement input, and read
back only a result it needs. Pointwise functions use the existing CPU or GPU
arithmetic contract. Matrix products use Accelerated by default. Unsupported
GPU functions fail at kernel compilation or provider admission. There is no
implicit host fallback. The existing completed GPU operations synchronize at
completion. This context covers pointwise functions, matrix products,
permutation, softmax, axis means and broadcast binary operations.
Multi-operation static planning, asynchronous composition and general
function differentiation have separate underlying infrastructure and remain
further work for the public execution interface.

## Tiled outer execution

A separable two-axis computation may retain host tiles and reuse the output
of a single ordinary scalar function across CPU and GPU execution. `OuterCache`
retains coordinate vector capacity. A scoped rebind invalidates the previous
binding and resident copy before lending the vectors for modification; only
successful geometry validation publishes a new binding. A prepared frame
borrows the cache, so an outstanding computation prevents a rebind. The GPU
path uploads the contiguous slice of the existing tiles, excluding padding,
once per successful rebind and device instance. CPU traversal reuses the
existing scalar or SIMD workers and writes to a checked destination directly.
GPU traversal uses the existing outer map and explicit destination readback.
The observed variants report the computation boundary; ordinary variants
supply a statically specialized observer that does not consult a clock.

Mandelbrot uses this boundary for both interactive and headless rendering,
retaining the low-level numerical oracle for parity and benchmark controls.
The application still selects presentation mode and viewport-dependent
kernel, while the context owns domain selection, coordinate residency and
execution. No new native kernel or allocator is required.

Shape-aware fixed and runtime-row matrices are extended by
[0481](0481-shape-aware-matrices-share-execution-storage.md).

## Alternatives considered

A dependency from `std.tensor` itself to `std.gpu` would create a cycle with
the typed resident operations. A leaf module avoids this. Compiling a second
set of kernels or implementing another device selector would duplicate
existing contracts. Storing only the native device address in the compiled
plan would permit a stale identity after the context is released. Carrying a
loan of the live context preserves identity and deterministic teardown using
existing language ownership rules.
