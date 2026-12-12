# Owned Tensor Axis Permutation

Implement the next shape operation in the [tensor expansion specification](../specs/2026-11-30-tensor-library-expansion-design.md).
This slice builds on the reshape and broadcasting changes in PR #226.

## Public contract

`input.permute_axes(axes)` returns an owned tensor of the same rank, element
type, and storage backend. Output axis `i` takes its extent from input axis
`axes[i]`. Every input axis must occur exactly once. An out-of-range or repeated
axis returns the storage backend's shape error before allocation. A rank-zero
tensor accepts the empty permutation. An empty tensor preserves the permuted
extents without computing strides or accessing elements. Identity permutations
follow the same owned-result and allocator contracts as other permutations.

The input is observed. The operation preserves every element's bits and uses
the source allocator, including a device arena when supplied. Existing custom
storage implementations opt into permutation separately from broadcasting.

## Implementation and qualification

- [x] Add a focused CPU conformance case with an independent result for a
  nonsquare transpose. Include a rank-three permutation, rank zero, an empty
  tensor with large extents, invalid axes, original input ownership, and
  allocation refusal.
- [x] Validate permutation axes and build output extents and source strides in
  `std/tensor/tensor.lin`. Reuse the checked row-major index mapping for
  broadcasting. Make the CPU backend use the same allocator and bit-preserving
  copy loop for both operations.
- [x] Use the verified resident copy submission from PR #226 for device
  permutation. Verify wide element bits on Metal and allocation and lifetime
  behavior in a device arena. Run the existing Vulkan image validation.
- [x] Show the nonsquare transpose in a runnable example, add a checked
  guide excerpt, and document axis order and error behavior.
- [ ] Use CI for full qualification in the permutation PR.

The focused CPU conformance case, executable example, and tensor guide passed
in Nix. The M1 Pro ran the resident UInt64 transpose at `-O3` with skips denied
and checked two arena epochs. The existing GPU shader-validation gate passed.
Physical execution on a non-Apple Vulkan device remains unverified.
