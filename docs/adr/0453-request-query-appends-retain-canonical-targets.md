# 453. Request query appends retain canonical targets

Status: Accepted — 2026-12-21. Extends
[0416](0416-http-client-owns-encoded-components-and-bounded-link-pagination.md).

## Context

A client request owns its URL and consumes itself when a builder operation
adds a component. The original request remembers the user's trimmed spelling.
Appending a query canonicalizes the origin and target path, removes the
fragment, and percent-encodes the new pair. Previously every successive
query append parsed and reconstructed the entire target again. A long
fluent chain repeatedly copied its growing prefix.

## Decision

A request records whether its target still holds the original spelling or
has been canonicalized by a component-building operation. The canonical
state records whether a query is absent, empty or populated. A path builder
that emits a canonical target also records its query presence. The first
query append to a raw target uses the existing URL formatter. Subsequent
appends choose the separator from the known query presence and write the
encoded pair directly into the owned String. A redirect resets that state
when it replaces the target, since the replacement may have a different
query or spelling.

The public builder retains its consuming and fallible contract. A failure
settles the whole consumed request, including any partial append. The
original spelling is available before the first component-building
operation. The parser, component encoding, canonical URL formatter and
origin trust rules remain shared with all other HTTP consumers.

## Consequences

Appending query pairs no longer needs repeated full-prefix allocations or
scans once the target is canonical. The explicit state has one meaning,
owned by the request and updated at each target replacement. Allocation
refusal and canonical target presence are exercised together with mixed
path/query operations and redirects.

## Alternatives considered

**Retain borrowed URL components inside the request.** This would tie
views to movable String storage and complicate ownership as appends grow.
Store only query presence and keep the existing owned target.
