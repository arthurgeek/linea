# 333. Device tensors admit 64-bit integers

Status: Accepted — 2026-12-05

Extends [0329](0329-device-tensors-preserve-their-element-type.md).

## Context

Int64 and UInt64 values may carry information in either half of their
representation. The four-byte device integer bindings cannot carry those
values through upload, dispatch and download.

## Decision

Int64 and UInt64 each occupy eight initialized bytes in device tensors.
Transfers preserve all of those bytes. An image that reads or writes a
64-bit integer tensor requires shader Int64. Each input and output binding
receives the stride of its own element type. When a binding carries Float64
in an integer word, the entry point recovers the Float64 value by bitcast.
A binding carrying an integer word passes that word directly.

Callable admission continues to prove that checked operations fit their
source types. A checked conversion also proves that its value fits the
destination. Address calculations keep their independent device index proofs.

## Consequences

Typed maps, zip and mapped reductions can read and produce either 64-bit
integer type alongside other admitted elements. The result still inhabits
the allocation domain specified in 0329. The runtime can decline an image
on a device without the required shader capability.

## Alternatives considered

Two 32-bit device words could carry an integer on devices without shader
Int64. That representation would require software implementations and
additional proofs for the checked arithmetic and conversions of each admitted
operation. The existing native integer capability carries the value and its
operations together.
