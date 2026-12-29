# 407. Exclusive binding transposes are selected directly

Status: Accepted, 2026-12-20. Partially supersedes
[0363](0363-selected-matrix-replay-can-read-right-transposes-directly.md) and
[0406](0406-selected-matrix-products-consume-both-transposed-layouts.md):
the exception for transposes of leading bindings.

## Context

Selected replay previously retained every leading-binding transpose so
that a caller could prepare and reuse it across physical microbatches.
When all consumers are compatible products, the direct product layouts
can consume that binding without an additional copy. For one physical
microbatch, the preparation path never runs, so each such transpose
otherwise produces its own allocation and dispatch.

## Decision

Apply the same exclusive-consumer, matching-plane and retained-output
conditions to transposes of all producer slots, including leading
bindings. Extend the original binding lifetime through the selected
products. Selection-aware preparation visits only materialized transpose
steps. Pinned transposes and transposes with other consumers retain the
existing preparation and exact-source-storage reuse contract. The
unselected preparation and diagnostic replay APIs keep their original
behavior.

## Consequences

Selected execution avoids a transpose buffer and command wherever the
physical product can read the original binding. Selection and warmup
share the same resolved layout. A retained transpose still has an
observable value and may be reused across replay windows. The direct
product path uses the already qualified arithmetic and provider fallback
implementations.

## Evidence

The regression first fails on the previous selection implementation.
All seven selected layout tests, the exact-source preparation and
selected warmup tests, four resident trainer tests, CPU-only gate, and
the ADR and runtime-symbol gate pass. The preparation fixture passes on
physical Metal and Vulkan with one both-transposed product, one
materialized pinned transpose and one right-transposed product. Both
traces have zero dropped events.

V7b short median is 1.476111 times PyTorch, with all five pairs below
1.50. The separate sustained common-checkpoint panel gives 1.506598,
with median 21.961045 versus 14.585491875 ms/update. The remaining
difference to the hard ceiling is 0.082807 ms/update. Direct predecessor
median ratios are 0.994853 for fresh execution and 0.993382 after
update 1100. The short trace contains 333 physical commands per update
versus 358, 25 fewer transpose commands, and all 1,386 matrix products
admit MPS. All 59,400 sustained matrix products admit MPS.

The 114-record final tensor payload is identical to the predecessor
for both short and sustained execution. The independent short numerical
comparison fails two first-moment fields, and the sustained independent
trajectory fails 139 fields. The sustained timing and independent
numerical gates remain open.
