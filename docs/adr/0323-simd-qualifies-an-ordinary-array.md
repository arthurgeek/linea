# 323. SIMD qualifies an ordinary array

Status: Accepted — 2026-11-27. Extended by
[0327](0327-callers-request-a-general-simd-execution-domain.md).

## Context

An array library can already express elementwise numerical work in an ordinary
function over `[T; N]`. Requiring a separate SIMD type means that unchanged
function cannot accept the explicit SIMD value, even though both have the same
inline storage and scalar semantics. A caller must bridge representations or the
library author must rewrite the interface into a generic trait abstraction.

## Decision

The public spelling `@simd [T; N]` retains a code-generation request at an array type use; masks use
`@simd [Bool; N]`. Indexing, layout, scalar alignment, ownership, observation,
copying and settlement remain ordinary array behavior. Qualification is explicit
at a type use and may propagate through statically known values and calls.

There is exactly one logical array TypeId for an element type and length. The
request is not part of Type.array, ArrayKey, type spelling or semantic identity.
An unchanged ordinary array-taking function therefore accepts requested and
ordinary values through the existing exact type rules. Its concrete compilation retains independent modes for each
parameter and component, including results and control-flow joins. All returns
and the tail participate. Runtime mode tags, adapter allocations and implicit
copies of lent storage are not part of the contract. Unknown opaque boundaries
lose unknown specialization through the declared ABI; unavailable foreign bodies
are not promised new specialized code.

The existing array checker, constant folding, indexing, ownership and trait
checks are shared without qualifier-specific exceptions or new bounds rules.
Written requests on bindings, parameters, results, aliases and fields are retained
as syntax and code-generation side facts keyed by resolved owners. No physical
type normalization or qualifier-only transport compatibility table is needed. Per-instance representation
facts and ordered specialization signatures carry the additional information.
An indexed monotone dependency worklist settles recursive and control-flow
summaries before final call identities are published and lowering begins. No
TypeId-global promotion or arbitrary inference-depth refusal supplies the answer.
The physical scalar ABI and checked numerical SIMD MIR remain unchanged.

Qualification does not weaken overflow, bounds, strict floating behavior,
linear settlement or exclusive mutation. Supported numeric shapes use real
vector arithmetic and exact bounded chunks/tails. Masks and partial-memory
helpers require their own verified memory/Bool ABI proof before public admission.

## Consequences

Existing array libraries can obtain SIMD specialization from qualified callers
without maintaining a second API. The compiler must retain representation flow
through calls, results, aliases, mutation and joins; parser support or a single
straight-line example is insufficient. Component facts must preserve user-record
nominal identity and borrowing provenance. Work and memory are bounded by the
materialized instance graphs and indexed dependencies, never by repeated global
rescans or enumeration of runtime lane patterns.

[0327](0327-callers-request-a-general-simd-execution-domain.md) defines which
requested computations must lower to explicit vector operations and how the
compiler diagnoses unsupported computations. An opaque or precompiled call
continues to use its declared ABI. The standard library and examples expose
one array-based public surface.

## Alternatives considered

- A distinct SIMD type: gives an obvious identity and works naturally with
  existing whole-value generics. It requires wrappers or another compatibility
  and specialization mechanism to meet unchanged fixed-array-source acceptance.
- One generic trait-based library: works with arrays and distinct SIMD values where
  implementations exist, but asks the author to rewrite the fixed-array API. This is useful generic programming, but requires library participation rather
  than preserving an unchanged ordinary-array interface.
- A binding annotation: leaves type signatures and returned values unable to
  express the capability. The selected spelling qualifies the array type.
- Treat every numerical array as SIMD: removes explicit intent and conflates
  ordinary array behavior with a hardware capability.
- Implicit runtime tags or bridge copies: add state or alter storage/provenance
  where both representations already share the same physical scalar ABI.
