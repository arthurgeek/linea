# 450. Reflected construction can prioritize annotated fields

The shorthand annotation and empty-member selector clauses are superseded by [0462](0462-site-annotations-name-a-member.md).

Status: Accepted — 2026-12-21.

Extends [0142](0142-construction-derives-expand-to-ordinary-source.md)
and [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

The selector syntax is superseded by [0466](0466-site-annotations-resolve-declarations.md).

## Context

A reflected product construction materializes independent component recipes in
declaration order. That default is appropriate for ordinary construction. A
schema-driven decoder may need to settle one structural group before others,
while retaining the declared field order of the completed record. An ordinary
source implementation can prepare fields in that order and then initialize the
record, but the structural template currently has no way to express it.

## Decision

A construction of `reflect.product` in a template whose target is explicitly a
struct may supply a fourth named argument,
`first_annotation: ("namespace", "member")`. The arguments are literal
identifier spellings, selecting an existing field site annotation. The empty
member spelling selects a shorthand namespace annotation. The selector does not
read annotation values or evaluate an application expression.

The renderer materializes all matching components in declaration order, then
all remaining components in declaration order. Local recipe identities and
source origins still name the original component ordinal. The finalization
block executes once after all component recipes succeed. The ordinary record
literal always uses declaration field order. Unannotated or empty products keep
their existing behavior. The selector is not admitted for checked nominal
construction or enum case construction.

This is a stable partition of the existing expansion, using two linear passes
and no allocated permutation or runtime reflection. Ownership of each recipe
local, defers, failure propagation and the final constructor remain ordinary
source checked by the existing passes. A recipe that returns early retires the
values actually materialized before that failure. The declaration order of the
completed aggregate's own Release implementation remains unchanged.

## Alternatives

- Reordering the record's fields would change its representation and unrelated
  operations. Here only recipe materialization order is selected.
- A runtime comparator or permutation would introduce execution work and could
  repeat or omit a field. The fixed structural partition visits each exactly
  once using existing annotation identity.
- A CLI-only compiler exception would hide a general construction requirement
  behind one library's name. The selector is independent of CLI schemas.
