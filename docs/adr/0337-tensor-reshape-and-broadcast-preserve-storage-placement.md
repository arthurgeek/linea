# 337. Tensor reshape and broadcast preserve storage placement

Status: Accepted, 2026-12-10. Extends [0309](0309-tensors-separate-storage-from-numerical-operations.md)
and [0322](0322-device-allocation-domains-retain-arena-observations.md).
Extended by [0338](0338-tensor-axis-permutation-copies-within-its-storage-domain.md),
[0339](0339-tensor-axis-reductions-fold-in-row-major-order.md), and
[0343](0343-tensor-slices-copy-a-checked-window.md).

## Context

Shape-dependent programs need to reuse flat storage at another rank and apply
values, such as a per-column bias, across larger shapes. Residency and allocator
dependencies must survive these operations.

## Decision

Reshape consumes the tensor. A compatible element count moves its storage into
the result at the new rank. An incompatible count returns the original tensor
through the error arm. The operation inspects dimensions before transferring
storage.

Broadcast validates trailing axes once in `std.tensor`. Storage that opts into
`BroadcastStorage` receives the checked output dimensions and row-major source
strides. Expanded axes have zero source stride. Output storage is owned by the
caller and follows the input's allocation domain. GPU storage copies raw words
through a device kernel, with a descriptor proportional to rank. The existing
submission retains inputs and geometry through completion. Elementwise
`zip_with` keeps its equal-shape rule.

## Alternatives considered

An implicit broadcast in zip would combine two changes to the numerical
contract and obscure its allocation. A strided view would require a separate
storage and borrowing contract. Explicit owned broadcasting works with the
existing row-major storage and lifetime rules.
