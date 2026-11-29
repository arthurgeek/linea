# 325. Function preconditions are declaration-local entry checks

Status: Accepted — 2026-11-28. Extends
[0017](0017-failure-is-a-trap-or-a-value.md) and
[0107](0107-a-trailing-where-predicate-constrains-any-open-type-expression.md).

## Context

An ordinary function may need a relation between its inputs, such as an active
count no larger than the fixed array it fills. A runtime assertion protects a
dynamic call, but does not state that relation at the declaration or reject a
call whose constants already violate it. A rule recognizing a library helper's
name would give otherwise identical functions different language semantics.

## Decision

A function declaration, including a trait function method, declares a
precondition with `where requires(predicate)`. Place projections have no
function entry and are refused; test, benchmark, lambda and callable-type
headers do not admit requirements. Multiple requirements share the existing `where` clause with type and ownership clauses.
The initial expression domain is scalar integer/count and Boolean parameters,
constants and integer properties, checked
integer arithmetic, comparisons, primitive integer conversions, fixed-array
lengths and short-circuit Boolean logic. Direct record scalar-field predicates,
arbitrary calls, mutation and effects are refused. Pure field paths may supply
a fixed-array length without admitting arbitrary aggregate expressions. A
literal receiver contains admitted scalar leaves or recursively grouped/nested
fresh array literals. An aggregate name or field inside that literal would
move or copy existing storage and is refused; the predicate domain introduces
no ownership operations. Normal resolution and typing check the predicate in its parameter
and generic environment; there is no separate predicate type checker.

A direct call with an accepted declared target whose scalar inputs make a requirement false is refused
with [T-Precondition]. Concrete generic counts are checked after the caller's
accepted substitution when necessary. `check` and compilation ask the same
instance-discovery question, so a successful check cannot hide a false concrete
call found only during a build.

Other calls evaluate their argument expressions once in the existing parameter
declaration order and check the predicate at the Linea function's entry. The
check reads those parameter values, never the caller's expressions again. A
false predicate raises the normal located `precondition failed` trap. Predicate
arithmetic and short circuit retain their ordinary behavior, including the
first checked arithmetic failure. Authored imported requirements retain their
source file and operator positions rather than borrowing the implementation's
file.

Requirements belong to declarations. They add no callable-type identity,
function-pointer payload or runtime ABI argument. Calling a function through a
value still enters its checks. Trait implementations inherit omitted
requirements. Explicit clauses must match the signature's normalized
parameter-position template; the compiler does not prove implication between
different formulas. Extern requirements are initially refused because their
entry is outside Linea's control.

Restricted scalar proof shares the compiler's normal evaluator and checked
operator facts. It does not extend the ordinary global constant-expression
domain. Runtime inputs without a compile-time value remain distinct
from unsupported predicate syntax. Scalar payloads do not authorize folding a
nominal type's user-defined operations.

## Alternatives

A helper-name or `@simd`-specific rule would make representation qualification
change accepted source. Keeping only body assertions would leave known false
calls accepted. Making predicates part of callable types would require a new
contract subtyping and implication policy. Accepting arbitrary predicate calls
would make compile-time evaluation depend on effects and a purity system the
language does not have. Re-evaluating source arguments at a call check would
change effects and ownership. None is part of this decision.

## Implementation and evidence obligations

The syntax retains ordered requirement expressions. Checking records inherited
source identity and reads the canonical normalized call. Checking and discovery
share scalar evaluation, with caller/callee substitutions supplied by the pass
that already owns them. Lowering emits entry checks from existing parameter
slots. Sparse MIR instruction source rows preserve imported authored locations;
normal functions retain their compact default file.

Permanent acceptance covers constant and dynamic calls, concrete generic
counts, trait inheritance/template equality, effect refusal, argument ordering
and exactly-once evaluation, function values, imported arithmetic locations,
retained-prefix and allocation-failure ownership. Standard-library partial
memory helpers use the same declaration syntax and checker. Their dynamic
bounds remain checked; a literal false count relation is a compiler error.
