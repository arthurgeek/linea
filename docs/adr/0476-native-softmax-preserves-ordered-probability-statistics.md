# 476. Native softmax preserves ordered probability statistics

Status: Accepted, 2026-12-20. Extends [ADR 0373](0373-recorded-causal-softmax-admits-qualified-row-algorithms.md). Extended by
[ADR 0458](0458-excluded-softmax-weights-do-not-advance-compensation.md).

## Context

The V8a common-state experiment separated matrix products, LayerNorm
and softmax. With only native accelerated softmax selected, raw
gradient differences exceeded the existing bound. Small forward
differences can change ReLU activation boundaries before AdamW.
Ordered LayerNorm forward statistics resolved the independent
normalization-only discrepancy (ADR 0475).

## Decision

Retain the fused device-resident row operation and its mask,
exceptional-value and geometry contract. Select the private generated
native entry from the existing checked scalar softmax callback.
Compute maxima from ordered binary32 words so subnormal score
comparison does not depend on device denormal handling. Use the
compiler-generated guarded scalar exponential in each visible lane.

Fold the resulting weights in increasing column order with the
compensated binary32 recurrence used by the CPU tape. The native
prefix is limited to normal weights bounded away from underflow;
software helpers continue from that exact sum and correction when a
tiny term is encountered. Excluded entries do not participate in this
fold. The SIMD group retains the computed weights for normalization.

For finite nonzero division, normalize the two significands and
admit a native quotient only when its fused residual falls strictly
inside the exact half-spacing bounds. The midpoint and exponent
boundary cases retain the software division. A single adjacent
candidate may be checked in the same way. This preserves the rounding
boundary even when native division itself is approximate. Other
inputs use the existing scalar software operation.

The native specialization requires the guarded entry and the existing
row eligibility checks. If unavailable, the retained operation
continues with the portable mask and normalization on the same
device. The adjoint continues to use the saved probabilities; changes
to its reduction require separate numerical evidence. The compiler
and runtime use the existing checked descriptor and retained
submission lifecycle for both native row entries.

The previous approximate native exponential and parallel reduction are
not selected by this forward path. Explicit Strict and checkpoint
provenance remain governed by their existing contracts.

## Evidence and consequences

Physical M1 Pro direct-kernel experiments matched the software ordered
reference across seven difficult mask and width cases (1, 2, 31, 32,
33, 128 and 256) and normal 6144×256 and 12288×256 rows. The
validated division experiment matched 262147 software reference words,
including exceptional and rounding boundary values.

These are direct experiments with an extracted compiler-generated
callback. Full production callback admission, resident replay,
V8a multi-step agreement and sustained workload timing still require
verification. The isolated ordered kernel costs more than the prior
native approximation. The retained fusion and validated normal division
reduce the cost relative to fully software stages; whole-update
measurements determine whether further scheduling changes are needed.

A native approximation without the ordered statistics left the gradient
discrepancy unresolved. Disabling the fused row operation would retain
more intermediate buffers and commands. The generated scalar callback
allows one numerical implementation to serve both paths.
