# 464. Reflected product field names

Status: Accepted — 2026-12-26.

Extends [0463](0463-component-requirements-and-type-heads.md) and partially
supersedes [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

A library that describes a relationship between fields needs to test the
target's existence, compare it with other names, and report an invalid
reference on the argument that supplied it. Those operations apply equally
to other relationships in a record.

## Decision

Inside a product component loop, compare component names and annotation
names with equality and inequality. A name read from an annotation can be
a bare identifier or a string literal. Compare the decoded spelling.

`reflect.product.has_field(name)` tests whether the record declares a
field with that name. The argument is a component name or annotation name.
Build the field-name index only when requested and reuse it for that member's
expansion. The index lives only for that expansion.

The optional `at: component.annotation_name(...)` argument to
`component.require` selects the original source argument for a failed
requirement. Without it, the field name remains the diagnostic location.

The argument template uses these operations to reject missing, self-directed
and contradictory relationships and relationships on positional pairs.

## Consequences

The library selects the relationships and owns their messages. The compiler
supplies lookup, equality, source locations and static branch selection.
Each lookup uses a per-product index. A failed condition emits a source
diagnostic without introducing runtime checks.

## Alternatives considered

An implicit relationship between arbitrary annotation keys and field names
would prevent other libraries from using the same spelling for ordinary
values. A runtime lookup alone would postpone the diagnostic until command
registration.
