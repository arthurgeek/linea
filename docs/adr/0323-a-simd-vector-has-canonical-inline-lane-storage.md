# 323. A SIMD vector has canonical inline lane storage

Status: Accepted — 2026-11-27.

## Context

An ordinary array supplies inline lane storage, but its numerical arithmetic
makes no hardware-vector promise. Explicit SIMD values need a separate nominal
identity while preserving the array's layout and ownership rules. A same-named
user record or an accidentally compatible concrete field is not that identity.

## Decision

The standard library declares `simd.Vector[T, lanes]`, constructs it by copying
an observed array with `simd.vector`, and indexes it through ordinary `Index`.
Its one field is `[T; lanes]`. The element's copyability, settlement obligations
and carried observations remain those of ordinary owned array storage.

Typing records the canonical library declaration and exposes one SIMD metadata
query. It validates the template's one-array field, the element and length
parameter positions and their owning declaration, before reading concrete
arguments. Supported concrete SIMD shapes have positive lengths and Float32,
Float64 or one of the eight fixed-width integer elements. Symbolic arguments,
zero lengths, unsupported element types and malformed representations acquire
no concrete SIMD certificate. They do not become a second scalar category.

One generic shape query supplies the element and length type identities;
concrete metadata delegates to it. Source arithmetic checks a symbolic shape
through ordinary numeric bounds. Instance discovery rejects unsupported concrete
shapes before MIR, including zero-width specializations of otherwise valid
symbolic bodies. `linea check` runs that same instantiation check.

Supported numerical vectors have checked lane-wise arithmetic and integer
remainder and unary negation. Binary arithmetic also accepts a scalar of the
element type in either operand position, broadcast to each lane. Vector operand
types and lane counts match exactly. A single checked MIR operation records the canonical
shape, operator, destination and operand roles. Verification independently
checks those facts, full storage extents and destination independence; storage
analysis reads the inputs and initializes an independent scalar-only result.
The CPU backend emits vector arithmetic, exact-width loads/stores and bounded
chunk loops. Integer intermediates widen, guards precede division, and scalar
floating semantics are preserved. Wider or odd public shapes change neither
the aggregate ABI nor their memory extent.

Retained typing preserves and relocates the declaration identity. A builder
view, a finished pool and a reopened builder ask the same representation query.
Constructor and indexing behavior remain ordinary library code; certifying
storage introduces no operator overloading or machine instruction by itself.

## Consequences

A SIMD value has ordinary aggregate storage and ABI independent of a target's
hardware register width. A same-named external type cannot acquire the canonical
metadata. Generic storage can still be used for other copyable elements or zero
lanes without promising supported numerical SIMD operations.

## Alternatives considered

- Recognize the name Vector or a concrete array field: admits impostors and
  malformed templates whose substituted storage happens to match.
- Change every numeric array into a SIMD type: conflates the existing array
  semantics with an explicit target capability.
- Give vectors a separate pointer-backed representation: changes allocation,
  lifetime and ABI without a storage problem requiring it.
