# 420. Floating literal constants retain checked bits

Status: Accepted — 2026-12-20. Extends [0020](0020-a-constant-expression-is-defined.md),
[0059](0059-one-table-answers-both-questions-about-a-constant-expression.md)
[0127](0127-constants-retain-distinct-values-and-infer-their-types.md) and
[0226](0226-float32-is-a-second-binary-floating-point-width.md).
Supersedes the float exclusion of [0140](0140-aggregate-constants-retain-checked-construction-plans.md).

## Context

A learning rate or tolerance is ordinary numerical configuration. Requiring
every such default to be an option that a function unwraps duplicates default
handling and obscures the actual domain type. Integer defaults and aggregate
constants already carry checked values through the compiler, while floating
literals were excluded from the constant-expression forms.

## Decision

A checked floating literal, parentheses, scalar negation, and an explicit
contextual float conversion of a literal under parentheses and signs are
constant expressions. Immutable references and admitted aggregate construction
can carry these values under the ordinary constant-expression rules.

The literal rounds once to its final type by the existing literal-checking
rule, including its range and underflow checks. The shared constant table stores
the exact binary64 representation of the checked value; a Float32 value is
widened exactly, and its type records its width. The fold defers reading a
literal until checking settles that width, so the initial binary64 approximation
cannot be used as a rounded Float32 value. Negation toggles the sign bit.
Constant identity uses the stored bits, including the distinction between
positive and negative zero. The value is materialized through the existing
typed scalar and aggregate constant paths.

Floating arithmetic other than scalar negation and numeric conversions
involving floats other than the contextual literal conversion above retain
their runtime semantics. Admitting them would require an additional numerical
contract for compile-time operations and their exceptional results. Evaluating
them with the compiler host's ordinary floating operations would also make
constant-expression behavior dependent on the host.

## Verification

Exercise both precisions, signed zero and subnormal values in checked defaults,
aggregate storage, structural callable identity, range failures and rejection
of the excluded expression forms. Use the ordinary checked-runtime conformance
path and the learning guide gate.
