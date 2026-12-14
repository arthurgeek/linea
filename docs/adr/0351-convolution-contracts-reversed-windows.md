# 351. Convolution contracts reversed windows

Status: Accepted, 2026-12-11. Extends
[0349](0349-pooling-reduces-complete-windows.md).

## Context

Convolution applies one kernel to each complete input window. The operation
needs an explicit orientation and accumulation order so asymmetric kernels
and floating-point rounding behave consistently across storage placements.

## Decision

The kernel shape defines the window size. Convolution uses the complete-window
shape and stride rules. It walks kernel taps in ascending row-major order and
pairs each tap with the sample at the opposite coordinate along every axis.
It starts from zero, evaluates each product, and adds it in that order. A
Float32 operation rounds multiplication and addition separately.

CPU storage contracts directly from the input and kernel. Device execution
packs the reversed input windows into resident matrix rows and queues a strict
matrix product with the kernel as a column. The kernel stays resident. The
submissions preserve the dependency between packing and contraction, and the
final result uses the input allocation domain.

## Consequences

An oversized kernel yields an empty result and needs no window matrix. An
empty kernel is refused. Device convolution needs space for the resident
window matrix while the product is pending. This allows reuse of the verified
matrix kernel and checks while retaining the source-language accumulation
order.

## Alternatives considered

A dedicated device contraction could read each source window directly. That
would remove the window matrix, but needs a shader and runtime contract that
can transport both source buffers and the per-axis geometry together. The
resident matrix implementation works with the existing submission interface.
