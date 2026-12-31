# 364. Matrix products select a numerical contract

Status: Accepted, 2026-12-18. Extends
[0342](0342-batched-matrix-products-share-strict-contraction.md) for the
explicitly selected accelerated contract. Preserves [0013](0013-no-undefined-behaviour.md)
and the ordinary scalar arithmetic contract. Extended by
[0381](0381-pending-operations-and-selections-own-execution.md). Extended by
[0452](0452-strict-recorded-contractions-preserve-live-adjoint-seeds.md)
for seeded ordered contractions.
The Apple CPU provider and independently contracted CPU adjoints are
superseded by [0482](0482-linea-owns-computational-algorithms.md).

## Context

An ordered, separately rounded dot product is useful for reproducible
experiments and backend verification. It also disallows hardware matrix
instructions whose full-precision multiply-accumulate and internal
accumulation order differ. On the physical M1 Pro, a four-update reference
Transformer diagnostic using these instructions passed all existing numeric
comparison thresholds with different checkpoint bits. Five alternating
complete-update pairs measured a 26.8% elapsed-time reduction for the dense
products alone. That warrants a separate numerical contract for tensor
algorithms.

## Decision

`tensor.MatrixArithmetic` selects `.Strict` or `.Accelerated`. Heap and
resident `matmul` and `batched_matmul` accept the policy, defaulting to
`.Accelerated`. A storage implementation can always execute the strict
algorithm; the policy authorizes additional algorithms, never a hidden
transfer or a requirement to accelerate on unsupported hardware. Other
element types continue to use their existing arithmetic. Historical
experiment configurations request `.Strict` explicitly. Recorded execution
must carry the chosen policy through forward and reverse products; a saved
training state records it, and an archive without this field denotes the
historical strict policy.

Strict Float32 products initialize at positive zero, round each product and
addition separately, and visit the contraction axis in increasing order.
Canonical computed NaNs, subnormals and exceptional values obey the existing
scalar contract. Empty contractions return positive zero.

Accelerated Float32 products may use full-binary32 multiplication and
addition, fused multiply-add, and alternative association of the terms.
Every operand remains binary32. A backend cannot substitute TF32, Float16,
BFloat16 or another reduced input format. The result may vary in bits with
hardware, algorithm or accumulation order, but the admitted operations and
error bound are independent of the compiler optimization level. Ordinary
scalar arithmetic, integer arithmetic, ownership, bounds and failure
semantics are unchanged.

The hardware authorization is restricted to a contraction of at most 2^20
terms whose operands are finite and either zero or normal binary32 numbers
with magnitude at most 2^40. A backend may choose a smaller admitted region.
The sum of absolute products is at most 2^100, so no permitted accumulation
order can cause overflow. Implementations must preserve the precision of
normal input operands. Intermediate results within the subnormal range may
be rounded or flushed to zero, including subnormal partial sums used by
subsequent arithmetic operations. This is an explicitly bounded property of
the accelerated product algorithm; scalar arithmetic retains subnormals.

For admitted operands and n terms, let u = 2^-24, eta = 2^-126 (the smallest
positive normal), gamma_k = k*u/(1-k*u), and S be the sum of absolute exact
products. The required absolute error relative to the real dot product is
at most gamma_(2n)*S + 6*n*eta/(1-2*n*u). The first term bounds full-binary32
rounding. The second conservatively permits each of at most 2n operations to
lose up to three subnormal quantities (two intermediate inputs and an
output). The standard accumulation of relative errors bounds their
amplification by 1/(1-2*n*u). A permitted summation tree uses each input term
once. No reduced-precision normal operands are authorized. The result
retains its declared binary32 precision; either sign of a zero result is
permitted. For n=0, the result is positive zero. A backend must establish
that its arithmetic satisfies this contract before enabling the hardware
path.

Nonfinite inputs, subnormal inputs, inputs above the admitted magnitude
limit and contractions outside the admitted length execute the existing
strict product. The fallback is decided from actual operands, not from
assumptions about the calling model. This preserves the defined NaN,
infinity, subnormal and signed-zero behavior for those cases. Shape and
allocation errors retain their existing meaning. Device execution keeps its
resident storage, dependency ordering and completion guarantees.

Native Metal may use bounded trailing zero padding to reach a qualified tile
geometry and crop the output to its original logical shape. This is permitted
only for accelerated products, with the original operands still classified.
The additional contraction terms are exactly zero. In an ordered fallback
they preserve the positive-zero initial accumulator, canonical NaNs, infinities
and finite results. In an admitted hardware contraction, inserting zero terms
adds no rounding of normal partial sums, and a subnormal partial sum discarded
during a run of zero terms is lost at most once before another nonzero term.
Thus the error contract applies to the original contraction length. Neither
the selected precision nor the output shape changes.
Native Metal admits medium products starting at 2^25 logical
multiply-accumulates for the generated SIMD provider and 2^23 for MPS.
Padded work is bounded to twice the original work. The same provider-specific
threshold checks the original and padded products. The measured V4 residual
contractions contain 12.58M or 25.17M terms. Five alternating isolated-runtime
pairs reduced its median from 132.74 to 25.64 ms per update when these products
used MPS, with all 1,386 measured-segment products admitted. Twelve medium
geometry/layout fixtures checked the full Float64 error bounds, normal
operand precision, and bitwise ordered fallback for an exceptional operand.
The threshold is a selection heuristic independent of numerical admission.

On qualified Apple Silicon CPU systems, the optional system Accelerate
library supplies full-binary32 matrix products for sufficiently large
contractions. The runtime verifies dimensions, extents, disjoint writable
storage and all operand bits before writing an output. Other hosts, absent
providers and rejected inputs keep the ordered implementation. A reserved
result is published only after the provider initializes all elements.
The calling floating-point environment and errno are restored. Linea's
portable host worker policy governs its own independent output-row tasks;
the native library manages the internal workers of its synchronous call.

Eager automatic differentiation carries the same matrix arithmetic policy
through the forward product and both transpose products in the pullback.
Under the accelerated policy, both adjoints may be contracted independently
and added to the live adjoint in operand order, including shared operands.
The implementation reserves both temporary results and establishes both
providers before modifying any adjoint. If either contraction is refused,
the ordered pullback is used for both. Strict retains the original seeded
contraction order. Completed native CPU products are counted for diagnostic
execution evidence and checkpoint provenance.

## Consequences

The ordinary language arithmetic remains suitable for exact reproducibility.
Numerical applications can use hardware matrix operations through the same
checked tensor interfaces, and can select strict execution for regression
fixtures and historical training. Backend eligibility and the actual
selected algorithm must be observable in qualification diagnostics.

The first portable policy implementation is allowed to fall back to the
existing ordered product. A native hardware provider is a separate
qualification step and must include adversarial precision and exceptional
value tests as well as sustained workload and checkpoint measurements.

## Alternatives considered

Removing the ordered algorithm entirely would discard a useful independent
reference implementation and invalidate historical replay guarantees.
Global fast-math flags would relax ordinary scalar semantics and may
introduce poison-producing assumptions about values. Reduced input precision
would change a separate numerical property; it requires a distinct, explicit
future contract. None of those changes is part of this decision.
