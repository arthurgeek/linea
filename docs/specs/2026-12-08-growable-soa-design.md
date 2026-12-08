# Growable SoA and borrowed row ranges

Date: 2026-12-08. Proposed.

## Intent

A program can grow a columnar collection of ordinary records, then lend a
range of rows to a function that works across several fields. A function such
as `advance` can take one mutable row range and update positions using the
corresponding velocities. A function that works on one field can borrow an
ordinary contiguous column. This extends the fixed-array storage decision
in [ADR 0334](../adr/0334-fixed-array-columnar-storage-is-a-qualification.md).

## Approaches

- **Qualify existing `Vec`, `Slice`, and `View` uses.** Reuse their collection
  and lending contracts. Known Linea code specializes when its argument or
  return uses columnar storage. This is the proposed public interface.
- **Expose a separate SoA collection and its own view types.** This could be
  introduced as a library abstraction, with its own index and split
  operations. Ordinary functions written for `Vec`, `Slice`, or `View` would
  need adapters or a second interface.

The proposed representation uses one allocator-owned buffer. Individually
allocated columns could grow separately, but the vector would still need to
reserve every column successfully before committing a change. A single
allocation makes that transaction match the existing `Vec.reserve` path.

## Source contract

```linea
defer var particles: @soa mem.Vec[Particle] = mem.Vec.new()
&particles.push(first).unwrap()
&particles.push(second).unwrap()
particles[0].x = 5.0

var update_halves = inout [] |inout left: @soa mem.View[Particle], inout right: @soa mem.View[Particle]| {
    left[0].x = left[0].x + 1.0
    right[0].x = right[0].x + 1.0
}
&particles.split(1, &update_halves)

let rows: @soa mem.Slice[Particle] = particles.as_slice()
let tail: @soa mem.Slice[Particle] = rows.subspan(1, count: 1).unwrap()
let positions: mem.Slice[Float32] = tail.x
```

A written `@soa mem.Vec[T, A]`, `@soa mem.Slice[T]`, or `@soa mem.View[T]`
qualifies that collection use. `T` keeps its logical identity and its ordinary
row layout. The first release admits the same owned, non-linear, copyable
struct rows as fixed-array SoA. An explicitly qualified construction requests
columnar storage. An unqualified local annotation can retain the initializer's
layout, following the fixed-array rule. Established storage and joins require
physical compatibility. A column projection is available where the source
types expose the qualification, under the same visibility rule as fixed arrays.
The first release admits qualified collections in locals and known callable
parameters and results. Qualified collection fields and aliases of qualified
collections are follow-ups. Ordinary fixed-array qualification sites keep
their existing rules.

- `Vec.new` and `new_in` accept a qualified construction context. Support
  `length`, `is_empty` where provided by the existing type, `reserve`, `push`,
  `pop`, `remove`, `clear`, `truncate`, and applicable release and finish
  operations. `reserve(additional)` keeps its existing additional-row
  meaning. `remove` closes the gap and returns the complete row. `pop`
  returns the last complete row. Release settles live rows in ordinary vector
  order, including when a supported row has a custom release operation.
  `finish` on a nonempty vector returns that vector in `.Err`, with its
  ownership and physical representation intact.
- `Vec.as_slice()` preserves the physical layout in the borrowed `Slice`.
  A read-only `Slice.subspan(start, count: n)` preserves the layout, narrows
  the extent, and retains the original backing dependency. It returns the
  same `Option` result as the ordinary operation. Copying a `Slice` preserves
  its dependency. No copy owns the vector or extends its lifetime.
- `Vec.split(at, &body)` and `View.split(at, &body)` preserve the existing
  scoped, exclusive lending contract. With a columnar receiver, the callback
  gets two `@soa mem.View[T]` values covering `[0, at)` and `[at, length)` in
  the receiver's coordinates. `at > length` traps before invoking the body.
  Both endpoint splits are valid. The callback uses ordinary code such as
  `left[i].x = …`. It can further split either side to isolate a middle row
  range. A statically resolved callback with ordinary `View[T]` parameters
  specializes to the two columnar arguments. An erased callback requires a
  compatible ABI. The view does not escape the owner or the callback's lend.
- `rows.x` on a columnar read-only row range yields a `mem.Slice[Field]`
  covering the same rows. Reading a column of a vector or writable row
  range likewise yields a read-only slice. In an exclusive argument
  position, `&particles.x` or `&left.x` instead lends an ordinary
  `mem.View[Field]` for the duration of that call. A function taking
  `inout xs: mem.View[Float32]` and `inout ys: mem.View[Float32]` can receive
  `update(&left.x, &left.y)` when those are distinct fields. Exclusive
  projection requires a writable receiver. All column types carry the
  backing loan and can use existing compatible column operations. A field
  whose elements require nonordinary storage, such as a qualified
  fixed-array field, cannot form an ordinary column slice or view. Its
  individual fields remain accessible through indexed row projections.
