# 394. Device zips carry bounded uniform scalars

Status: Accepted, 2026-12-20. Extends
[0310](0310-device-admission-is-sealed-from-public-callables.md) and
[0381](0381-pending-operations-and-selections-own-execution.md).

## Context

Composed resident elementwise calculations often use two tensors and
several runtime scalars. The existing unary and single-scalar zip APIs
require extra temporary tensors and commands to express those calculations.
The runtime already reserves a bounded sixteen-byte narrow push range.

## Decision

Float32 pending zips admit ordinary functions with two operands and two
or three Float32 uniform arguments. The compiler certifies the exact
callback type and emits a distinct immutable image kind for each arity.
The Vulkan and native Metal entry points share the same push layout:
logical element count followed by the scalar words in declaration order.
For two scalars the unused final word is zero. The existing unary and
one-scalar zip layouts remain supported. The runtime validates the image
kind, scalar count and packed word bounds before taking a submission.
No upload buffer or repeated scalar tensor is needed.

`Pending.zip_uniform_pair` and `Pending.zip_uniform_triple` advance the
left chain. Their `_retained` forms read a saved right dependency. The
corresponding `PendingInput` methods read two saved dependencies without
advancing either producer. All variants allocate their output in the left
allocation domain and preserve the existing shape, device, dependency and
failure checks. Each numerical operation in the body keeps its existing
Float32 contract, including rounding, exceptional values and signed zero.

## Evidence

The pre-implementation physical fixture was refused because the new
operations were absent. On both native Metal and Vulkan, the complete
4097-element outputs match the separately dispatched arithmetic bit for
bit, including extreme normal values, subnormals, infinities, NaNs, signed
zeros and varying scalar words. Both-saved and advancing dependencies are
exercised, including a reusable producer. Physical traces identify each
scalar word in its expected position. The same runtime fault suite
exercises the new ABI, mismatched arities, retained aliases, safe
retirement after device loss and subsequent advancement. Compiler selector
signature and MIR metadata tests pass. The reusable operation is available
for optimizer fusion and other numerical algorithms.
