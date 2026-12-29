# 452. Strict recorded contractions preserve live adjoint seeds

Status: Accepted — 2026-12-21. Extends
[0364](0364-matrix-products-select-a-numerical-contract.md) and
[0446](0446-prepared-training-records-one-objective-on-each-backend.md).

## Context

The eager Strict derivative of a matrix product accumulates each contraction
term into the existing adjoint. A recorded reverse graph historically built
a zero-seeded product and added it to the previous adjoint. These operations
have different binary32 rounding. In the cancellation control, a direct
contribution of `1e20` is followed by contraction terms `-1e20` and `1`.
Eager execution produces `1`; the prior recorded association produces `0`.
The prepared CPU executor makes this distinction observable on both backends.

## Decision

A seeded Float32 matrix product takes three inputs with checked compatible
batch shapes. Each output starts from the supplied initial word and visits
contraction terms in the existing Strict order, separating multiplication
and addition. An empty contraction copies the seed bits. The CPU uses the
existing seeded product implementation. Resident GPU execution packs the
left operand and initial values in a device buffer and launches the ordered
kernel using the existing three-buffer ABI. The packing and kernel are
subject to existing dependency, retirement, range and allocation checks.
No host transfer or accelerated matrix provider is used for seeded work.

When recording the Strict reverse of a distinct-operand product with an
existing adjoint, retain the three operand slots and directly emit a seeded
product. The ordinary two-input layout/transpose fusion applies only to
ordinary products. The physical executor observes the seed and both operands
through the same lifetime selection used for other recorded values.
Accelerated contractions and zero-seeded ordinary products retain their
existing policy. The seeded operation has Strict arithmetic even when a
caller selects a different replay policy for ordinary products.

This decision covers the distinct-operand contraction recurrence. Shared
operands whose eager reverse interleaves two writes, and non-product
reductions that also accumulate into existing values, require additional
qualification before claiming universal eager-versus-recorded bit identity.
Historical exact resume still requires its matching executable identity;
numerical continuation can explicitly select a new executable.

## Consequences

The cancellation fixture holds the recorded contraction to the independently
computed eager result. A seeded resident product performs an additional
checked packing operation. Its cost remains visible in Strict path
qualification. The existing Accelerated paths require their independent
numerical and performance qualification as before.

## Alternatives considered

**Add the prior adjoint after a zero-seeded product.** The separate rounding
loses the cancellation fixture's final term.

**Use an accelerated matrix beta parameter.** A provider applying beta after
its internal contraction does not establish the per-term seeded order.
