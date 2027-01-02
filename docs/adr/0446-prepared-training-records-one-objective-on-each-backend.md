# 446. Prepared training records one objective on each backend

Status: Accepted, 2026-12-21. Extends
[0480](0480-prepared-indexed-training-accumulates-physical-batches.md) and
[0439](0439-indexed-forward-plans-snapshot-authoritative-model-values.md). Extended by
[0452](0452-strict-recorded-contractions-preserve-live-adjoint-seeds.md).

## Context

A prepared indexed session recorded its loss once on the device while
CPU updates accepted a new graph callback for every physical batch.
A replacement callback or a mutation of a captured value could change
one backend's objective without changing the other. Same geometry does
not establish same computation. The model's training API must define
capture and replay independently of its chosen execution device.

## Decision

Preparation evaluates the recording callable once on both backends
with the same initial geometry and one-based update identity. The
resulting matrix program selects the scalar loss and one adjoint for
each canonical parameter. The recorded signature validates the supplied
index and target captures. Changing inputs are the supplied sample or
fixed-feature and label bindings, current canonical parameters, and
the checked logical dropout address for each physical batch.

A prepared session's step accepts sampling or changed feature data and
the optional observer. The forward callable belongs to preparation.
Both executors apply the same immutable operation sequence and share
target-weighted accumulation and optimizer publication. CPU matrix
execution extends the existing selected forward executor with scalar
seeding and the recorded adjoint operations. The existing eager CPU
graph API remains available for dynamic user-authored computations.

A dropout key is shifted by the logical sample offset through one
checked tensor routine used by both replay executors. The preparation
key includes the starting update, so resuming preserves the same
addresses. A failed step consumes the active execution plan and cannot
publish a partial optimizer update. A refused shape or allocation
never publishes previous selected outputs as the current evaluation.

Forward-only preparation still refuses adjoint programs. A prepared
training program rejects nonfinite class logits consistently with the
resident training loss. The existing explicit inference scorer can
represent its documented masked logits.

## Alternatives

Retaining the original callable in an owned closure prevents the caller
from replacing it, but evaluating it repeatedly on CPU would still
permit mutable captures or control flow to produce different graphs.
Replaying the same selected matrix program establishes an immutable
objective without re-running user recording code.

Recording and compiling a fresh resident graph for each physical
batch restores dynamic callbacks at the cost of plan reuse, resident
buffer reuse and the established execution schedule. That behavior
belongs to explicit low-level dynamic execution.

## Consequences

Fixed-geometry supervised training can reuse one recording and update
its checked inputs. Existing physical accumulation, resumed dropout,
authoritative parameter binding and tied-gradient semantics require
independent numerical qualification. A shared graph contract alone
does not prove bitwise equality with the independent eager oracle:
different contraction and gradient accumulation layouts must retain
their documented precision and qualification criteria.

The resident timing observer continues to expose device phases.
CPU observations for fixed replay must be interpreted against the
recorded execution interval. The remaining allocation and numerical
costs are measured under the existing performance and replay gates.
