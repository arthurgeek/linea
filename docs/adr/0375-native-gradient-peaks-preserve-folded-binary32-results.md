# 375. Native gradient peaks preserve folded binary32 results

Status: Accepted, 2026-12-19. Extends [ADR 0369](0369-gpu-execution-selects-a-device-provider.md).

## Context

Global clipping finds one maximum absolute gradient before computing
scaled, compensated sums of squares. The original resident implementation
folds the large aligned gradient tensors down 256 columns and then across
the columns. Other tensors use a single fold. The physical V9 trace shows
that these ordered maximum reductions occupy an appreciable fraction of
elapsed GPU command intervals, including a long single-output fold for
the unaligned 24,960-value embedding parameter. In contrast to a sum,
positive binary32 magnitudes can be reduced in parallel without changing
the value when the original NaN selection and zero behavior are preserved.

## Decision

The native Metal execution provider can compute the maximum of a contiguous
Float32 gradient leaf using an exact parallel integer reduction. It covers
leaves of at least 16,384 elements with a checked 32-bit index extent. The
column count is the original grouping: 256 for a multiple of 256, otherwise
one. Finite magnitudes, infinities, and subnormal magnitudes compare as
unsigned positive binary32 words. Both signs of zero contribute positive
zero, the original initial element. A NaN wins over all numeric values.
When several NaNs occur, the selected input is the first in the original
column-major fold order (source order when there is one column), with its
original payload and sign bits. This preserves the ordering of the old
column reduction followed by its final fold.

A 64-lane workgroup reduces a contiguous block of 4,096 input words. Each
partial stores the largest numeric magnitude, first NaN order, and that
NaN's original word in a sixteen-byte record. A finishing workgroup reduces
these records. It needs no dense-input binding. Integer operations preserve
subnormal and exceptional bits independently of the device's Float32
arithmetic mode. Both entries require a 32-lane SIMD group and the existing
64-lane native launch support.

The first command starts a separate retained dependency chain, leaving the
source producer's advancement right available. The second advances the
unique packed-result chain. No successful call settles the saved source on
the submitting carrier. An unsupported shape, unavailable provider or
first-command refusal returns the source for its existing ordered fold.
Failures after acceptance use the ordinary error and retirement contract.
Buffer sizes, alignment, device identity, shape and aliasing are checked.
The same path serves both queued clipping and observed gradient norms.

## Consequences

The maximum is numerically interchangeable with the existing fold. No
new numerical policy or public optimizer parameter is needed. The scaled
square calculation, compensated sums, tensor tree order and output scaling
retain their current contracts. Two compact native commands replace the
long per-leaf folds; the small gradient leaves use the existing algorithm.
Both entries retain observable shader and dispatch identities. The M1 Pro
standalone diagnostic verified all 36 bitwise fixtures at the six V9
parameter geometries, including subnormal, infinity and signaling and quiet
NaN encodings. Its 600-sample panel supports integration; whole-model
qualification is measured separately.

## Alternatives considered

A native floating-point maximum can flush subnormals or select different
NaN payloads. Dropping exceptional distinctions would change the existing
maximum contract. A single invocation across the entire dense input keeps
an unnecessarily long serial dependency chain. Re-reading the original
input during the finish pass requires an additional retained dense job;
carrying the selected word in the packed partial avoids that dependency.
