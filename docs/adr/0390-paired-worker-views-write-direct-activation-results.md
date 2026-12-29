# 390. Paired worker views write direct activation results

Status: Accepted, 2026-12-20. Extends the bounded task execution of
[0276](0276-independent-jobs-run-through-one-bounded-window.md) and
the numerical library of [0309](0309-tensors-separate-storage-from-numerical-operations.md)
Extended by [0473](0473-typed-elementwise-operations-share-storage-polymorphic-entry-points.md)
and [0479](0479-checked-float-tail-initialization-publishes-after-workers.md).

## Context

The eager parallel GELU tape used a full temporary vector of activation and
slope pairs. Its recording then copied each pair into the separate
contiguous forward and derivative arrays. With 12,582,912 Float32 inputs a
single temporary occupied 96 MiB. It survived tape resets even though both
destination arrays were already reserved.

## Decision

`task.for_each_view_pair` partitions two independently lent mutable views
using the same contiguous ranges and worker bound as `reduce_view`. Every
worker gets both of its disjoint ranges. Workers join before the caller
regains either view, and preparation refusal runs the same ranges on the
caller. Both inputs must contain the same number of whole logical units.
The second unit width defaults to the first. Both widths are positive and
validated before splitting. Each split uses the same unit count for both
views, multiplied by that view's own width. This operation needs no result
collection.

The eager tape reserves both recording destinations and initializes their
new live slots. Workers read the old value prefix and compute the existing
GELU value and slope once, writing them directly to the two new mutable
suffixes. The temporary pair vector and serial unpacking pass are removed.
Existing scalar, planning and exceptional-value behavior is preserved.

Training normalization uses the same partition for a row of activations
and one saved inverse deviation. The two destinations are reserved before
workers run. Each worker writes its rows and statistics directly, retaining
the scalar reduction order within each row. Extending the paired unit
contract avoids padding the smaller output to matrix size or collecting
and merging per-worker buffers. The extra unit width is checked once at
entry and carried through worker preparation and sequential fallback.

## Consequences

The initialized-slot invariant is retained. Appending initialized
destinations still costs a serial pass, while the temporary allocation and
unpacking traffic disappear. Five alternating physical Apple CPU pairs
with five workers at 3,145,728 and 12,582,912 inputs observed median
process resident-memory reductions of 25,182,208 and 100,679,680 bytes.
The paired activation latency ratios were 1.0208 and 1.0194 respectively.
All forward values and derivatives were independently checked bit-for-bit
at both geometries, and the partial-range and deterministic preparation
refusal tests passed. The approximately two percent isolated latency cost
is retained in the performance record. Whole-model CPU qualification
remains a separate requirement.

[ADR 0479](0479-checked-float-tail-initialization-publishes-after-workers.md) removes the redundant serial destination initialization through checked reserved Float32 tail scopes.
