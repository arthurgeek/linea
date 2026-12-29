# 373. Recorded causal softmax admits qualified row algorithms

Status: Accepted, 2026-12-19. Extends [ADR 0365](0365-blocked-matrix-sums-specify-their-order.md), [ADR 0369](0369-gpu-execution-selects-a-device-provider.md) and [ADR 0372](0372-recorded-gelu-admits-a-qualified-gaussian-cdf-algorithm.md).

The forward entry is extended by [ADR 0476](0476-native-softmax-preserves-ordered-probability-statistics.md), which preserves the ordered probability statistics.

## Context

A physical native Metal V9 trace assigned 98.65 ms per optimizer update
exclusively to the centered exponential of packed causal attention. It
also materialized the exponential weights and separate row reductions.
An independent native SIMD-group row operation on the same device produces
complete outputs at competitive elapsed times. Parallel accumulation and
native exponential evaluation can change intermediate rounding.

## Decision

`tensor.SoftmaxArithmetic` selects the numerical contract for recorded
causal softmax. `.Strict` retains the existing scalar operations and
reduction order. `.Accelerated` admits a qualified stable probability
normalization with full Float32 inputs and outputs. Eager CPU and
unsupported devices use the strict algorithm. The choice is independent
of matrix multiplication and GELU arithmetic. The existing softmax
adjoint consumes the actual forward probabilities. ADR [0376](0376-accelerated-softmax-adjoints-use-qualified-row-dots.md) extends the Accelerated policy to qualified row adjoints; Strict retains the ordered reduction and scalar arithmetic. Ordinary scalar exponential and
arithmetic keep their existing semantics.

The initial native Metal operation covers contiguous rank-two rows with
1 through 256 columns. It reads the bound mask, including a caller's
replacement mask in a recorded plan. Either sign of zero includes a score;
other mask bits exclude it. Negative infinity excludes a score. An entirely
excluded or negative-infinite row yields positive zeros. A visible NaN or
positive infinity yields the canonical computed NaN across the device row,
consistent with the existing device algorithm. Other rows use a stable
maximum, full Float32 exponentials and independent SIMD-group partial sums.

The normalized probability comparison against a Float64 stable reference
uses an elementwise absolute tolerance of 2e-7 or relative tolerance of
2e-6 and relative L2 tolerance of 2e-6, separately for each result tensor.
For extremely small weights, the normalizer is at least one and omitting
weights below `exp(-80)` introduces less than 256 times that quantity.
The kernel retains the small centered exponent, evaluates a scaled normal
exponential and rounds the final binary32 encoding with integer shifts.
This avoids flushing representable subnormal probabilities on the admitted
device. The edge fixtures independently compare canonical NaNs, exact
excluded zeros and subnormal output encodings.

The native entry requires a 32-lane SIMD group and a 64-thread workgroup.
It uses the existing bounded pipeline cache and retained binary submission
lifecycle. An unavailable pipeline or unsupported shape selects the
portable composition under the same explicit contract. Other failures
propagate normally. The native entry and image identity appear in the
existing GPU profile. A provider cannot change the device or read gradients
back to the host.

## Consequences

The reference Transformer selects the accelerated softmax for fresh runs
and persists the requested policy. Existing checkpoints without that
metadata select strict softmax. Exact continuation additionally requires
compatible effective algorithms; provider trace evidence is required for
hardware qualification. The initial M1 Pro shader was independently
checked across 30 geometry and mask fixtures (over twelve million output
lanes), including exceptional, tail and extreme finite inputs. Whole-model qualification remains distinct engineering work.
