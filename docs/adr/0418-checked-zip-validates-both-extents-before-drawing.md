# 418. Checked zip validates both extents before drawing

Status: Accepted — 2026-12-20. Extends
[0192](0192-iterator-operations-belong-to-every-sequence.md),
[0203](0203-zip-and-skip-require-discardable-items-and-zip-is-left-biased.md)
and [0245](0245-iterator-adapters-are-lazy.md).

## Context

A reporting or numerical pipeline can require exactly one value from each
of two inputs at every position. Truncating `zip` deliberately stops at the
shorter input. Discovering a mismatch after drawing from both inputs can
also lose an unmatched linear item. Fixed arrays know their extents in the
type, and slice iterators know their remaining extents in constant time.

## Decision

`iter.ExactSize` adds `remaining()` to `Iterator`. A source implementing it
reports the exact number of items still to be yielded without drawing an item,
including advancement from either end. The count must fit `UInt64`. Slices,
slice windows, and exact-size preserving adapters implement it. General
ranges of arbitrary Steppable values, and even inclusive full-width integer
ranges, cannot promise that bound; they retain their existing iteration API.

`Sequence.zip_exact(other)` requires exact-size iterators on both sides and
checks their remaining extents at construction without calling `next` or a
callback. A mismatch returns `ZipLengthMismatch` with both unchanged
iterators and their counts, so a caller can recover or settle both. Equal
extents produce a lazy `ExactZip` with a count that prevents either source
from being asked past its validated end. No extra storage allocation or
materialization is needed. This adapter can transfer linear items on both
sides because it never drops an unmatched item. A premature `None` from a
source violating `ExactSize` traps through the ordinary checked unwrap.
The source's exact-size contract is required, as is the existing exhaustion
contract of every `Iterator`.

`iter.zip_arrays(left, right)` borrows two fixed arrays declared with the
same const size parameter. A mismatched pair is refused at compilation;
the same lazy adapter uses the known extent without a runtime length check.
The original arrays remain borrowed for yielded observations. Either zip
adapter offers `into_parts` for independent settlement of its advanced
sources and releases them in reverse field order when both implement Release.

## Alternatives considered

An adapter that detects unequal lengths only at exhaustion would permit
partial side effects before discovering a mismatch. It would also need to
recover an unmatched linear item through a separate item-level result. An
allocating check would defeat the lazy contract of iterator adapters. Using
truncating `zip` for equal verified extents would retain its otherwise needed
Discardable bound and ask the sources past the validated end. Keeping checked
and truncating contracts separate preserves the established semantics.
