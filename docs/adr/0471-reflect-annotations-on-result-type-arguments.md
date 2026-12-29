# 471. Reflect annotations on result type arguments

Accepted. Extends 0469.

## Context

A library can use a generic wrapper to attach metadata to a result.
Several wrappers can be nested. A service contract can then carry the
same declared field twice even though each field declaration is valid
in isolation. A method's name, parameters and outer result type do not
give the template access to these declarations.

## Decision

A method traversal can select an argument of a nominal family on the
leading chain of its written result type. The traversal follows the first
type argument of each nominal application from outside in. It reads
aliases with the same substitution rules as coherence. For each matching
family it exposes the declaration of the selected argument if that
argument has a nominal head. The descriptor supplies the ordinary
annotation selectors and the ordinal. The template uses the existing
structural conditions and requirements on those values.

The resolver keeps a flat list of selected declaration IDs and one
offset per method for each traversal in the template. The list belongs
to the active expansion. Its size is proportional to the number of
selected occurrences, including repeated uses of the same declaration.
The traversal follows a single chain and bounds its depth by the existing
answer limit. It does not walk every use of every argument in an expanded
alias tree. Only a template using this traversal pays for the index.

## Alternatives

Treating the result as a string would lose declaration identity and
substitutions. Walking every type argument would include unrelated payload
types and could expand a tree of repeated aliases. Evaluating arbitrary
implementation methods during expansion would require a separate rule for
effects and resource limits. The library can still check calculated values
when constructing an operation.
