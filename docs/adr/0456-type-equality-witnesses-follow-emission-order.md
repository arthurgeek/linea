# 456. Type equality witnesses follow emission order

Status: Accepted — 2026-12-21.

Supersedes the witness representation clause of
[0447](0447-deferred-cli-decoding-proves-registered-type-identity.md).
Its deferred argument decoder, settlement and diagnostic decisions remain.

## Context

The internal typed-storage intrinsic supplies an opaque equality witness for
argument registration and decoding. The original lowering used the numeric
index of its settled type in the type pool. A check resumed from a checked
library may number the same canonical types differently from a fresh check.
The native app can produce the same result while the emitted module differs.

## Decision

During lowering, associate each distinct canonical settled type reached by
the witness intrinsic with an ordinal, in the same immutable instance and
instruction traversal order used for the rest of the emitted module.
Repeated occurrences of that type read the same ordinal. Different canonical
types receive distinct ordinals even when their layouts are identical.
Transparent type aliases have the same canonical key. No hash alone supplies
an identity.

The temporary table is owned by the lowering invocation, sized by the number
of distinct types whose witnesses it actually emits, and discarded on every
exit. It does not add a type to the sealed pool or arrange a second reachability
walk. The emitted witness remains equality-only and process-local. It carries
no address, is never persisted, and creates no runtime registry.

The narrowed corpus compares the full emitted module from a fresh check
with one from a checked library. A deferred CLI record using different nominal
types and an owned native path exercises the witness through both checks.
Existing typed witness tests continue to distinguish unrelated types and
recognize transparent aliases.

## Alternatives considered

- Emitting the numeric TypeId made output depend on prior type-pool allocation,
  failing the fresh/resumed equality invariant.
- A hash of the type's display text could collide or confuse declarations with
  identical spellings, as well as duplicating the canonical type checker's answer.
- Assigning a persistent or runtime identity would add lifetime and storage
  machinery for an equality witness whose scope is already one emitted program.
