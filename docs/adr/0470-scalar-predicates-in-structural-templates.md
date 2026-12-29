# 470. Scalar predicates in structural templates

Accepted. Extends 0468 and 0469.

## Context

A library may need the same decision in several generated consumers. For
example, an HTTP parameter can select either an entity codec or a scalar
codec. Each branch may demand a different implementation from the parameter
type. A runtime branch would require both. Repeating the decision in every
template lets the consumers disagree.

## Decision

A structural condition can call an ordinary scalar predicate on the
descriptors it already reads. The same rule applies to branch selection and
to a requirement with a source location. The resolver identifies the
function by its declaration and reads the signature in its declaring module.
The predicate takes plain read parameters of type Bool or UInt64, returns Bool,
and has a single expression body using the existing structural operators.
The call passes positional descriptor expressions and literals. A leading
negation selects the opposite answer.

Expansion evaluates arguments once in source order, then evaluates the
expression with the resulting values. Parameter names are indexed in the
function's scope. Evaluation has no calls, loops, writes or external effects.
For a call with A arguments, P parameters and B expression nodes in the
predicate, the extra binding and evaluation work is O(A + P + B) with
O(P) temporary storage. Expression evaluation retains the compiler's
existing nesting bound. Descriptor evaluation itself keeps its own costs.

All ordinary calls and the declaration itself remain subject to normal
type checking. A function outside this subset remains an ordinary call in
an if condition. A requirement still needs a decidable condition. Each
requirement preserves its own diagnostic and anchor.

## Alternatives

A new reflection operation for each classification ties library policy to
the compiler. General execution before resolution has finished would need
a separate decision about effects, recursion, resource bounds and open
types. Scalar predicates let libraries share decisions using ordinary
function signatures and the scalar operations that expansion already knows.
