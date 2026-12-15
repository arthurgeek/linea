# 346. Argmax returns first axis coordinates

Status: Accepted, 2026-12-11. Extended by
[0357](0357-cpu-maximum-selection-keeps-float64-precision.md).

## Context

Tensor consumers need the position of a maximal element along an axis. The
usual value reduction cannot express a position independently of the element
type. CPU and device results must agree even for repeated values, NaNs, and
subnormals.

## Decision

Axis argmax returns a UInt64 coordinate for each line through the chosen
axis. It chooses the first NaN if one occurs, otherwise the first greatest
value. Signed zeros tie. The axis is removed or kept at extent one. A line
with no elements has no answer. An empty collection of lines has an empty
result.

The tensor checks the output shape and establishes line geometry. Storage
allocates the result in the source allocation domain. The device shader
compares raw Float32 encodings and writes each UInt64 coordinate as two
32-bit words. The native runtime checks the exact input and output extents
against the geometry before dispatch.

## Consequences

Ordinary comparisons produce the same coordinates even on devices whose
floating-point modes flush subnormals. The shader uses one invocation per
line and supports devices with no shader Int64 capability. A device result
remains resident.

## Alternatives considered

Reducing `(value, index)` pairs would require storing or synthesizing a
second value per lane and defining tie rules across a combine tree. Using
the selected axis as the unit of work keeps those rules local and needs no
temporary tensor of indices.
