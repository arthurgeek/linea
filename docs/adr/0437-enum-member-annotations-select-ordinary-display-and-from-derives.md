# 437. Enum member annotations select ordinary Display and From derives

Status: Accepted — 2026-12-20.

The marker declarations and their consuming operations now use the generic
annotation mechanism described in ADR 0468.

Extends [0113](0113-structural-derivation-is-library-defined-source.md),
[0145](0145-closed-attributes-attach-ordinary-derive-requests.md),
[0209](0209-a-from-derive-converts-the-variant-the-source-names.md),
[0274](0274-a-from-derive-selects-its-variant-by-type-identity.md) and
[0430](0430-structural-reflection-exposes-documentation-text.md).

## Context

An error enum explicitly declares the failures its callers can observe.
The ordinary `Display` derive describes the enum's structure, and an explicit
`From[S]` derive repeats the source type written in a one-field variant.
Applications often need a more descriptive message and an explicitly selected
wrapping conversion without writing two complete trait implementations.

## Decision

A variant may carry one `@display("…")` annotation when the enum derives the
standard library's `Display` trait. A placeholder names the zero-based ordinal
of one of that variant's positional fields, optionally with an ordinary
interpolation format spec. A payload-free variant may use a literal message.
A placeholder cannot evaluate arbitrary expressions. The existing parser reads
literal escapes and interpolation formats; resolution checks the payload
ordinal against the annotated variant. Non-displayable components continue to
be refused by the existing structural requirement. Additional format
requirements are checked in the generated member as for any interpolation.

Structural reflection exposes `reflect.case.has_annotation(display)` on an active case and
`reflect.case.interpolate(subject, display)` for the active reflected subject. The latter
expands to ordinary literal or interpolation syntax whose payload selectors
are the hygienic pattern bindings that reflection already creates. The
standard-library Display template renders this value through the caller's
writer. Its failure is propagated without an extra write. Unannotated variants
keep existing structural display, and Debug keeps its separate structural
meaning. A documentation comment preceding an annotated variant remains
associated with the variant.

A variant's sole payload may carry `@from`. This marker requests the same
attached `From[S]` implementation that would have been requested by explicitly
writing `@derive(From[S])`, where `S` is the written payload type. Resolution
selects the canonical standard-library trait. A multi-field variant cannot
carry this marker, and an ambiguous source type still fails the existing
identity-based selection, even when only one variant is marked. Explicit
requests and handwritten implementations remain available and participate in
ordinary coherence. Unmarked payloads introduce no conversion.

Source materialization omits a member annotation when its corresponding
implementation has been materialized, preserving the handwritten equivalent.
The entry point and every function still expose their written error contract.

## Alternatives considered

**Implicit conversion for every payload.** A new variant would silently change
the errors `?` can propagate. The explicit marker carries the same intent as
the existing derive entry.

**A new formatting interpreter for messages.** The existing interpolation
parser and Display writer already define escaping, layout, borrowing and
failure. Expansion substitutes only checked payload selectors, then the
ordinary compiler checks the resulting source.

**A separate compiler-generated error type.** The enum, its explicit error
contract and the existing traits already provide the required semantics.
The member annotations specify two existing operations on that enum.
