# 402. Dependent zips share a command with private scratch

Status: Accepted, 2026-12-20. Extends
[0401](0401-shared-input-zips-retain-independent-results.md). Extended by [0405](0405-native-uniform-zip-programs-publish-selected-destinations.md).

## Context

The resident AdamW direction reads both updated moments, then the weight
update reads that direction and the saved weight. The two operations use
ordinary generated scalar Float32 kernels. The intermediate rounding is
part of the numerical contract.

## Decision

Encode a three-uniform zip followed by a two-uniform zip with an independent
left operand in one native command. Preserve the materialized rounded
intermediate in private scratch. The first stage writes the scratch and
the second reads it in command order; only the final destination has a
published write generation. The three input producers and both destination
buffers remain pinned through terminal retirement. Rejection leaves the
input references with the caller. The portable path uses the same two
preallocated destinations, scalar arguments and individual submissions.
The independent zip grouping and dependent grouping share one native
pair validation, preparation and submission implementation. All ordinary
uniform zip submission paths share scalar argument encoding.

## Evidence

The 650-case runtime fault suite verifies invalid third generations,
alias rejection, private scratch, rejected commands and failed producer or
native completion. The CPU-only gate passes. Seven uniform zip tests pass
on Metal guarded, Metal software Float32 and Vulkan, including bitwise
comparison at lengths 0, 1, 65 and 8193 with exceptional input patterns.
Five queued AdamW tests pass on native Metal.

V7b short matched pairs give 23.23525 ms/update versus 14.68628125 ms
for PyTorch; median paired ratio 1.582106 (1.571597–1.596425). Five direct
predecessor pairs give median 0.982868. A total of 1,036 two-stage zip
commands execute in 14 updates, with all four shader identities matching
the actual emitted sources. Command count falls from 489 to 452 per
update. The median exclusive idle falls from 4.811131 to 4.538833 ms.
All 1,386 matrix products are admitted by MPS, with zero dropped events.
All 114 tensor records match the predecessor bitwise. The independent
reference comparison still fails a first moment field at 1.099678e-5
against 1e-5. No numerical tolerance or qualification criterion changes.
The preceding candidate's early single-update shared-state tests all
pass, but the independently evolving 14-update trajectory fails; that
requirement remains open. The sustained performance gate remains open.
