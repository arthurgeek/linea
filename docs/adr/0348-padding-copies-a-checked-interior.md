# 348. Padding copies a checked interior

Status: Accepted, 2026-12-11.

## Context

Convolution and window operations need to expand the boundaries of tensors.
The expansion must define both the placement of the original values and the
bit representation of the new cells.

## Decision

Padding accepts lower and upper extents for every axis and one fill value.
The tensor checks the sums and the full output shape. It places the source at
the lower-edge coordinates in a new tensor and fills every other cell. The
result keeps the source allocation domain. Source elements and fill values
retain their bits.

The CPU determines each source coordinate from the checked shape. The device
uploads checked geometry and the fill words as dispatch metadata. Each
invocation copies its source word or a fill word. When the original tensor is
empty, no invocation reads source storage. Empty results need no dispatch.

## Consequences

The same API pads CPU and resident tensors without host transfers of elements.
An output may contain only fill cells or may remain empty. Rank-zero padding
copies the scalar because it has no edges. Device metadata is per axis and
independent of the number of output cells.

## Alternatives considered

An implementation could fill the output and then copy the interior with a
second dispatch. The chosen indexing writes each output word once and needs
no intermediate tensor.
