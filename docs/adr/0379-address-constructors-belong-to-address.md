# 379. Address constructors belong to Address

Status: Accepted, 2026-12-19. Extends [ADR 0154](0154-sockets-and-http-follow-go.md).

## Context

IPv4 literals and parsed addresses are constructed by associated functions on
`net.Address`. The loopback and unspecified addresses are constructed by
module-level functions despite producing the same value type.

## Decision

The four address constructors are `Address.v4`, `Address.parse`,
`Address.loopback`, and `Address.any`. The old module-level `loopback` and
`any` functions are removed. All callers use the associated functions.
`net.resolve` remains a module operation because it consults the system
resolver. Listening and connecting remain resource-oriented network operations.
The constructors retain their existing value semantics and port types.

## Consequences

Callers now select the constructor through `net.Address`. Existing source
using the two free constructors must migrate. Address values, resolver I/O
and listener or connection ownership have the same contracts.

## Alternatives considered

Keeping aliases would leave two public conventions for the same operation.
Moving name resolution into the address type would obscure its possible
external I/O. The associated constructors make pure address construction
consistent without changing network resource ownership.
