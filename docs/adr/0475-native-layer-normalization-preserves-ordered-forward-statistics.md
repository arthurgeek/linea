# 475. Native layer normalization preserves ordered forward statistics

Status: Accepted, 2026-12-20. Extends [ADR 0374](0374-recorded-layer-normalization-admits-qualified-row-algorithms.md).

## Context

The six-window V8a common-state diagnostic isolated normalization and
softmax as independent sources of gradient discrepancies. The
matrix-only accelerated control passed the existing elementwise bound
for all 37 parameter gradients. Small forward differences can move
a ReLU input across zero and change an upstream gradient.

The native LayerNorm forward path used SIMD sums and native reciprocal
square root. The ordered control uses increasing-column binary32
accumulation and the shared inverse-deviation function.

## Decision

Keep the fused forward operation and both resident outputs. Assign each
thread one row and dispatch the forward entry with 64 rows per
workgroup. Accumulate offsets and centered squares in increasing column
order. Call the existing compiler-translated inverse-deviation function
with the admitted unit scale, preserving its scalar rounding contract.

For admitted magnitudes and checked widths, native addition and
subtraction of the centered values stay normal or zero. A power-of-two
width permits exact binary scaling when the quotient remains normal.
Squared subnormal terms and their accumulation use the software
binary32 helpers. Rejected rows retain the existing scaled ordered
algorithm and exceptional-value handling.

The retained inverse is independent of the row scheduling. The
backward and final application entries keep their existing dispatch
geometry until separately qualified. No numerical policy or tolerance
changes at this boundary.

## Evidence and consequences

On Apple M1 Pro, a direct test of the production forward kernel with
the compiler-generated software callback matched the ordered control
in 36 combinations of widths 1, 7, 31, 32, 33, 128, 256, 384 and 1024
and epsilon 0.25, 1e-5, 2^-40 and 2^40. The 492960 output values and
2340 retained inverse words had no nonzero output or inverse
differences. A separate signed-zero probe across the same combinations
had 330095 zero outputs and no zero sign differences.

These probes establish the tested kernel arithmetic. End-to-end V8a
gradient, checkpoint and performance qualification remains required.
The row-parallel approach is slower than the previous SIMD sum in
isolated synthetic kernel measurements. Whole-update measurements
must establish the cost and guide subsequent specialization.

A software-only row retains the ordered result but wastes native
arithmetic on normal values. Parallel sums and approximate inverse
deviation are fast but the measured V8a gradients motivate preserving
the canonical statistics. Computing the squares in parallel and
serializing their accumulation in one SIMD group was also tested;
parallel independent rows reduced that candidate's cost.
