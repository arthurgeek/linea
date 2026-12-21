# 422. Checked newtype construction supports derived parsing

Status: Accepted — 2026-12-20. Extends
[0142](0142-construction-derives-expand-to-ordinary-source.md).
Extended by [0424](0424-structural-templates-may-select-disjoint-declaration-shapes.md).

Extended by [0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md).

## Context

A program can already parse a primitive using text.Parse and then construct
a distinct nominal type from the result. A refined newtype additionally
requires the fallible constructor when the value is known only at runtime.
Writing that same conversion for each domain type repeats the base parser,
error handling and refinement check. Structural construction was explicitly
limited to structs and enum variants because a direct newtype literal could
bypass its ordinary constructor.

## Decision

A template with an explicit reflect.target: type requirement may write
reflect.construct(reflect.checked_newtype, recipe, finalization) outside
reflected cases and component loops. The recipe has the existing construction
descriptor and exactly one component, the base. The generated code runs the
recipe and finalization through the existing ordinary-source path, then calls
the newtype's checked constructor for a refined declaration. For an unrefined
declaration it invokes the ordinary nominal constructor and wraps the result
in the prelude's Option.Some, resolving that declaration through its canonical
module when necessary. Generic construction uses ordinary contextual type
inference. Existing product and case selectors remain restricted to structs
and enum variants. Visibility, proof and ownership checks are unchanged.

The std.text.Parse template delegates to the base's Parse implementation,
using its existing grammar and errors. It returns the nominal value when
construction succeeds, and ParseError.OutOfRange for a value that satisfies
the base parser but fails the refinement. This also works for user-defined
bases implementing Parse and for an opaque type whose defining module
explicitly requests the derive.

The selector is general structural infrastructure rather than a compiler
special case for the text module. No implicit conversion is introduced.

## Adoption

Convert the discounts example's textual percentage offers to the derived
Parse trait. Its existing constructor test continues to exercise direct
refinement. Other existing nominal types represent opaque resource handles,
protocol-specific grammars, or numeric-only configuration; their current
APIs do not parse decimal text and retain their contracts.
