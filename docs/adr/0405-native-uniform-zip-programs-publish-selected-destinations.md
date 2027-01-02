# 405. Native uniform zip programs publish selected destinations

Status: Accepted, 2026-12-20. Extends
[0402](0402-dependent-zips-share-a-command-with-private-scratch.md) and
[0403](0403-native-uniform-map-groups-publish-independent-results.md).

## Context

Resident AdamW needs four rounded elementwise stages. Two moment updates
share the gradient, then the moments feed the descent direction, and the
direction feeds the weight update. Submitting the two existing zip pairs
separately requires a dependency boundary and another command preparation.

## Decision

Allow a bounded native uniform zip program with at most sixteen input
references, sixteen distinct destinations and sixteen stages. Every
destination is written once, and a stage can read only external inputs or
destinations written by earlier stages. Each stage uses its ordinary
compiled scalar callback, Float32 arguments and launch geometry.
Validate device, buffer extent, alignment, aliasing and input generations.
A private intermediate receives no published identity. Every published
destination has an independent content identity and caller completion
reference. All accepted input dependencies and buffers remain pinned
through terminal retirement.

Use the four-stage fanout and chain for both advancing and retained AdamW.
Allocate the same destinations for native and portable execution. Where
the native group is unavailable, submit the ordinary scalar operations
against those destinations. Preserve all four rounding points, both
moments and the optimizer clock.

## Consequences

Native execution reduces two command preparations to one while retaining
four dispatches and the private direction buffer. This is a reusable
bounded submission representation. It does not replace the optimizer
numerical implementation or introduce a new arithmetic policy.
The group bookkeeping requires space for up to thirty additional
buffer pins and producer references.

## Alternatives considered

A dedicated AdamW shader would duplicate scalar semantics and require a
separate numerical qualification. Inlining the arithmetic into one
callback would need a separate analysis of the original rounding points.

## Evidence

The 656-case fault suite, CPU-only gate, runtime-symbol gate, five
resident AdamW tests and four resident trainer tests pass. The three
published outputs match the four ordinary scalar stages bitwise on
guarded Metal, software Float32 Metal and Vulkan, including empty,
partial and large dispatches and exceptional Float32 inputs.

V7b native Metal short matched median is 1.548714 times PyTorch
(22.6405 versus 14.64521875 ms/update). The separate runtime capture
contains 518 four-stage zip commands, all four shader identities match
the emitted guarded Metal sources, and all 1,386 matrix products admit
MPS. The physical command count decreases from 420 to 383 per update.
Five direct pairs yield median ratios of 0.994400 for fresh execution
and 0.989002 from update 1100. From the identical update-500 checkpoint,
five 600-update pairs yield median 1.557566 times PyTorch. All 59,400
MPS products admit. The final 114 Checkpoint tensor records match the
preceding implementation bitwise in both fresh and sustained runs.
The short independent numerical comparison passes in this panel;
the sustained independent trajectory still fails 140 fields.
Neither the sustained numerical requirement nor the 1.50 ceiling is
met.

The physical AdamW qualification gate validates all six updates and
three independent maps. Metal must report one shared command identity
with ordered stages zero through three per update. Vulkan must report
four distinct submissions per update, with cached command recording
identities permitted to recur across submissions. Both paths retain
exact scalar words, shader identities and bitwise output checks. The
gate rejects missing stages, altered scalar arguments, forged shader
identities and unintended separate Metal commands.
