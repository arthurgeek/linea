# 330. Tuple components use numeric selectors

Status: Accepted — 2026-12-04

Supersedes the field spelling and named tuple construction in
[0199](0199-tuple-syntax-denotes-a-positional-aggregate-with-a-prelude-identity.md).

## Context

Tuple elements already have an order in literals, patterns, and written types.
The selector should identify the same position.

## Decision

Select the first component with `pair.0`, the second with `pair.1`, and so on.
Selectors compose, as in `rows.0.1`, and can appear in borrow and carry
contracts. Construction uses positional literals, and destructuring uses
positional patterns.

The prelude declarations still supply the tuple identities. Their fields
record the ordinal names, which let checking, ownership, and lowering use
the existing field machinery. Numeric field names are reserved for those
declarations. Derives construct and destructure tuples by position.

## Consequences

The completion list shows the ordinals the tuple holds. Component selection
and assignment obey the ordinary field rules for ownership and observations.
Tuple layout and component order stay the same.

## Alternatives considered

**Keep named fields available on tuples.** A second selector spelling makes
positions look like named parts and keeps tuple construction tied to
implementation names.

**Add a new kind to the type pool.** The existing prelude identities and
field representation already provide the type and ownership facts needed.
