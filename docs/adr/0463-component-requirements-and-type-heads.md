# 463. Component requirements and type heads

Status: Accepted — 2026-12-26.

Extends [0462](0462-site-annotations-name-a-member.md) and partially
supersedes [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

Extended by [0467](0467-reflected-literal-requirements.md).

## Context

An argument record needs to distinguish ordinary fields from fields whose
types have a specialized decoder. A library also needs to reject combinations
of annotations while the original field is still available for diagnostics.
Recognizing individual decoder types and constraints during resolution makes
the compiler depend on library choices.

## Decision

Within product component traversal, `component.type_head_is(T)` compares
the declaration that heads the field's type with the declaration reached by
`T`. `component.argument_head_is(T)` compares the head of the sole type
argument. A missing argument, a different arity or an argument without a
nominal declaration gives false. Resolve aliases and substitutions before
comparison. These checks compare declarations, so two types with the same
spelling in different modules remain distinct. Ordinary type checking still
checks the full type and its arguments.

`component.require(condition, message, label)` accepts the same descriptor
conditions as static branch selection. The message and label are string
literals. A false condition emits [T-Derive] at the original field. A true
condition expands to an empty unit block. The condition is evaluated only
when the template selects the enclosing branch.

Use these mechanisms in the argument template for text and path fields and
for conflicting metadata on flattened records and subcommands. This replaces
the named text and path classifiers and the corresponding field checks in
0443. Structural checks across fields and groups use the library's
contributions to the shared expansion index described in
[0468](0468-structural-validation-follows-expansion.md).

## Consequences

A template can test a nominal type or impose a structural condition without
a compiler change for that library. The check does not cause runtime
inspection or introduce a new way to construct a value. The compiler
continues to enforce visibility, ownership and the ordinary typed calls
in the expanded implementation.

## Alternatives considered

A comparison of written names would conflate different declarations and
miss aliases. Moving these checks to schema registration would postpone
rejections that can already be made during derivation.
