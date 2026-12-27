# 466. Site annotations resolve declarations

Status: Accepted — 2026-12-27.

Extends [0462](0462-site-annotations-name-a-member.md) and partially
supersedes [0450](0450-reflected-construction-can-prioritize-annotated-fields.md).

## Context

Two libraries can publish a member with the same spelling. An import alias
can also give one library two spellings in a client. A template that compares
the written names cannot distinguish the first case or recognize the second.

## Decision

A site annotation identifies a module constant through the site's import or
the declaring module's own name. Look up the member with ordinary visibility.
The constant identifies the annotation by declaration. Its stored value is
irrelevant to selection. Arguments stay at their source site and the consuming
template selects and checks their values. The annotation requires no runtime
lookup or stored record.

A template names the same declaration in `has_annotation`, `annotation`,
`annotation_name`, `annotation_count` and the `first_annotation` construction
order selector. A selector may qualify the constant to disambiguate a local
name. An optional literal key selects an argument within that annotation.
Duplicate checks, argument consumption and expansion use the same resolved
identity. A cached library prefix retains the site bindings and relocates
their token and declaration IDs when resumed.

## Consequences

The public annotations of CLI, JSON and HTTP retain their spelling. Template
authors replace namespace and member strings with a reference to the declared
constant. A project-local library can define an annotation this way without
a compiler change. Declaration identity determines which template can read
the arguments. Their allowed shapes and semantics still depend on the
consumer. [0468](0468-structural-validation-follows-expansion.md) extends
declaration identity to typed annotation signatures. The CLI templates
supply the static checks through those general reflection operations.

## Alternatives considered

Comparing module paths would still require string-based lookup and would
conflate independently loaded packages. Evaluating a constant's value would
conflate distinct declarations with equal values. A separate annotation name
table would duplicate import and visibility resolution.
