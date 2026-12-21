# Refinement expectations follow concrete types

Extends [0414](0414-typed-command-fields-share-one-parser.md) and
[0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

A refined argument already has a checked nominal constructor and a
`text.Parse` implementation. The parser's refusal retains the established
argument and spelling, but its contextual help has no explanation of the
nominal type's admissible values. Requiring duplicate annotations would
allow the help to drift from the constructor.

## Decision

`text.refinement_expectation[T]()` supplies optional static explanatory text
for the concrete type's integer refinement. Its compiler-lowered selector
uses the same inclusive interval as checked construction and intersects
restrictions through nominal wrappers. It emits interned text, with no
construction of a value or runtime parsing and formatting. Types without
a known integer refinement yield `.None`.

The private typed selector uses the existing checked `SlotType[T]` boundary.
Its result contains descriptive text only and cannot access or construct a
value of its type.

Typed CLI registration obtains the expectation for each parsed field type.
A derived optional positional pair therefore displays both component ranges.
Contextual error reporting includes the same descriptions through the command
help, including inherited global arguments. Existing typed errors, value
parsers, canonical spellings, defaults and explicit range validation retain
their contracts. The description states the value domain and makes no claim
about the lexical grammar of a custom parser.

## Consequences

The schema, help and diagnostics use the constructor's range without
duplicating the refinement in application metadata. The actual compiler
bounds remain authoritative, including exclusive upper bounds and large
unsigned endpoints. A dynamic command with an untyped option has no inferred
expectation.
