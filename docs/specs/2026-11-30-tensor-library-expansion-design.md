# Linea Tensor Library Expansion

**Proposed.** The first milestone is one storage-generic implementation of
stable row-wise softmax that runs on CPU and Vulkan, with explicit placement
and a specified reduction order.

## Design contract

Keep `Tensor[T, rank, S]`. The element type and rank remain compile-time
parameters, dimensions remain runtime values, and `S` determines storage,
allocation errors, and ownership. Algorithms use ordinary Linea functions.
Device execution retains compiler-certified admission, explicit transfers,
and explicit errors for unsupported operations.

- **Validate shapes before allocation or submission.** Check axes, dimensions,
  element counts, and byte extents. Zero-sized tensors are valid.
- **Preserve existing operations.** `zip_with` continues to require identical
  shapes. `reduce` continues to return a scalar with its existing reduction
  contract. Add separate operations for broadcasting and axis reductions.
- **Preserve numerical semantics.** Transfers and structural copies preserve
  bits. Arithmetic follows Linea's rounding, subnormal, NaN, and checked
  integer rules. Each new reduction defines its evaluation order.
- **Preserve ownership.** An owned result settles through its allocator.
  A future view carries the lifetime of its backing storage. Device operations
  keep their inputs and outputs resident.

See [ADR 0309](../adr/0309-tensors-separate-storage-from-numerical-operations.md)
and the [tensor guide](../learn/15-gpu-tensors.md) for the existing contracts.

## Implementation milestones

| Milestone | Deliverable | Acceptance example |
| --- | --- | --- |
| 1. Shapes and layout | Add `reshape`, `permute_axes`, `slice`, and `broadcast_to`. Share shape rules in `std.tensor` across CPU and Vulkan. Start with owned results. | Reshape `[2, 3]` to `[3, 2]`, transpose a nonsquare matrix, and use a broadcasted `[3]` bias with a `[2, 3]` matrix. |
| 2. Axis operations | Add `reduce_axes`, kept-dimension reductions, and broadcasted elementwise combination. Build `sum` and `max` on those operations. Follow with scans, `argmax`, and batched matrix multiplication. | Compute row maxima and row sums, then run stable softmax through one CPU/Vulkan pipeline. |
| 3. Typed storage and kernels | Generalize construction, storage, transfers, and kernel signatures so input and output element types can differ. Add explicit casts. Qualify CPU Float64 first, then qualify Float64 and integer device operations per backend capability. | Run Float64 tensors on CPU and on a qualified device. Produce a Boolean tensor from a Float32 comparison. |
| 4. Numerical operations | Add gather/scatter and concatenation, then qualify convolution and window reductions, sorting and top-k, keyed random generation, FFTs, and linear solves and decompositions independently. | Give each operation a reference oracle and specify edge cases such as duplicate scatter indices, ties, padding, or singular inputs. |
| 5. Pipeline compilation | Keep the eager API and add an explicit compilation boundary. Fuse adjacent pure elementwise operations first. Extend to reductions and matrix products after defining dependency, error, and allocation semantics. | Compile a pointwise chain to one device dispatch without allocating an intermediate tensor. Compare outputs and errors with eager execution. |
| 6. Automatic differentiation | Add reverse-mode differentiation for a documented set of floating-point operations. Start with elementwise arithmetic, broadcasting, sum, and matrix multiplication. Define errors for unsupported derivatives. | Check analytical gradients for a small regression model, including reductions over broadcast dimensions in the backward pass. |

## First delivery

**Broadcasting.** Align dimensions from the trailing axis. Dimensions are
compatible when they are equal or one is `1`. When one side is `1`, take the
other extent, so broadcasting `0` with `1` produces `0`. Reject incompatible
shapes before touching storage. Share this logic between `broadcast_to` and
broadcasted elementwise operations.

**Axis reductions.** Validate that axes are unique and in range. Dropping axes
removes them from the result rank. Keeping them replaces their extents with
`1`, so the result can broadcast back over the input. Specify the traversal
and grouping before implementing device reduction. A seeded reduction over an
empty axis returns the seed at each output position.

**Softmax qualification.** For each row, subtract its maximum, exponentiate,
sum the exponentials, and divide by the row sum. Use large finite inputs that
would overflow before the maximum subtraction. The full demonstration requires
a qualified device `exp` path. Row-wise centering and normalization qualify
broadcasting and axis reductions independently of that path.

## Repository work and verification

- `std/tensor/` owns the public API, shared shape rules, and the CPU reference
  implementation. `std/gpu/` and `std/mem/gpu.lin` own resident storage and
  submission adapters. Extend compiler admission and device lowering where an
  operation requires a new kernel contract.
- Record shape, result, and numerical rules in `docs/linea-semantics.md`. Add
  an ADR for changed contracts and a runnable pipeline in the tensor guide.
- Start each operation with an executable case. Cover rank zero, empty tensors,
  incompatible shapes, repeated axes, overflowing extents, allocation failure,
  and device arena lifetimes. Use independent numerical references and exact
  bit checks where the contract specifies identical results.
- Run focused CPU conformance and device validation in the Nix shell. Qualify
  GPU numerical behavior on real hardware. For fusion, verify dispatch and
  allocation counts alongside numerical results.

Deliver broadcasting and axis reductions over the existing Float32 backends
first. Typed kernels, wider numerical operations, pipeline compilation, and
differentiation each get separate review and qualification.
