# 368. Device Int64 and Float32 capabilities are independent

Status: Accepted — 2026-12-18. Extends ADR 0328.

## Context

Typed device maps, zips and reductions may require the Int64 shader
capability even when every floating-point operation is Float32. Selecting
the wide integer ABI previously restricted the whole callable to software
Float32 arithmetic. The Vulkan capabilities for integer width and
Float32 rounding and preservation are independent.

## Decision

Emit the ordinary software, guarded and preserve Float32 profiles for
admitted typed map, zip and reduction callables that need Int64, when
the body uses operations that benefit from those profiles. Each image
also requires Int64. The runtime validates the typed binding widths,
requires Int64 support and selects the Float32 profile using the existing
Float32 capability checks.

Retain the same checked integer range proofs and Float32 operation
contracts, including exact software division and exceptional-value
fallbacks. Strict Float64 retains its separate qualification. The
matrix classifier and the portable fused pointwise-chain ABI retain
their existing profile selection.

## Consequences

Mixed scalar operations can benefit from qualified native Float32
arithmetic without changing the integer representation, tensor layout,
or floating-point result contract. Extra variants cost compilation time
and binary space only where Float32 arithmetic or conversions need them.
Devices without Int64 still refuse the operation.

## Alternatives considered

- Require every calculation in a mixed-width function to use software
  Float32. This conflates independent capabilities.
- Reinterpret wide storage as two narrow buffers. This changes the
  public storage contract and does not address mixed-width arithmetic
  in helper bodies.
