# 377. Native compensated sums preserve ordered prefixes

Status: Accepted, 2026-12-19. Extends [ADR 0369](0369-gpu-execution-selects-a-device-provider.md) and [ADR 0375](0375-native-gradient-peaks-preserve-folded-binary32-results.md). Extended by
[0397](0397-native-ordered-sums-preserve-scalar-prefixes.md).

## Context

Resident clipping computes compensated sums of scaled squares. The generic
regular-axis fold invokes the guarded Float32 addition callback four times
per input. Its long single-output folds and repeated column reductions
are measurable even after the magnitude reduction has been accelerated.
A native ordered prefix can omit repeated software guards when every
intermediate is known to admit the qualified hardware arithmetic.

## Decision

The compiler's resolved Float32 `tensor.add_elements` callback can carry a
native compensated regular-axis entry alongside its existing guarded
image. The shared runtime selects it only for compensated regular folds
on the qualified native Metal Float32 profile. Other callbacks, ordinary
folds, irregular axes, and unsupported providers keep the current entry.
A rejected native pipeline uses the ordinary fold if no work has accepted.
The original buffer, dependency and completion lifecycle remains intact.

For the specialized fold, the native prefix starts only if the initial
value is zero or has finite magnitude between 2^-100 and 2^80 inclusive.
It accepts subsequent terms within that range, including either zero sign,
and checks that both the prior sum and correction magnitudes are at most
2^110 before each iteration. Every admitted Float32 operand is an integer
multiple of 2^-123. The sum and correction are also multiples of this
quantum: each exact sum or difference of two multiples is a multiple,
and rounding to binary32 either preserves the value or rounds to a
coarser multiple. Any nonzero such value is normal. The accumulator
bound also ensures that all four next operations are finite even in the
presence of cancellation or opposite signs. Native separately rounded
subtraction and addition therefore preserve the existing result bits.

The four operations and increasing-axis order remain those of the
original compensation algorithm. When a term or accumulator is not
admitted, the prefix hands its exact sum and correction bits to the
original guarded scalar callback for the rest of that line. Exceptional
values, subnormals, overflow and signed zero therefore follow the original
contract. The generated native entry uses the original callback image
and its validated bindings; no alternate reduction order or numerical
policy is introduced.

## Consequences

The diagnostic compares every column and final folded scalar bitwise on
normal, cancellation, signed-zero, subnormal, extreme and nonfinite
fixtures at the physical V9 geometries. Native provider and actual shader
identity remain observable in the profiler. Whole-model qualification
requires exact checkpoint comparison and matched performance measurement.

## CPU ordered squared norms

CPU global clipping carries a binary64 sum and correction across Float32
parameter slices. The runtime can execute the same ordered recurrence with
native binary64 instructions, using the checked floating environment and
separate rounding of each operation. Every finite binary32 operand widens
and squares exactly in binary64, including subnormals. The runtime checks
all input exponents and publishes neither state word until the complete
slice has succeeded. A nonfinite intermediate would propagate through the
recurrence to a nonfinite final sum or correction; in that case it declines
and the original scalar recurrence supplies canonical exceptional results.
The native path therefore preserves the order, state bits, failure behavior
and clipping policy without repeated per-operation NaN canonicalization.

The runtime test exercises hostile rounding, flush-to-zero, exception
flags, errno, subnormal squares, carried compensation and rejected slices.
The tensor test checks both state words against the scalar recurrence in
storage order across varying finite inputs and a rejected nonfinite slice.
