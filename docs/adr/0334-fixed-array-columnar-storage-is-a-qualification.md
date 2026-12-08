# 334. Columnar storage qualifies a fixed array

Status: Accepted — 2026-12-06.

## Context

An array of records keeps each complete record contiguous. Some callers need
the values of one field to be contiguous instead. Ordinary numerical functions
can still operate on the same records by index. A separate collection would
require adapters or alternative function signatures for the same computation.

Changing storage also changes what can be lent. A columnar row is a record
value, but its fields occupy different parts of the allocation. A borrow of
that row cannot satisfy the address and mutation contract of an ordinary
record borrow.

## Decision

`@soa [T; N]` requests columnar storage at a fixed-array use. The first release
requires owned, copyable record elements. Every top-level field occupies a
column in declaration order. Fields keep their declared layout inside the
column. A column of qualified array fields stores each complete qualified
array at its field stride. The target layout rules supply field alignment,
stride, and aggregate extent. Qualified fields in an enclosing record contribute their
actual layout to that record.

AoS and SoA arrays share logical type identity. Physical compatibility
requires matching layout as well as matching logical type. Unqualified local
annotations check the logical type and retain the initializer's layout. Fresh
unqualified construction uses AoS. Returns preserve the layout of the returned
value. Every returning path and every storage join must agree. Known calls
specialize only the layouts reached at their arguments. Erased or foreign
callable boundaries require a compatible physical convention. MIR carries
and verifies layout on calls, slots, transfers, returns, and addresses,
including an observation's referent.

An indexed field and the same index of its column denote the same logical
place. Existing ownership rules use that identity. An explicit SoA request
visible in the base's type or binding allows a named column projection.
Individual fields, columns, and an entire array may be observed when their
representations are known. An ordinary whole-row borrow, inout loan, or
contiguous slice of rows is refused. A row may be gathered as an owned value
using the usual move and copy rules. A row assignment obtains the complete
source before writing any destination field.

`mem.to_soa` and `mem.to_aos` consume fixed arrays and produce the named
layout. A same-layout conversion preserves the representation directly.
Relayout preserves field bits and requires no heap allocation.

Storage qualification is independent of execution intent. An existing SIMD
operation can consume an ordinary contiguous column. A combined qualification
keeps both requests. SIMD admission for indexed scalar fields uses the
verified address of either the record field or the column element and retains
ordered replay for checked operations.

## Consequences

Ordinary row-indexed functions can serve both layouts. A callable that
depends on the layout may have multiple reachable native instances. The
compiler must verify physical compatibility even when two arrays have the
same extent. Contiguous-row APIs require a compatible ordinary element
representation. A fixed array of columnar records can obtain it through
explicit AoS conversion.

## Alternatives considered

- A dedicated columnar collection would make storage choice part of the
  public array interface and require adapters for ordinary functions.
- A record-level attribute would impose one storage choice on every array
  using the record, including unrelated callers.
- A temporary record with copy-back would change address identity and could
  expose different mutation and failure behavior.
- Runtime layout tags would add a representation decision to each operation
  where the layout can already be established at compilation.
