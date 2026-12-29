# 370. Selected matrix replay joins disjoint slice adjoints

Status: Accepted, 2026-12-18. Extends
[0366](0366-selected-matrix-replay-reads-row-group-windows-directly.md).

## Context

A slice adjoint inserts its incoming gradient into a zero-filled matrix.
Several disjoint slices of a common source may produce full-size padded
matrices and additions even when their slices partition the whole source.
The physical-32 V9 trace attributes 33.283 ms to attention padding and
17.690 ms to additions of full QKV-shaped matrices per update.

## Decision

Selected matrix replay recognizes an exclusive tree of additions whose
leaves are zero-padded slices, all spanning one complete dimension and
forming a nonoverlapping partition of the other. Intermediate additions
and padding must have exactly one reader and cannot be retained outputs.
The planner orders the slices by offset, extends each original producer's
lifetime through the root and omits the intermediate slots. An incomplete
partition, overlap, shared intermediate or explicitly retained intermediate
uses the original program operations.

The executor joins the retained producers in a balanced tree of
concatenations and adds positive zero to every result. Each destination
coordinate has exactly one non-padding contribution. Adding positive zero
preserves every finite nonzero value and infinity, canonicalizes a computed
NaN and maps either signed zero to positive zero. Further additions of
positive zero preserve that result. This replaces the original addition
tree without changing its result bits. Concatenation uses retained-pair
submission because either producer may have other queued readers.

## Consequences

The ordinary diagnostic replay still materializes its original slots. The
planner regression covers a three-slice partition, a retained intermediate,
overlap and incomplete coverage. The physical regression checks negative
zero, a noncanonical NaN, a subnormal and infinity against the original
positive-zero addition.

At physical 32 and effective 64, five matched attention operator pairs
measured 34.5105 ms for the fused forward and backward, against 37.0215 ms
in the preceding panel. Full output bytes matched the predecessor.
Five direct alternating V9 candidate/predecessor pairs then measured a
median paired elapsed ratio of 0.97433 and a median paired saving of
38.4105 ms per optimizer update. All ten four-update checkpoints were
byte-identical to the retained predecessor checkpoint.

## Alternatives considered

Omitting the final positive-zero addition would change signed-zero and
computed-NaN results. In-place writes into shared output storage would
require a broader checked aliasing and asynchronous write contract.
Balanced concatenation uses the existing resident request and lifetime
machinery. Overlapping contributions still require the ordinary sum.
