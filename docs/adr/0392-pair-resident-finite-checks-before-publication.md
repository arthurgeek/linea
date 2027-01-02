# 392. Pair resident finite checks before publication

Status: Accepted, 2026-12-20. Extends
[0369](0369-gpu-execution-selects-a-device-provider.md) and
[0387](0387-model-optimizer-state-follows-named-parameters.md). Extended by
[0396](0396-accumulate-resident-finite-failures-in-one-flag.md).

## Context

One unclipped resident AdamW update checks the unscaled gradient, updated
weight and both moments of every parameter. Separate reductions and
successive summary merges add two commands for almost every check. A
six-window V4 execution had 962 physical commands per update, including
162 axis reductions and 290 zip operations.

## Decision

`gpu.FiniteCheck.including_pair` consumes two retained, equally shaped
Float32 dependencies. Native Metal scans their stored exponent bits in
one command and writes independent Boolean failure summaries encoded as
positive infinity. Every workgroup's result is initialized and written,
including the partial final range. Signed zero and subnormal words remain
finite; all infinities and NaNs, irrespective of sign or payload, are
failures. A shared buffer is read once. The existing Boolean merge is
idempotent, so the compact summaries can join prior checks with no change
to the result or reduction-order contract.

The command uses the existing asynchronous submission reservation,
retained-pair buffer pins, completion worker and error model. Unsupported
devices and pre-submission refusal keep both original dependencies for
the ordinary portable reductions. Accepted work never silently falls back.
Only the final aggregate scalar is observed on the host.

The resident optimizer checks two present moments together. With clipping
disabled, the trainer retains the original gradient until it can check
it together with the prospective weight, before publishing any parameter.
Clipped training retains its existing independently checked clipping
reduction. No finite check is removed.

## Evidence

The physical fixture covers small and partial-group layouts and both
operand positions, including a shared producer. Its required native
provider trace records exactly six `linea_finite_pair` stages, with the
expected geometry and one physical device. The Linea verifier rejects
missing stages and fallback-only captures. The same executable passes
the portable Vulkan path. CPU-only ABI implementations explicitly refuse
the native path.

Five alternating V4 Metal/PyTorch screen pairs retained the existing
6×128 workload and numerical policy. The candidate recorded a median
24.295 ms/update and 1.951351 paired elapsed ratio. Against the earlier
qualified arithmetic screen (27.91725 ms), 148 physical commands per
update disappear (962 to 814). The complete 14-update model and optimizer
tensor payloads were byte-identical to the preceding implementation.
Both directions of numerical checkpoint continuation and exact same-device
resume passed. The full 1.50× performance gate remains open.
