# 366. Selected matrix replay reads row-group windows directly

Status: Accepted, 2026-12-18. Extends
[0363](0363-selected-matrix-replay-can-read-right-transposes-directly.md).

## Context

Packed attention uses a column slice followed by reshape and a row-group
permutation. Source-correlated device timings identify the layout
operations and their adjoints as approximately 121.6 ms of the captured
V9 update. A compatible column window can be read in its final row-group
order using the existing checked strided copy.

## Decision

Selected matrix replay recognizes a slice followed by a reshape and
row-group permutation when the window contains complete row groups and
the two intermediate slots each have exactly one reader and are
unrequested. The planner calculates the checked window's element offset,
permuted dimensions and physical source strides. It extends the original
producer's lifetime through the final reader and omits the two intermediate
slots. Other shapes and shared or requested intermediates use the ordinary
materialized operations.

The executor uses the existing retained strided-copy operation. The
original source bits, output shape and error propagation are preserved.
The diagnostic replay continues producing each requested original slot.

## Consequences

One materialized copy is eliminated for each admitted chain, with no
floating-point arithmetic change. The physical-device test checks a
nonzero source offset, reordered values and the padded reverse adjoint.
A planning test verifies the source lifetime and pinned slice fallback.
Five alternating four-update V9 pairs produce identical checkpoints
and a 0.855% median elapsed-time reduction.

## Alternatives considered

Introducing an unrestricted view representation would require broader
storage and aliasing contracts. For this observed chain, the existing
checked strided copy and selected replay's lifetime tables are sufficient.
Materializing a slice with another live reader remains necessary.
