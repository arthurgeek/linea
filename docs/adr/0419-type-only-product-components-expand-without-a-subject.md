# 419. Type-only product components expand without a subject

Status: Accepted — 2026-12-20

Extends [0113](0113-structural-derivation-is-library-defined-source.md) and
[0142](0142-construction-derives-expand-to-ordinary-source.md).

Extended by [0423](0423-derived-argument-records-share-typed-command-schema.md),
[0425](0425-type-only-sum-cases-expand-without-a-subject.md) and
[0430](0430-structural-reflection-exposes-documentation-text.md).

## Context

A library defining a command schema must register the fields of an arguments
record before parsing any arguments, and a model library may need the shape
and kind of each layer before the model is initialized. Observation loops
require a matched value. Construction recipes can name written field types,
but each recipe must produce a field value to be assembled into the result.
Neither describes an operation on the declaration alone.

## Decision

A template that explicitly requires `reflect.target: struct` may write
`for component in reflect.product.components`, or use
`reflect.product.components.reversed`, outside any reflected case or
component recipe. The descriptor provides the declared name, ordinal and
written `Type` of each field. It has no `of` operation or case metadata.
The loop follows the existing reflected loop restrictions, including a single
binder and no nesting or loop-targeted break or continue.

The resolver plans the loop in the template member's lexical walk. The
renderer expands its one product's component blocks using the same machinery,
literal metadata and substituted written field type ranges as existing
reflection. The compiler checks the generated blocks as ordinary source.
A generic field's type and trait evidence are those of the resulting
implementation; reflection adds no bounds and supplies no construction or
visibility privilege.

## Consequences

A derived static method can describe or register fields before a record
exists, including parameterized fields. Empty products perform no component
work. Iteration order is explicit, while metadata ordinals remain declaration
ordinals. An invalid shape, nested traversal or attempt to use a subjectless
descriptor as a value is refused in the template.

This is a closed traversal of a struct declaration. It provides neither
runtime reflection nor arbitrary compile-time evaluation. The component body
is expanded once per field, so its generated source grows with the explicit
field-by-body product.

## Alternatives considered

Constructing an arbitrary dummy record to visit its fields would require
initialization and ownership obligations unrelated to the schema. Reusing a
construction recipe would also force a field result and could only model
schema registration as a side effect of initialization. A new reflection
representation or runtime iterator would cross the existing expansion
boundary unnecessarily. Product traversal uses the existing closed descriptor
and ordinary generated-source model.
