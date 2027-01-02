# 363. Selected matrix replay can read right transposes directly

Status: Accepted, 2026-12-18. Extends
[0342](0342-batched-matrix-products-share-strict-contraction.md). Leading-binding exception superseded by [0407](0407-exclusive-binding-transposes-are-selected-directly.md).

## Context

Dense projection adjoints and packed attention repeatedly materialize
transposed Float32 operands before matrix products. A transposed layout can
be consumed directly when all users of its intermediate value permit that
layout. The selected executor also retires intermediate storage, so a layout
optimization must extend the source lifetime through every actual reader.

## Decision

Provide a resident right-transposed product that consumes the physical
row-major right operand and contracts its last dimension with the left
operand's last dimension. Leading dimensions agree, and the output contains
the left and right penultimate dimensions. Every output visits contraction
positions in increasing order using the existing strict product and sum.
The device classifier inspects the original physical buffers. Tiled kernels
cooperatively load the right operand along its contiguous contraction axis
into shared storage with the tile's required order.

For selected program replay, omit an intermediate transpose when every
consumer is a compatible right product and the transpose is unrequested.
The original producer remains live until the last rewritten product. A
leading binding's transpose remains available for prepared-input reuse.
The diagnostic replay still produces all original slots. Omitted slots
acquire neither device storage nor completion handles.

## Consequences

The output and optimizer trajectory remain identical for a fixed physical
batch. A direct product uses a distinct pipeline entry, so classification
and calibration use that entry's identity. A mixed working set of 66 keys
repeatedly evicted all entries of the former 64-entry pipeline cache. The
bounded 128-entry cache keeps that measured working set resident. Physical
screening and repeated paired measurement establish the effect on each
workload, including the extra driver objects and cache search.

## Alternatives considered

Changing resident tensors to column-major storage would affect upload,
indexing and checkpoint layout. Replacing ordered arithmetic with fused or
reassociated contraction would change its existing numerical contract.
Automatically replacing transposes with views in diagnostic replay would
change the values callers explicitly requested. Dropping the transpose
without extending the source lifetime would discard live inputs.
