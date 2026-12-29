# 376. Accelerated softmax adjoints use qualified row dots

Status: Accepted, 2026-12-19. Extends [ADR 0373](0373-recorded-causal-softmax-admits-qualified-row-algorithms.md).

## Context

The recorded causal softmax adjoint materializes weighted upstream values,
reduces each row, subtracts the dot and weights the result again. A
native Metal diagnostic with the actual four original kernels and a
single fused row kernel measured 1.235 versus 0.444 ms for 12288 rows and
3.650 versus 1.0065 ms for 49152 rows of width 256. The fused kernel
preserves the exact ordered result on rejected rows and permits a
parallel dot under the existing explicit accelerated softmax policy.

## Decision

The requested `SoftmaxArithmetic` follows recorded forward probabilities
into their reverse operation. `.Strict` continues to use the existing
ordered dot and separate scalar operations. `.Accelerated` permits
native row fusion for contiguous last-axis Float32 rows of width 1 through
256 on a qualified 32-lane SIMD-group Metal device. Unsupported providers
and unavailable native entries use the original composition.

For an admitted row, each nonzero probability is positive and lies in
[2^-40, 1], and its upstream value is zero or has magnitude in [2^-40,
2^30]. Other rows use the exact ordered dot and the original element
callback. A zero probability of either sign ignores even a nonfinite
upstream value and yields positive zero. Each native dot uses full
binary32 products and SIMD-group accumulation. It may contract operations
and vary the sum order. The result uses the retained probabilities and
binary32 difference. A potentially subnormal final product is recomputed
with the compiler's exact scalar helper. Rejected rows retain canonical
NaNs, subnormals and signed-zero behavior of the ordered algorithm.

The native shader uses the exact scalar helpers linked from the actual
standard-library callback. It consumes the two original pending jobs on
acceptance. A refusal before submission returns both inputs intact for
portable execution. An accepted submission failure propagates normally.

The physical qualification compares full admitted output against an
independent Float64 row dot with absolute tolerance 2e-9 plus relative
2e-6 and relative L2 tolerance 2e-6 on representative gradient fixtures.
Rejected rows are compared bitwise against the original ordered pipeline;
these tests include exceptional probabilities, zero masked gradients,
subnormals and nonfinite upstream values. These fixture tolerances are
qualification bounds, not a universal absolute error promise for arbitrary
input magnitude. The selected policy permits the specified Float32
algorithm and retains ordinary scalar semantics elsewhere.

## Consequences

Fresh reference Transformer checkpoints record the extended softmax
contract. Historical missing policy metadata continues to select Strict.
An Accelerated checkpoint from before this decision can be continued under
the numerical contract; effective provider and algorithm identity must
match to claim bitwise replay. The new contract version distinguishes
those executions. Full training qualification requires matched numerical
and performance panels independently of these isolated fixtures.
