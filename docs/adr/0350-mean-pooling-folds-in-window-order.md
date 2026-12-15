# 350. Mean pooling folds in window order

Status: Accepted, 2026-12-11. Extends
[0349](0349-pooling-reduces-complete-windows.md). Extended by
[0356](0356-cpu-mean-pooling-uses-the-element-type.md).

## Context

Mean pooling uses the complete windows already defined for maximum pooling.
Two mathematically equivalent floating-point sums can produce different
results, so the operation also needs a fixed evaluation order.

## Decision

Mean pooling starts with positive Float32 zero, adds elements in row-major
tap order, and divides the resulting Float32 sum by the Float32 conversion of
the tap count. Each arithmetic operation follows the ordinary strict Float32
rules. Only complete windows contribute, so every computed mean has a
positive divisor. There is no calculation for an empty output.

The CPU and device paths use the same checked geometry as maximum pooling.
Device mean pooling performs the fold and division in one dispatch using the
shared strict Float32 shader routines.

## Consequences

Results agree across storage placements even for subnormal values and
order-sensitive inputs. A finite mean can overflow during the Float32 sum,
and a NaN result is canonicalized by the arithmetic. A rank-zero input is one
window and follows the same arithmetic.

## Alternatives considered

A tree reduction would change the rounding order. Dividing each tap before
summing could prevent some overflow but would round different intermediate
values. Either approach would define a different numerical operation.
