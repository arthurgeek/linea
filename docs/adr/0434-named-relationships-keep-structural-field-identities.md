# 434. Named relationships keep structural field identities

Status: Accepted — 2026-12-20

Refines [0431](0431-typed-repeated-fields-preserve-command-schema.md).

Extended by [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

An argument record may name a field `port` while exposing `PORT` in help and
argument diagnostics. Relationships declared by argument metadata should name
the record field. A display spelling may also happen to match a different
record field's name. Using the parser's effective name directly for both
purposes couples unrelated declarations and can resolve the wrong field.

## Decision

A single positional descriptor records its structural field name and public
spelling during schema construction only when they differ. Named relationships
resolve structural names once, after every member has registered. Public
spelling remains the existing parser and match key, so help, errors, completion
and decoding preserve their spelling and behavior. A relationship naming only
a renamed field's public spelling is refused. A member whose own name matches
that spelling still has its own structural identity. Pair descriptors retain
the two explicitly declared component identities.

A resolved constraint stores two field slots (kind and append-only definition
index), rather than keeping a borrowed spelling from temporary metadata. The
same slot resolution applies to imperative typed field handles. The parser,
help and completion obtain field keys and labels from the declaring command
when a constraint is used. Foreign command handles and self-relationships are
still refused. Temporary relationship declarations and renamed metadata are
retired once schema construction completes.

## Consequences

Renaming a positional's public spelling does not change the structural name
used by other fields' metadata. The parser remains the single implementation.
A renamed schema incurs fallible temporary metadata storage, while constraint
validation and completion retain only scalar slot identities. The original
borrowed spelling lifetime is not extended by a constraint. No new allocation
is required solely to keep a resolved relationship.

## Alternatives considered

Retaining a copied Str from an independent temporary alias collection violates
its ownership boundary, even when generated names happen to originate as
static literals. Making all parser keys structural would change the public
Matches and diagnostic conventions, and duplicate presentation names through
native and typed parsing. Stable internal definition slots preserve existing
behavior while separating structural lookup from presentation.
