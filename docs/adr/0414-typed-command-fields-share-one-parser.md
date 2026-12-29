# 414. Typed command fields share one parser

Status: Accepted, 2026-12-20.

Extended by [0423](0423-derived-argument-records-share-typed-command-schema.md) and
[0431](0431-typed-repeated-fields-preserve-command-schema.md).

Extended by [0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md).

Extended by [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md)
and [0455](0455-canonical-text-preserves-typed-value-spellings.md).

## Context

The command library records a schema independently of the type an application
later asks `Matches.get` to parse. A misspelled lookup or an inconsistent
type is only visible at runtime, and string defaults can have the wrong type.
Applications repeat validation of independent settings and related arguments.

## Decision

Typed declarations extend `Command` and produce opaque `Field[T]` handles.
A field has the name and category it declared and a process-local identity
of its command. A lazily claimed, saturating native counter supplies nonzero
identities without allocation or reuse. Exhaustion returns the reserved zero
without advancing or wrapping the counter; the command refuses the typed
field and retains its unclaimed identity. The generic native identity entry
has the same ABI in CPU-only and GPU-enabled runtimes. Its identity domain is
the linked runtime instance, which is process-wide in an ordinary Linea
executable. Independently linked runtime images have separate identity
domains. The typed command handle contract applies within its originating
runtime domain.
A borrow of a mutable command could not remain live through subsequent
declarations or moving a subcommand into
its parent. The opaque handle instead remains valid across those operations
and is checked against the originating command's matches.

`typed_option` declares a parsed value, `typed_option_default` declares a
typed default and `typed_positional` declares a single parsed positional.
`typed_flag` declares a Boolean switch. The default must display and parse
back to its original typed value. The command owns that rendering for help,
and an omitted typed default is copied into the matches' allocation domain.
Typed retrieval through `value`, `optional_value`, `enabled` and
`supplied` checks the handle's identity; an explicit value equal to its
default still counts as supplied.

The existing token parser, nested command scope and help renderer serve both
typed and dynamic declarations. Typed validation follows successful matching
and is bypassed for requested help, like other required argument checks.
A typed schema rejects duplicate names, duplicate switch spellings and
ambiguous positional ordering. Pairwise exclusivity and co-presence
constraints operate on explicit supply; defaults do not satisfy them. Help
for descendants includes a constraint when both of its fields are global.
An invalid declaration in a mixed schema is reported at its own command,
including when the lenient parser reconstructs help after a refusal.

Dynamic declaration and retrieval preserve their established contracts.
Typed defaults use typed retrieval, and only omitted typed defaults allocate
a separate owned string in the matches; the old raw argument views do not
borrow that storage.

## Consequences

Distinct commands even with identical spellings cannot accept each other's
typed handles. A parser failure or declaration allocation refusal does not
publish an incomplete field. One parser remains responsible for short and long
forms, repeated arguments, error location and subcommand help.

Current Linea has structural derives and product construction, but component
traversal requires an active reflected value, and struct fields have no default
syntax. Declarative type-only schema traversal, checked field metadata and
derived CLI entry adapters remain separate language and library work.

## Alternatives considered

A second typed parser would duplicate token and scope rules. Random command
identifiers have a collision possibility; a pointer derived from replaceable
schema storage would couple identity to allocation and reuse. A process-local
saturating ID is independent of both.
