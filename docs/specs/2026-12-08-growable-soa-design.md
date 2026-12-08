# Growable SoA, borrowed row ranges, and numerical interoperability

Date: 2026-12-08. Proposed.

## Intent

A program can grow a columnar collection of ordinary records, then lend a
range of rows to a function that works across several fields. A function such
as `advance` can take one mutable row range and update positions using the
corresponding velocities. A function that works on one field can borrow an
ordinary contiguous column. The same collection participates in explicit
relayout, SIMD execution and GPU transfers. This extends the fixed-array
storage decision in [ADR 0334](../adr/0334-fixed-array-columnar-storage-is-a-qualification.md).

Borrowed row ranges are part of the first release. Every milestone below is
part of the feature's completion criteria. Each can be qualified independently.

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
row layout. The feature admits the same owned, non-linear, copyable struct
rows as fixed-array SoA. An unqualified local annotation can retain the
initializer's layout. Established storage and corresponding incoming
values at joins must agree physically. A column projection is available where
the source exposes the qualification, under the fixed-array visibility rule.
Supported sites include explicitly qualified record fields, with the
record's physical layout computed after generic substitution.

Only recognized collection construction sites accept contextual layout.
Identify `Vec.new` and `Vec.new_in` by their resolved standard-library
declaration identities. A directly enclosing qualified binding or an
explicitly qualified return can supply the layout to these calls. A fresh
constructor without such a context builds ordinary storage. A function
that returns its incoming vector preserves its representation. An ordinary
`make_particles()` that builds a fresh ordinary vector still returns
ordinary storage when called from a qualified binding. That binding
diagnoses the mismatch and can use explicit relayout. User-defined
calls derive result representation from their bodies and inputs.

- `Vec.new` and `new_in` accept a qualified construction context. Support
  `length`, `is_empty` where provided by the existing type, `reserve`, `push`,
  `pop`, `remove`, `clear`, `truncate`, and applicable release and finish
  operations. `reserve(additional)` keeps its existing additional-row
  meaning. `remove` closes the gap and returns the complete row. `pop`
  returns the last complete row. `finish` on a nonempty vector returns that
  vector in `.Err`, with its ownership and physical representation intact.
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
  projection requires a writable receiver. The ordinary `View` contract
  permits element replacement and reborrowing, including splitting the
  column into ordinary views. The vector controls length, capacity,
  allocation ownership, and row correspondence. A field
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

Methods that require physical storage facts need a verified implementation,
including when reached through a known helper. Bulk append and drain are
separate additions. APIs that expose contiguous rows diagnose columnar
arguments. The snippets show proposed source behavior.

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

The borrowed descriptor carries the backing base and capacity and the
absolute row start and count. At formation from an owner with live length
`length`, prove `0 <= start <= length <= capacity` and
`0 <= count <= length - start`. For narrowing, first prove
`relative_start <= count` and `relative_count <= count - relative_start`.
Then the new origin is `start + relative_start`, with the same backing base
and capacity. Narrowing and reborrowing inherit the live-range proof from
their parent. An offset inside capacity alone grants no access.

For a checked relative index `i < count`, field `f` uses
`base + offset_f(capacity) + (start + i) * stride_f`. The target layout
supplies each field's geometry. An eligible traversal can compute each used
column base once from invariant descriptor values. Field selection is
static, so indexing requires no runtime field walk or layout tag.
The descriptor provides address arithmetic. The backing loan and proved
range independently grant authority to access it.

Growth first checks logical length, capacity growth, column multiplication,
alignment rounding, total extent, and target address limits. Use ordinary
`Oom` outcomes, including `Oom.Exhausted` for capacity arithmetic refusal.
Acquire a fresh replacement buffer before changing any live field. Relocate
live values with infallible typed transfers, commit the new descriptor, and
dispose of the old buffer. From the first relocation onward this sequence
has no fallible step and runs no user settlement code. Refusal preserves the
original length, capacity, allocation, allocator and values. Failed
`push` returns the original owned row through `PushFailure[T]`.

An empty vector needs no data allocation. Empty subspans and endpoint
splits are valid. Zero-sized fields need no memory access and retain logical
identity even when two field addresses coincide. An all-zero-size row
participates in every logical row operation, including custom settlement.
Use the ordinary reserve policy for its logical count and capacity. The
ordinary slot implementation floors stride at one byte, which gives the
reference count limit and growth behavior. Columnar storage can track those
counts without allocating data bytes for the row.

## Row transfer and settlement

- Growth relocates each live field without settling it. `pop` and
  `remove` move out a complete owned ordinary row; the caller receives its
  settlement obligation. Dead slots carry no obligations, regardless of
  residual bytes.
- `truncate(kept)` settles rows from the last live index down to `kept`
  inclusive when `kept < length`. It preserves backing capacity.
  `clear()` applies the same reverse order to all live rows and also
  retains capacity.
