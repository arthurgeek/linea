# 408. Selected products can publish transposed results directly

Status: Accepted, 2026-12-20. Extends
[0406](0406-selected-matrix-products-consume-both-transposed-layouts.md)
and [0407](0407-exclusive-binding-transposes-are-selected-directly.md).

## Context

The selected V7b recording contains 29 transposes whose input is an
unretained matrix product with exactly one reader. Twenty-five use
ordinary products and four use independent stacked products. These
steps materialize the whole product before copying it into its desired
output layout.

## Decision

For selected replay, apply the identity
`transpose(A × B) = transpose(B) × transpose(A)` when the transpose is
materialized, its product is unretained and has no other reader, and its
plane geometry matches the product. Resolve any already selected input
transposes independently. Swap physical operands and invert both
orientation flags. Execute at the original product position in its final
orientation, keeping the pending result private until the transpose.
Transfer that owner to the transpose slot without retaining another handle
or queuing a command. Exclude its original slot from retirement because the
transfer settles that slot. The operand producers retain their original
selected-product lifetimes.

The strict contraction still visits k in the original order. Float32
multiplication is commutative, including the sign of a zero product;
NaN payload differences do not survive the matrix result's canonical
NaN contract. Each product and addition still rounds separately on the
strict path. Accelerated execution uses the existing qualified matrix
provider and classifier for the resolved geometry. No arithmetic
policy is changed.

Use one resolved product descriptor for counting, warmup, physical
execution and source attribution. The diagnostic replay keeps every
original result. An explicitly retained intermediate product, a product
with multiple readers, a transpose omitted by a consumer, and mismatched
plane geometries keep the existing execution.

## Consequences

A selected output transpose requires neither the original product storage
nor a separate copy command. Some products execute with reversed matrix
dimensions and orientation, so backend selection and numerical
qualification must cover the actual resolved layout. The selection
retains one bounded per-slot descriptor table.

## Alternatives considered

A separate transposed-output kernel would duplicate strict contraction
and provider integration. Altering the original recorded graph would
remove intermediate values from diagnostic execution.

## Evidence

In the initial implementation, the product executed at the transpose slot.
The new planner regression failed before that selection change. All eight
selected-layout tests, four resident trainer tests, CPU-only gate and
runtime-symbol/ADR gate pass. Physical Metal, software Float32 Metal and
Vulkan compare the transposed product with its ordinary product followed
by a copy, bitwise, including rectangular batches, nonfinite values,
subnormals and signed zeros. Warmup and logical product counting include
the selected contraction. Both full fixture traces have zero dropped
events.

The V7b short panel has paired median 1.475127 times PyTorch with all
five pairs below 1.50. The actual runtime trace contains 304 commands
per update versus 333, eliminating 25 tiled transpose commands and four
stacked transpose copies, with all 1,386 MPS products admitted.
The sustained update-500 to update-1100 common-state panel measures
1.501757 times PyTorch, medians 21.934870 and 14.58993625 ms per update,
leaving 0.049966 ms to the ceiling. All 59,400 MPS products admit.
The prior 114-record payloads match bitwise for both panels. Direct
predecessor paired medians are 0.997979 (fresh) and 0.998946 (update 1100).

Runtime-managed short peak live storage increases from 154910868 to
161077976 bytes while allocations decrease from 5338 to 5279. The
source operands remain live until the selected transpose slot, which
could move their last reader later. The subsequent scheduling change
addresses this issue. The short independent numerical check fails one field and
the sustained check fails 138 fields. The sustained timing and
independent numerical gates remain open.

The selection resolves the ordinary products into the same descriptor
table as the transposed results during construction. The temporary
left and right source tables are released after planning. Selected
execution reads the resolved descriptor directly; unselected diagnostic
execution derives an ordinary descriptor from the original step. Source
origin lookup is only needed when profiling is enabled.

With this consolidation, all eight planner tests and the native Metal
rectangular-product regression pass. V7b short timing improves to
1.468153 times PyTorch (five pairs, 1.458538–1.477636). The sustained
common-state median is 1.501196 (1.500141–1.508756), still above the
ceiling. All 1,386 short and 59,400 sustained MPS products admit; the
114-record payloads remain bitwise identical to the preceding candidate.
The independent numerical comparison still fails one short and 138
sustained fields. The timing and numerical gates therefore remain open.

The final scheduling candidate moves the private result at its logical
transpose without extending operand lifetimes. The amended planner test
failed on the preceding candidate before the scheduling change. All 26
selected tests pass on native Metal, including the rectangular bitwise
fixture. Product descriptors are now consulted only at product or transpose
operations. The short panel records median 1.470532 times PyTorch
(1.463833–1.495285), all 1,386 products admitted, and passes the independent
numerical thresholds. The sustained panel records 1.500591 (1.494933–1.504444),
all 59,400 products admitted, and 138 independent numerical failures.
Both Linea checkpoint payloads remain bitwise identical. The sustained
ceiling remains open. Peak runtime-managed live bytes are 161077976 in the
sustained provider observation; earlier retirement does not reduce this
observed peak. The new physical Vulkan regression also passes.

Rank-two stacked contraction geometry is shared by the tensor recorder
and GPU replay. It checks the physical plane boundaries, logical inner
extent and flattened output extent. Both ordinary batched and stacked
pending products submit through the same checked runtime entry point.
Selected replay no longer constructs temporary rank-three pending views
and reshapes the output back, and refuses invalid plane counts and output
shapes before submission.

The direct-geometry candidate passes the native Metal bitwise fixture
and the additional invalid-geometry assertions. Its short matched median
is 1.468594 (1.459263–1.479700), with all 1,386 MPS admissions and one
independent numerical failure. Its sustained median is 1.500589
(1.496451–1.506159), with all 59,400 MPS admissions and 138 independent
numerical failures. Both Linea payloads remain bitwise identical to the
preceding candidate. Sustained performance is effectively unchanged;
no speedup is attributed to the shared geometry refactor.

Using the existing warmed qualification protocol with two warmup updates
and 600 measured updates per implementation per pair, the retained
candidate gives median 1.484573 times PyTorch (1.479215–1.487196).
Every one of the five paired ratios satisfies 1.50, and all 59,598
matrix products in the separate provider capture admit MPS. The numerical
comparison of the independently evolved final checkpoints still fails 126
fields. The trained-state panel that includes first-use execution remains
above the ceiling, so neither it nor full end-to-end training is qualified
by this warmed timing result.
