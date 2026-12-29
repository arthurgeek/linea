# 401. Shared-input zips retain independent results

Status: Accepted, 2026-12-20. Builds on
[0400](0400-group-native-finite-pair-submissions.md).

## Context

Each resident AdamW parameter update produces two independent moment
results from its saved moments and a shared gradient. Separate commands
increase submission overhead even though neither moment operation reads
the other's result. The ordinary scalar callback contracts include
intermediate Float32 rounding and exceptional values.

## Decision

On native Metal, encode two independent Float32 uniform zip kernels that
share one retained right operand into a single command. Select the same
qualified generated image, launch geometry and scalar argument layout as
for each ordinary zip. Give the two output buffers separate write
generations and allocation domains. Validate every retained producer,
including the third input, before accepting the command, and maintain
all pins until retirement. A rejected command leaves the input references
with the caller. An unsupported grouping uses the two ordinary zip
submissions with the already allocated destinations. No implicit readback,
reassociation or change to the AdamW update occurs.

## Evidence

The 647-case fault suite and CPU-only build pass. A physical test compares
both result buffers bitwise with individual uniform zips at lengths 0,
1, 65 and 8193, including signed zeros, subnormals and nonfinite values.
It passes on native Metal guarded and software Float32 and on Vulkan.
All five queued AdamW tests pass on native Metal, including consecutive
updates, invalid settings and exceptional moment values.

Five direct alternating V7b predecessor comparisons give median 0.970073.
The short matched PyTorch panel gives 23.746 ms/update against 14.74530225
ms, paired median 1.606492 (range 1.599252–1.624048). The production trace
contains 518 two-stage zip commands over 14 updates, matching both
actual generated shader identities. The command count falls from 526 to
489 per update and exclusive median idle from 5.3864465 to 4.811131 ms.
All 1,386 matrix products are admitted by MPS with zero dropped events.

All 114 saved tensor records after 14 updates match the preceding Linea
build bitwise. The short PyTorch numerical check nevertheless fails one
first moment field (absolute error 1.099678e-5 against the unchanged
1e-5 limit). Five repetitions of the reference comparison with the same
immutable inputs and Linea checkpoint give first moment maximum errors
from 6.705523e-8 to 1.099866e-5, with four above the established limit.
The reference variability and the original failure are retained as open
qualification findings. This optimization is accepted on its bitwise
equivalence and physical operation evidence. Workload qualification is
still open for both timing and numerical acceptance.
