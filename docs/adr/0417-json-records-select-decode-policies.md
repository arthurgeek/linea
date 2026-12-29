# 417. JSON records select decode policies

Status: Accepted — 2026-12-20. Extends [0141](0141-json-documents-own-bounded-trees-and-number-tokens.md).

## Context

A derived JSON record checks every member name and delegates absence to each
field type. An external API often includes members a consumer has no reason
to retain. Some fields describe the presence of a member rather than its
payload, and a type can already specify a checked default through `Default`.
An application should be able to select these policies while reusing the
same owned document and record decoder.

## Decision

`json.ObjectPolicy` is an ordinary trait whose default implementation selects
`UnknownFields.Reject`. An explicit implementation on a record can select
`Ignore`. Derived `Decode` resolves the target's policy before opening its
`ObjectDecoder`. Handwritten object decoders can select the same policy by
the named `unknown` argument of `open` and `open_in`. The decoder that ignores
additional members does not allocate its used-name tracker. The default
continues to reject an unread name with `UnknownField` and its field path.
A policy applies to one object, so nested records choose independently.
The JSON parser still validates every member and rejects duplicate decoded
names, malformed documents and the same traversal and input limits.

`json.Presence` is a decode-only marker. A present member, including an
explicit null or false, decodes as `Present`; absence decodes as `Absent`.
It retains no payload and no document observation. A caller chooses a
separate representation for encoding a marker.

`json.Defaulted[T]` delegates present values to `T.decode` and absent values
to `T.default()`. A present null follows the inner type's normal policy.
It is encoded in the inner type's representation when `T` implements
`Encode`. A caller may consume the wrapper with `into_value`. The default
contract and typed decoder retain their existing allocation and error
semantics. The wrapper does not swallow invalid values or allocation refusal.

A derived record also recognizes a field's declared default expression. The
same metadata can be consumed by CLI argument derivation. An absent JSON
member selects the checked field default; a present member, including null,
is decoded normally and the unused owned default is settled. `ObjectDecoder.field_or`
provides this policy for handwritten decoders. Required fields without a
written default retain the type's missing-value policy. Explicit source
precedence belongs to the application, with CLI supply information available
before the raw matches are released.

The library continues to derive field names from their declarations.
Aliases and richer schemas can be expressed with ordinary `ObjectDecoder`
calls; a checked nominal type decodes its base and uses its ordinary fallible
constructor. These extensions require no change to closed attributes,
reflection metadata, constructor checking or ownership analysis.

## Alternatives considered

A decoder that ignores all unknown members by default would silently widen
an existing strict contract. Field-specific parser branches would duplicate
the typed decoder and weaken its error paths. Variable record policies
selected through ordinary traits and wrappers allow applications to compose
these behaviors with the same parser, allocator and field decoding rules.
