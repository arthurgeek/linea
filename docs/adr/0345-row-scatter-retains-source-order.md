# 345. Row scatter retains source order

Status: Accepted, 2026-12-10. Extends
[0344](0344-row-gathers-stage-checked-host-indices.md).

## Context

The backward pass of a token embedding combines gradients from every occurrence
of a token. Duplicate indices may contribute numbers that cancel. Changing the
addition order changes the result.

## Decision

`scatter_add_rows(indices, rows)` uses one host `UInt32` destination ID per
source row. It validates the result dimensions and each index before allocation.
The result is an owned Float32 tensor that starts at positive zero, with each
destination cell folded in ascending source-row order.

The device groups source row numbers by destination on the host and uploads
the offsets and ordered row numbers. One invocation copies no intermediate
tensor and performs the complete ordered sum for its destination cell using
the strict binary32 addition helper. The pending variation carries the source
chain into that dispatch. The host can reuse the index storage after admission.

## Alternatives considered

Atomic floating-point addition permits scheduler-dependent reduction order.
Scanning every source row for each output row preserves order but makes the
device inspect unrelated indices. The grouped table costs one host pass to
count, one pass to fill, and a prefix scan over destinations. Each device
invocation reads only its own contributing rows.
