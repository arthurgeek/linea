# 349. Pooling reduces complete windows

Status: Accepted, 2026-12-11. Extended by
[0350](0350-mean-pooling-folds-in-window-order.md),
[0351](0351-convolution-contracts-reversed-windows.md), and
[0357](0357-cpu-maximum-selection-keeps-float64-precision.md).

## Context

Pooling traverses overlapping windows along one or more tensor axes. The
shape rule must describe window origins and explain what happens at an edge
where a complete window cannot fit.

## Decision

Window and stride arrays match the tensor rank. Every window extent and
stride is positive. For an input extent `n`, window extent `w`, and stride
`s`, the result extent is `1 + (n - w) / s` when `w <= n`, and zero otherwise.
The division rounds down. The first origin is zero on every axis. A rank-zero
tensor has one scalar window.

Float32 maximum pooling chooses the first NaN in row-major tap order when
present. Otherwise it chooses the first greatest value. Signed zeros tie.
The chosen element retains its original bits.

The tensor validates shape before allocation, and the result uses the source
allocation domain. Device execution verifies source and output extents before
uploading per-axis window metadata. It compares encodings with the same rule
as device argmax to keep floating-point behavior independent of device modes.

## Consequences

Callers can use explicit padding to include edge cells in complete windows.
An input or window that produces zero complete windows on an axis yields an
empty result. Empty device output requires no shader dispatch. Live output
stays resident.

## Alternatives considered

Implicit edge filling introduces choices for neutral values and edge counts.
Explicit padding supplies those choices and lets pooling use one complete
window rule on both CPU and device storage.
