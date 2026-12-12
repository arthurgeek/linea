# Seeded Tensor Axis Reductions

Follow the axis-reduction contract in the
[tensor expansion specification](../specs/2026-11-30-tensor-library-expansion-design.md).
Axis reduction shares the tensor storage interface with reshape, broadcasting,
and permutation. It folds each group directly in source order.

## Contract

- Validate that the fixed-length axis list contains only distinct valid indices.
  Axis list order does not affect traversal or result.
- `reduce_axes_keep_dims(axes, seed, combine)` preserves rank and replaces each
  selected extent with one. `reduce_axes(axes, seed, combine)` drops the selected dimensions, infers
  its result rank from the expected tensor type, and checks that rank before
  allocating. Linea accepts a symbolic rank in a type but currently rejects
  arithmetic over length parameters in a type.
- Each output starts with the seed, then folds its contributing input elements
  in increasing source row-major order through the ordinary binary body. An
  empty group returns the seed with identical bits. An empty result performs
  no arithmetic. The existing whole-tensor `reduce` retains its tree order.
- Validate output counts and byte extents before allocation. Keep results in
  the input allocation domain. Device admission remains compiler-certified and
  device data stays resident.

## Work

- [x] Add CPU conformance for noncommutative folds, interior axes, reversed
  axis order, singleton and empty groups, rank zero, invalid axes, and
  checked allocation refusal.
- [x] Implement the shared output shape and coordinate plan and CPU kept
  dimensions. Then add the checked dropping-rank entry point over that plan.
- [x] Implement resident Float32 axis folds through the existing certified
  binary-body path. Add a separate segmented entry point alongside the existing
  whole-tensor tree reduction. Validate compact shape metadata in the runtime,
  map each invocation to one output, and visit that output’s input coordinates
  in source order. Verify Metal values, arena lifetime, empty groups, and Vulkan
  shader qualification.
- [x] Qualify the shared CPU and resident behavior with an independent row-wise
  oracle and a checked guide example.
- [ ] Qualify the complete branch in CI.

The CPU acceptance case passed under the Nix shell at the default optimization
level and at `-O3`.
The row-centering example matched its independent expected values. The
M1 Pro verified the ordered resident fold, rank zero, exact empty-group
seeds, empty output, a multi-workgroup case, and two device arena epochs.
The native fault harness passed 509 isolated cases, including malformed
geometry and allocation refusal. The Vulkan 1.1 validator and the existing
shader gate passed. Physical execution on a non-Apple Vulkan device remains
unverified.
