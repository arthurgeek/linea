# 399. Selected replay fuses exclusive ReLU bias and pullback

Status: Accepted, 2026-12-20. Extends
[0363](0363-selected-matrix-replay-can-read-right-transposes-directly.md).

## Context

V7b uses 256 positions and six physical and effective windows. The
native Metal short panel executes 597 distinct command buffers per
optimizer update (26.79625 ms/update). Four broadcast bias additions
feed ReLU activations, and four reverse local slopes feed elementwise
multiplications. These pairs materialize intermediate tensors and
require independent dispatches.

## Decision

Selected replay may evaluate a broadcast addition and its exclusive
ReLU activation as a single `bias_relu` scalar callback. The original
addition slot then owns the activation result and the activation slot
retains that storage. The planner must prove that the original sum is
neither retained nor observed by any other reader, except for a ReLU
local slope. The positive-value predicate used by that slope is identical
on the original sum and on its ReLU result, including signed zero,
infinities and unordered inputs.

An exclusive ReLU slope followed by multiplication may be omitted. The
multiplication reads the saved preactivation or its proven equivalent
ReLU result through a single callback that evaluates the original slope
and then the original Float32 multiplication. This preserves signed-zero
and computed NaN behavior, including nonfinite incoming gradients. The
select-based convenience `relu_backward` has a different inactive-lane
contract and cannot replace this multiplication. A pinned or shared
slope remains materialized. The planner extends the saved input's
lifetime to the fused multiplication and retains completion dependencies
for every published result. The unselected diagnostic program is unchanged.

## Evidence

The physical fixture verifies output and input-adjoint bits on native
Metal guarded and software Float32 and on Vulkan. It exercises retained
preactivations, retained slopes, shared preactivations, subnormal,
signed-zero and nonfinite inputs. Seven physical commands execute across
an exclusive and a retained-preactivation replay, including the required
separate activation for the latter. The focused selected-layout suite
passes all five existing tests. The fixture also runs in the repository's
required-device GPU gate.

The production V7b short panel removes eight commands per update
(597 to 589). All 114 parameter, optimizer and training records after
14 updates match the preceding Linea build bitwise. Five direct
alternating predecessor comparisons give a median ratio of 0.974438.
The candidate's matched PyTorch short screen gives 26.0475 ms/update
versus 14.97985425 ms, paired median 1.744026. All short numerical
thresholds pass, with 1,386 observed MPS admissions and no dropped GPU
events. The 1.50x sustained qualification remains open.