- Final release settles all live rows in reverse order and disposes of the
  allocation. With a custom release operation, move the fields into one
  owned ordinary row before invoking the resolved releaser. User
  termination during settlement follows the ordinary vector behavior.
  Each completed transfer moves the obligation exactly once.

## Ownership and representation

An observation identifies an owner, a half-open row range, and a field
path. Normalize `rows[i].position.x` and `rows.position[i].x` to the same
place. Paths with a common prefix followed by different field identities
are disjoint. An ancestor path overlaps its descendants when the row
ranges can overlap. Row range overlap alone does not imply definite
replacement. Reuse existing path and loan logic for replacement and
dependency propagation. Treat unproved disjointness conservatively.

A checked split witnesses that the two children partition their parent
range, even with a runtime split index. A nested split refines that
witness. Column projection, reborrows and known calls carry the relevant
ancestor relationships and backing dependency. An exclusive whole-row
range reaches every field in that range.

`reserve`, `push`, `pop`, `remove`, `clear`, `truncate`, and operations
that move or release the vector require access incompatible with live
conflicting row and column loans. This conservative rule also holds when
spare capacity makes a particular push allocation-free. Writable row ranges
and individual columns can replace values, with the same live extent.

## Representation transport and callable ABI

Keep logical type, physical representation, and execution request
independent. Extend the fixed-array representation authority with
canonical, target-aware descriptors for the collection forms and their
aggregate placements. MIR verifies storage, projection, descriptor
formation, joins, transfers, calls, returns and settlement. An unresolved
representation is an error. Size and alignment alone cannot establish
interchangeability.

`linea dump-mir` shows settled `@soa` representations on relevant
parameters, locals and results, including those inherited through
specialization. It identifies retained `@simd` execution requests on
the computations they reach. The two markers can appear together
where both facts apply. A SIMD request in MIR records intent, and
the lowered MLIR or native output shows the execution selected for it.

Support `Option` and `Result` payloads that contain a qualified
collection or supported enclosing record. This includes `subspan()`'s
`Some`, qualified constructor and relayout successes, and `finish()`'s
`Err`. One physical representation is assigned to each payload in a
specialization. A payload-free case uses the same complete wrapper layout
as the payload-bearing case at a join. Construction, matching, unwrapping,
early propagation where the ordinary operation permits it, generic
forwarding, moves and destruction preserve representation and ownership.
An explicitly qualified record field participates in offset calculation,
copy/move eligibility, and settlement. Other aggregates require a
verified representation for each affected member or a source diagnostic.

Known functions and generic instances specialize on the representations
that reach their arguments and results. Qualified indirect and erased
callables use a fixed physical signature established at construction,
including aggregate payload and return-buffer layouts and preserved
borrow contracts. Storing, passing, returning and invoking such a
callable requires agreement with that signature. A callable value with a
verified ordinary ABI also works when used with ordinary storage. A
runtime selection must produce callables with the same convention. There
is no implicit runtime layout dispatch, hidden relayout or temporary
whole-row lend. Foreign boundaries retain their existing ABI contracts.

## Explicit conversion and raw allocation ownership

Extend `mem.to_soa` and `mem.to_aos` to consuming conversions of owned
vectors. Success preserves allocator identity and dependency, logical
length, every live field's bits, and ownership. Preserve capacity when it
is representable in the destination. If spare capacity alone exceeds the
destination extent limit, the requested capacity can shrink to the live
length. If the live length itself cannot fit, return the original vector
with the ordinary allocation error. An allocation refusal likewise
returns the original vector untouched and in its original representation.
Same-layout conversion forwards ownership without allocation. For
changed layouts use the fresh-buffer transaction and relocate no
uninitialized slots. Borrowed views carry their backing layout.

The existing standard-library `vector_into_buffer` and
`vector_from_buffer` hand off ordinary byte vectors, and private
`Storage.into_buffer` requires all typed slots to be settled or moved
out. Preserve those contracts. Reuse ownership-transferring allocation
paths that can preserve columnar storage. Expose a consuming handoff and
round-trip for live allocations using an opaque typed owner carrying the
allocator, physical representation, initialized row count, capacity, and
backing extent. Returning it to a vector verifies matching geometry and
transfers the same obligation once. Releasing that owner settles live
rows in the same order as releasing the vector, under the same element
release constraint. For other row types a nonempty owner must be returned
to a vector for settlement, and an empty owner can dispose of its buffer.
Raw byte ownership without metadata is compatible after the live slots
have been settled or moved out. Refuse arbitrary byte reconstruction of
live rows, transfers that promise contiguous `T` records, and transfer of
one column out of a shared allocation. Borrowed contiguous column access
continues to use the ordinary `Slice` and `View` APIs.

## CPU SIMD

