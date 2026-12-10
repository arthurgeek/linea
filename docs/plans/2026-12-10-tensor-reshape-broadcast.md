# Tensor Reshape and Broadcasting Implementation Plan

**Goal**

Add owned reshape and broadcasting to Linea tensors with one ordinary CPU and GPU example.

**Spec**

[Tensor library expansion](../specs/2026-11-30-tensor-library-expansion-design.md)

Keep compile-time rank, runtime dimensions, and explicit storage placement.
Structural operations preserve element bits. Keep the existing equal-shape
`zip_with` and scalar `reduce` contracts. Axis permutations, slices, reductions,
and strided views have separate delivery boundaries.

## 1. Change shape by transferring ownership

- [x] Add source-level tests in `std/tensor/tensor.lin` for a `[2, 3]` matrix
  becoming `[3, 2]` in the original row-major order, scalar and empty reshapes,
  and a dimension mismatch or overflow returning the original tensor.
- [x] Implement `reshape[let output_rank: UInt64](sink self: Self, shape:
  [UInt64; output_rank]) -> Result[Tensor[T, output_rank, S], Self]`.
  Both result arms carry `self`'s dependencies. Reuse the existing checked
  element-count function and move the same storage only after validation.
- [x] Verify using the tensor module tests, including a reshape under an
  allocator that has no room for another element buffer. Sign the checkpoint.

## 2. Verify a shared broadcast plan and use it on CPU

- [x] In `std/tensor/tensor.lin`, compute right-aligned row-major source
  strides and the checked output count before any allocation. Absent and
  expanded axes contribute zero source stride. Refuse rank contraction and
  incompatible extents. A scalar has one element. Shapes such as
  `[UInt64.max, 2, 0]` are empty and require no index mapping.
- [x] Put the storage operation behind a separate `BroadcastStorage[T]`
  capability. Let `Tensor.broadcast_to` expose it only for supporting
  storage and pass the validated plan to that storage. Existing custom
  `Storage` implementations keep their contracts.
- [x] Implement `BroadcastStorage[Float32]` for `Cpu[A]` in
  `std/tensor/cpu.lin`. Allocate using the source allocator and copy each
  element at the plan's source index. Test interior singleton axes,
  leading axes, zero and one, invalid and overflowing output extents,
  allocator refusal, and signed zero and NaN payload bits.
- [x] Run the focused source tests under Nix and sign the checkpoint.

## 3. Broadcast resident storage

- [x] Add a device witness before implementation. Compare full resident
  results against independently computed row-major values, including an
  interior expanded axis and a narrowed allocator budget.
- [x] Implement the capability for `Resident[B, T]` in `std/gpu/gpu.lin`.
  Use the existing `GpuResidentBuffer` allocation and job lifetime
  contracts in `std/mem/gpu.lin`. Supply bounded dimension and stride
  metadata to a device-side indexing kernel and copy raw element words.
  Keep the value buffer resident through completion. Share the shader
  and validation path between Metal and Vulkan where the backend permits.
- [x] Qualify range and byte-extent checks, ordinary and arena-backed output,
  allocation refusal, and exact copy bits including wide element types.
  Use the existing GPU image and hardware checks and record any hardware gap.

## 4. Integrate the numerical example and qualify the PR

- [x] Extend `examples/tensor_pipeline.lin` with a flat per-column bias.
  Reshape it to `[1, columns]`, broadcast it over the product, and add it
  using the existing `zip_with` through one storage-generic function.
  Preserve the existing algorithm and its independent scalar oracle.
  Check every biased element on CPU, GPU, and GPU arena storage against
  independently calculated values.
- [x] Add a runnable CPU walkthrough to `docs/learn/15-gpu-tensors.md` and
  record the ownership and shape rules in the semantics and stdlib docs.
- [ ] Run focused conformance, guide, formatter, and physical M1 Pro GPU
  checks in Nix. Exercise Vulkan through the existing GPU qualification
  commands. Push signed checkpoints to one PR and confirm `merge-ready`
  on the final head.

### Hardware evidence

The M1 Pro ran the resident broadcast tests and the complete biased pipeline
with skips denied under `-O3`. The example's CPU, device and arena results
all matched the independent expected values. The broadcast image passed
the Vulkan 1.1 SPIR-V validator. The native Vulkan fault harness passed 508
isolated cases, including invalid broadcast geometry and metadata allocation
refusal. Physical execution on a non-Apple Vulkan device remains unverified.
