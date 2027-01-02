# 371. Device maps return two resident results

Status: Accepted, 2026-12-19. Extends [ADR 0367](0367-device-helpers-admit-homogeneous-records.md).

## Context

Related scalar results can share costly arithmetic. The exact GELU
value and slope share the Gaussian tail and exponential. Representing
both results in one wide word and unpacking that word into separate
tensors adds two full-size traversals and requires integer capabilities
that the narrow computation does not need.

## Decision

A retained pending input may select a device callable that takes an
admitted 32-bit scalar and returns a two-element array of homogeneous
admitted 32-bit numeric scalars. The ordinary private aggregate ABI
computes the two elements once. Its launch wrapper writes the words to
two independent resident buffers at the corresponding logical index.
The ordinary checked device admission and scalar arithmetic profiles
apply to the callable.

The operation returns two saved dependencies with the input's shape and
allocation domain. Each output has its own write generation and storage
reference. Both reference a single completion, and either may be retained
or consumed independently. A dependent operation validates the named
buffer against either generation. Caller-visible outputs may not overlap
one another or the input. A failed submission preserves the caller's
producer reference and publishes neither output. The runtime keeps both
output allocations pinned through retirement and rejects a stale
generation after storage has been rewritten.

The initial portable entry supports narrow numeric results (Float32,
Int32 and UInt32) and admitted narrow scalar inputs. Unsupported callbacks
or storage types are rejected through the existing device error contract.
This operation introduces no alternate arithmetic policy and no implicit
host transfer.

## Consequences

A numerical primitive can share intermediate computation without changing
scalar semantics or encoding two Float32 words in one UInt64 tensor. A
recorded plan may retain an auxiliary result for a later pullback when its
lifetime and measured memory cost justify doing so. Both results need
their own liveness and failure tracking even though their producer is
shared.
