# 430. Structural reflection exposes declaration documentation

Status: Accepted — 2026-12-20

Extends [0419](0419-type-only-product-components-expand-without-a-subject.md),
[0425](0425-type-only-sum-cases-expand-without-a-subject.md) and
[0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md).

Extended by [0431](0431-typed-repeated-fields-preserve-command-schema.md).

Extended by [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

A derived command can register its typed fields and enum cases without
repeating their names. Field descriptions still need separate metadata
provider types even where the declaration already has documentation.
Metadata is also useful to independently derived schemas, inspection and
serialization tools.

## Decision

A structural component descriptor exposes `documentation` as a `Str`.
Named components obtain the consecutive documentation comment tokens
immediately preceding their name. Positional components and undocumented
names produce the empty string. A static enum case descriptor exposes
the corresponding case declaration's documentation.

Documentation consists of the text of each `///` token after its marker
and one optional separating space, joined by a newline. A non-documentation
token interrupts the association. Whitespace separating tokens does not
change it, so formatting preserves this metadata. The existing source
tokens provide the association without adding an AST representation or
runtime reflection. The renderer escapes the text when emitting a literal,
including within metadata-only interpolation.

Derived CLI registration uses documentation as the fallback description for
a canonical field or child command. Explicit nonempty metadata supplied by
an argument or command provider takes priority. Composite descriptors whose
fields do not share the original record name retain their own descriptions.
The same existing validated schema supplies parsing, help and completion.

## Consequences

A library can expose programmer-authored descriptions using ordinary
template expansion and the existing type and ownership checks. Derived
CLI applications can remove help-only provider types and declare their
descriptions beside the fields and cases they describe. Providers remain
useful for independent options, constraints and explicit overrides.

## Alternatives considered

CLI-specific field attributes would introduce another schema representation
and require compiler knowledge of a standard-library subsystem. A separate
documentation store would duplicate the source token representation and
need identity and lifetime rules. Reusing lexical comments in ordinary
reflection descriptors retains the existing expansion boundary.
