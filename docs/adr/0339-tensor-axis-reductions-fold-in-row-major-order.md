# 339. Tensor axis reductions fold in row-major order

Status: Accepted, 2026-12-10. Extends
[0337](0337-tensor-reshape-and-broadcast-preserve-storage-placement.md).

## Context

Row-wise numerical algorithms need one result per row and a way to broadcast
those results over the original tensor. Existing whole-tensor reduction
produces one result with a fixed tree order.

## Decision

Axis reductions group values by their surviving coordinates and left-fold
each group from the seed in increasing input row-major order. Empty groups
produce the original seed bits. Validate the axes and output element count
before acquiring output storage. Keep the source allocation domain.

The kept-dimensions form replaces selected axes with singleton dimensions.
The dropping form takes its result rank from the expected type and verifies
that rank against the number of selected axes. Linea's existing bounds do
not permit arithmetic between type-level length parameters.

The resident Float32 implementation uses the admitted scalar binary body and
one invocation per output element. Its launch receives checked geometry and
keeps the input and output resident.

## Alternatives considered

A tree can improve parallelism within a group, but changes the observable
result of a nonassociative combine operation. Whole-tensor reduction retains
its established tree and the new API specifies a separately reproducible fold.
