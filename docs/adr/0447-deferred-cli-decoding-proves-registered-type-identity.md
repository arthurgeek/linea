# 447. Deferred CLI decoding proves registered type identity

Status: Accepted — 2026-12-21; witness representation superseded by [0456](0456-type-equality-witnesses-follow-emission-order.md).

Extends [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md)
and [0255](0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md).

## Context

A typed command validates its text before publishing raw matches. A derived
argument record then parses those matches to construct owned fields. The same
custom Parse implementation can run twice for each supplied field, allocating
and settling a temporary value during validation. Replaying the parser to
explain a refusal can run that implementation again. A separate parser would
duplicate option spelling, cardinality, relationships and contextual diagnostics.

## Decision

The command schema records an opaque process-local equality witness of each
registered type. The internal `mem.type_identity[T]` uses the standard library's
private typed storage intrinsic, lowered to the canonical settled type identity.
It admits no raw addresses, memory reads, value fabrication or representation
inspection. Transparent aliases share identity; unrelated nominal types do not
share it even when their layouts coincide. These witnesses are never persisted
or used across executables. The existing type pool provides canonical identity;
no separate cache or identity registry is introduced.

For an admitted generated argument record, typed fields registered for deferred
decoding use one parser call to construct the final value. Before that call the
decoder proves the registered field's identity, type, cardinality, constraint
kind and declaration order. It validates the parsed value and commits only after
success. Choice validation checks the canonical registered choice enumeration;
ranges use the field's own typed comparisons. Repeated values validate before
append in source supply order. A positional pair settles both fields before
committing either. Partial results are released on error. The record's final
validation proves every deferred field was settled. Counting record fields alone
cannot substitute for this proof.

Generated registration of standard descriptors marks the registered slots.
Generated decoding specializes the existing field descriptor interface. Public
handwritten generic registration and decoding keep their original contract.
The public dynamic Command parser and completion remain eager. Generated
leaf records and flattened command groups may contain both proven slots and
unmarked fields. Their parser defers only proven slots, validating arbitrary
typed fields eagerly as before. If an eager field refuses, the preceding
deferred validators are checked once in registration order before reporting
that refusal, preserving the earlier typed diagnostic's precedence. A refused
relationship still validates all typed slots eagerly. An arbitrary descriptor
may invoke its own parser during decoding, so its invocation count is outside
the typed receipt guarantee and its decoder refusal retains the historical
reporting contract. A declared native descriptor can defer its registered byte
validator through the same type and cardinality proof.
Its owned decoding then preserves the filesystem path construction contract.

A selected generated subcommand carries its registered record type identity
and a scoped child settlement receipt. An annotated subcommand is constructed
first through ADR 0450; a descriptor already first in its record needs no
reordering. Ancestor requirements and typed validation are deferred only when
all typed slots have a proven decoder and the selected child is known to be
settled first. A refused relationship retains eager validation of that
ancestor's typed fields, preserving first-error precedence. The ancestor
receipt commits only after required checks and relationship admission, and
record finalization proves the selected child and deferred slots are settled.
Schemas without that proof remain eager.

A strict parse records failure depth. Nested typed decoder errors are rebound
to the original borrowed raw matches or schema label before their temporary
scope retires. Non-terminating parsing rebinds the refused text to an equal
borrowed UTF-8 slice of the original consumed argument source and the exact
label to its declaring schema. This preserves the original error lifetime and
does not invoke Parse or allocate diagnostic message storage. Arbitrary eager
handwritten decoder errors retain their existing contextual fallback. When the
raw parse succeeded, locating that context repeats only structural argument
matching: it never invokes typed validators or decodes another field.

The detailed `ArgumentRefusal` API carries the typed reason and explicit
reporting scope (exact depth, deepest reached, or contextual replay),
allowing applications to map the reason without losing contextual help.
A diagnostic reconstructs structural matches without rerunning custom typed
validation, selects help from the receipt and retains the existing suggestion
logic. A domain error raised after successful decoding may explicitly select
the deepest reached command. Bare Command reporting keeps its historical
contract where no receipt is available.

## Alternatives

- Erasing the parsed value in an untyped allocation would introduce dynamic
  representation and lifetime obligations where the generated decoder already
  knows the concrete field type.
- Trusting a declared name and count would allow a different same-layout type
  or skipped field to satisfy a handwritten decoder's apparent completion.
- Reconstructing the diagnostic through typed parsing repeats user-defined
  operations and cannot distinguish nested fields with indistinguishable spellings.
- Making raw `Command.parse` defer validation would change its public contract.

The explicit typed witness and per-record cursor retain the existing checked
schema while allowing the generated leaf path to own values directly.
