# 372. Recorded GELU admits a qualified Gaussian-CDF algorithm

Status: Accepted, 2026-12-19. Extends [ADR 0371](0371-device-maps-return-two-resident-results.md).

## Context

The strict Gaussian-CDF GELU value and slope share the Gaussian tail and
exponential. Sharing those results reduces native GPU execution time, but
the ordinary strict Float32 implementation remains expensive. A native
Float32 evaluation of the same Gaussian tail polynomial uses fused
multiply-add and a precise native exponential. It was measured on the M1 Pro
with Metal safe compilation and checked against an independent Float64
Gaussian-CDF reference over every Float32 bit pattern in the admitted
magnitude interval. This is the Gaussian-CDF operation used by exact GELU,
with different intermediate rounding.

## Decision

`GradientActivation.GeluAccelerated` requests the Gaussian-CDF activation
and its local derivative, permitting a qualified backend algorithm for these
two results. `GradientActivation.Gelu` specifies the existing strict scalar
algorithm. The ordinary scalar functions and arbitrary device callbacks
preserve their existing semantics. The accelerated activation has a strict
portable fallback, including eager CPU execution and plans which cannot
share an exclusive preactivation. Both output and local derivative use
Float32 operands and results. The upstream derivative multiplication keeps
its separately rounded semantics.

For ordinary admitted values the numerical qualification uses the reference
`x Φ(x)` and `Φ(x) + x φ(x)`, with per-element error bounded by 2e-7 absolute
or 2e-6 relative and relative L2 bounded by 2e-6 for both result tensors.
The Metal algorithm uses the full-precision polynomial and explicit fused
arithmetic in the finite magnitude interval (0x35800000, 0x41000000) in
Float32 bit order, except for negative inputs with magnitude bits in
[0x3f4033c6, 0x3f40b6d8]. Outside the admitted interval, at cancellation
within that guard, and for exceptional values the original strict
value/slope function executes. Either signed zero has the exact original
signed-zero output and slope 0.5. No reduced input precision is permitted.

The compiler records the resolved private standard-library semantic body
in MIR. Only a split image of that body may get the distinct native entry.
The entry shares the verified split binding layout and linked fallback.
An unrecognized translator output or unavailable native entry leaves the
ordinary split available. The runtime reports the actual selected entry
and shader identity, and keeps both result write generations, pins and
completion through the existing split lifecycle.

## Consequences

Forward and reverse execution of an accelerated recorded activation share
the chosen local slope. The selection is visible in recording semantics;
applications that require the strict result bits can explicitly record GELU
with the strict operation. Cross-provider comparison uses the numerical
contract. Exact checkpoint replay requires compatible resolved activation
algorithms as well as the other recorded execution choices. Qualification
on other devices and compiler versions requires the relevant numerical
and training-level evidence. The initial M1 Pro implementation passed every
admitted binary32 input in the finite interval (385,875,970 patterns including
guards), the strict
fallback and exceptional-value fixtures, and native versus portable
recorded replay qualification. Four-update reference training passed its
existing weight and optimizer-moment comparisons, including exact resume
on the same provider and tolerance-based continuation across providers.
Five alternating matched V9 pairs measured 1,443.4085 ms per native Metal
update, versus 1,871.862 ms in the preceding strict native panel. The
remaining whole-model performance gap is still open.
