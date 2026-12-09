# 336. Array aliases preserve storage and infer lengths at bindings

Status: Accepted. Extends 0194 and 0334.

## Context

A fixed-array layout is selected at its use. Repeating the same qualification
at every use makes an ordinary type alias insufficient for naming that
storage choice. Bindings can already infer the length of a directly written
array type from a literal.

## Decision

An alias headed by a fixed array can carry its written storage qualification
through other aliases and through substitution of named generic arguments.
Applying the alias checks storage admission at the use, so it is subject to
the same restrictions as the equivalent array spelling. Logical type identity
still comes from the element type and length.

An array alias may leave its outer count as `_`. Each binding settles that
count from its own array literal initializer, using the same rule for ordinary
and columnar storage. A use that needs a concrete length without an initializer
to count is refused.

## Consequences

Code can name the storage choice once and still use ordinary fixed-array
functions. No storage is allocated from an unresolved count. Physical layout
verification and ownership checks apply at each concrete use.

## Alternatives considered

Making the alias a distinct nominal type would require conversions between
an array and the existing APIs for its logical type. Choosing one inferred
length for the whole alias would couple independent bindings and make the
result depend on which use is checked first.
