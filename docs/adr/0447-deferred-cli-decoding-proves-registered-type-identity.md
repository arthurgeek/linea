# 447. Deferred CLI decoding proves registered type identity

Status: Accepted — 2026-12-21.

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

For an admitted leaf process invocation, typed fields registered for deferred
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
The public dynamic Command parser remains eager, including completion. Schemas
with unmarked typed fields, nested commands and nonterminating argument parsing
continue eager checking. An invalid structural relationship retains eager typed
validation to preserve failure precedence. The remaining derived paths need
an equivalent validation receipt before they may defer.

A strict process parse records the depth of a refusal. A subsequent diagnostic
reconstructs the structural match using the existing parser without invoking
custom typed validation again, using that receipt to select help and existing
suggestions. Deferred leaf decode errors already have the matched command.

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
