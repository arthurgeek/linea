# 468. Structural validation follows expansion

Accepted. Extends 0424, 0463, 0466 and 0467. Supersedes the handwritten
enum mapping requirement in 0141.

## Context

The spelling of a constant can differ from its value. A template can read
an annotation on some fields and skip it on others. A nested product can
also supply names that collide with names in its parent. A scan of template
syntax cannot establish which inputs were used or which names were emitted.

## Decision

A library may declare a site schema through an ordinary function signature
marked with `@annotation(field)`, `@annotation(product)` or
`@annotation(both)` for products and fields, or `@annotation(sum)` for an enum. Resolve the declaration through the same import path
as an annotation constant. The signature supplies the parameter names,
types and defaults. Validate placement, required arguments and the types
of supplied expressions. The annotation does not execute the function.

An `Option[T]` schema parameter permits omission. A supplied value is
checked against its payload type, including the inferred length of an
array literal. One annotation site shares its type and length arguments
across every supplied expression. Check inferred bounds at that site
independently of whether a template reads the value or only its presence.
When the payload depends on a field type, the generated
operation supplies that type context. A structural name selector can
resolve a sibling field without evaluating the name as an expression.

Expose declaration metadata on `reflect.sum` for enum templates. Validate a
static case value only where the selected branch constructs it. This lets
a template use a payloadless representation and a payload-bearing one
without weakening the check on active case values.

JSON enum codecs require an explicit representation. A payloadless enum
can use case names as strings. A tagged array stores the case name first
and its payload in declaration order. Decode each element with the target
allocator and settle partial results before reporting an error.

A single-operation template can name an alternative for discardable
components through `reflect.discardable`. The template selects the function.
The checker proves discardability under the derive's environment, prefers
declared evidence and checks the selected alternative as an ordinary call.
The Release template supplies its own discard operation through this rule.

Variant markers select their declarations through ordinary annotation
resolution. A template can consume a variant format against its active
payload. A payload marker names the trait to derive in the declaring
module, with the sole payload type as its argument. The formatting and
conversion libraries provide the corresponding schemas for the prelude.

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

A template can look up a structural field with alternative marker and key
selectors. A reverse lookup only inspects that field. It leaves consumption
to the field's own expansion. Text requirements can select one delimited
span and restrict its boundaries or reject particular substrings. A
template can also require unique delimited names in separated text, with
a suffix allowed only at the end of the last name. One pass checks the
items and indexes the names. The library supplies the delimiters, separator,
suffix and diagnostics.

A structural template can also select links between fields and ask
whether two fields share a source. Links can be directed or symmetric.
The query indexes incoming links once per reflected expression. Each
search visits a field at most once per side and includes its start.
The template decides which combinations are valid.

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
