# 357. CPU maximum selection keeps Float64 precision

Status: Accepted, 2026-12-12. Extends
[0346](0346-argmax-returns-first-axis-coordinates.md) and
[0349](0349-pooling-reduces-complete-windows.md).

## Context

CPU tensors can contain Float64 values whose order or bit pattern would
change on conversion to Float32. The CPU gradient tape also needs to know
which input supplied each pooled maximum.

## Decision

CPU argmax and max pooling support Float64 and compare inputs directly.
The first NaN wins, or the first greatest value if no input is NaN. Signed
zeros tie. Max pooling preserves the selected element's bits. The CPU tape
saves that same winner and sends the output seed to it during backward
evaluation. Overlapping windows add their contributions in output order.
A nonfinite winner reports `UnsupportedDerivative` even for a zero seed.
Empty output has no derivatives to compute.

## Consequences

CPU callers can use maximum selection without converting Float64 inputs.
Forward and backward pooling share the winner rule. Device maximum
selection continues to support Float32.

## Alternatives considered

Widening an existing Float32 result would lose Float64 distinctions. Choosing
the winner independently in backward could route tied or exceptional values
differently from forward pooling.
