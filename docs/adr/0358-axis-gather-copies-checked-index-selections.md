# 358. Axis gather copies checked index selections

Status: Accepted, 2026-12-12. Extended by
[0359](0359-axis-scatter-adds-updates-in-input-order.md).

## Context

A slice can copy a contiguous interval, while selecting reordered or repeated
coordinates requires an explicit list of indices. The same list must apply
to each line along a tensor axis.

## Decision

CPU `gather_axis(axis, ids)` replaces the selected axis extent with the
number of UInt32 indices. Shape and index checks precede allocation.
Gather copies element bits to owned storage in the source allocation domain.
The result has no dependency on the index slice.

The CPU gradient tape snapshots the indices when the result has elements.
Backward routes each seed to the selected input coordinate in row-major
output order, so duplicates accumulate and empty outputs contribute nothing.

## Consequences

One selection can gather from any axis while preserving rank and dtype.
The index-list length controls the output extent independently of the source
extent. The input and the original index storage can be released after the
owned result is formed.

## Alternatives considered

Treating gather as a view would need a new representation for irregular and
duplicated coordinates. Defining duplicates as an error would rule out
repeated selections and the corresponding gradient accumulation.
