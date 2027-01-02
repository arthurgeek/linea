# 457. Reuse structural parameter name storage

Status: Accepted, 2026-12-21. Extends
[0454](0454-structural-models-derive-canonical-parameter-paths.md).

## Context

A paired CPU measurement of the structural and direct module construction
paths found median materialization ratios of 1.477 for XOR and 1.235 for a
32–64–8 dense model. Their training segments used the same trainer and
produced identical state. The setup cost motivates reducing temporary path
allocations without changing the canonical parameter schema.

## Decision

Keep the current structural prefix in a private growable byte vector in the
parameter registry. Reserve the entire child name and its separator before
appending either. Restore the previous length at every scope exit. All
prefix boundaries are complete UTF-8 names. Construct canonical parameter
names with the existing string join operation. Generated owned names move
into the returned handle, with one independent matching name allocated for
the registry. Reserve both registry arrays before publishing either entry.

## Consequences

Sibling scopes reuse the prefix storage. Its retained capacity follows the
vector growth policy for the longest attempted path, including failed
construction, and is released with the registry. Entries and handles retain
independent names and their existing canonical identities. Registration
refusal preserves prior logical entries and initialization streams. The
change affects model construction. It adds no work to ordinary updates.
The setup ratio must be measured again using matched workloads.

## Alternatives considered

Allocating a separate string for every lexical scope preserves the same
identity but repeats allocation and copying across siblings. Borrowing a
registry name from a handle would couple their lifetimes and prevent the
handle from independently outliving the registry.
