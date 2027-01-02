# 480. Prepared indexed training accumulates physical batches

Status: Accepted, 2026-12-20. Extends
[0389](0389-cpu-training-plans-own-recordings.md) and
[0477](0477-module-specifications-build-owned-trainers.md).
Extended by [0446](0446-prepared-training-records-one-objective-on-each-backend.md).

## Context

The prepared indexed trainer retains its recording and canonical
optimizer on both execution backends. Its fixed geometry previously
described one physical batch per update. Applications needing gradient
accumulation, including the reference Transformer, had to implement a
separate CPU sampling and graph collection loop alongside the resident
training loop. That duplication made the update clock, random stream,
clipping and failure contracts independently configurable.

## Decision

An indexed session may describe several equal-geometry physical batches
per effective optimizer update. It validates sample and target products
before preparing either backend. Each sampling call receives the
relative effective update index and physical batch index. The forward
callable receives the global one-based optimizer update and physical
batch index. Resident recording uses the first update and physical batch
as its random address origin. Replay advances from that origin by the
effective-update sample offset plus the physical-batch sample offset.
The offset is checked before the update begins.

The CPU plan reuses its existing graph, bindings, gradient workspace
and target-weighted accumulation. The resident plan reuses its existing
bounded replay leases and gradient collector. Both publish exactly one
averaged and clipped optimizer update after all physical batches
complete. A failed update consumes its active plan. Neither the model
nor the optimizer can be exported from a partially executed session.
The prior single-batch API delegates to the same implementation and
retains its depth-one resident behavior.

Advanced sampled training can select a resident replay depth of one or
two and lend its prepared plan for read-only diagnostics and explicit
warmup. The ordinary fixed-batch model interface remains unchanged.
CPU timing observations distinguish the backward computation from the
forward graph through the additional Backward phase. The measured
training interval still excludes plan setup and final state export.

The consuming `fit_indexed_accumulated` convenience operation owns one
prepared session for an entire update interval, observes each completed
effective update, and publishes weights with optional optimizer moments.
The single-batch convenience delegates with one physical batch and
depth-one replay. The sampling and recording callables use the same
relative physical indices as the lower-level prepared session.

## Alternatives

Keep the application CPU accumulation loop and extend only resident
execution. This duplicates sampling, learning-rate clock and publication
rules and prevents a backend-independent training implementation.

Record an effective batch as one large graph. This prevents a caller
from bounding device memory through its physical geometry and changes
the reduction partition used by existing checkpoint contracts.

Expose an unbounded replay queue. The resident collector supports at
most two outstanding replays and preserves bounded resource ownership.

## Consequences

The reference Transformer can use one sampling callback, one recording
callable and one update loop. Its archived ordered CPU activation and
normalization remain explicit arithmetic selections. Its existing
profiling interfaces can inspect the prepared resident plan without
taking its workspaces or optimizer storage. CPU phase attribution
changes because sampling precedes graph reset and parameter binding.
Earlier phase measurements must retain their original contract.

The fixed geometry contract remains deliberate. Dynamic tails and
unequal target weights can use the existing lower-level gradient
collectors until a general checked training-batch interface represents
them. Physical provider qualification and matched reference checkpoint
comparisons remain separate from the miniature regression tests.
