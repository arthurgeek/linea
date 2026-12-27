# 468. Structural validation follows expansion

Accepted.

## Context

The spelling of a constant can differ from its value. A template can read
an annotation on some fields and skip it on others. A nested product can
also supply names that collide with names in its parent. A scan of template
syntax cannot establish which inputs were used or which names were emitted.

## Decision

A library may declare a site schema through an ordinary function signature
marked with `@annotation(field)`, `@annotation(product)` or
`@annotation(both)`. Resolve the declaration through the same import path
as an annotation constant. The signature supplies the parameter names,
types and defaults. Validate placement, required arguments and the types
of supplied expressions. The annotation does not execute the function.

Record metadata use as expansion visits a selected branch. Track annotation
sites, selected arguments and defaults independently. The union of the
observations of all derives accounts for a product's metadata.

Use the existing constant evaluator for value-based name checks. A name
selector continues to refer to a member by its structural spelling. A
value that cannot be established during expansion cannot prove uniqueness.

Let templates contribute named keys and nondecreasing ranks. A template
can include the contributions of a field's derived product. Check these
in source order after expansion, when a child may have been declared
either before or after its parent. Keep the original declaration locations.
A library supplies the namespaces, projections, restrictions and messages.

A product template may exclude matching components from its structural
bounds. The compiler still checks the generated expressions and their
ownership contracts. No annotation grants authority or waives a type check.

## Consequences

The CLI library controls the static naming and relationship checks.
Handwritten schemas retain their runtime validation. JSON fields skipped
during encoding need no codec. A decoder can construct an owned default
only when its member is absent. HTTP route groups can compare patterns
independently of the spelling of captured names.

## Alternatives considered

Counting expressions from every template branch would accept unused metadata.
Reimplementing each library's schema in the resolver would require compiler
changes for each consumer. Running the generated adapter during expansion
would also run application code and make validation depend on runtime state.
