# 424. Structural templates may select disjoint declaration shapes

Status: Accepted — 2026-12-20.
Partially supersedes the one-template clauses of
[0113](0113-structural-derivation-is-library-defined-source.md) and
[0142](0142-construction-derives-expand-to-ordinary-source.md).
Extends [0422](0422-checked-newtype-construction-supports-derived-parsing.md).

## Context

JSON records encode fields as object members and decode those members through
their individual codecs. A newtype's natural representation is its one base
value. Its decoding must invoke the ordinary checked constructor to validate a
refinement. The existing reflection recipes can express each of these algorithms,
but a trait's one-template rule prevents the standard library from supplying both
recipes. Other structural protocols need independent product and enum recipes too.

## Decision

A trait's own module may declare one unrestricted structural template or one
structural template per explicit target declaration shape: struct, enum or type.
An unrestricted recipe overlaps every shape. Two recipes selecting the same
shape overlap regardless of their component requirements or parameter spellings.
These overlaps are errors. Template parameters still map to the complete trait
parameter list in order, and the existing module ownership and requirement
rules apply.

Resolution registers a recipe by trait declaration identity and its optional
shape. Derivation selects the target's declaration shape or its trait's
unrestricted recipe. An unsupported target receives a derive diagnostic; a
single mismatched explicit recipe retains the existing diagnostic naming its
required shape. No ranking or predicate-based selection occurs. Predicate
checking, source expansion, ordinary implementation coherence and ownership
checking follow the chosen recipe as before.

Registration and selection inspect at most the four fixed shape keys for a trait.
Resumed checking relocates the trait declaration identity and retains the shape.
Library recipes are registered before application recipes so a foreign recipe
cannot displace a library one.

JSON Encode and Decode add newtype recipes. Encoding delegates to the base's
Encode implementation. Decoding delegates to Decode and constructs the ordinary
nominal value or checks its refinement through the existing checked constructor.
Base decoding failures, including malformed input and absent member behavior,
retain their existing contracts. A base value which fails the refinement returns
an OutOfRange decoding failure. Owners and allocator contracts are checked through
the same generated ordinary source as a record codec.

## Alternatives

A different trait for scalar codecs would make generic JSON consumers choose an
implementation mechanism even though the wire operation and error contract are
the same. Selecting overlapping templates by component requirements would require
a new coherence or ranking relation. Dispatch by declaration shape is finite,
disjoint and decided before any component predicates are discharged.

## Adoption

The refined RetryLimit fixture derives its codec instead of defining a second
copy of the integer decoder's failure and refinement handling. The record codecs
and their policy tests continue to use the struct recipe. Enum codecs that define
application-specific wire spellings retain those explicit implementations.
A generic newtype with a decodable owned base retains the base codec's allocation
and missing-member behavior. Newtype codecs follow the admitted base codecs;
unsupported primitive representations still require their own independently
qualified codec.
