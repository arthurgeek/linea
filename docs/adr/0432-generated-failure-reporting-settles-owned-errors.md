# 432. Generated failure reporting settles owned errors

Status: Accepted — 2026-12-20

Refines [0071](0071-a-failure-may-leave-through-the-entry-point.md).

## Context

The executable entry adapts its declared Result to a process status. The
generated failure edge and the ordinary test dispatcher rendered errors
through Display, which borrows them. For a linear error this left its
obligation unsettled. The existing benchmark dispatcher already releases a
linear failure after rendering it. A separately callable function may return
the declared Result, but the adapted executable entry returns a status byte.

## Decision

A linear failure leaving a Result-returning executable entry or ordinary
test must implement Release in addition to Display. The compiler's generated
reporter selection uses the error's checked capability, matching the
benchmark's existing contract. The owned reporter receives the failure,
renders it using the ordinary library reporter and releases it exactly once.
The canonical testing.Failure reporter retains its pass/fail/skip protocol.
Discardable Display errors keep their original reporter and exit status.

The Result-returning executable entry cannot be called from source or taken
as a function value. Its adapted return ABI differs from its source return
type. Ordinary functions, including imported functions named main, and a
bare UInt8 executable entry retain their callable ABI. Callable work may live
in a separate function that returns the ordinary Result.

## Consequences

Owned failures leave the executable or test through the same deterministic
settlement discipline as other linear values. All return paths, including
tail expressions, explicit returns and propagation through `?`, use the
shared reporting edge. The type checker diagnoses a missing Release
implementation and invalid uses of the adapted entry before lowering.
The library continues to define rendering and the process status. An entry
answering `Result[UInt8, Never]` has no inhabitable failure payload. Discovery
and lowering therefore omit its failure reporter, and its success carries the
process status as usual.

## Alternatives considered

Treating a reported linear error as discarded violates the existing
settlement contract. Changing Display to consume its receiver would break
ordinary formatting and duplicate ownership responsibilities. Requiring
Release of every error would unnecessarily constrain discardable types.
Adapting a Result as though it were a callable ordinary ABI would let a caller
read a payload the runtime entry did not return. The existing reporting and
capability model provides the appropriate checked distinction.
