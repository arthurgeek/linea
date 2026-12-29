# 425. Type-only sum cases expand without a subject

Status: Accepted — 2026-12-20

Extends [0142](0142-construction-derives-expand-to-ordinary-source.md) and
[0419](0419-type-only-product-components-expand-without-a-subject.md).

Extended by [0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md) and
[0430](0430-structural-reflection-exposes-documentation-text.md).

## Context

A library deriving enum parsing or a command schema needs to describe every
declared alternative before a runtime value exists. Runtime case reflection
requires a matched subject. Product traversal cannot enumerate enum cases,
and a construction recipe selects a case through an observed subject or a
selector already known to the template.

## Decision

A template declaring `reflect.target: enum` may iterate over
`reflect.sum.cases` or its `.reversed` form. The binder identifies the
declaration case, with `name`, ASCII `lower_name`, declaration `ordinal`,
`component_count` and `components_named` metadata. A single
`reflect.components` traversal within that case obtains each component's
name, ordinal and substituted written `Type`. These descriptors have no
subject access. A static case cannot be nested in another reflection loop
or recipe.

A static case selector can be passed to `reflect.construct` to construct that
case through the existing typed component recipe and finalization rules.
For enum shapes whose cases all have no payload, `variant.value` constructs
the selected case directly. The shape restriction is checked for the whole
enum during derive admission, including unreachable metadata branches.

Static loops cannot receive a loop-targeted control transfer. Ordinary
loops nested in a static expansion retain ordinary loop control. Descriptor
scope follows lexical binding identity, including within ambiguous bracket
syntax. Substitution writes only ordinary source, whose types, visibility
and ownership are verified by the existing passes.

## Consequences

Enum metadata and construction can be reused by independent libraries,
including text choices and typed command declarations. Empty sums expand
no cases, and reversed traversal preserves declaration ordinals. Generating
a block for every case and component costs the explicit product of the
written template body and the declaration it describes. No runtime schema
or reflection object is introduced.

## Alternatives considered

Matching an artificial input value would visit only the selected runtime
case and would require a value before its schema could be described.
A new compile-time object model would duplicate ordinary-source expansion
and introduce descriptor lifetimes beyond a lexical template. Static case
traversal extends the existing product traversal and case constructor.