- Indexing borrows or writes an individual field in place. An explicit row
  copy gathers an ordinary `T`. Row assignment evaluates and snapshots the
  source before scattering into the checked destination. APIs that require
  an addressable whole row, such as `Vec.first()` and `Vec.last()` returning
  `borrow T`, diagnose the incompatible layout. Iteration that lends an
  ordinary whole row is subject to the same rule. The first release offers
  indexed row traversal and explicit gathering.

This list defines first-release collection operations. Other methods require
an explicit representation-aware implementation and admission, including
when reached through a known helper. This defers bulk append and drain.
Contiguous row and raw-storage APIs diagnose incompatible representation.
The snippets show proposed source behavior.

## Allocation and address calculation

The qualified vector owns its allocator, optional buffer, logical length
and logical capacity. Each top-level field gets a column of `capacity`
slots in declaration order. A nested field retains its declared field
layout inside each slot. The existing target layout authority supplies
alignment and stride. The run-time column layout uses the same checked
alignment and extent rules as the fixed-array layout with capacity in place
of the fixed count. Check size, pointer-offset representability, and extent
before allocation or pointer formation. Bound admissible alignment by the
existing allocator buffer guarantee for this release. Higher alignment
requires an allocator contract that can supply it.

The borrowed row representation carries the backing base, the capacity used
to locate columns, and a logical row start and count. The compile-time
descriptor supplies the field geometry. A range's length never determines
column offsets. In a nested subspan, first prove `start <= length` and
`count <= length - start`, then compose the origin. Index before forming a
field address. Allocator identity and ownership stay with the vector. Spare
capacity is inaccessible through any borrowed range.

Growth checks the complete new geometry, obtains the new buffer, moves the
live fields without calling user code, and installs the new state. Failure
preserves length, capacity, allocation and every live value. `push` returns
the original owned row with the ordinary `PushFailure[T]` on refusal. A
successful insertion or removal updates the logical length once, after
obtaining or moving all fields involved. Empty ranges and zero-sized fields
preserve logical identity and never require a dereference of a missing
buffer. An all-zero-size row still occupies a logical index and needs no
data allocation.

## Ownership and representation

An observation identifies an owner, a half-open row range, and the fields
it reaches. Indexing before or after column selection identifies the same
place. Two loans of the same field overlap if their row ranges can overlap.
Different fields are disjoint. A whole-row range reaches all its fields and
overlaps an intersecting column range. Use existing disjointness proofs
where available. Otherwise the checker treats possible overlap
conservatively. A checked split supplies exact relative disjointness even
with a run-time split index. Reborrows and calls retain the backing owner,
range authority, and mutability. Borrowing a whole writable row range grants
all fields in that range for the duration of the exclusive lend.

`reserve`, `push`, `pop`, `remove`, `clear`, `truncate`, and operations
that move or release the vector require access incompatible with live
conflicting row and column loans. This conservative rule also holds when
spare capacity makes a particular push allocation-free. Writable row ranges
and individual columns can replace values, with the same live extent.

MIR carries and verifies the physical representation on storage,
projections, descriptor construction, joins, transfers, calls, and returns.
The first slice requires representation transport through the known
`Option[Slice[T]]` payload of `subspan` and the `Result[(), Vec[T, A]]` error
payload of `finish`. A local binding preserves these two result
representations. Matching either result and unwrapping the slice must
preserve its payload representation. The first slice diagnoses other
representation-sensitive uses of these wrappers, including propagating
the columnar payload with `?` and forwarding the wrapper through a
generic identity call. The same
representation follows a borrowed payload's backing dependency or an owned
payload's settlement obligation through those operations. General variant
payload specialization is outside this initial contract.
Known direct or specialized generic calls can take a row range or return
a slice under the ordinary borrow contract. An ordinary annotation on a
layout-neutral parameter cannot erase the representation. A fixed
ordinary ABI, erased callable, or foreign interface requires compatible
storage. Ordinary views or sinks exposing contiguous row bytes cannot
reinterpret this descriptor. There is no runtime layout tag or row loan
materialized through a temporary.

## Qualification

- Compare ordered row results and field bit patterns with ordinary `Vec`
  across growth, removal, replacement, split, and settlement. Include mixed
  alignments, padding, empty rows, and zero-sized fields.
- Use a failure-injecting allocator to test overflow and refusal at each
  growth boundary. Observe every column and the returned `PushFailure`
  value. Check that reserve prevents subsequent allocation within capacity.
- Verify empty, nested, overlapping and disjoint ranges. Include a dynamic
  split with independent writes to each side, two exclusive column loans
  crossing the same known call, and a slice returned under a borrow
  contract. Refuse incompatible
  growth, removal, release, escaping mutable lends, and whole-row loans.
  Refuse ordinary column views of nonordinary elements and verify indexed
  access to those fields.
- Check retained representations and bounds in MIR, including malformed
  range/column offsets, invalid extents, and an incompatible callable ABI.
  Exercise ordinary vector, slice, and view callers as regression controls.

The initial release starts with row ranges derived from growable storage.
Relayout of growable collections, affine or linear rows, qualified alias
expansion beyond capabilities already landed, fixed-array row range
conversions, and new SIMD or GPU execution strategies are follow-ups.
Performance benchmarks can describe the eventual implementation without
setting a performance gate for this design.
