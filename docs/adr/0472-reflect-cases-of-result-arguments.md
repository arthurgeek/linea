# 472. Reflect cases of result arguments

Accepted. Extends 0467 and 0471.

## Context

A library can attach a policy to each variant of an enum used in a
method result. It also needs to check that policy against the method's
own annotations. The result traversal in 0471 reads the selected
declaration, and the sum traversal reads only the template target.

## Decision

A method's `result_chain(Family, index).cases` walks the variants of the
selected enum arguments in declaration order. Other declarations
contribute no variants. A repeated occurrence contributes its cases
again. The descriptor carries the same annotation selectors and ordinal
as a result declaration. The ordinal counts visits within the method.
A requirement can locate its diagnostic at a case annotation argument.

A result descriptor can use the existing literal comparison on its own
annotation values. A folded integer matches an unsigned integer literal
by value, including when the annotation names a constant. A value that
cannot be folded gives no match. The checker still checks the declared
argument type.

## Consequences

Resolution stores the source token and annotation range for each visit,
with one offset per method. The traversal follows the same bounded path
through aliases as 0471. Its additional work and storage are linear in
the number of selected cases, counting repeated occurrences. The
renderer reads the selected range directly. A library can check the
compatibility of a method and its variants without executing code or
keeping a runtime reflection table.

## Alternatives

A second walk over every declaration would lose the connection with the
method and would make a template pay for unrelated types. An operation
specific to a particular library would move that library's policy into
the compiler. General evaluation of library functions still needs a
separate contract for effects and resource limits.
