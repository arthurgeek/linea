# 383. Feed-forward weights use output-major layout

Status: Accepted, 2026-12-19. Extends
[0382](0382-model-parameters-outlive-graph-recordings.md) and
[0342](0342-batched-matrix-products-share-strict-contraction.md).

## Context

The fixed-array feed-forward layer and the differentiable linear layer
represent weights as one row per output feature. The resident feed-forward
path used input-major storage for the same logical matrices. Upload, adjoint
construction, optimizer state and download consequently needed layout-specific
handling in the example.

## Decision

Both affine projections in the resident feed-forward layer use
`[out_features, in_features]` weight storage. A forward contraction consumes
a transposed right operand directly. Its input adjoint contracts the upstream
gradient with the original weight storage, and its weight adjoint is produced
in output-major order. Optimizer moments match the weight shape and layout.

The checked pending retained-product interface provides this direct operand
layout while retaining dependencies. Matrix arithmetic policy continues
through both products and their adjoints.

The MiniGPT AdamW archive already records particular moment shapes and ordered
values. Its checkpoint adapter converts the two feed-forward moment layouts
once at persistence boundaries using the checked optimizer transpose operation.
In-memory training uses the canonical layout.

## Alternatives considered

Transposing weights on every update adds materializations and obscures the
logical parameter shape. Keeping two permanent logical representations makes
square matrices particularly error-prone because shapes cannot reveal a
transposition. Layout conversion at an explicit existing archive boundary
preserves supported training state while keeping the execution contract
uniform.
