# 441. Logical prefix products own resident attention publication

Status: Accepted, 2026-12-20. Extends
[0440](0440-resident-row-stores-preserve-exclusive-destinations.md). Extended by
[0445](0445-decoder-segments-share-cache-publication-and-recorded-execution.md).

## Context

A growing attention cache holds a physical allocation larger than its live
prefix. Masking invalid suffix rows after a full product reads obsolete
values; even a zero probability multiplied by NaN is observable. Copying
the live prefix into a compact buffer adds transfers and allocation work.
The existing native matrix ABI already validates the requested logical
geometry against the available storage. The right-transposed layout reads
contiguous rows without materializing a transpose.

## Decision

A checked prefix product selects the leading `visible` rows of one
row-major Float32 matrix. The ordinary layout contracts with
`[visible, width]`; the transposed layout contracts with
`[width, visible]`. The left dimensions, prefix capacity and output size
are checked before submitting the existing one-batch matrix operation.
A packed multi-head allocation with capacity-specific inter-head strides
does not satisfy this geometry. Each head may use a separate row table.
The native kernel indices, classifier bounds and MPS matrix descriptors
use the same live geometry. The physical suffix is never part of an
operand. The direct matrix submission shares the existing layout and
arithmetic selection and omits padding, which assumes full operand storage.
Neither input is copied or transferred. Empty prefix products have their
ordinary empty output or zero contraction semantics.

The queued prefix product retains its right dependency, while advancing
its left chain. Private row stores move an exclusive destination owner
into a pending result, so the destination's new generation becomes a
normal retained input. A read-only internal buffer/device-instance
predicate validates all pending input allocations before changing the
cache. The owning typed caller keeps both handles alive. This predicate
cannot migrate buffers or reveal executable native identity, and the
explicit CPU-only implementation answers false.

A resident attention cache owns two fixed-capacity allocations and a
published row cursor. A queued call validates cache validity, device
instance, query shape, incoming key/value widths, matching new row count
and remaining capacity before removing the exclusive buffer owners.
It then queues both stores. The query contracts with the transposed live
key prefix; scaling and the existing unmasked softmax operate only on
that score row. The probabilities contract with the live value prefix.
Both products inherit the requested matrix policy, with Accelerated the
ordinary default. The unmasked softmax retains its existing ordered normalization semantics
under Strict. [0445](0445-decoder-segments-share-cache-publication-and-recorded-execution.md)
adds explicit selection of the eligible native row algorithm.

One incoming row is incremental decoding; multiple rows prefill the
cache for a single final query. The linear advance owns both store results
and the attention result. Synchronous settlement publishes the new
cursor and storage only after all three operations succeed. A submitted
advance may instead split its output chain from a publication token
that retains the output completion and both stores. A multi-layer plan
can continue the output chain; it must publish its tokens only after the
whole step succeeds. Abandoning a token or a queued advance retires its
work and releases its allocations. A refused validation leaves the old
cache usable. Failure after admission invalidates the original cache,
even if some writes completed, and no partial cursor is published.
Resetting a valid cache only sets its logical cursor to zero. An invalid
cache has no reusable owners and must be constructed again.

The neural-network projected-head helper shares this cache implementation,
derives its attention scale from the width, and inherits the model's
numerical policy. Its synchronous append is available independently of a
multi-layer model. Full-prefix prefill for intermediate transformer
layers and the model-owned asynchronous decoder plan remain further
integration. Learned absolute positions make a sliding-context rollover
a new prefix reconstruction, not a rotation of the existing hidden
keys and values.

## Consequences

Device tests compare live rectangle products in both layouts and matrix
policies with compact CPU products, including nonfinite excluded rows,
zero extents, incorrect geometry and different device instances.
A managed-cache test overwrites old rows with nonfinite contents, resets
the cursor, prefills a finite prefix, observes the delayed publication,
refuses a foreign key and an over-capacity append without invalidation,
and appends another row. A projected-head test compares the shared
attention result with the independent CPU prefix oracle.
Runtime tests check the identity predicate and the underlying row-store
retirement paths. Physical native execution, managed-model failure
recovery, steady-state allocation and timing qualification remain
necessary for production cached generation.

## Alternatives considered

Cropping each cache before multiplying would allocate and copy its live
contents on every token. Full products with a masked physical suffix do
not enforce the rule that excluded values are never read. A specialized
attention shader could fuse these stages but would duplicate the
qualified product and softmax arithmetic. Contiguous per-head prefixes
reuse the existing native geometry, while the linear publication token
makes the additional lifetime boundary explicit.