Support `@simd` independently and in combination with `@soa` on
compatible `Vec`, `Slice` and `View` uses. Ordinary collection
construction, reserve, push, pop, remove and settlement keep their
structural semantics. Execution requests reach admitted numerical
computations and borrowed ranges under
[ADR 0327](../adr/0327-callers-request-a-general-simd-execution-domain.md).
An unchanged ordinary function such as `advance(inout rows: mem.View[Particle], dt: Float32)`
can run with either physical layout and with explicit SIMD on request.
Projected ordinary columns work with existing SIMD operations whenever
their type, borrowing and length satisfy ordinary admission.

Use verified affine accesses with a backing owner, runtime invariant
base, element stride, alignment and live row extent. Across-row accesses
can be strided for ordinary records and contiguous for columnar fields.
The verifier establishes each packet's last active lane lies within the
lent range and the selected field. The existing planner selects packet
width and legal scheduling. For range length `n` and width `w`, run
`n / w` complete packets and handle `n % w` remaining rows with scalar
semantics. Preserve mixed-width arithmetic, staged commits, checked
failure and ordered replay. Apply ordinary requested-SIMD diagnostics
when legality cannot be established, and the existing rules for scalar
continuation after a failed runtime guard.

## GPU interoperability

An admitted projected column is an ordinary contiguous slice for
`Device.upload` and compatible device transfers. For a row-range
submission, transport the selected live fields as typed device storage
using the existing transfer and pending/deferred execution contracts.
Accept a growable vector or narrowed row descriptor as one source
argument to an admitted operation whose ordinary callable reads at least
two corresponding fields. The caller need not unpack, upload and zip
individual columns. The compiler resolves field selection and lowers
admitted operations to existing typed kernel machinery. The device
representation can package multiple participating typed buffers while
the host collection keeps one allocation. The operation delivers an
owned typed device result through the existing eager or pending
settlement contract, with explicit download or a separately admitted
destination transfer. Existing GPU numerical and effect admission rules
apply. General mutable row-kernel copy-back and arbitrary records as GPU
scalar elements are outside those contracts.

Copy-based transfers give the job independent device storage. Where a
transfer or asynchronous write retains access to host storage, its
dependency or exclusive lend lasts through settlement under the existing
device contract. While that access is live, conflicting host observation,
mutation, relocation and release are unavailable. Transfer and
submission never include spare capacity. Computation, failure,
abandonment and results follow existing synchronization and ownership
rules. Automatic host-vector residency, device-side resizing, and a
cross-backend zero-copy guarantee are separate capabilities.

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
- Mutate MIR range origin, extent and capacity independently of their
  backing allocation. Reject a physically incompatible descriptor even
  when byte size matches. Test both layouts in indirect signatures,
  qualified enclosing fields, supported variant payload paths and
  ordinary non-copyable collection controls.
- Check `dump-mir` for ordinary, storage-only, execution-only and
  combined cases, including inherited storage and requests after a
  known call. The dump must derive each marker from its retained fact.
- Verify relayout and raw-owner handoff preserve field bits and exact
  settlement. Exercise checked extent, allocation refusal, same-layout
  forwarding, reconstruction mismatches and non-power-of-two capacity.
- Require actual vector lowering with LLVM automatic vectorizers off.
  Compare ordinary and columnar dynamic-range outputs, zero and partial
  packets, nonzero range origins, and commit and replay state on checked
  failure. Include explicit execution on projected ordinary columns.
- Exercise column upload, admitted multi-field execution, narrowed
  transfers, shape/refusal paths, and asynchronous ownership through
  completion or abandonment. Run existing backend qualification and
  physical execution where available. Record verification gaps per device.
- Run focused storage checking during each slice and full compiler,
  ownership, guide, editor, native and supported sanitizer qualification
  on the integrated feature. Record code generation and measured
  performance without a timing threshold.

## Delivery milestones

| Milestone | Exit evidence |
| --- | --- |
| 1. Physical representations | Contextual construction, qualified fields, supported sum payloads, and verified ordinary/columnar callable signatures |
| 2. Owned growable storage | Allocator refusal and checked geometry preserve original state; live values match ordinary Vec |
| 3. Row transfer and settlement | Exact ownership and reverse settlement order, including zero-sized rows |
| 4. Read-only and exclusive row ranges | Nested subspans and splits retain live-range proofs; column lending preserves field-path identity |
| 5. Conversion and allocation ownership | Transactional relayout and compatible typed handoff preserve values and allocator obligations |
| 6. Dynamic CPU SIMD | Verified explicit packets and ordered failure for ordinary and columnar dynamic ranges, including projected columns |
| 7. GPU interoperability | Column and row-range transfer, multi-field execution and asynchronous settlement under existing contracts |
| 8. Integrated qualification | End-to-end ordinary numerical functions and the regression, storage, native and sanitizer gates above |

Affine or linear rows, qualified alias expansion, fixed-array row-range
conversions, coordinated row swapping and implicit layout selection remain
separate from these completion criteria.
