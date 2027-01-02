# 382. Model parameters outlive graph recordings

Status: Accepted, 2026-12-19. Extends
[0309](0309-tensors-separate-storage-from-numerical-operations.md). Extended by
[0383](0383-feed-forward-weights-use-output-major-layout.md) and
[0384](0384-neural-network-layers-bind-persistent-parameters.md).
Extended by [0477](0477-module-specifications-build-owned-trainers.md).

## Context

The neural-network parameter registry stored a differentiable graph value.
Resetting or recompiling the graph therefore reset the identity used by the
model's names, even when its weights had the same storage and shape.

## Decision

`nn.Parameters` owns the persistent canonical names, logical shapes,
optimizer groups and mutable weight storage. Alias names resolve to the
same canonical parameter slot. A recording binds each unique weight once,
creating `nn.ParameterBindings` whose checked values belong to that graph
and generation. Compiled and eager adjoints retain their recording checks.
The same parameter collection can be rebound after a graph reset; aliases
accumulate into one adjoint and one optimizer update.

Reusable eager gradients are associated with a graph scope. Evaluation
invalidates a prior result before computing its replacement. Only a
successful backward evaluation publishes the current generation. Foreign
recordings and expired values remain checked errors. CPU training uses the
existing atomic optimizer publication mechanism over model-owned storage.

## Consequences

The model keeps its named state across recordings and may expose a separate
binding for each plan. The former graph-only registry is now named
`ParameterBindings` and is retained for advanced graph construction. A
model's optimizer and checkpoint adapters can traverse unique canonical
parameters without creating independent state for aliases.

## Alternatives considered

Storing a persistent identity as a numeric graph node would confuse reused
nodes between recordings. Registering the two ends of a tied weight as
separate persistent parameters would duplicate optimizer state and updates.
