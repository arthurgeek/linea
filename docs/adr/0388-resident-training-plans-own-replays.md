# 388. Resident training plans own replays

Status: Accepted, 2026-12-19. Extends
[0385](0385-execution-plan-leases-track-retirement.md) and
[0387](0387-model-optimizer-state-follows-named-parameters.md).

## Context

A matrix execution plan owns bounded replay workspaces. Model training also
requires a consistent association of optimizer states, parameter bindings,
selected gradient outputs, data inputs, dropout addresses and one effective
update. Handing these pieces to each application repeats the same scheduling
and retirement logic, including assumptions about the position of parameters
within the binding list.

## Decision

`nn.ResidentPlan.training` consumes the compiled and bound recording to
construct a `ResidentTrainingPlan`. The plan owns the checked parameter
mapping, resident values, named optimizer group, sample buffers, scalar seed
and bounded matrix execution plan. A sampler supplies each physical batch's
indices, labels, target count and logical window offset. Replay masks use
contiguous logical window strides, with separate random keys for independent
sites. The selected numerical policies remain those of the compiled graph.

The plan prepares transposes for recorded parameter inputs regardless of
their placement among constants. A single available workspace settles the
previous replay before another submission. With two workspaces, independent
physical batches may overlap while weights remain fixed. The same trainer
collects weighted gradients, applies the scheduled optimizer and establishes
retirement before publication. Model export stages downloaded weights, then
restores the complete checked optimizer group and installs the weights.
Failure prevents export of a partially completed resident segment.

## Consequences

A model's training loop supplies samples and observes metrics without
maintaining numerical binding indices, pending replay handles, workspace
recycling or intermediate tensor downloads. The underlying selected replay
and optimizer APIs remain useful for custom execution. Resource lifetime and
numerical qualification remain properties of the shared implementation.
