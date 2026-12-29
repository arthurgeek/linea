# 462. Site annotations name a member

Status: Accepted — 2026-12-26.

Partially supersedes [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md)
and [0450](0450-reflected-construction-can-prioritize-annotated-fields.md).

Extended by [0466](0466-site-annotations-resolve-declarations.md).

## Context

The syntax of a site annotation must work for independent libraries. The
compact command spelling required the parser and editor grammar to recognize
one particular namespace. Its empty member selector also made a field and a
command share an annotation identity despite their different contracts.

## Decision

Write a site annotation as `@namespace.member` with optional arguments.
Reflection and construction ordering use nonempty namespace and member
spellings. The parser recognizes the same syntax for every namespace.

Migrate command metadata to `@cli.command(name: ..., about: ...)`,
option fields to `@cli.option(...)` and positional fields to
`@cli.positional(...)`. A positional expression supplies the long
spelling or positional name respectively. Existing named `long` and
`short` arguments and inferred names continue to work. The separate
`@cli.about`, `@cli.version`, `@cli.flatten` and `@cli.subcommand`
members retain their roles.

## Consequences

The source spelling changes for the compact form introduced on this branch.
The command line, typed retrieval, defaults and ownership contracts stay
the same. The existing schema checks continue during the migration to
library-defined validation. This decision covers syntax only.

## Alternatives considered

Keeping a namespace exception would require every parser to know the
consumer. Generalizing the compact form would add an implicit annotation
identity and require another rule to distinguish record and field roles.
