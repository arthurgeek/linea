# 384. Neural-network layers bind persistent parameters

Status: Accepted, 2026-12-19. Extends
[0382](0382-model-parameters-outlive-graph-recordings.md).

## Context

The first checked layer interface stored recording-local differentiable
values. That made each projection or normalization a new layer definition
for every graph recording, even when it described the same model.

## Decision

A parameter collection exposes owned parameter handles with the canonical
name, logical shape, optimizer group and checked registry position. A layer
owns those handles. A parameter alias resolves to the same canonical handle.
A recording's parameter bindings resolve a handle by its position and
validate the name and shape before returning its differentiable value.

Layer composition takes the graph and its bindings explicitly. The same
model declaration can record successive eager or planned graphs and can
bind compatible restored model state. Graph values remain associated with
their recording scope and generation. A different parameter schema is
refused even when its dimensions coincide.

Linear, embedding and affine normalization retain their semantic operations
and use the existing tensor implementations. Packed causal attention owns
its projections and records the reusable attention operation. The model can
share a recorded scale value across its layers.

## Consequences

The reference Transformer's layer objects are constructed once alongside
its persistent parameter collection. The forward function no longer
constructs layers from graph node numbers or reconstructs the parameter
order on each call. The existing functional tensor and graph interfaces
remain available for custom operations.

## Alternatives considered

Keeping graph values in persistent layers would let a reset invalidate the
model declaration. Using only a positional parameter number would admit
an unrelated parameter at the same position. Repeated name lookup during
each forward invocation is unnecessary when the registry's checked
position and canonical name are available together.
