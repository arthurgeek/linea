# 343. Tensor slices copy a checked window

Status: Accepted, 2026-12-10. Extends
[0337](0337-tensor-reshape-and-broadcast-preserve-storage-placement.md).

## Context

Splitting data into rows, spatial tiles, or token windows needs an owned
subset of a tensor with predictable allocation and bit preservation. A
rectangular window may have gaps in the source's row-major storage.

## Decision

`slice(origin, extent)` keeps the rank and returns an owned result in the
input's allocation domain. The tensor layer validates every range before
forming the plan. The plan contains the output shape, the row-major source
strides, and the flat source origin. Empty windows need no source address.
Storage also checks that the plan matches its input length.

On the device, the same kernel used for broadcasting copies raw words from
the source. Its initial element index is the window origin. Before dispatch,
the runtime checks that the origin and the largest reachable source index
fit inside the input buffer. This keeps 64-bit element transfers available
without requiring a 64-bit arithmetic profile.

## Consequences

A nonempty slice can require a new allocation and copies the selected
elements once. The result can outlive the source tensor. A result allocated
in an arena still depends on that arena.

## Alternatives considered

A borrowed view would need strided storage throughout consumer APIs and
would tie the result's lifetime to the input. An owned result fits existing
tensor consumers directly and can outlive the input. A separate device
kernel for slicing would duplicate the broadcast kernel's coordinate and
word-copy logic.
