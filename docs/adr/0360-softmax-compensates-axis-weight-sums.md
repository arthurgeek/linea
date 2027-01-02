# 360. Softmax compensates axis weight sums

Status: Accepted, 2026-12-16. Extends
[0339](0339-tensor-axis-reductions-fold-in-row-major-order.md).

## Context

After maximum subtraction, one Float32 softmax weight can equal one while
each remaining weight is smaller than half the spacing above one. Adding
each small weight directly to one can discard their entire combined mass.
The ordinary axis sum has an observable left-to-right rounding contract.

## Decision

Float32 softmax uses a separate operation, `sum_softmax_weights` on
`SoftmaxStorage`. Each group starts with zero total and zero correction.
Visit the weights in axis order. For each weight compute the following
operations with individual Float32 rounding.

```text
adjusted = weight - correction
next = total + adjusted
correction = (next - total) - adjusted
total = next
```

Return the final total for each group. CPU and resident implementations
use the same order. The shared tensor operation supplies a checked axis
plan and validates the resulting storage against the kept dimensions
before broadcasting the denominator. An empty tensor needs no reduction.

## Alternatives considered

Changing ordinary `sum` would change results for existing callers. A tree
reduction would introduce a different rounding order. Accumulating in
Float64 would exclude devices with only Float32 arithmetic.
