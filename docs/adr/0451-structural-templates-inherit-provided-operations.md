# 451. Structural templates inherit provided operations

Status: Accepted — 2026-12-21. Extends
[0113](0113-structural-derivation-is-library-defined-source.md).

## Context

An ordinary implementation supplies required trait operations. A structural
template previously required a function for every signature, even those
with a provided body, so a trait with convenient provided methods could
not share one implementation rule between handwritten and derived code.

## Decision

A structural template supplies exactly one function for each abstract
signature and supplies none for a provided operation. A trait with only
provided operations may have an empty template. The generated ordinary
implementation inherits the provided bodies, including their constraints,
ownership contracts and defaults. A template supplying a provided operation
is rejected, as is one lacking a required operation. The existing ordinary
implementation relation checks generated functions and their calls.

## Consequences

A derived implementation can use the same higher-level operations as a
handwritten implementation without duplicating their definitions. As with
ordinary implementations, a provided operation has one body and cannot
be overridden by a template. No new runtime dispatch or reflection is needed.

## Alternatives considered

**Require templates to duplicate every provided body.** This gives the
same trait two sources for the behavior of an operation and conflicts with
ordinary implementation checking. Use the existing provided operation.
