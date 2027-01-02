# 367. Device helpers admit homogeneous records

Status: Accepted — 2026-12-18. Extends ADR 0316.

## Context

A numerical helper can return several related scalar results using a tuple
or a named record. Device admission accepted fixed arrays but rejected even
a pair of Float32 fields. This prevented otherwise admitted callers from
sharing intermediate computations through ordinary source abstractions.

## Decision

Admit private records with at least one field, all fields of the exact same
admitted numeric scalar type, and a checked layout size equal to the number
of fields times the scalar word size. Tuples use the same record layout.
Arrays of such records remain flat homogeneous word storage.

Use the existing aggregate ABI from ADR 0316, with independent argument and
result storage, verified address origins, alignment, matching element types,
and checked copy extents. The public scalar operation ABI remains unchanged.

## Consequences

An admitted device helper can share multiple scalar results with a caller.
Mixed fields, padding and resource-bearing records still require a different
representation and remain unsupported. No change to floating-point semantics
or ownership is needed.

## Alternatives considered

- Force each helper to return a fixed array. This makes a source abstraction
  decide whether otherwise identical operations have a device image.
- Admit arbitrary record layouts. A homogeneous word buffer cannot represent
  mixed storage types safely without a different ABI.
