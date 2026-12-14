# 347. Concatenation preserves blocks and placement

Status: Accepted, 2026-12-11.

## Context

Joining tensors along an axis must preserve the other axes and their row-major
order. Joining along an interior axis interleaves contiguous blocks from the
two sources. The operation must preserve each element's bits and the result's
allocation domain.

## Decision

The operands have the same rank, element type, and storage type. Dimensions
outside the selected axis must agree. The tensor layer checks the sum of the
axis extents and the output shape, then divides each source into blocks whose
length includes the trailing dimensions. It creates the output in the left
allocation domain, writing each left block followed by the matching right
block. The same rule covers an empty side or a wholly empty output.

Device concatenation requires both operands on one device and copies raw
32-bit words. A 64-bit value contributes two
words in the same source block. The runtime checks both buffer sizes against
the block lengths and the result size before computing any device addresses.

## Consequences

The output is independent of the right operand after completion. Device
storage uses a single dispatch for live output with no staging buffer or
element arithmetic. An empty result requires no dispatch.

## Alternatives considered

Materializing each operand on the host would turn a structural operation into
two transfers and an upload. Copying each block with its own dispatch would
make submission work depend on the number of outer coordinates. The fixed
shader selects the source block directly from the output coordinate.
