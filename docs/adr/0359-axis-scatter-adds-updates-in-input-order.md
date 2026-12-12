# 359. Axis scatter adds updates in input order

Status: Accepted, 2026-12-12. Extends
[0358](0358-axis-gather-copies-checked-index-selections.md).

## Context

The transpose of a gather distributes updates to the selected coordinates.
When several updates select one coordinate, numerical results can depend on
how their additions are ordered.

## Decision

CPU `scatter_add_axis(axis, ids, extent)` creates an owned result with the
given extent on that axis. It requires one checked destination index per
update coordinate along the axis. It uses the axis-gather address mapping
in reverse. The result starts at zero, and each update is added in row-major
input order using the element type's arithmetic.

Backward uses the same mapping to read the destination adjoint for every
update. With no updates the output is constant.

## Consequences

Duplicates contribute in a reproducible order. The source allocator owns the
output, and the result can outlive both source values and the index slice.

## Alternatives considered

Last-write-wins scatter drops earlier updates. Grouping duplicate updates
into a separate reduction can change the floating-point result or the
point at which checked integer arithmetic fails.
