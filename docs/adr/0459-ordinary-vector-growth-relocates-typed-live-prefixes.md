# 459. Ordinary vector growth relocates typed live prefixes

Status: Accepted — 2026-12-21.

Extends [0121](0121-typed-storage-is-private-and-checked.md). Preserves
[0123](0123-observations-carry-owner-dependencies-through-callable-contracts.md),
[0255](0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md)
and the checked allocator's [0197](0197-a-checking-runtime-makes-a-use-of-freed-storage-abort.md)
boundary.

## Context

Ordinary vector growth previously took and put every element separately.
This is correct for owned and borrowing elements, but duplicates typed slot
access, overflow and alignment checks in every settled vector layout. The
vector already knows its live prefix and owns a fresh independently allocated
destination before transferring those elements. A byte copy exposed to users
would permit duplicating an owner, confusing element types or retaining an
observation of the allocation. The public collection must continue to move the
same values and their dependencies without releasing them during reservation.

## Decision

Only ordinary `Vec.reserve`'s private `reserve_growing` member may call
the private, compiler-lowered `slot_relocate_rows[T,A]` declaration.
Requests fitting existing spare capacity return without allocating or
carrying relocation state. The compiler verifies the primitive's two
exclusive parameters of the same storage type and its
`retains(destination: source)` contract. The retained dependencies are
those the source's elements already carry, not a borrow of the old storage.
The primitive has no source body and cannot be used as a function value.
Lowering reads the exact address and extent fields of each Storage argument
and the settled element's representation size, then calls the registered
runtime entry once and interprets its nonzero answer as success. No source
expression may call the runtime entry directly.

The MIR verifier accepts this particular registered call only from
ordinary vector reservation's exact private growth member. It checks paired address/extent loads of the
exact certified Storage field ordinals and offsets, from an ordinary owned
local initialized by the canonical `Storage.from_buffer` constructor immediately
before the argument reads, and the canonical storage field of the private growth
member's exclusive Vec parameter. The field type and storage mode must match
the declared slots and the live count must load that same Vec's length field.
Arbitrary local, borrowed or foreign parameter projections are refused. The
source Storage certificate establishes `Address[T]`. The verifier checks
that logical field identity and the lowered UInt64 representation of its
scalar loads. It checks the settled size constant, the ordinary scalar ABI
and references. The runtime checks the live range against both declared
extents and checks the disjointness of the two live ranges. Source-level contracts
continue to determine the direction of the transfer and which count of
elements is live; the implicit byte operation adds no public ownership
capability.

The source library still owns occupancy. Ordinary storage comes from
independently allocated buffers at their base addresses, with eight-byte
alignment and the recorded capacity. All ordinary element layouts have at
most eight-byte alignment: scalar and pointer representations supply up to
eight, aggregate layouts inherit their largest field alignment. The size
constant includes the settled representation's padding; the positive slot
stride remains at least one byte. The helper checks the live count times
stride against the signed address offset range, both extents, nonzero and
aligned addresses for nonempty logical extent, address wrap, and disjoint
live ranges before copying. The checking allocator verifies the actual live
ranges at the foreign seam. A zero-sized element has no representation bytes
to copy; its logical occupancy is still checked. A refused operation does
not write either range.

Reservation acquires the replacement storage before the operation. On
refusal it disposes that empty replacement, leaving the original vector
header untouched. On success it exchanges the storage field and disposes
the old backing without settling its slots, which have moved as a single
typed prefix. The vector length remains unchanged. No element release runs during relocation, no
spare row is moved, and no source view can remain live across the exclusive
reservation. Allocation and release continue to use the original allocator.

An empty destination has no live rows to relocate. Its private growth
member checks the zero length and acquires, transfers and publishes fresh
storage once. The dynamic numerical mapper independently proves the initial
empty destination and follows the exact zero-prefix delegation in the
ordinary reserve path. It certifies every reachable receiver use, the
acquired storage transport, cleanup, and unique publication. Unknown
conditions keep both successors in the proof; only the proven fresh prefix
can exclude the native nonempty relocation branch. The original reserve
call remains in execution, so allocation refusal and ordinary effects are
preserved. The measured fast path still guards actual available capacity
before writing its destination.

## Alternatives

Retain every per-element slot transfer. It preserves semantics, but each
instantiation repeats a checked transfer loop despite the caller supplying
the exact contiguous live extent. Reusing columnar relayout does not admit
ordinary affine/dependency-carrying elements. A general MIR byte-span copy
or a public byte copy would introduce another storage and ownership contract;
this move belongs to the existing certified storage/foreign seam. A private
source wrapper would have to certify every operation in its body and
materialize a new generic wrapper per type. The typed intrinsic and exact
MIR call certificate avoid both.

## Qualification

Verify the runtime refusal and no-spare-write tests with ordinary and checking
allocation; exercise zero-sized rows, exact floating representations, nested
owners, borrow-carrying rows and release order, both system and arena
allocators, and existing allocation-failure walks. The compiler mutation
tests refuse a broken retention contract, a nonexclusive source and
different storage element types. MIR mutations refuse a mismatched address
root, mismatched extent root, forged scalar address and wrong size constant. Existing storage soundness and
borrow-retention fixtures cover the consumer boundary. Measure compactness and
runtime allocation/throughput independently; the semantic change does not
authorize modifying measured size limits.
