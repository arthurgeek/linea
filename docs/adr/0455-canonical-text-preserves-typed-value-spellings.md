# 455. Canonical text preserves typed value spellings

Status: Accepted — 2026-12-21.

Extends [0414](0414-typed-command-fields-share-one-parser.md) and
[0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

A nominal type can derive both `text.Parse` and `Display`. The parser reads
its base's grammar and checks the nominal constructor; the display shows the
name and components of the nominal type. For example a parsed integer `150`
can display as `Steps(150)`. The typed CLI requires a textual round trip for
defaults, aliases and bounds to retain exact values in its existing schema.
Rendering every typed value through `Display` refuses this otherwise valid
nominal type, even when the default is used only for generated help.

## Decision

`fmt.CanonicalText` writes a value's canonical data spelling to a `Writer`.
The default implementation for `Display` types forwards to their existing
formatting. A nominal type whose parser follows its base's grammar can derive
`fmt.CanonicalText` to forward the base's canonical spelling recursively. A
custom implementation can write the grammar understood by its own parser.
The existing `Display` retains the human-facing representation.

`Command.typed_option_default`, `fixed_alias` and `range` render through
`CanonicalText`, then still parse the exact type and check equality. A
refinement is therefore never bypassed by rendering its base. Any allocation
refusal settles partial text and the consumed declaration value. Choices,
ranges, duplicate aliases and relationships continue to use the same typed
schema checks. Plain concrete Display implementations still work through the
fallback. A generic function forwarding a typed declaration now requires
`CanonicalText` explicitly; a symbolic `Display` bound alone does not prove
a default implementation under the language's existing selection rules.

## Consequences

A refined CLI option may retain nominal Display and declare typed values
without a second parser or special CLI conversion. The same formatter can
be used wherever an application needs its data spelling, while declaring
and checking a round trip remains the caller's responsibility.

## Alternatives considered

**Make derived Display print only a nominal base.** This removes human
information and changes an established formatting contract for unrelated
applications. **Parse the nominal Display grammar.** This changes the base
parse contract and accepts strings that the typed option did not intend.
**Skip equality for typed values from defaults or aliases.** The schema
would then hold unverified input text and could present or later recover
an unequal value. Keep the validation and use a representation designed
for it.
