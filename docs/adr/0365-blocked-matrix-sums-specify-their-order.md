# 365. Blocked matrix sums specify their order

Status: Accepted, 2026-12-18. Extends
[0339](0339-tensor-axis-reductions-fold-in-row-major-order.md).

## Context

An ordered axis fold has one independent result per surviving coordinate.
A source-attributed normalization gain adjoint reduces 8192 rows to 384
columns. Five pairs measured approximately 3.53 ms for the existing GPU
sum and 0.523 ms when summing consecutive 128-row blocks then their partials.
The latter is within 1.45× of PyTorch MPS in those trials. The corresponding
dyadic fixture results matched exactly. For general inputs the grouping
can change rounding and overflow, so it needs an explicit contract.

## Decision

Float32 matrices with axis-reduction storage expose
`sum_axis_blocked(axis, block)`. The pending and retained GPU forms use
the same geometry and algorithm. For an aligned axis split into at least
two blocks of at least two elements, independently fold consecutive
blocks from positive zero in increasing axis order, then fold the partial
sums from positive zero in block order. Every addition has the ordinary
scalar semantics. Other extents, including zero, use the original ordered
sum. An invalid axis or zero block size is a shape error. Keep the axis
as a singleton and allocate within the input's existing domain.

The implementation factors the dimensions without copying the input and
reuses existing axis-fold operations. Pending execution preserves both
advancement and retained-operand semantics.

## Consequences

The operation exposes more independent reductions without relaxing any
scalar arithmetic or assuming nonfinite values are absent. Its defined
grouping may produce different results from an ordered sum. Callers who
need historical evaluation order continue to use the seeded axis fold.
The block parameter is explicit, enabling reproducible grouping across CPU
and GPU. A recorded training protocol must explicitly select and preserve
its sum algorithm before using blocked sums for a historical gradient.
Selected GPU matrix replay accepts an explicit sum block for its generated
axis-sum operations. Zero selects the ordered fold. The reference model
records the selected GPU replay block in continuity metadata; its eager
CPU implementation uses ordered sums, so cross-backend comparisons use
the specified numerical tolerances.

## Alternatives considered

Changing the generic seeded fold's order would violate its contract for
arbitrary combine functions. An unspecified reassociation policy would
need a different numerical-error contract and can be considered separately.
