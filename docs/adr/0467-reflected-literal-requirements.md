# 467. Reflected literal requirements

Status: Accepted — 2026-12-27.

Extends [0463](0463-component-requirements-and-type-heads.md) and partially
supersedes [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

A library can require a Boolean flag to be written explicitly or a default
to be a particular variant. The existing field predicates describe types
and the presence of metadata. They cannot inspect the written expression or
place a diagnostic on its default.

## Decision

Inside a product template, `component.matches_literal(value, literal)`
selects a field default or an annotation argument. The second operand is a
Boolean or variant literal. For Boolean arguments the predicate uses the
constant evaluator, including for references to named constants. For variants
it compares the written expression kind and spelling. An absent expression
or a Boolean that cannot be folded gives false. The ordinary type check of
a copied value still applies.

A field requirement may select a default or an annotation value as its
diagnostic location. The library chooses the condition and the message.
The expansion reports the original source span. A missing location uses
the field name.

## Consequences

The CLI argument template checks switch and optional defaults, the shape of
paired positionals, choice and global flags, and the constraints on consistent
aliases. The argument templates also check literal ranges, spellings,
command metadata and flattened groups using the structural validation
rules in [0468](0468-structural-validation-follows-expansion.md).

## Alternatives considered

Treating arbitrary expressions as literal metadata would require a separate
evaluation contract for effects, ownership and numerical precision. Moving
the checks into runtime registration alone would lose source diagnostics.
