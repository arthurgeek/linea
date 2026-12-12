# 338. Tensor axis permutation copies within its storage domain

Status: Accepted, 2026-12-10. Extends
[0337](0337-tensor-reshape-and-broadcast-preserve-storage-placement.md).

## Context

Changing axis order changes row-major traversal. Numerical consumers use the
same contiguous tensor contract across CPU and device storage.

## Decision

An axis permutation maps each output axis to a unique input axis and preserves
rank. Validate every axis before allocating, then map output coordinates to
source strides. Empty tensors retain the new extents without reading element
storage. The caller receives an owned contiguous tensor in the input's
allocation domain, with each element's bits preserved.

Reuse the resident copy submission used by broadcasting. Its checked shape
and stride metadata also describe axis permutations. Expose permutation as an
opt-in storage capability so a backend's existing broadcast implementation can
retain its current contract.

## Alternatives considered

A strided borrowed result would make some axis changes allocation-free. It
would introduce backing lifetimes and a new representation for consumers.
An owned result keeps the contiguous contract and works with the current
numerical APIs.
