# 469. Reflect trait methods through static companions

Accepted. Extends 0424 and 0468.

## Context

A library can already derive from fields and enum cases. An interface with
several callable operations otherwise needs a second record that repeats
signatures, ownership contracts and member names. The trait itself cannot
be the receiver of an ordinary implementation because it is a constraint.

## Decision

An inferred derive on a non-generic trait selects a template with
`reflect.target: trait`. Deriving `Inspect` on `Catalog` produces the
ordinary empty type `CatalogInspect[Implementation: Catalog]` with a
phantom implementation parameter. The companion takes the visibility of
the source trait. The compiler checks name collisions, constraints and
generated code through the usual declaration and implementation checks.

A template that needs only signatures may declare
`reflect.implementation: none`. Its companion has no implementation
parameter and cannot select an implementation member. A client can
therefore use the interface in a package that contains no server.
Whole-product projections of such companions request the corresponding
unparameterized derive once, even when two consumers share it. The
requesting derive supplies the source location. A consumer may have its
own type arguments. Its dependencies receive independent argument lists. Binding the product
before the method traversal lets every projection borrow the same value.

A library can also project a signature into a named field with
`reflect.project: Descriptor`. This maps the parameter types and result
to a library-defined struct. A normal construction recipe initializes the
fields, so a typed client can expose operations under their original names.
The optional `reflect.parameters: packed` form projects the input as
one type, using unit, a single parameter type or a tuple. For wider
signatures the compiler groups consecutive parameters recursively so
each tuple fits the ordinary component limit. A projection, its packed
value and each selection use the same grouping. This lets
the same descriptor represent operations of different arities.

A library acquiring values through fallible expressions may request
`method.pack(|parameter| expression, release: true)`. Ordinary local
bindings commit each transfer before the next expression runs. The
compiler schedules release of earlier values with `defer let` and
moves the completed values into the packed result together. This lets
a later failure unwind all previously acquired resources using the
existing ownership rules.

The library can exclude one leading parameter by its passing convention
with `reflect.parameters: excluding_leading(inout)`, or select `read` or
`sink` instead. A nonmatching first parameter stays in the projection.
The same selection controls the count, indexing and traversal, including
templates that walk a signature without a projection. The implementation
still takes the full signature. The spelling `reflect.parameters: inputs`
selects a leading `inout` for exclusion.

A type-only product traversal visits signatures. A nested walk over
`method.parameters` visits every declared parameter in order, including
the written type and passing convention. A template can select
the implementation member, read its result type and consume method
metadata. Method annotations use the existing typed annotation rules.
The new `method` target accepts only signatures and `component` accepts
fields and methods. A product traversal on a newtype similarly exposes its
single base type without constructing a value.

## Alternatives

A blanket implementation for every implementer would overlap when a type
implements more than one interface. A dynamic service table would require
runtime storage and lose the concrete callable's ownership contract. The
companion preserves the interface identity in the statically checked key
and lets the library decide which adapters to build.
