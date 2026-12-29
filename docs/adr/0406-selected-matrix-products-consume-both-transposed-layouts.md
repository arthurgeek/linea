# 406. Selected matrix products consume both transposed layouts

Status: Accepted, 2026-12-20. Extends
[0363](0363-selected-matrix-replay-can-read-right-transposes-directly.md) and
[0364](0364-matrix-products-select-a-numerical-contract.md). Leading-binding exception superseded by [0407](0407-exclusive-binding-transposes-are-selected-directly.md).

## Context

Weight adjoints often consume transposed activation rows on the left.
The existing selected replay can already consume an eligible right
transpose directly. Materializing each left operand incurs storage,
dispatch and memory traffic.

## Decision

Resolve the physical orientation independently for each input of an
ordinary or stacked Float32 matrix product. A transpose may be omitted
only when every use is a product of the matching plane geometry and no
retained output observes it. Extend the original producer's lifetime
through every direct reader. Keep prepared input transpose reuse for
leading bindings.

Carry both layout flags through selection, warmup, padding, runtime
submission and provider identity. The portable strict product and each
ordered tiled implementation use the same logical row, contraction and
column iteration as the ordinary product. Only physical operand
addressing changes. The cooperative variants load the transposed operand
contiguously and rearrange into their existing shared tiles. Native Metal
and MPS use the same physical layout, classifier and ordered fallback
contract as other products. Preserve the existing arithmetic policy and
original contraction order for Strict and refused accelerated inputs.

## Consequences

The device image contains additional layout entries, and layout selection
retains a second table of original producer slots. Avoiding an intermediate
transpose reduces transfers between device buffers and command overhead
when the selected provider supports that layout. Warmup distinguishes
both flags. Physical admission and error bounds remain independently
qualified.

## Alternatives considered

Reversing operands to use the existing right-only transpose would require
an output transpose and could change the numerical evaluation order.
Materializing every left transpose retains unnecessary buffers and copies.

## Evidence

The 658-case runtime fault suite includes native MPS plan selection for
both new layouts. The rectangular batched fixture passes bitwise on MPS,
generated native Metal, Vulkan and software Float32 Metal. Physical MPS
and generated Metal traces each contain one admitted and one rejected
product for each new layout. The Vulkan test executes portable products.
The exact generated native source has observed hash b62d7ae22c9b49b9.
The SPIR-V entry-point conformance transcript, six selected-layout tests,
selected warmup, CPU-only tests, and trace layout verification pass.

V7b short matched median is 1.485537 times PyTorch, with one pair at
1.505247. The sustained update-500 to update-1100 common-checkpoint panel
gives 1.519203 times PyTorch (22.126615 versus 14.577074165 ms/update),
leaving 0.261004 ms to the ceiling. Direct predecessor comparisons give
0.970791 for fresh execution and 0.973807 from update 1100.
The short runtime capture contains 462 admitted left-transposed MPS
products with the matching ordinary fallback image, and 1,386 total
MPS admissions. The physical command count falls from 383 to 358 per
update, including 17 fewer tiled transposes and eight fewer packed copies.
All 59,400 sustained matrix products admit MPS. Both final 114-record
tensor payloads are bitwise identical to the predecessor. The short
independent numerical report passes; the sustained independent trajectory
still fails 138 tensor fields. The sustained performance and numerical
gates remain open.
