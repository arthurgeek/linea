# 374. Recorded layer normalization admits qualified row algorithms

Status: Accepted, 2026-12-19. Extends [ADR 0369](0369-gpu-execution-selects-a-device-provider.md) and [ADR 0373](0373-recorded-causal-softmax-admits-qualified-row-algorithms.md).

The forward entry is extended by [ADR 0475](0475-native-layer-normalization-preserves-ordered-forward-statistics.md), which preserves the ordered forward statistics.

## Context

At the V9 training geometry of 8192 rows and 384 features, the existing
resident normalization and its adjoint use several separate reductions,
pointwise operations and temporary tensors. A native SIMD-group row
implementation can retain the statistics without materializing these
intermediates. Parallel reduction changes intermediate rounding.

## Decision

`tensor.LayerNormArithmetic` selects the normalization algorithm.
`.Strict` retains the existing ordered implementation and is the default
for normalization APIs. `.Accelerated` permits the stable, anchored
binary32 row algorithm below. The policy is independent of matrix
products, activation functions and other reductions. Eager CPU and
unsupported GPU providers use the existing implementation.

The native Metal forward kernel covers contiguous Float32 matrices with
1 through 1024 columns and epsilon in [2^-40, 2^40]. Each 32-lane SIMD
group handles one row; two groups share a workgroup. An admitted row
contains only zeros or finite magnitudes in [2^-32, 2^32]. It retains
an anchor selected from the row extrema, computes the mean of offsets,
then the mean squared centered offsets using parallel binary32 sums and
native precise reciprocal square root. It outputs normalized values and
one saved inverse deviation per row. Signed zeros can differ on the
accelerated path. No input or output precision conversion is permitted.

Other rows use the original ordered binary32 algorithm, including the
large-magnitude scaling, through the compiler-translated exact scalar
helpers and original inverse-deviation callback. The adjoint independently
admits rows whose normalized features and incoming gradients contain
only zeros or magnitudes in [2^-60, 2^32]. It evaluates both row means
in parallel. For other rows it retains the ordered sums and original
gradient scaling. Both paths restore the inverse-deviation and gradient
scale before multiplying the correction using the exact scalar helper.
The adjoint consumes the actual saved forward results. Qualification
compares normal fixtures against an independent Float64 reference and
PyTorch using elementwise absolute or relative tolerance 1e-5 and relative
L2 tolerance 1e-5 for each output. The rejected-row fixtures compare
ordered results, including exceptional bits, when both stages reject.

All three native entries must be available before selecting the fused
forward operation. Unsupported geometry or a refused provider selects the
portable composition. The state retains a single reference to the normalized
features and the row inverses. The fused adjoint consumes these original
references together with the incoming gradient; only a refusal before its
first submission accepts returns the original operands for portable replay.
The composed adjoint retains a second feature reference when needed.
An apply failure after accepted correction propagates through the existing
device error and retirement contract. No successful fused invocation
settles saved jobs on the submitting carrier or observes row contents on
the host.

## Consequences

Fresh reference Transformer runs request accelerated normalization and
persist that policy. Checkpoints without normalization metadata retain
strict normalization. Exact replay additionally requires compatible
executed algorithms and provider evidence. Full model qualification
requires matched physical measurements, numerical comparison and resume
checks independently of isolated kernel qualification.

## Alternatives considered

Changing ordinary arithmetic or every normalization to a parallel order
would make existing strict programs and checkpoint replay differ. The
explicit operation policy limits the changed numerical contract to callers
that select it. An always-native row shader without ordered fallback
would fail to preserve extreme and exceptional inputs. Keeping the original
portable composition for every row would retain the measured intermediate
allocations and dispatch costs.
