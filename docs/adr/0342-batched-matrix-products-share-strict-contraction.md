# 342. Batched matrix products share strict contraction

Status: Accepted, 2026-12-10. Extends
[0309](0309-tensors-separate-storage-from-numerical-operations.md). Extended by
[0363](0363-selected-matrix-replay-can-read-right-transposes-directly.md) and
[0364](0364-matrix-products-select-a-numerical-contract.md). The latter
selects accelerated products by default and preserves this ordered algorithm
for the strict policy. Also extended by
[0381](0381-pending-operations-and-selections-own-execution.md) and
[0383](0383-feed-forward-weights-use-output-major-layout.md).

## Context

Attention heads and minibatches need several independent matrix products.
Each operand already uses contiguous row-major storage. The runtime must
verify that every invocation stays inside its own batch.

## Decision

`batched_matmul` contracts the last two dimensions of two equal-rank tensors.
Other dimensions must agree. The tensor layer checks shapes before calling
`BatchedMatmulStorage`. The CPU product uses the same accumulation routine for
one or many matrices. A resident GPU product uses the strict matrix shader's
arithmetic and a batch-aware entry point. It computes the batch from the
flat output row, then selects the corresponding right matrix. The runtime
checks the total sizes against both buffers and the shader's index width.

## Consequences

A rank-four tensor can dispatch all its batch and head pairs as one operation.
The accumulation order within each output is the same as the ordinary matrix
product. The batched dispatch uses the strict entry and adds addressing work to
its shader. The classified single-matrix entry keeps its existing addressing.

## Alternatives considered

Dispatching an ordinary product for every batch would require a way to expose
owned resident sub-buffers or copy each matrix, with a submission per batch.
Implicit batch broadcasting would need additional shared shape and stride
rules, which are independent of this contraction.
