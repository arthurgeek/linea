# 449. Structural product type folds answer associated types

Status: Accepted — 2026-12-21. Extends
[0113](0113-structural-derivation-is-library-defined-source.md),
[0142](0142-construction-derives-expand-to-ordinary-source.md) and
[0451](0451-structural-templates-inherit-provided-operations.md).

## Context

A named product of typed stages has a statically determined composed type.
Structural templates can name their fields and build values of the target,
but their declaration plans formerly admitted functions alone. A computation
of the type of the composed stages requires a bounded type recipe rather
than runtime reflection or erased layer types.

## Decision

A structural template supplies every required associated type once. The
answer may be an ordinary type or a product's nonempty left fold, written
`reflect.product.fold[Constructor, reflect.component.Type]`.
A single associated selection from the component type is also admitted.
A unary type alias applied to that component,
`reflect.product.fold[Constructor, Project[reflect.component.Type]]`,
allows the template to name its lexical projection explicitly. The alias
may declare a trait bound and settle an associated type through that bound.
The alias itself is resolved and imported by the ordinary template free
reference mechanism. No implicit trait visibility is added to the target
module: direct selections continue to use the ordinary visibility rules
of their generated use site. A template can likewise name a bounded
free operation for value composition.
The constructor names a declaration with exactly two type parameters.
The template must require a struct target.

The type fold renders ordinary applications to each field's written type or
associated type, in declaration order. One field contributes its element
alone. Zero fields cannot derive the trait. Each generated type application
and associated answer follows the existing type checker and bounds. A source
type recipe has typed token-range provenance, alongside the existing
expression provenance for reflected functions. A template's symbolic
associated selections reach the same trait and arguments as its signature.

The corresponding value fold in an active observed struct case is
`reflect.fold(reflect.components, |field| seed, |previous, field| { ... })`.
Its operands are positional recipes. Callable lending and newtype-construction
markers cannot be applied to the structural expression.
Its first step binding directly initializes from the accumulator placeholder.
The placeholder appears exactly once, at that initializer. The renderer
copies the step prefixes in reverse component order, then the seed, then the
step suffixes in forward order. Each recipe therefore expands once per field,
without duplicating prior work, and recipe-local renaming preserves lexical
identity. Grouping the whole emitted expression preserves the authored call's
precedence, including the one-field case. A written `defer let` can settle the
prefix if a later stage fails. Ordinary ownership checks every generated path.

## Consequences

A composed pipeline's type can be declared from its fields, preserving typed
adjacency and owned payloads. The value fold constructs the corresponding
ordinary typed composition with explicit local ownership.
Provided operations remain defined by the trait. No runtime representation
or dispatch is introduced.

## Alternatives considered

**An unrestricted type-level function interpreter.** This would create
another type-checking and execution model without evidence that a product
fold needs it. A binary constructor and element selection suffice for
composing heterogeneous stage types.

**Infer a new type from a runtime construction recipe.** This mixes runtime
ownership and type declarations. A bounded source type fold preserves
ordinary type checking, diagnostics and the independent value-building rule.
