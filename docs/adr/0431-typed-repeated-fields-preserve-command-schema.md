# 431. Typed repeated fields preserve the command schema

Status: Accepted — 2026-12-20

Extends [0414](0414-typed-command-fields-share-one-parser.md),
[0423](0423-derived-argument-records-share-typed-command-schema.md),
[0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md) and
[0430](0430-structural-reflection-exposes-documentation-text.md).

## Context

The command parser already accepts repeatable options and final variadic
positionals. Scalar typed declarations and derived records could not describe
those fields without dynamic schema construction and a separate argument
collection pass in applications. Applications also have established positional
spellings and domain-specific error presentation.

## Decision

Repeated typed declarations have a distinct opaque `RepeatedField[T]`
handle tied to the declaring command. A repeated option and final variadic
positional reuse the existing parser cardinality rules. Every supplied value
passes the existing typed validation callback, including finite canonical
choice membership, before matches are published. The handle retrieves an
owned vector in supply order from its match allocator. It cannot be read
through the single-value handle API.

Derived argument fields describe required or optional repeated typed values
through cardinality providers and own their collections independently of the
temporary argument matches. A text collection owns each string fallibly,
using the existing byte/text distinction. A refusal settles accumulated
owners before returning. There is no additional token parser.

An argument metadata provider may set a positional's public spelling. The
same effective spelling identifies its registered field, decoder, diagnostics,
help and named relationships. A single positional descriptor retains the
record field's documentation fallback when its spelling is overridden.
Option metadata cannot set a positional spelling. Existing dynamic fields and
pair descriptors retain their own canonical names.

The process-boundary helper may receive an error reporter with the original
typed `CliError` and a schema or argument failure phase. The reporter returns
the application's exit status; it has no effect on the non-terminating parse
API or the standard help and completion lifecycle. The default reporter and
exit statuses remain available.

## Consequences

The existing parser, schema, completion and help machinery supports
typed repeated options, finite choices and required or optional variadic
positionals. Ordinary derived applications can own their inputs while
retaining familiar argument spellings and error policies. Typed handle users
can retain a custom allocator. Native path collections remain a separate
extension of byte-valued cardinality.

## Alternatives considered

Desugaring repeated arguments into a second private parser would duplicate
short clusters, attached values, scope, termination, and failure behavior.
Returning a single `Field[T]` for lists would allow accidental first-value
retrieval. A distinct key type prevents that misuse without a second schema.
Replacing application diagnostics with a universal exit convention would
break existing scripts. A process-boundary reporter preserves typed errors
and leaves help, completion and normal parsing centralized.
