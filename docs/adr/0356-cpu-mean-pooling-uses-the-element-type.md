# 356. CPU mean pooling uses the element type

Status: Accepted, 2026-12-12. Extends
[0350](0350-mean-pooling-folds-in-window-order.md).

## Context

CPU tensors and the CPU gradient tape support both Float32 and Float64.
The Float32 mean-pooling rule supplies the traversal order and complete-window
shape contract for both types.

## Decision

CPU Float64 mean pooling starts at positive Float64 zero, adds taps in
row-major order, and divides by the Float64 conversion of the tap count.
Float32 keeps its existing arithmetic. The CPU tape uses the same forward
fold and adds the divided output seed to each input in its window during
backward evaluation.

## Consequences

CPU programs can use the same pooling operation and derivative at either
precision. Float64 inputs, intermediate sums, and outputs keep their precision.
The device operation continues to support Float32.

## Alternatives considered

Routing Float64 values through Float32 pooling would round inputs and could
overflow sums that fit in Float64. A separate Float64 operation would repeat
the public shape and traversal contracts.
