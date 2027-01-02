# 481. Shape-aware matrices share execution storage

Status: Accepted, 2026-12-20. Extends
[0435](0435-execution-contexts-reuse-ordinary-numerical-functions.md).

## Context

Fixed-size arrays and `num.Matrix` already carry their dimensions in their
types. An owned `tensor.Tensor` also supports runtime dimensions, allocation
domains and checked GPU storage. Ordinary numerical callers need checked
mixed dimensions with dynamic batch rows and static feature widths, while
retaining the same storage and execution context.

## Decision

`execution.Context.matrix` infers both static extents from its nested array.
`Context.matrix_batch` accepts a slice of fixed-width rows and infers the
static column width and runtime row count. The opaque `execution.Matrix` and
`MatrixBatch` contain the existing owned `Array`; phantom lengths brand the
shape without adding storage. A checked `from_array` consumes an existing
matrix representation and either establishes the requested shape or returns
the complete original owner. Fixed rows can be forgotten without allocation
or transfer. Shape-aware multiplication shares the existing context matrix
operations, preserving device checks, arithmetic policy and allocation/shape
refusal. Adjacent inner extents must agree at compile time. Shape-aware
pointwise runs delegate to the same compiled callable and preserve extents.
`Array.permute_axes` delegates to the existing permutation on the array's
selected domain, preserving the resident identity without a transfer. The
fixed matrix `transpose` exchanges static row and column extents and uses
that same checked permutation. Float32 softmax preserves both fixed extents
and the statically known feature width of a runtime-row matrix, delegating
to the existing selected-domain normalization.

Readback remains explicit. The fixed matrix readback uses the existing
`tensor.fixed_matrix` checked reconstruction on CPU and `gpu.download_matrix`
on a resident device. The CPU does not allocate a temporary vector to read
fixed host values. A potentially overflowing output count remains an error
from the existing matrix geometry/storage check. Empty extents retain their
shape.

## Consequences

The interface supports rectangular fixed matrices and variable-size batches
with static feature widths on the same selected CPU or GPU. A dynamic array
loaded from storage can be checked at the boundary once and subsequently
used through the static contract. The existing runtime-dimension Tensor and
Array APIs remain available for arbitrary ranks and layouts. Rank-general
mixed static/dynamic dimensions and shape-preserving operations beyond the
covered matrix, transpose and pointwise operations are further work.

## Alternatives considered

A second storage representation would duplicate lifetimes, allocation,
layout and runtime arithmetic. A sentinel extent would make valid zero or
maximum dimensions ambiguous. Changing the existing dynamic tensor generic
signature would break existing allocation-domain and rank-polymorphic
callers. Opaque phantom-branded wrappers reuse the established ownership and
numerical semantics while making incompatible use a type error.
