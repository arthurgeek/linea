# 389. CPU training plans own recordings

Status: Accepted, 2026-12-20. Extends
[0384](0384-neural-network-layers-bind-persistent-parameters.md) and
[0388](0388-resident-training-plans-own-replays.md).
Extended by [0480](0480-prepared-indexed-training-accumulates-physical-batches.md).

## Context

The eager trainer owns accumulated adjoints and optimizer workspaces. An
application still has to retain a graph, its recording identity, bindings
and reusable gradient results. In particular, rebinding an independent
registry from a separately captured mutable graph creates an escaping
observation in a repeated benchmark callable.

## Decision

`nn.CpuTrainingPlan` owns the eager graph, recording-local bindings, gradient
workspace and CPU trainer. It borrows the external `GraphScope`, so resetting
and recompiling cannot change the lifetime of the scope identity. A step
receives the current model and its named optimizer, the target count, a
callable that records the loss, and a training observer. The plan rebinds
checked leaves, computes adjoints and publishes one complete update through
the existing trainer. The reusable graph and gradient capacities survive
successive steps.

Model composition can use packed QKV projections or independent query, key
and value layers. Both use the same checked head arrangement and semantic
attention operation. Independent projections require no new joined matrix.
Their layouts remain output-major at the model boundary.

The training plans expose the clipping multiplier of the last published
update, reusing the value the trainer already observes. A resident plan
supports weight-only extraction for inference or export. This operation
stages the complete downloaded model and settles the resident optimizer
without downloading its moments. Full training checkpoint extraction uses
the existing atomic weight and optimizer publication path.

## Consequences

Examples can reuse the same model forward definition across training and
inference recordings, with explicit scope ownership and no global tape.
Repeated CPU steps and resident replay remain separate execution strategies
behind their respective plan owners. Custom numerical algorithms can still
use the existing checked graph and trainer interfaces.
