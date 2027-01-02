# The Linea language

This document defines Linea's language rules. The decision records under
`docs/adr/` give the rationale and the rejected alternatives; if they disagree
with this document, correct this document.

Every rule has a bracketed name. Diagnostics include that name, so
`error[T-Mismatch]` refers directly to the rule below.

Rule names are grouped by what they constrain:

| prefix | constrains |
| --- | --- |
| `S-` | the grammar: what is a well-formed program |
| `N-` | names: what a name refers to, and whether it is used |
| `M-` | modules: what crosses a boundary between them |
| `T-` | types: what a value is, and where it may go |
| `L-` | layout: where a value's parts sit |
| `O-` | ownership: where a value went, and whether it was disposed of |

---

## §1 Values

A value is a number, a truth value, a value with named or positional parts, a
value that is one of several alternatives, a callable, or Unit. Positional
parts suit a value whose context gives each part its meaning, such as the two
bounds a function returns; a domain concept takes named parts. Linea has no
general pointer or reference types. A structural callable contains one code
pointer. Opaque library values such as `Str` and `Buffer` can represent access
to storage outside the value. An erased closure, `mem.Closure[S, A]`, is such a
library value: it holds the code address it is entered through and the bytes
from allocator `A` its callable's environment was moved into ([O-Capture]).

Unit is the type of an expression that produces no result beyond completion: a
`while`, an assignment, or a body that reaches its end. Unit is a value, so the
rules below need no distinction between statement and expression position. It
is the tuple of no components ([T-Tuple]). The type and its one value are both
written `()` ([ADR 0188](adr/0188-the-unit-value-is-written-as-its-type.md)):
`.Ok(())` is a `Result[(), E]` that succeeded. An empty block, `{}`, computes
nothing, so its value is `()` as every block reaching its end without a tail
is; it is not another spelling of the value. A function that returns Unit
writes no result type, and `-> ()` is refused ([S-UnitResult]).

`Never` is an uppercase primitive and the type of an expression whose local
continuation is unreachable. It has no values. It is zero-sized and vacuously
Copyable; these properties do not let a program produce or observe a value of
it. It may appear in every type position, including a parameter, result, field,
payload, array, generic argument or callable signature.

A type containing `Never` otherwise follows its ordinary constructor. A struct
with a required `Never` field cannot be completed, because no field initialiser
can produce one. An enum may retain inhabited alternatives: `Option[Never]`
still has `None`, while its `Some` cannot be built. Match exhaustiveness is
over the variants the enum declares and does not infer inhabitance from payload
types.

Eight integer types, distinguished by width and signedness:

```
Int8   Int16   Int32   Int64
UInt8   UInt16   UInt32   UInt64
Bool
```

`Bool` has two values, written `true` and `false`, and no order. No conversion
to or from it is allowed: a condition must be a `Bool`, not an integer.

Two floating-point types, IEEE 754 binary floats: `Float64`, binary64, and
`Float32`, binary32
([ADR 0226](adr/0226-float32-is-a-second-binary-floating-point-width.md)).

Each has exactly one name. A type's **representation** is its width in bits,
and its **range** follows from the width and the signedness: `UInt8` holds
`0 ..= 255`, `Int8` holds `-128 ..= 127`.

An integer literal takes the integer type its uses settle, and `Int64` when
nothing does
([ADR 0152](adr/0152-an-integer-literals-type-is-settled-by-its-uses.md)).

A **struct** contains named parts, all present at once and accessed by name.
An **enum** contains one of several named alternatives, accessed by matching.
Both are declared, nominal and named; their literals refer to an already named
type.

Every type has copying and settlement **capabilities**, which govern the
permitted uses of its values ([§5](#5-ownership)).

## §2 Grammar

A file is a list of imports and declarations. A module is a directory of such
files ([§3.7](#37-modules)). Declaration order has no significance.

```
file         ::= (import | declaration)*
import       ::= "import" path ("as" name)?
path         ::= name ("." name)*

declaration  ::= visibility? "export"? (external | trait | reexport | constant | alias)
               | attribute* visibility? "export"? (function | typedecl) | test | impl | template_impl
visibility   ::= "pub" | "internal"
attribute    ::= "@" attribute_item | "@" "(" attribute_item ("," attribute_item)* ","? ")" | site_annotation
site_annotation ::= "@" name "." name annotation_arguments?
annotation_arguments ::= "(" (annotation_argument ("," annotation_argument)* ","?)? ")"
annotation_argument ::= (name (":" | "="))? expression
attribute_item ::= "opaque" | "linear" | "copyable" | "carrier" | "unshareable" | "shareable" | "derive" generics? "(" derive_item ")"
derive_item  ::= trait_ref ("," trait_ref)* ","? | clause_item
clause_item  ::= trait_ref derive_clause | trait_ref "," clause_item
derive_clause ::= "for" target_head | where_clause
constant     ::= "let" name (":" type_name)? "=" expression unwrap?
function     ::= "fn" name generics? "(" parameters? ")" ("->" result)? function_where? block
test         ::= "test" "trap"? string ("->" result)? function_where? block
signature    ::= "fn" name generics? "(" parameters? ")" ("->" result)? function_where?
external     ::= "extern" signature
projsig      ::= "proj" name generics? "(" parameters? ")" "->" result function_where?
result       ::= type_name
function_where ::= "where" function_where_item ("," function_where_item)* ","?
function_where_item ::= predicate | source_contract | precondition
precondition ::= "requires" "(" expression ")"
source_where ::= "where" source_contract ("," source_contract)* ","?
lambda_result ::= "->" (result source_where? | source_where)
source_contract ::= "carries" "(" ")"
                  | ("borrows" | "carries") "(" (result_path ":")? paths ")"
                  | "retains" "(" path ":" retained_source ("," retained_source)* ","? ")"
retained_source ::= "borrow"? path
paths        ::= path ("," path)* ","?
result_path  ::= "." path
projection   ::= projsig block
traversal    ::= "trav" name ("(" parameters? ")")? "=" expression
              | "trav" name "via" name
typedecl     ::= "struct" name generics? where_clause? "{" fields? "}"
               | "enum" name generics? where_clause? "{" variants? "}"
               | "type" name generics? "=" type_name refinement?
refinement   ::= "where" "it" "in" litbound rangeop litbound
litbound     ::= "-"? integer
trait        ::= "trait" name generics? (":" type_bound ("+" type_bound)*)? where_clause? "{" (signature | function | projsig | declared | test)* "}"
declared     ::= "type" name (":" type_bound ("+" type_bound)*)?
settled      ::= "type" name "=" type_name
reexport     ::= "use" path
alias        ::= "alias" name generics? "=" type_name
impl         ::= "impl" generics? impl_head where_clause? "{" ("pub"? (function | projection | constant) | traversal | test)* "}"
              | "impl" generics? trait_ref "for" impl_head where_clause? "{" ("pub"? (function | projection | constant) | settled)* "}"
              | "impl" generics? trait_ref "for" impl_head where_clause? "via" name
              | "default" "impl" generics trait_ref "for" name where_clause? "{" (function | settled)* "}"
impl_head    ::= name type_arguments? | "()" | "borrow" type_name | tuple_type | array_type | callable_type
template_impl         ::= "template" "impl" generics? trait_ref template_requirements? "{" function* "}"
template_requirements ::= "where" template_requirement ("," template_requirement)* ","?
template_requirement  ::= "reflect" "." "components" ":" type_bound ("+" type_bound)*
                        | "reflect" "." "supertraits" ":" "derived"
                        | "reflect" "." "target" ":" ("struct" | "enum" | "type")
target_head           ::= name type_arguments? | tuple_type

generics     ::= "[" generic ("," generic)* ","? "]"
generic      ::= type_generic | length_generic
type_generic ::= "phantom"? name (":" type_bound ("+" type_bound)*)? ("=" type_name)?
length_generic ::= "phantom"? "let" name ":" type_name ("=" expression)?
trait_ref    ::= name ("." name)* type_arguments?
type_bound   ::= trait_ref | callable_type
where_clause ::= "where" predicate ("," predicate)* ","?
predicate    ::= type_name ":" type_bound ("+" type_bound)*
               | type_name "==" type_name

parameters   ::= parameter ("," parameter)* ","?
parameter    ::= convention? name destructuring? ":" type_name ("=" (expression | "caller"))?
lambda_params ::= lambda_param ("," lambda_param)* ","?
lambda_param ::= convention? (name destructuring? | destructuring) (":" type_name)? ("=" expression)?
destructuring ::= tuple_pattern | name? "{" binders "}" | name "(" pattern ")"
capture_list ::= "[" (capture ("," capture)* ","?)? "]"
capture ::= convention? name ("=" expression)?
convention   ::= "read" | "inout" | "sink"

fields       ::= field ("," field)* ","?
field        ::= site_annotation* name ":" type_name ("=" expression)?
variants     ::= variant ("," variant)* ","?
variant      ::= name ("(" type_name ("," type_name)* ","? ")")?

block        ::= "{" statement* expression? "}"
statement    ::= binding | destructure | scheduled | expression | braced
binding      ::= ("let" | "var") name (":" type_name)? "=" expression unwrap?
destructure  ::= "let" "read"? name? "{" binders? "}" "=" expression unwrap?
              | "let" "read"? name "(" name ")" "=" expression unwrap?
              | "let" "read"? tuple_pattern "=" expression unwrap?
unwrap       ::= "else" ("|" name "|")? block
scheduled    ::= "defer" (binding | expression)
binders      ::= binder ("," binder)* ","?
binder       ::= name (":" pattern)?
tuple_pattern ::= "(" pattern "," pattern ("," pattern)* ","? ")"

expression   ::= literal | qualified | "(" expression ")" | tuple
              | "reflect"
              | "." name ("(" arguments ")")?
              | "[" (expression ("," expression)* ","?)? "]"
              | ".{" initialisers? "}"
              | name ("." name)* type_arguments? "{" initialisers? "}"
               | "-" expression
               | "*" expression
               | "copy" "(" expression ")"
               | "panic" "(" expression ("," expression)? ")"
               | ("embed" | "embed_bytes") "(" string ")"
               | expression "." name
              | "!" expression | "~" expression
              | expression binop expression
              | expression cmpop expression
              | expression logop expression
              | expression rangeop expression
              | expression "(" arguments? ")"
              | expression type_arguments "(" arguments? ")"
              | qualified "?" "(" arguments? ")"
              | expression "?"
              | expression "[" index "]"
              | (convention? capture_list)? ("||" | "|" lambda_params? "|") lambda_result? (expression | block)
              | place assignop expression
              | "&" place
              | "&" expression "(" arguments? ")"
              | "borrow" place
              | "break" expression? | "continue" | "return" expression?
              | braced
braced       ::= ifexpr
              | "while" expression block
              | "for" ("read" | "inout")? (name | tuple_pattern) "in" expression block
              | "loop" block
              | "match" "read"? expression "{" arms "}"
              | block
ifexpr       ::= "if" expression block ("else" (block | ifexpr))?

arms         ::= arm ("," arm)* ","?
arm          ::= pattern "=>" expression
pattern      ::= qualified ("(" pattern ("," pattern)* ","? ")")?
              | name? "{" binders "}"
              | "reflect" "." "case"
              | pattern_bound (rangeop pattern_bound)?
              | tuple_pattern
              | "true" | "false"
              | "_"
pattern_bound ::= litbound | string | qualified
tuple        ::= "(" expression "," expression ("," expression)* ","? ")"

place        ::= (name | expression "." "value") (("." name) | ("[" index "]"))*
index        ::= expression | "^" expression
qualified    ::= name ("." name)*
arguments    ::= argument ("," argument)* ","?
argument     ::= (name ":")? expression
initialisers ::= name ("=" expression)? ("," name ("=" expression)?)* ","?
literal      ::= integer | float | string | string_line+ | interpolation | "true" | "false" | "(" ")"
float        ::= digits "." digits exponent? | digits exponent
exponent     ::= ("e" | "E") ("+" | "-")? digits
interpolation ::= str_open interpolation_value (str_mid interpolation_value)* str_close
interpolation_value ::= expression (":" format_spec)?
format_spec  ::= (fill? align)? "+"? "0"? digits? ("." digits)? "?"?
fill         ::= a character other than "{", "}", "\", a quote, a tab
                 or a line break
align        ::= "<" | ">" | "^"
binop        ::= "+" | "-" | "*" | "/" | "%" | "<<" | ">>" | "&" | "^" | "|"
assignop     ::= "=" | "+=" | "-=" | "*=" | "/=" | "%="
cmpop        ::= "==" | "!=" | "<" | "<=" | ">" | ">="
logop        ::= "&&" | "||"
rangeop      ::= ".." | "..="
type_name    ::= "borrow" type_name | type_base ("." name type_arguments?)*
type_base    ::= name type_arguments? | "(" ")" | "(" type_name ")" | tuple_type
               | array_type | callable_type
tuple_type   ::= "(" type_name "," type_name ("," type_name)* ","? ")"
array_type   ::= "[" type_name ";" (expression | "_") "]"
callable_type ::= convention? "fn" "(" parameters? ")" ("->" result)? source_where?
type_arguments ::= "[" type_argument ("," type_argument)* ","? "]"
type_argument  ::= type_name | expression
```

A generic argument starting with an integer literal or a name whose last
dotted segment starts with a lowercase letter is a length expression. Other
generic arguments are read as types. The case rule ([N-Case]) distinguishes
a value's name from a type's name. An argument must have the kind its
parameter declares ([T-Bound]).

The grammar omits statement terminators. A line break separates statements
([S-Separator]); `;` separates statements on the same line, and ends a
declaration written without a block -- a signature, an alias, a newtype, an
associated type or a delegation -- as a line break does. Inside an
array type, that token separates the element type from the length and ends
nothing. It appears nowhere else. An `import` uses the same terminators as a
statement, although it is a declaration.

Words quoted in the grammar are reserved and cannot be names, with the
exceptions below. This includes words used in only one grammatical position,
such as `read`, `copy`, `sink`, `embed`, `embed_bytes`, `impl`, `opaque`,
`linear`, `copyable` and `carrier`, so a reader can decide whether a name is
legal without knowing the parser's state.

`type`, `alias`, `proj`, `trav`, `it`, `via`, `default`, `template` and `caller`
are contextual words, not reserved words, and so are `case`, `components`,
`supertraits`, `target`, `derived` and `value`, which the grammar reads only
after a `.` or in a template requirement.

`template` begins a structural template when it immediately precedes `impl` at
the start of a declaration. Elsewhere it is a name, so a parameter, a local, a
field and a function may all be called `template`.

`caller` names the location of a call when it is the whole default of a
parameter ([T-Caller]). Elsewhere it is a name, and a default written
`(caller)` or `caller + 1` reads the name.

`default` marks a default implementation when it immediately precedes `impl`
at the start of a declaration. Elsewhere it is a name, so the prelude's
`Default` trait declares `fn default() -> Self` and a program calls
`Default.default()`.

`it` names the value in a refinement clause. No other name is allowed for that
value. Outside a refinement clause, `it` is an ordinary name.

A refinement declaration allows a line break between its base and `where`.
Once `where` begins the clause, any line break ends the declaration: after
`where`, `it` or `in`, between a bound's `-` and its digits, at either end of
the range, or at any position introduced by a later clause form. Unlike
[S-Separator], this rule does not inspect the preceding token. End of file also
ends the clause. If a break interrupts an incomplete clause, that clause has no
range; the compiler reports the break as [S-Separator] and reads the following
text as a separate declaration.

`type` introduces a declaration at file scope, inside a trait, or inside an
implementation; in each position a following name distinguishes a declaration
from an ordinary use of the word. Elsewhere it is a name. `alias` introduces a
declaration at file scope when a name follows it, and is a name everywhere
else.

`proj` introduces a projection member in a trait or implementation; `trav`
introduces a traversal in an inherent implementation. Each is recognised in
member position when followed by a name. `via` introduces a direct stored-field
target after an implementation head and its constraints, or after a traversal
name. Elsewhere `via` is an ordinary identifier.

Primitive names are in every scope and are not reserved words. Redeclaring
`UInt8` is a duplicate declaration. A conversion is an ordinary call whose
callee names a primitive.

A trailing `where` clause belongs to a generic declaration head and stands
between that head and its body; on a bodyless function or projection signature
it stands at the end. Its predicates are comma-delimited and a multiline clause
may retain a trailing comma. The `where it in` clause of a newtype is a
refinement instead: its fixed `it` subject is a value, while a trailing
clause's subject is a type.

`qualified` covers every dotted name: a module declaration, a type member or an
enum variant. The parser produces one shape; the head's meaning determines
which it is ([§3](#3-names)). In a type position, a selection follows a
complete written type base. A module base qualifies a declaration; a type base
selects an associated type. `module.Box[T].Item` first names the generic
declaration, applies its arguments, then selects `Item`. Parentheses preserve
the base explicitly, as in `(borrow T).Item`; `borrow T.Item` instead observes
the selected type.

A construct that takes a block takes it directly, so a condition is written
without parentheses.

**[S-Entry]** A program is a list of declarations, exactly one of which is
`main() -> UInt8` or `main() -> Result[UInt8, E]`. Its value is the process's
exit status, and the runtime calls it
([ADR 0024](adr/0024-a-program-is-a-list-of-declarations.md)). A test is named
by a string and declares no function, so it is never the entry point. A root module declaring several `main`s is refused once, at the
first: the report reads "a module has one `main`, and `app/` declares 2". A
directory is one module, so two programs kept side by side in one directory
are this mistake, and the report notes it and names one file to build or test
on its own. Every name such a module declares twice, and everything a later
pass would say about it, depends on which of two declarations a name reached,
so the [S-Entry] is the whole report: no [N-Duplicate] and no later diagnostic
is reported for that module. In a module with one `main`, a name declared twice
is an ordinary [N-Duplicate].

A root built to run tests may omit the entry point; the compiler generates the
test binary's entry point, so a module containing only tests can be tested,
including the standard library. Multiple entry points remain invalid. If a
`main` is present it must satisfy the signatures above even though the test
binary emits none of its code.

The second signature lets a failure leave the program. An `Ok` payload becomes
the exit status, exactly as a bare `UInt8` result does. An `Err` is rendered to
standard error, and the process exits non-zero. The success carries `UInt8`;
the failure implements `Display`. A linear failure also implements `Release`: the
entry point releases it after rendering it. [S-Entry] checks the signature's shape; the
type checker checks the payload types and reports a missing failure
implementation as [T-Bound]. The root's Result-returning entry point is
not callable from source and cannot be taken as a function value ([S-Entry]):
its runtime ABI adapts the result to a process status. A bare UInt8 entry and
a function named main in an imported module use their ordinary callable ABI.

The restrictions apply to the whole signature. The success value must be
`UInt8`, the emitted entry point's exit-status representation. The entry point
takes no parameters or type arguments, because the runtime supplies neither. It
is not exported: an executable root has no import route, so `pub fn main` is
refused. That restriction applies only in the root; an imported module's `main`
is an ordinary function and may be exported. Each restriction is checked at its
source location, so a signature that violates two receives both diagnostics.
Entry-point selection requires name resolution: a well-formed file with no
`main` parses but cannot start a program.

The same rule rejects a modifier wherever it has no effect
([ADR 0056](adr/0056-a-modifier-is-refused-where-it-says-nothing.md)).
`opaque` seals a representation, `linear` specifies consumption obligations,
and `copyable` permits copying when the owned parts allow it. They apply only
to a `struct`, an `enum` or a newtype. A function, trait, constant, re-export
or alias declares no representation for them. An `import` accepts no visibility
or modifier; it binds a module within its file. A `use` declaration forwards a
name. `pub` and `internal` apply to the declarations whose names another module
may access. A modifier before `impl` is also refused: an implementation
declares no name for `pub` to export and no type for `linear` or `copyable` to
describe, and `impl` contains only the member declarations listed in the
grammar.

A newtype uses its base's representation and inherits its base's settlement
obligation. A generic newtype, `type Id[phantom T] = UInt64`, is instantiated
as a generic struct is: its base is written with its arguments, and each
instantiation is a distinct type with that base's representation. `opaque`
restricts access to that representation to the declaring module. Its default
policy is affine; an explicit copyable policy must satisfy [O-Universe], as for
a struct or enum ([§4](#4-types)).

Explicit `read` on a function or lambda parameter is redundant and violates
[S-Entry]: omitting the convention already means `read`. This includes trait
signatures, implementation members and parameters with defaults.

A trait declares an associated type with `type Item`; its implementation
settles it with `type Item = UInt8`. A settled type in a trait is refused, so
exactly one place defines it. An **inherent** implementation allows neither
form: an associated type belongs to a trait. A bound appears only on the
declaration (`type Iter: Iterator` requires every implementation's chosen type
to satisfy it); a bound on a settled type is refused. A settled type has no
visibility modifier, and writing one is refused because `pub` would add no
meaning; like a trait signature it is reachable wherever the trait
is.

**[S-Test]** `test "what it checks" { … }` declares a test: a body the
compiler calls and excludes from shipped artefacts, named by the string after
`test` ([ADR 0277](adr/0277-a-test-is-named-by-a-string.md)). A test with a
written result is `test "what it checks" -> Result[(), E] { … }`. The name is a
string literal on one line that interpolates nothing, holds at least one
character, holds no control character (C0, DEL or C1) and no line or paragraph
separator, and has no white space at either end: `linea test` prints it on one
line of its report and hands it to the test binary as an argument, and a space
at an end would print it as a name it is not. A test takes no
parameters and no type parameters, since the compiler writes its one call and
has nothing to pass or settle; brackets or parentheses after the name are
refused, and so is a `test` followed by anything but a string. A test has
**no visibility**: `pub` would export something no import can name. A test may sit at module scope,
inside an inherent `impl` beside the members it tests, or inside a trait
declaration beside the operation it tests. Inside an implementation for a trait
it is refused, because a trait implementation declares only what its trait
requires, and inside a template it is refused, because a template is
instantiated for every type that satisfies it while the compiler writes a
test's one call.

A test binds no name: nothing in the language can write a reference to a
string, so no expression names a test, a test may read like the function it
tests, and a test named `"main"` is an ordinary test. Two tests of one module
may not share a name, wherever in the module each is written, because
`linea test` reports and selects a test by it ([N-Duplicate]). A test inside an
`impl` or a trait is a member of nothing: it is resolved and run exactly as if
it were written at module scope, no path through the type or the trait reaches
it, and the implementation or the trait adds nothing to its reported name. A
test is not instantiated, so
neither `Self` nor the implementation's type parameters name a type in it;
writing either is refused, and the test names the concrete types it tests
instead: `Boxed[UInt8]` in an annotation, `Boxed` before a call, whose
arguments settle the instance, and `Boxed` as a pattern's head, which takes
apart the value's instance. A `where` predicate on a test constrains nothing
and is refused by [T-Where] whatever it names, so one naming either is refused
by both rules. Inside a trait implementation or a template, where the test
itself is refused, neither name is reported again.

A test inside a trait declaration is no part of what the trait declares
([T-Impl]): an implementation neither supplies it nor sees it, `Trait.name`
does not reach it, and importing the trait imports no test. Neither `Self`, the
trait's own parameters nor its associated types, alone or selected through
`Self`, name a type in it, for the reason an implementation's parameters do
not: no implementation is selected where the test runs. Writing one is refused,
and the test names a type that implements the trait instead:

```linea
trait Doubling {
    fn value(self: Self) -> UInt32

    fn doubled(self: Self) -> UInt32 {
        self.value() * 2
    }

    test "doubling a meter doubles its reading" {
        let meter = Meter { reading = 4 }
        testing.assert_eq(meter.doubled(), 8, "twice four is eight")?
    }
}
```

A test may instead be written `test trap "…"`. It succeeds only when its child
process reaches a language trap; returning successfully, returning a failure,
or ending for another reason fails the test. The trap's kind and message are
not matched.

A test may omit its return annotation. Its result is then
`Result[(), testing.Failure]`, using the trusted library declaration without
requiring an import or introducing a source binding. Normal unit fallthrough
and bare `return` produce `Ok(())`; explicit return values must satisfy the
result type. Assertions still propagate with `?`, and explicit deferred cleanup
runs on both success and failure. Returning `Err(testing.skip(reason))` in the
canonical `testing.Failure` result reports a skipped prerequisite, separately
from passes and failures; `linea test --deny-skips` rejects selected skips. A
custom Display error retains failure semantics. A linear test failure also
implements `Release` and is released after rendering. A written return annotation keeps its
ordinary meaning. A function that is not a test and writes no result returns
`()` ([S-UnitResult]).

A test is known outside the compiler by its qualified name: the path of its
module's directory beneath the program root, each directory name followed by
`.`, then the string the test is named by. A test in the root module is known
by its string alone, and `test "a thing holds"` in `text/str` as
`text.str.a thing holds`. A directory name that is an identifier is written as
it is. Within a directory name or the test's string, a `.` is written `\.` and
a `\` is written `\\`, so the one directory `a.b` names its test `a\.b.holds`,
the two directories `a/b` name theirs `a.b.holds`, and `test "1.5 rounds up"` in
`a` is `a.1\.5 rounds up`. Every other byte is written as the directory name or
the string holds it, so `my-lib/ledger` names its test `my-lib.ledger.holds`.
The test runner reports each test by this name, ordered by it.
`linea test --filter TEXT` runs only the tests whose names hold `TEXT`.
`linea test --shard INDEX/COUNT` partitions the filtered names into contiguous
groups in report order. The index starts at one and cannot exceed the count.
The first groups receive one extra test each when the division leaves a
remainder. Only the selected group supplies compilation roots and runs.
A test binary runs the test whose name it is given.

A named benchmark has the same declaration sites and quoted name rules as a
test. `bench "lookup" { … }` recognizes `bench` contextually before a string,
so an import or local binding may still be named `bench`. Its default answer is
`Result[bench.Measurement, mem.Oom]`. An explicit
`-> Result[bench.Measurement, E]` accepts an error implementing `Display`; a
linear error also implements `Release`, which the runner invokes after reporting
it. A benchmark writes its successful measurement explicitly. A missing
measurement, an ordinary success value or an invalid declaration is [S-Test].
Tests and benchmarks in the same module share the rule for duplicate names.

`linea bench ROOT` discovers the root's benchmark cases, including its nested
modules. It uses the same default optimization level as `linea build`
(`-O 2`), accepts an explicit level, and executes each selected case in a
separate process, serially.
`--filter TEXT` selects qualified names containing the text; an empty selection
reports zero measured cases and exits successfully. If the root loads without
errors and declares no benchmarks, the command reports an empty selection
without checking or building a benchmark executable. An ordinary test runs
through `linea test`; neither command runs the other kind of case. Code in a
benchmark's outer body runs once. `bench.iter` measures only the repeated
callbacks, including the opaque iteration input and observed result. Setup,
reporting, calibration probes, and warmup batches contribute no samples.

A failing test's exit status is fixed and does not encode the failure's
contents; standard error carries the description.

`Result` refers to the prelude's declaration, as it does for `?` and
[T-DiscardFailure].

**[S-Char]** A byte that cannot begin a token is invalid source. It is that
byte's only report: written after an operand, it is stepped over and the
expression reads on as written, on its line or, where it ends its line, on a
next line opening with an operator no expression begins with (`+`, `/`, `%`,
a shift, a comparison or `&&`; `||` begins a lambda), since the byte may stand for an operator
that carried the line on; and where a parameter or a list element begins, it stands for none.

**[S-String]** A string literal must close before the end of its line. This
holds for a raw literal too, and an unclosed raw literal is reported as
unterminated with the closing sequence it needs. A raw literal opens with at
most eight `#`; one opened with more is refused. A literal inside an
interpolation may interpolate in turn, with at most 16 interpolations open at
once; a literal that opens one more is refused whole, from its quote to the
quote that closes it, however many interpolations it opens inside, and what
follows it is read as written. An unclosed
literal holds the rest of its line, and a byte no token begins may stand for
anything, so a call, an array, a tuple, a structure literal, a tuple pattern
or a `match` with either
as the last token of an element's line, and a function's or lambda's parameter
list with one as the last token of a parameter's line, is not reported for the
comma or the
closing bracket that line may have held. The list reads on to the next line
unless that line begins a statement or a declaration; a separator missing
anywhere else is reported, and so is a closing bracket missing where the list
stops at anything but such a line. A call one of whose arguments ends in a
token that took its line is not reported for an argument missing, and is
reported for too many only where the arguments up to and including that one
are already too many. A call closed on the line of its refused token is held
to its arguments as any call is. The lines of a multi-line
literal are consecutive: a blank line or a comment between two of its lines is
refused. A multi-line literal cannot begin inside an interpolation, since its
line would run over the `}` that closes the interpolation.

**[S-Float]** A float literal has digits on both sides of its point and digits
in its exponent. `1.` and `1.5e` are refused where they are written.

A number cannot begin with a point. A point belongs to a number only when a
digit follows it, so `0..9` is three tokens and `1.foo` is an access. The point
also commits the token to being a float: `1e` is a number followed by a name,
while a dangling exponent after a point is an error in the float literal.

**[S-Encoding]** A source file must be valid UTF-8.

**[S-Escape]** An escape in a string literal names one of `n`, `t`, `r`, `0`, a
backslash, a quote, or `u{...}`. A `\u{...}` names a Unicode scalar by number,
so one above `U+10FFFF` or inside the surrogate range is refused. A literal
contains the decoded escapes; its token preserves the source text. `"Ol\u{e1}"`
and `"Olá"` produce the same four bytes.

**[S-Interpolation]** A `{` in a string literal opens an expression, and the `}`
matching it closes one. A doubled brace is one brace in the text: `{{` writes a
literal `{`, and `}}` means one `}`, though a lone `}` outside an interpolation
closes nothing and is an ordinary byte either way. The braces in a `\u{...}`
escape do not open an interpolation. An interpolation requires an expression,
so `"{}"` is invalid, and the expression must fit on one line because the
surrounding string literal ends at a line break.

A **raw literal** is an `r` followed directly by a quote: `r"GET /echo/{name}"`.
Its text is the bytes between its quotes exactly. A backslash begins no escape
and a brace opens no interpolation, so `r"C:\temp"` holds a backslash and
`r"{name}"` holds two braces; [S-Escape] and [S-Interpolation] do not apply.
Hashes between the `r` and the opening quote let the text contain a quote: the
literal closes at the first quote followed by as many hashes as opened it, so
`r#"{"ok":true}"#` holds `{"ok":true}` and `r##"a "# b"##` holds `a "# b`. Up
to eight hashes may open one.

A raw literal is a string literal in every other respect. It has type `Str`, it
is a constant expression, and one naming a single scalar denotes that scalar at
a range end, so the pattern `r"\"..=r"\"` matches the backslash byte. It ends
at a line break as every string literal does, and since it has no escapes it
cannot hold a line break: text of several lines is a multi-line literal. An `r`
followed by anything other than a quote or hashes and a quote is a name: `let r
= 1` binds `r`, `r "x"` is a name and then a literal, and `rr"x"` is the name
`rr` and then a literal.

A **multi-line literal** is a run of lines that each begin with `\\`, after
any indentation:

```linea
let letter =
    \\Dear {name},
    \\your order {order} has shipped.
```

Each line holds the text after its `\\` up to the end of the line, and the
lines are joined with a line break between each two, so `letter` holds two
lines of text and 44 bytes. Nothing on a line is read: a brace opens no
interpolation, a backslash begins no escape, and `"` and `//` are text, so
[S-Escape] and [S-Interpolation] do not apply. The indentation before `\\` is
layout and every byte after it is text, including trailing spaces. A `\r`
directly before a line break belongs to the break.

No line break follows the last line. An empty `\\` line is an empty line of
text, so a literal whose last line is a bare `\\` ends with a line break:

```linea
let rows =
    \\name,total
    \\
```

holds `name,total` and a line break.

Each line is a token of its own. The first line may share its line with the
token before it, as in `let one = \\text`, or start on the line after a token
that cannot end a statement, such as `=`, `(` or `,`. The lines below it belong
to the literal while each is directly below the last; the first line that is
not a `\\` line ends it. A blank line or a comment between two lines is refused
under [S-String]. Whatever follows the literal is on the line after its last,
because the last line runs to its end: a call's `)` or a following argument's
`,` starts the next line, and the literal's last line ends a statement as any
literal ending a line does ([ADR 0196](adr/0196-a-selection-line-continues-the-line-above.md)).

A multi-line literal is a string literal in every other respect. It has type
`Str`, it is a constant expression and it can be a parameter default. A comma
after its last line is text, so a match arm whose body is a multi-line literal
writes the body as a block and puts the comma after the block's `}`. It is not
a pattern: the `=>` after it would be part of its last line.

An **embedded file** is the content of a file the program carries, read when
the program is compiled rather than when it runs:

```linea
let page = embed("templates/page.html")
let icon = embed_bytes("icon.png")
```

`embed(path)` is the file's text, a `Str`, and `embed_bytes(path)` is its bytes,
a `mem.Slice[UInt8]`. Every byte is kept as the file holds it: a byte order
mark, `\r\n` line ends, a final line break and NUL bytes are all part of the
value. The path is relative to the directory of the file that writes it, and
which files it may name is [M-Embed]'s. The program needs nothing beside it
when it runs, and a change to the file is seen the next time the program is
compiled.

**[S-Embed]** The argument of `embed` or `embed_bytes` is one string literal,
quoted or raw, that names the file. The file is read before any name is
resolved, so the path is written where it is used: a name, even of a string
constant, an interpolated or multi-line literal, a second argument and no
argument are refused. Both words are reserved and written with their
parentheses; neither is a callable value.

**[S-Format]** An expression inside an interpolation may be followed by a
colon and a format spec, `[[fill]align][+][0][width][.precision][x|X|?]`,
each part optional and in that order: `"{day:02}"`, `"{count:>4}"`,
`"{price:.2}"`, `"{name:<10}"`, `"{name:*^9?}"`, `"{color:06x}"`. A colon begins a spec only
outside every parenthesis, bracket and brace of the value, so the colon in
`"{f(n: 1)}"` names an argument. Spaces around the spec are not part of it.

- `?` renders the value through `Debug`; without it the value renders through
  `Display`.
- `<`, `>` and `^` place the value at the left, the right or the centre of its
  width, with any odd column of centring after it. Without an alignment,
  numbers sit on the right and every other value on the left. A fill is the one
  character before an alignment, written once for each column of padding;
  without one the fill is a space. `{`, `}`, `\`, a quote and a line break
  cannot be a fill. Spaces and tabs directly after the colon are not part of
  the spec, so a tab cannot be a fill and a written space fill is the default
  one.
- `+` writes a plus sign before a number that is not negative.
- `0` pads a number with zeros between its sign and its digits, so `-5` with
  `:04` is `-005`. It replaces the fill and alignment, so it is refused beside
  an alignment.
- The width, digits not beginning with `0`, is the fewest columns the value
  occupies, counted in Unicode scalars: `"café"` occupies four. A value wider
  than its width is written whole.
- `.precision` is the number of digits after a float's point.
- `x` writes an integer's digits in base 16 with the letters `a` to `f`, and
  `X` with `A` to `F`. A negative integer is written as `-` and the digits of
  its magnitude, so `-255` with `:x` is `-ff` whatever its type, and zero
  padding goes between the two: `-000ff` with `:06x`.

A colon with no spec after it, a part out of order, more than one of `x`, `X`
and `?`, an alignment or `0` without a width, a width or precision above
65535, and `0` beside an alignment are refused. A width and a precision are literal numbers; a width chosen at run
time is written through `std.fmt.Spec` instead.

**[T-Format]** A spec's parts must suit the value's type. A sign and zero
padding lay out integers and floats, a precision lays out a float only,
and `x` and `X` write integers only; fill, alignment and width lay out any
value. A generic value is a number, and an integer, when it has `Integer`
evidence. `"{name:.2}"` on a `Str`, `"{count:.2}"` on an integer and
`"{price:x}"` on a float are refused.

**[T-Interpolation]** The compiler creates a type for each interpolated
literal. Its value contains the surrounding text and the interpolated values.
The type implements `Display` and otherwise behaves like an ordinary struct: it
may be bound, passed and laid out. One literal may be interpolated into
another: `"[{"x={x}"}]"`.

An interpolated value that is Copyable is held as a copy, and an interpolated
place that is not is held by a read borrow. Any other value is moved into the
literal, unless it must be settled. Each must implement the selected format:
`Display` without `?`, or `Debug` with it. A copy carries whatever the value
observes, so a literal holding a `Str` view depends on the string it views. A
`borrow T` value is copied as the borrow itself and renders what it observes:
it implements the format wherever `T` does, a type parameter bounded by the
trait included. Both traits observe values, so a literal renders a place it
cannot copy, including a linear one, and the place's owner still settles it
afterwards. A missing formatting implementation violates [T-Bound].

The literal carries its borrows as a view does: it may be bound, passed and
returned only while the places it borrows outlive it, under [O-Borrow] and
[O-Escapes]. A constant is a place whose storage is static, so a literal that
borrows one depends on nothing. A value computed in the braces, such as a call
`"{score(4)}"`, a nested literal or a string literal, has no other owner and is
held by the literal. A computed value that must be settled cannot be held; it
is borrowed as a temporary of the literal's statement ([O-Temporary]), where
[O-Leak] refuses it unless something takes it.

Two literals that render the same types are one type, except where a value
that cannot be copied is borrowed in one and held in the other: `"hi {name}"`
borrows a variable `name`, while `"hi {make_name()}"` holds the value it
computes. Assigning one to a variable of the other, or choosing between them in
the arms of an `if` or a `match`, is [T-Mismatch]; binding the computed value
with `let` first makes both borrow a variable. Likewise, with
`let observed = borrow name`, `"hi {observed}"` holds a copy of the borrow and
`"hi {name}"` borrows the variable, so they are different types.

Interpolated expressions are evaluated once each, in source order, when the
literal is evaluated. A snapshot, a held value and a temporary are made there;
a borrowed place is observed there and cannot change while the literal borrows
it. Rendering the resulting value twice does not evaluate them again; leaving
it unrendered does not skip their evaluation. The syntax tree preserves the
literal's source form for the formatter.

**[S-Extern]** An `extern` declaration has no body. It names a runtime-provided
symbol.

**[S-Expr]** Where the grammar expects an expression, one must appear.

**[S-Name]** Where the grammar expects a name, an identifier must appear.

**[S-Type]** Where the grammar expects a type, a type name must appear.

**[S-UnitResult]** A callable that returns Unit writes no result type:
`fn add_tip(inout bill: UInt64) { ... }`. Leaving out `-> T` means the result
is `()`, for a function, a method, a trait's signature, an `extern` and a
callable type alike, so `add_tip` is a value of type
`fn(inout bill: UInt64)`. Writing `-> ()`, or `()` in grouping parentheses, is
refused where it is written, with help to remove it; on a top-level `main` the
help also says that an entry point writes `-> UInt8`
([ADR 0223](adr/0223-a-function-returning-nothing-writes-no-result.md)). Only
the unit type written as such is refused: `-> Result[(), E]` and `-> ((), T)`
are results that hold a Unit, and a name standing for `()`, such as an alias, is
not looked through. A lambda that writes no result takes its body's
type, Unit included, so `-> ()` is refused on a lambda too. Where neither a
written result nor its context gives it a type, its first `return` carrying a
value settles the result, as a loop's first `break` does: every later
`return`, a bare one included, and the body's own value are checked against
that type as their expected type, and an open literal in any of them settles
with the rest. A `return` inside another `return`'s value that settles the
result first holds that value to it in the same way, and so does a `break`
inside another `break`'s value for its loop. A `?` fixes only whether the
answer is an `Option` or a `Result`, not what a success carries, so it settles
nothing: it answers to the closure's result, whatever settles it and wherever
that is written, and is refused by [T-TryAnswer] only when nothing settles it.
A closure passed where its result is a type parameter the call infers is
read the same way: its `?`s answer to what its returns and body solve that
parameter to.
One that writes
contracts without a result keeps the arrow, `|x| -> where carries() { ... }`.
A test that writes no result answers `Result[(), testing.Failure]`
([S-Test]). A projection names a place and always writes its type.

**[S-Equals]** A binding's name is followed by `=`.

**[S-Destructure]** A destructuring binding begins with `let`; `var` is
rejected. It names each part once. For a struct,
`let Type { field, other: binder } = value` may omit the type head:
`let { field, other: binder } = value`. The initializer must then
independently determine its struct type; the pattern does not infer a type from
its field names. Both forms consume the whole value and require every field
exactly once. Shorthand, renamed binders, `_` discards, opaque visibility, and
ownership obligations follow the same rules. An empty struct uses
`let {} = value`. A tuple is taken apart by position with a tuple pattern
`(a, b)` ([S-Tuple]). A part of any of these patterns may itself be a pattern
([S-Match]), so `let Frame { origin: Point { x, y }, scale } = frame` takes the
inner point apart too; the pattern must match every value of its type
([T-Refutable]). There are no partial moves: the `let` takes the whole value.
Taking a tuple apart does not dispose of any component: each binder receives
its component and carries its ownership obligations.

`let read Pattern = place` binds the same newtype, whole-struct and tuple
patterns, nested as a consuming `let`'s may be, without taking the value apart. `read` marks the pattern, as it does
in `match read`; it is not an operator on the initializer. Each binder is a
read-only lend of the part its pattern selects, exactly as a `match read`
binder is, and no value is copied or moved to make it. The initializer must be
a place ([T-Lend]); an enum pattern stays refutable and is not admitted, and
`let read name = value` is rejected because `read` marks a pattern rather than
a name. `var read` is rejected with the other destructuring `var` forms.

```
pub fn address(self: Self) -> Str {
    let read Email(raw) = self   // `raw` is lent from `self`
    copy(raw)                    // a `Str` view still needs `copy`
}
```

The binders follow the rules of any lend: a scalar part produces a snapshot in
a value position, other duplication needs `copy` and Copyable, and nothing can
assign through a binder, pass it to `inout`, or move it ([O-Move]). Ignoring a
part with `_` settles nothing: the owner keeps every obligation it had. A lend
lasts until the last use of its binder or of anything observing through it, and
until then [O-Borrow] protects the selected part from the owner being written,
moved or released. A disjoint part may still change.

**[S-Separator]** Statements require a separator. A newline separates them;
`;` allows them to share a line. A newline ends a statement unless the
preceding token cannot end one, or the next line opens with `.` and a lowercase
name. The tokens that can end one are those an expression can end with: a name,
`reflect`, an integer, float or string literal, a `\\` line, the closing quote
of an interpolated string, `true`, `false`, `)`, `}`, `]`, a postfix `?`, and a
bare `break`, `continue` or `return`. The final expression of a block is an
exception: its position makes it the block's value. A statement ending in `}`
needs no further separator, so another statement may follow on the same line.
An `import` uses the same termination rule. A line beginning with `else`
continues the construct above it ([S-LetElse]).

A line opening with `.` and a lowercase name continues the expression above it
([ADR 0196](adr/0196-a-selection-line-continues-the-line-above.md)). An
operation and a field start with a lowercase letter and no statement begins
with one after a `.` ([N-Case]), so such a line can only select from the value
above, and a chain may put each selection on a line of its own:

```
let total = scores
    .as_slice()
    .map(|sink score| *score)
    .fold(0, |sink sum, sink score| sum + score)
```

A comment or a blank line between the two lines holds no token and changes
nothing. A line opening with `.` and a capitalised name, `.{`, or a name with
no case, such as `._1`, begins a statement: `.Ok(total)` below a statement is a
function's result. `fmt` writes a chain broken at any link one selection per
line, and leaves a chain written on one line on one line.

A line break also ends a declaration's result type, and the path of an
`import`, a `use` or a trait a declaration names, so a line opening with `.`
below one never continues it, whatever the case of the name. A line opening
with `.` and a name after a function's or a signature's result, as in `-> S`
followed by `.Item`, is refused once here, and the declaration continues from
there with no result type, so nothing else is refused for it.

**[S-Continuation]** The compiler emits a note when a newline ends a statement
and the next line begins with `-`, `()` or `.`, each of which can begin a new
statement or continue the preceding expression. The check uses token shape, not
types. The note identifies the token and suggests moving it to the end of the
preceding line if continuation was intended. It is a note, not an error,
because both readings may be valid. An explicit `;` confirms the statement
boundary, and `fmt` preserves it.

- A line beginning with `(` and anything other than `)` is not noted: such a
  line opens the tail of every function returning a tuple, and a call split
  before an argument that is not Unit leaves a value nothing uses, which
  [T-Discard] refuses. A call split before `()` leaves the unit value standing
  alone, which nothing refuses, so that line is noted; a split before a
  parenthesised argument that is Unit but not `()`, such as `(log())`, is
  neither noted nor refused
  ([ADR 0202](adr/0202-a-line-beginning-with-a-parenthesis-is-noted-only-as-an-empty-call.md)).
- A line opening with `.` is noted unless a capitalised name or `{` follows the
  dot, so `.Ok(0)`, `.None` and `.{ x = 1 }` are not noted while `.0`, `._1` and
  a `.` before anything else are
  ([ADR 0190](adr/0190-a-variant-line-is-not-a-continuation.md)). A line
  opening with `.` and a lowercase name continues an expression, so a newline
  ends a statement before one only after a declaration's path, as in `pub use
  mm` followed by `.thing`, and after an expression ending in a block, which
  takes no selection; both are noted, the second with the help to bind the
  value first.
- A brace cannot continue a statement: a named structure literal keeps its
  opening brace on the type head's line, while `{` on the next line opens a
  block.

**[S-LetElse]** A binding's `else` binds one name between two bars, or none,
and a binding takes one `else`. `else ||`, a binder of two names and a second
`else` after the block are each reported once.

A line that begins with `else` continues the construct above it, for an `if`
and for a binding alike, and the nearest construct still able to take the
`else` takes it: after an `if` initializer the first `else` is the `if`'s, and
a further one is the binding's.

```
let found = find(4)
else {                       // continues the binding above
    return 1
}
let chosen = if ready { a }
else { b }                   // the `if`'s `else`
```

**[S-Nesting]** An expression, a pattern, or a written type nests at most
1000 levels deep. The limit makes acceptance independent of optimisation
level, debug settings and sanitiser use, and reports excessive depth instead of
overflowing the stack.

The limit measures syntax-tree height, not parser recursion depth. A chain such
as `a + b + c + …` is parsed in a loop but produces a tree as tall as the
chain, and chains of `.` selections behave the same way. Patterns and written
types share the limit. A pattern is one level below the construct that holds
it, a `match` for an arm's pattern or the statement for a `let`'s, and each
part of a pattern is one below the pattern it is a part of, so the binder `x`
in an arm `Some(Some(x))` stands three levels below the `match`. Depth is
counted from the type's source position: a type nested five levels inside
another construct has five fewer levels available, and terms earlier in a
chain add no depth above a type they do not enclose.

The limit is reported once per file. What stands past it is stepped over, up to
the end of the pattern, or of the expression's enclosing group or block, and
nothing inside it is reported again: a binder written there is bound, with no
known type, so a use of it is not [N-Undefined], and a name used there counts
as used, so it is not [N-Unused]. A refused written type is stepped over alone,
whatever its form, so what encloses it still reads what follows it: an array
its length, a parameter list its next parameter. An array length refused for
its own depth is not reported again as no constant ([T-ArraySize]). A derive
request whose head holds a refused type is not expanded, so the refused text is
not written out and reported a second time; it still uses the type its head
names. An implementation whose head or trait arguments hold a refused type has
no key: it is compared with no other implementation and is not asked whether
its parameters can be recovered ([T-Impl]). A callable type holds the types of
its parameters and its result, so a head applied to `fn(x: ) -> UInt8` holds
a refused type. An initialiser under an annotation that was refused, at module level, in a
function or as a parameter's default, is checked as one with no annotation:
`let x: [UInt8; true] = [1, true]` is reported for its elements disagreeing,
and nothing is held against the type the annotation would have named. A type
only the annotation could have settled, as `.None`'s or `[]`'s, is not
reported as missing. A constant's initialiser is still a constant expression
([T-Const]), which is asked of its form and not of its type. A type whose arguments stand past the limit
is refused with them, wherever it is written, so it is not reported for the
arguments it lacks ([T-Bound]), and a derive naming it as a source is not
reported for the variant that source would need ([T-Derive]). A name written
inside a refused type, the head of the refused level included, counts as used
as one in a refused expression does: a type, an alias, a type parameter or an
import named only there is not [N-Unused] or [M-Unused], and is resolved for
no other purpose. Only a name in a type position counts: a callable type's
parameter name, a member written after a dot and a function written where a
type is are not uses of a declaration spelled the same, while any name in scope
counts inside an array's length. A declaration the program never writes is
still unused. A
control header stops at the brace that opens its body, so the body is still
read.

**[S-Paren]** A parenthesised expression or type, and a tuple, is closed.

**[S-Tuple]** A tuple has at least two components and at most eight, in a
literal `(a, b)`, a type `(A, B)` and a pattern `(a, b)`. `(x)` groups `x` and
is not a tuple; `(x,)` is refused; `()` is the unit value and type, the tuple
of no components. A component of a literal is an expression, of a type a type,
and of a pattern a pattern ([S-Match]). Components are separated by commas, and a
trailing comma is accepted after the second component or later.

**[S-Brace]** A block is closed.

**[S-Params]** A parameter is a name, or a label followed by a pattern,
optionally preceded by a convention: `count: UInt8`,
`sink entry (position, name): (UInt64, Str)`. The order is convention, name or
label and pattern, `:` and type, `=` and default. The label is the parameter's
name for everything outside the body: a named argument writes it, a positional
one fills it, a borrow contract names it, and a hover or a type to write spells
the parameter by it. The pattern takes the argument apart where the body
begins, and its binders are locals of the body; the label declares nothing
there, so a body naming it is [N-Undefined]
([ADR 0242](adr/0242-a-parameter-may-carry-a-label-and-a-pattern.md)).

The pattern is a tuple, struct or newtype pattern, the heads a destructuring
`let` takes, with parts of the full pattern grammar ([S-Match]). Whether a name
before `(` or `{` is a label or the type a pattern names is decided by its case
([N-Case]): `entry { x, y }` is a label and an inferred struct pattern,
`Point { x, y }` a struct pattern alone. A second name after a label,
`entry e: T`, is refused: a parameter has one name.

A lambda reads its parameters the same way, and its label is optional: a
lambda parameter may be a pattern alone, `|sink (i, x)|`, which a call through
the lambda fills by position. A declaration parameter's pattern needs a label;
one written without is refused, with the label to write as help, and is
otherwise read as written, so its binders are declared. A pattern stands only
where a body begins: a structural callable type, a trait operation without a
body, the receiver `self`, and a projection's or traversal's parameter refuse
it and read the parameter under its label.

A pattern parameter's type is its annotation, or for a lambda the type the
expected callable supplies at its position; the pattern is checked against it
as `let pattern: Type = argument` is, so a pattern over a bare type parameter is
[T-Mismatch], and one that misses a value is [T-Refutable]. The convention
decides how the pattern takes the argument apart, as it does for a `let`:
`sink` moves each part into its binder, so a linear part must be settled there;
`read`, the default, lends each part from the caller's argument, which stays
whole; `inout` lends each part writably. A default is a constant argument and
is taken apart like any other. Each binder is held to [N-Unused]; `_` discards
a part.

A declaration or structural callable parameter has a type separated by `:`. A
lambda parameter may omit its type only when an expected structural callable
type supplies it position for position. The lambda chooses its own local binder
names; conventions and defaults must match the contextual parameters. Direct
closure calls use those local names; calls through a structural callable or
generic callable requirement use the labels written where the callee was
declared ([T-Mismatch]). An omitted convention means `read` in every parameter
list; it does not inherit another convention from context.

**[S-Lambda]** A lambda opens and closes its parameter list with `|`, with `||`
as the empty list in prefix position, and is followed by one expression or
block body. A capture list may precede the parameter list:
`[threshold] |item: UInt8| item > threshold`. Capture declarations are
comma-separated `name` or `alias = place` entries in brackets; an omitted
capture convention means `read`. Explicit `read` before a capture remains
valid. An explicit invocation convention precedes and requires a capture list,
which may be empty. An omitted invocation convention means `read`, with or
without captures. Captures and parameters occupy the closure body scope;
capture sources are evaluated in the enclosing scope. `sink name` or
`sink alias = expression` initializes an owned capture, and `inout name` or
`inout alias = place` lends a place to the closure. An invocation convention
may be `read`, `inout`, or `sink`; capture conventions are `read`, `inout` or
`sink`.

Each lambda expression declares one source identity and therefore one unique
static closure type. Two identical spellings at different source positions are
different types. Inside a generic declaration that identity is applied to the
enclosing concrete type arguments, so each reachable enclosing instantiation
has its own concrete closure type and generated body. A lambda declares no type
parameters of its own.

**[S-Args]** An argument may name its parameter as `name` `:` `expression`.
Positional arguments form a prefix in declaration order. After the first named
argument, all remaining arguments must also be named. A misplaced positional
argument is diagnosed and retained in the parsed call; the parser does not
guess which parameter it intended.

**[S-Default]** A parameter may follow its type with `=` and an expression,
providing a default when a call omits that argument. `read` and `sink`
parameters allow defaults: a default is a constant that owes nothing
([T-Default]). An `inout` parameter takes none: a default is a constant, a
place that cannot be written, and what the callee wrote to an omitted argument
no caller could read. An argument the caller does write may be a value that is
not a place ([O-Temporary]). Defaulted
parameters form a suffix: every parameter after the first default must also have
one. A default on the wrong convention is diagnosed at its own `=`. A required
parameter after a default is diagnosed at the nearest earlier `=`. Both errors
preserve the parsed parameter list.

A default in a structural callable type is part of that type after it is
folded. Presence remains distinct from absence, while two constant expressions
with the same value name the same default.

**[S-Match]** A `match` contains a scrutinee and a brace-enclosed,
comma-separated list of arms. Each arm is a pattern, `=>`, and an expression.
A pattern is a variant name with an optional parenthesised list of patterns, a
type name with a braced list of `field: pattern`, a tuple pattern `(a, b)`
([S-Tuple]), a literal (an integer, a string, `true` or `false`) or range, or
`_`. The patterns inside one -- in a
variant's or newtype's parentheses, a tuple's components, or after a field's
`:` -- are patterns of the same grammar, so `Some((name, port))`,
`(Some(a), None)`, `Ok(Point { x, y })` and `Err(Read(Limit))` are patterns
([ADR 0224](adr/0224-a-pattern-nests-wherever-a-binder-stands.md)). Inside a
pattern a bare name is read by its case ([N-Case]): a lowercase name or `_`
binds the part it stands at, and a capitalised one is a variant, matched with
its payload unnamed. An inferred struct pattern `{ a, b }` may stand inside
another pattern. A part is a pattern and never an expression: nothing compares
a part against a value but a literal or a range.

```
match load(step) {
    Ok(Some(value)) => value,
    Ok(None) => 0,
    Err(Read(Limit)) => 1,
    Err(Read(Closed)) => 2,
    Err(Parse(_)) => 3,
}
```

A range-pattern bound must be an optionally negated integer literal, a string
literal, or a name: either bare or a path to a declaration's constant
([ADR 0059](adr/0059-one-table-answers-both-questions-about-a-constant-expression.md)).
Other forms violate [S-Range], as do chained ranges and open range ends. Both
`0..=9` and `9` normalise to closed intervals. For integer matches, [T-Cover]
reports uncovered intervals. [T-Unreachable] reports an arm covered by earlier
arms, an empty backwards range, or a `_` after intervals that cover the whole
type. A pattern interprets a range as an interval, so backwards bounds match no
values; after `in`, the same bounds describe a downward walk.

A string literal used as a range end, in an expression or a pattern, converts
to its Unicode scalar number if it contains exactly one scalar. The expected
integer type determines the result type, with the same default as an integer
literal when context supplies none. Thus `"a"..="z"` denotes that letter
range. A literal containing more than one scalar remains `Str` and causes
[T-Mismatch] for the range. This conversion applies only at a range end: a
string literal standing alone in a pattern is `Str`, which over an integer is
[T-Mismatch]. No pattern compares text; over `Str` outside its module a literal
is refused at any depth by [M-Opaque], as the `match` taking one apart is.

`match read` observes the scrutinee without taking it apart: the value is
lent, as with a parameter's `read` convention. `let read` applies the same
lending to one irrefutable pattern over a place ([S-Destructure]).

**[S-Enum]** An enum declares a name and a brace-enclosed, comma-separated
variant list. Each variant is a name optionally followed by a parenthesised,
comma-separated list of payload types. A trailing comma is allowed. A variant
construction supplies its payload, as in `Shape.Circle(3)`, using the same form
as the declaration.

**[S-Struct]** A struct declares a name and a brace-enclosed, comma-separated
field list. Each field is a name, `:`, and a type, optionally preceded by site
metadata and followed by a default expression for a consuming derive. A
trailing comma is allowed.

A type's braces contain only its representation. A function among its fields
is diagnosed with a reference to `impl`, where behaviour is declared
([§3.8](#38-visibility)). A field or variant takes no visibility or declaration-policy attribute
of its own: the type's reaches its parts. Site metadata on a struct field
is separate from those policy attributes. Each such misplaced member is
diagnosed where it is written, and the parts after it are still read.

**[S-Field]** A field requires a name and an explicit type; there is no
initializer from which to infer one. A field default written with `=`
provides metadata to a structural template. It does not change the
construction rules of struct literals. An unconsumed field default is
[T-Reflection].

**[S-Mutation]** A place passed to an `inout` parameter must carry `&`; an
argument to a `read` or `sink` parameter must not. A value that is not a place,
such as a closure written in the call, a structure literal or a call's result,
is passed to an `inout` parameter without `&`: it is lent as a temporary that
ends with its statement ([O-Temporary]), so no place of the caller's can change
and there is nothing to mark. `visit(&counting)` lends the caller's `counting`;
`visit(|x| x > 3)` lends a temporary; `visit(counting)` is refused, so a
forgotten marker never changes a copy. `&` marks possible mutation and the
associated exclusivity requirement at the call site. It does not take an
address or create a reference; the language has no reference values. `&` is
written in four places: before an argument, before a postfix call whose
receiver is `inout` (below), before the invocation of a callable that is
`inout` (below), and at the head of a plain `for`, `for x in &it`, where it
marks the iterator the walk advances ([T-For]).

A postfix call whose receiver is `inout`, `inout self`, marks the receiver by
writing `&` before the call: `&counter.bump()` and `&list.push(x)` pass
`counter` and `list` for mutation exactly as `Counter.bump(&counter)` and
`Vec.push(&list, x)` do. The receiver is the place written before the
operation's name, so `&a.b.push(x)` lends `a.b` and `&items[0].push(x)` lends
`items[0]`; it must be a writable place and is exclusive during the call like
any argument passed `&`, so `&list.push(list.length())` is [N-Aliased]. An
`inout` receiver called without the marker, `list.push(x)`, is refused with the
marked spelling as the fix. A receiver that is `read` or `sink` takes no
marker: `&list.length()` is refused as `&` on a `read` argument is. The marker
binds to the first call after it, so in `&list.first().push(x)` it marks the
receiver `list` of `first`, and `push` takes what `first` returned. An `inout`
receiver that is not a place, such as the result of `fresh()` or of
`list.first()`, is lent as a temporary like any such argument, and the call
takes no marker: `fresh().bump()` changes a value that ends with the statement
([ADR 0170](adr/0170-a-marked-postfix-call-lends-its-receiver.md),
[ADR 0267](adr/0267-an-inout-parameter-takes-a-temporary.md)).

Mutable callable invocation is `&callback(arguments)`. This marks the
invocation, not its resulting value as an inout argument: `inspect(&callback())`
passes the result normally. The marker binds to the first invocation after its
callable place, before arithmetic and following `?` suffixes. The callable
place must permit mutation and remain exclusive during the call. Read
invocation may be requested through this mutable interface; sink invocation
cannot. An inout callable cannot be invoked without the marker. A callable held
in a field is invoked through the selection in parentheses,
`&(machine.step)(input)`, since `&machine.step(input)` is a postfix call and
marks the receiver `machine` of an operation `step`.

**[S-Break]** `break` and `continue` appear inside a loop. Both name the
nearest enclosing loop of either kind, so a `break` inside a `while` nested in
a `loop` leaves the `while`. A closure's body is a function of its own: a
`break` or `continue` written in it cannot reach a loop outside the closure,
and its `return` and `?` leave the closure, not the loops around it.

Match arms may contain bare `break`, `continue`, or `return` without a block.
The arm's comma terminates the jump; it does not introduce an operand.

**[S-Chain]** Comparisons are not chained. `a < b < c` is not a program,
because the second comparison would be against the `Bool` the first produced.

**[S-For]** A `for` binds one name, or a tuple pattern of names, to elements of
a sequence: `for x in xs { … }` or `for (i, x) in xs { … }`. `in` separates the
binder from the sequence.

**[S-Range]** `..` and `..=` have the lowest precedence among value-computing
operators and cannot chain. `0..9..18` is invalid; neither `(0..9)..18` nor
`0..(9..18)` has a supported meaning. Both endpoints are required. Open ranges
such as `..b`, `a..`, and bare `..` have no consumer and are diagnosed at their
source location.

Parsing never fails. Where a construct cannot be parsed the tree records an
error node covering that region and parsing resumes at the next statement, so
one malformed construct does not consume the rest of the file
([ADR 0003](adr/0003-infallible-frontend.md)). A region already reported
produces no further diagnostic.

## §3 Names

**[N-Undefined]** A name refers to the nearest enclosing binding of that name
declared before it. A name with no such binding refers to nothing. A
parameter's label is not a binding of its body ([S-Params]): naming it there
refers to nothing, and the report shows the pattern that holds its parts.

**[N-Unused]** A binding must be referred to, and so must a function: both are
declarations. A name beginning with `_` declares the value deliberately unused;
the prefix marks intent only, so such a name may still be referred to
([ADR 0014](adr/0014-unused-declarations-are-errors.md)). `main` is exempt,
because the runtime calls it. Public declarations and members are exempt.
An internal declaration or member must be referred to when its owning root
is the primary root and all of that root's sources were loaded. Checking a
library by its root directory loads all of its own modules. Checking an
individual module or a consumer can leave sibling callers unloaded
([ADR 0331](adr/0331-library-internal-exports-may-have-unloaded-callers.md)).

A declaration determines whether a name refers to a local, a parameter, a
constant or a function; the syntax represents these uses uniformly
([ADR 0023](adr/0023-one-symbol-space-and-two-phase-resolution.md)). Whether a
name can be called or used as a value depends on the callable rules below.

A function is visible throughout the program, including before its
declaration, which permits mutual recursion. Parameters and locals are visible
only within the body that declares them.

**[N-Duplicate]** A name may be declared once. A duplicate is diagnosed at the
second declaration; later references retain the first declaration. Constants
and functions accessed through a type share its namespace, so a constant and a
function cannot have the same name. Associated constants have no separate
namespace.

A test binds no name, so it is never a duplicate of a declaration. Two tests
of one module are named by different strings, compared as the strings they
decode to, wherever in the module each is written ([S-Test]); a second is
reported where it is written, beside the first. A name [S-Test] refuses names
no test, so it takes no part in the comparison.

A prelude name is not declared by the module that sees it, so a module's own
top-level declaration or `use` of that name shadows the prelude's in that
module rather than duplicating it ([§3.7](#37-modules)). Two such declarations
in one module are still a duplicate. A primitive type name is not a prelude
name, and redeclaring one remains a duplicate.

Type-parameter names must be unique within a declaration's parameter list,
whether on a function, type, trait or implementation. A value parameter list
names each parameter once too, whether it is a function's, a signature's or a
closure's, and a closure's capture aliases share its list. A pattern binds
each name once, whether it is a tuple pattern, a struct pattern, a variant's
payload or a `for` binder. In each case the first of a spelling keeps the name
and the second is reported where it is written. `_` binds no name, so any of
these lists or patterns, type-parameter lists included, may hold it any number
of times.

**[N-Case]** A declared name starts in the case its kind requires
([ADR 0189](adr/0189-a-names-case-is-part-of-its-kind.md)). A type, a trait,
an associated type, a variant and a type parameter start with an ASCII capital
letter: `struct Point`, `trait Sized`, `type Unit`, `alias Pricing`, `Light`,
`[T]`. Every other name starts with a lowercase ASCII letter: a function, a
projection, a traversal, a field, a parameter, a length parameter
(`[let n: UInt64]`), a module constant or a constant
an `impl` declares, the name an `import` binds, and every name a body binds (a
local, a pattern's binder, a loop's binder, an `else` binder, a closure's
parameter and a capture alias).

A leading `_` marks a name deliberately unused ([N-Unused]) and does not count
towards its case, and neither does a digit: the case is that of the name's
first letter, so `_T` and `_2Big` are capitalised names and `_count` and
`_1light` lowercase ones. A name with no letter, such as `_` or `_1`, has no
case and is accepted in every kind. A capitalised name is never a value and a
lowercase one never a type. Because an operation and a field start with a
lowercase letter, a `.` followed by a capitalised name selects neither, which
[S-Continuation] reads.

A name is checked where it is declared, once. A name that restates another is
checked where the original is declared: a trait implementation's members and
settled types spell the trait's, a `use` spells the declaration it names, a
struct pattern's shorthand binder spells the field, and a capture written
without `=` spells the binding it captures. The primitive types are named by
the compiler rather than declared, and are capitalised. So is the one member
the compiler provides: a structural template's component descriptor has `Type`,
which names the component's type and is read only where a type is written.

Every element of an import's path names a module, its directory, and is held to
the same case as the name the import binds: `import Sub as sub` is refused at
`Sub`.

The diagnostic names the kind and suggests the name respelled. A capitalised
spelling joins the words of a snake-case name (`not_found` becomes `NotFound`),
keeping a `_` between two digits (`x86_64` becomes `X86_64`). A lowercase one
separates the words of a capitalised name (`MakeThing` becomes `make_thing`,
`XMLHttpRequest` becomes `xml_http_request`, `IPv4Addr` becomes `ipv4_addr`) or
lowercases one written wholly in capitals (`MAX_SIZE` becomes `max_size`). A
respelling that no program can declare, such as a reserved word or `Self`, is
named but not offered, and so is one that would be declared twice where the name
is (in its module, among its type's members, or in the list of fields, variants
or type parameters it was written in), since accepting it would trade this error
for [N-Duplicate], and so is an `export`'s respelling that names a symbol the
runtime owns or calls, which [M-Export] would refuse. A rename refuses a new name in the wrong case for the same
kind, with the same respelling.

**[N-NotCallable]** Only a function or a value whose type carries a callable
signature may be called. A unique closure type carries its lambda's signature;
a structural `fn` value carries its exact signature; a type parameter carrying
a structural callable bound carries that signature until an instantiation
supplies its concrete callable type; and `mem.Closure[S, A]` carries `S`,
whose defaults and conventions its calls follow, with the labels written in `S`
where the closure was declared.

**[N-NotAValue]** A local, a parameter, a constant and a pattern's binder name a
value. So does a function, wherever an expression is written: its name is a
value of a structural `fn` type whose calls are indirect. An `extern` and a
projection are not values: an `extern`'s body is outside the program, and a
projection names a place that a bracket reaches. A test is named by a string,
so no expression names one.

A function is a top-level function with a body and an ordinary result. A public
function reached through a module and an `export` referenced within its own
module are values on the same terms. So is a function with a body declared in
an inherent implementation, reached through its qualified path
(`Inventory.list`, `stock.Inventory.list`). A method is a value with its
receiver as the first parameter, carrying the receiver's convention: `inout
self: Inventory` becomes an `inout` first parameter. So is a trait's operation,
reached through its trait (`Priced.cents`), with `Self` among its parameters.
Calling any function directly remains a call to its declaration rather than a
conversion followed by an indirect call.

A function is written over type parameters: its own, a generic inherent
implementation's head parameters, a trait operation's `Self`, and its trait's
parameters. Which instance a value names is settled in one of two ways.

Where one exact structural callable type flows inward, the value converts to it
at once. Its declaration signature must satisfy that contextual interface,
comparing outer parameters by position while allowing their names to differ.
Its result dependencies must fit the interface's `carries` upper bound, as for
a callable bound, so a function carrying fewer parameters than the interface
allows converts; retention contracts and the invocation convention must match
exactly. Matching the declaration's parameter and result types against the
interface selects every type parameter, list by list, and each selected
argument satisfies its bound. A parameter the interface leaves unselected is
[T-Infer]; two different types for one parameter are [T-Mismatch]. Conventions,
defaults, nested callable types and dependency effects retain their checks.

Where none does, the value has its declaration's signature (conventions,
defaults and contracts) and calls through it use the declaration's labels:
`let increment = add_one` holds a `fn(read UInt8) -> UInt8`, called
`increment(value: 1)` as the declaration is. Labels are not part of a type
([T-Mismatch]), so the value fits wherever a `fn` type naming its parameters
differently is written. Each type parameter of the signature is an **open
type**, settled by the value's uses as an open integer is ([T-Literal]): on the
first type it must equal, whether an argument of a call through the value, the
parameter or annotation the value flows into, or another open type it meets,
which it then becomes one with. An open type met by an open integer must be an
integer, and falls back to `Int64` with it when its body finishes. Settling is
equality; a type that later meets a different one is refused under that site's
own rule. A parameter still open when the body finishes is [T-Infer], and the
report names the parameter and the function type to write for it. Each settled
parameter must satisfy its bound, as [T-Bound] requires of a call. An argument
that was itself refused settles nothing, and the open type it met is not
reported again.

A trait operation's `Self` must implement the trait once it is settled. The
value names that implementation's member. Where `Self` settles to a type
parameter, the member is selected when the enclosing function is instantiated,
as a call through the trait's is. A settled reference written in the
operation's signature (`Self.Unit`) is read once `Self` is settled. An
operation the compiler provides, such as `Equatable.equals` at `UInt8`, is a
value like one a program writes. A member of an implementation of a trait is
reached only through its trait.

A lambda and a function value meet at the function's type: an `if` whose arms
are a name and a lambda gives the lambda the name's type, in either order.

A single-payload enum constructor also names a value in a structural callable
context. `Failure.Parse` selects its result explicitly; `.Parse` selects it from
the contextual callable result. Its parameter consumes the payload with `sink`;
`read`, `inout`, stable-address parameters and defaults are not admitted. Enum
payloads declare no parameter name, so the constructor adopts the contextual
name and named calls use that name. Payload and result context must determine
all enum type arguments and satisfy their bounds; where the payload parameter
and the result give one argument different types, the constructor is
[T-Mismatch]. The enum identity must already be known from the result head;
selection never searches enum declarations by variant name. A callback's known
payload can determine open arguments of that result before the enclosing call
finishes inference.

The constructor transfers its payload's owner dependencies into the selected
variant. Its promised callable contract must cover those dependencies; a
borrow-bearing payload cannot satisfy `carries()`. A contract targeted to the
selected variant is permitted. The resulting value uses the existing structural
callable representation and ordinary consuming-call rules. Nullary and
multi-payload constructor values are not admitted. Direct enum construction
keeps its ordinary rules.

`extern`s, types, traits and modules are not values and cannot be used
as standalone expressions, whether compiler-provided or user-declared: name
resolution checks the declaration's kind, not its spelling. Such a name has no
value type, so [T-Discard] does not apply to it; a function named alone as a
statement is a value, and dropping it is [T-Discard].

A namespace may still qualify a name: `Colour.Red` selects a variant without
using its enum as a value. The selected declaration must itself be a value when
used in a value position. `Measure.Item` selects an associated type, which is
not a value; `Measure.of` selects a trait operation, which is.

**[N-NotAType]** Only a type may have an `impl`. An invalid target is diagnosed
at the header rather than at every member.

A type argument named in brackets before a call must likewise be a type, and
so must a name written where a type is: `let x: n`, where `n` is a length
parameter, is diagnosed at `n`. A bracket argument that reads as a length,
such as `3` in `"7".parse[3]()` or a local `count` in `nothing[count]()`, is
[T-Bound] where a type parameter is declared. A named
literal's head must name a type. A local, function, trait or module written
there is diagnosed once at the head; it is still a use of that declaration, so
it is not also undefined or unused.

**[N-TypeAlias]** `alias Name = T` declares another name for the type `T`
([ADR 0194](adr/0194-an-alias-names-a-type-that-exists.md)). The alias is not a
new type: wherever a type is written (an annotation, a parameter, a result, a
field, a variant's payload, a type argument, a bound's argument, an array's
element) writing the alias writes `T`, with `T`'s identity and capabilities.
`alias Pricing = fn(cents: UInt64) -> UInt64` makes
`Closure[Pricing, SystemAllocator]` and
`Closure[fn(cents: UInt64) -> UInt64, SystemAllocator]` one type. `type Name = T`
is the declaration that makes a distinct type.

`T` is read in the module that declares the alias, so the names in it are the
ones that module can write. An alias is private, `internal` or `pub` like any
declaration ([M-Vis]); `pub alias` is reached as `module.Name` or brought in by
`use`. Like a re-export, an alias may preserve or narrow the reach of what it
names but not widen it: `pub alias Leak = Secret` over a private `Secret` is
[M-Vis] at `Secret`. It declares no representation, so `opaque`, `export` and
the type attributes are refused ([S-Entry], [M-Export]), and it is capitalised
([N-Case]).

An alias may declare type parameters, `alias Step[T] = fn(value: T) -> T`, each
with the bounds a declaration's parameters take. Writing `Step[UInt8]`
substitutes the arguments for the parameters in `T`, and the arguments must
meet those bounds ([T-Bound]). A settled reference `T` writes over a parameter
is settled by the argument: with `alias Read[M: Measure] = M.Reading`,
`Read[Celsius]` is the type `Celsius` settles `Reading` to, in an
implementation's head and a derive's argument as in an annotation. An alias is written with as many arguments as it
declares parameters, less those with a default ([T-ArgumentDefault]), so `Step`
alone and `Meters[UInt8]` are [T-Bound] as they would be for a structure. Every
parameter must appear in `T` ([N-Unused]), and `phantom` is refused
([T-Phantom]).

The alias is the same type in every other position a type's name is written. A
named literal's head and a pattern's head may be an alias, so
`Spot { x = 1, y = 2 }` builds a `Point` where `alias Spot = Point`. An alias
heading a pattern takes apart only the type it writes, its arguments included:
`Bytes { a, b }` with `alias Bytes = Pair[UInt8, UInt8]` refuses a
`Pair[UInt16, UInt16]`, and `let Fixed { a, b } = pair` with
`alias Fixed[T] = Pair[T, UInt8]` settles `T` from the value and refuses one
whose second argument is not `UInt8` ([T-Mismatch]). A call on an alias is the
call on its type: `Points(3)` constructs a `Score` where `alias Points = Score`
names a newtype, and `Cents(x)` converts where `alias Cents = UInt64`. An alias
of a generic newtype constructs the application it writes, so `CustomerId(3)` is
an `Id[Customer]` with no annotation where `alias CustomerId = Id[Customer]`; a
generic alias takes its own parameters from the expected type and refuses one
that writes a fixed argument differently ([T-Mismatch]). A path through an alias
reaches what its type holds, at the alias's arguments: `Maybe.Some(3)` is an
`Option[UInt8]` where `alias Maybe = Option[UInt8]`, and
`Bytes.new_in(allocator)` opens the `Vec[UInt8, A]` an alias names. A generic
alias at the head of a path takes its parameters from the call: with
`alias SysVec[T] = Vec[T, SystemAllocator]`, `SysVec.new_in(allocator)` is
`Vec[?T, SystemAllocator].new_in(allocator)`, and `?T` settles from the expected
type or an argument as `Vec.new_in`'s does. What the alias writes is fixed, so
a call whose arguments give another type there is [T-Mismatch]; a parameter
nothing settles is [T-Infer]; the settled arguments meet the alias's bounds
([T-Bound]); and a variant through the alias is settled by the type expected. A
path writes no arguments of its own, so `SysVec[UInt8].new_in(allocator)` is
[N-NotAValue], as `Vec[UInt8].new_in(allocator)` is. An alias of a function,
array or borrowed type holds nothing to select ([N-TypeAlias]). An alias of a
function type bounds a type parameter as the function type written out would:
`F: Step + Release` where `alias Step = fn(value: UInt8) -> UInt8`, and
`F: units.Step` names one another module publishes. A bound naming an alias of
any other type is [N-TypeAlias], and so is an alias naming a trait.

An `impl` head is the one place an alias is refused
([N-TypeAlias]): an implementation is written against the type's own
declaration, which is what coherence and `opaque` are decided by. The report
offers the type the alias names. The refused implementation adds nothing to any
type, and the refusal is its one report: a call to an operation it declares is
not reported missing as well, and the alias counts as used.

A part written through an alias is held to [T-PolyRec] and [T-InfiniteLayout]
exactly as the type it names written out would be: `v: Deeper[T]` with
`alias Deeper[U] = S[Option[U]]` grows `S`'s argument, reported where the alias
writes `S`, and `v: Again[T]` with `alias Again[U] = S[U]` holds `S` inline.

An alias may not reach itself through `T`, directly, inside an argument, or
through another alias: `alias Chain = Option[Chain]` and a pair of aliases
naming each other are [N-TypeAlias], reported once per cycle. A type that holds
itself is a `struct` or an `enum`.

A diagnostic reports the type an alias names. Where an expected type was written
as an alias, the label at that annotation or result names the alias and the type
it stands for.

**[N-Variant]** A variant is named through its enum: `Colour.Red`, or `.Red`
when context supplies the type. A bare `Red` cannot name a variant. A leading
`.` means that context supplies the type; this holds beyond enums, always
refers to a named type, and creates no unnamed type. A name at a `match` arm's
head names a variant of the subject's enum, so over a subject whose type is not
an enum, or not known to be one, it names nothing and is refused here; the
report suggests `_`, or the pattern that takes the value apart.

A postfix call can access **a type's inherent operations or operations of
traits it satisfies**. For example, `s.length()` calls an operation in
`impl Str { … }`, while `a.of()` calls one declared by a trait. Lookup
determines which kind it is. **A postfix call reaches an operation, never a
field.** Where `Door` has a field `width` and an operation `width`,
`door.width()` calls the operation and `door.width`, a selection that is not
called, reads the field. A field that holds a callable value is called through
the selection in parentheses, `(door.width)()`; parentheses around the receiver
alone, `(door).width()`, leave the postfix form intact. A field therefore never
stands in an operation's way, sealed or not: `ticket.seat()` reaches a public
operation `seat` from any module, whether or not `Ticket` has a field `seat`
that module cannot read
([ADR 0161](adr/0161-a-postfix-call-reaches-an-operation-never-a-field.md)).
The receiver is the operation's first argument and follows its convention; an
`inout` receiver is marked by `&` before the call, `&door.widen()`
([S-Mutation]).

**The type's own operation precedes a trait's.** Where the receiver's type
declares an operation the call could take and a visible trait it satisfies
declares one under the same name, the postfix form calls the type's own; the
trait's is reached written out, as `Shut.close(door)`. Importing a trait or
adding a bound can never change what an existing call runs. The call could take
the type's own operation when it is accessible from the call's module under
[M-Vis], its `impl` applies to the receiver's instantiation, and its first
parameter takes the receiver as the call passes it: from a borrowed door,
`peek(self: borrow Door)` takes the observation, `lock(self: Self)` reads the
door through it, and `open(self: Door)` takes no observation at all. An
operation the call could not take does not stand in a trait's way, and lookup
proceeds as if the type declared none: a private `close` in another module, a
`get` declared in `impl Box[UInt8]` when the receiver is a `Box[Bool]`, a
`close(code: UInt8)` inside `impl Door`, or an `open(self: Door)` called on a
`borrow Door` each leave the call to the trait's. Where no trait answers
either, the call is refused for the reason the type's own operation could not
be taken, not as an operation the type lacks: [M-Vis] for one out of the
module's reach, [T-Arity] for one taking no argument at all, and [T-Mismatch]
at the parameter for one taking something other than the receiver. Only a call
is refused so, and only a call is told of a trait out of scope that declares
the name: a selection that is not a call's callee, `let f = door.close`,
reaches a field or nothing. An operation the type declares is not a field of it
[T-UnknownField], whether or not a call could take it; the report names the
path that reaches the operation where a function is expected, `Door.close`,
qualified by the declaring module where this one does not name the type, and
says the receiver is the first argument where the operation takes one. A
receiver known only through a bound, `[T: Shut]`, declares no operations of its
own, so `item.close()` there calls the trait's
([ADR 0160](adr/0160-a-postfix-call-reaches-the-types-own-operation-first.md)).

**A bound brings its trait's operations into reach.** A trait named by a bound
on a type parameter, including every trait that trait requires, or by a `where`
clause in force at the declaration, is in scope for that parameter whether or
not the module names it: under `G: gauge.Gauge`, `G.zero()`, `level.reading()`
on a `G` value and `G.Unit` reach `Gauge`'s members with no `use gauge.Gauge`.
The bound reaches only the type it bounds, so a concrete type such as
`gauge.Tank` still reaches `Gauge`'s operations only through a `use`. A trait
reached through a bound counts with the traits in scope, so where it and
another trait answering the parameter declare the same name, the name is
[N-Ambiguous], and the report spells it through its module,
`gauge.Gauge.zero(…)`
([ADR 0187](adr/0187-a-bound-brings-its-traits-operations-into-reach.md)).

**A type's name reaches the operations of the traits it implements.** A name
written after a type's name that the type's own namespace does not hold (its
`impl` members and an enum's variants) names the operation of a trait in scope
that the type implements, with `Self` settled to that type: `Limits.default()`
is `Default.default()` at `Self = Limits`, `Money.from(1250)` is
`From.from(1250)` at `Self = Money`, and `UInt16.parse("8080")` is
`Parse.parse("8080")` at `Self = UInt16`. Any operation the trait declares is
reached this way, whatever its first parameter takes, and
`Account.of(account)` passes the account as the first argument. The type's own
operation answers first where this module may name it, so a type that declares
`default` itself reaches its own through `Tank.default()` and the trait's
through `Default.default()`, while a private `close` declared in another module
stands aside for a trait's, as it does for `door.close()`, and is refused under
[M-Vis] only where no trait answers. Where two traits in scope that the type
implements declare the name and the type declares none this module may name,
the name is [N-Ambiguous]. Where no trait the type implements declares it, the
name is [N-Undefined], and the report names a trait in scope that declares it
as the one to implement; where only a trait out of scope would answer, it is
[T-UnknownOperation] with the `use` that brings the trait into scope. A type
parameter reaches what its bounds promise the same way: `T.default()` under
`T: Default` is `Default.default()` at `Self = T`, whether or not the module
names the bound's trait, and a name no bound's trait declares is
[T-UnknownField]. A generic type takes the instantiation the expression is
expected to produce, as `let empty: Option[UInt8] = Option.default()` does.
Without a call, `Crate.default` is a function value, `Default.default` with
`Self` fixed.

Where an argument stands at a trait parameter that no argument deciding its own
type and no expectation settles, and `Self` implements the trait at exactly one
argument list, the parameter takes that implementation's argument, so the
literal in `Money.from(1250)` takes the integer type `Money` converts from.
This holds however the call is written: `x.op(1)`, `Trait.op(x, 1)` or
`Type.op(x, 1)`. Where several implementations answer, a literal settles the
one whose argument can hold its value, as [T-Literal] decides, by the rule a
type parameter bounded at several argument lists follows: `k.scale(1)` on a
type implementing `Scale[UInt8]` and `Scale[Bool]` is a call at
`Scale[UInt8]`, and `k.scale(300)` on one implementing `Scale[UInt8]` and
`Scale[UInt16]` a call at `Scale[UInt16]`. A literal fitting several,
`k.scale(1)` on that type, does not say which implementation runs and is
[N-Ambiguous]; one fitting none, and one where an implementation leaves its
trait arguments open, takes its default type. So adding an implementation
never changes silently which body a literal argument runs: a literal it also
fits becomes [N-Ambiguous]. A trait parameter no argument stands at is settled
only by what the call is expected to produce.

Importing a trait can make such a name ambiguous, as it can a postfix call: a
trait brought into scope that declares the name for the type turns an existing
`Limits.default()` into [N-Ambiguous], and the call is then written through the
trait. An import never changes silently which operation runs, and never displaces the type's own
([ADR 0186](adr/0186-a-type-reaches-the-operations-of-the-traits-it-implements.md)).

**A call may name its function's type arguments in brackets before its
arguments.** `"8080".parse[UInt16]()`, `nothing[Bool]()` and
`Shelf.empty[Str](shelf)` name the type parameters the function declares, in the
order it declares them, where otherwise the call's arguments and the type it is
expected to produce would settle them. The brackets hold type arguments where
the name in front of them reaches a function: a function named alone or through
a path, a trait's operation named through its trait or through a type that
implements it, `Crate.packed[UInt8](7)`, or an operation a postfix call
reaches. Otherwise they index what is in front of them, so `rack.steps[0](5)`
calls the element the field `steps` holds, as `(rack.steps[0])(5)` does.
Because a postfix call reaches an operation and never a field, `x.name[…](…)`
names type arguments exactly where `x.name(…)` would call an operation; where
`name` is neither an operation nor a field of `x`'s type, the call is
[T-UnknownOperation]. Behind a value, only brackets followed on the same line
by the call's `(` can hold type arguments, so `(x.items[0])()` indexes. **A
function named with type arguments and no call is the value of that instance:**
`let make = create[UInt8]` holds `create` with `P` settled to `UInt8`, and
`apply(pair[UInt8, Bool])` passes that instance where a function is expected.
The brackets are read as they are before a call, and settle their parameters
before any use of the value does. Brackets holding only types after anything
that is not a function, `values[UInt8, Bool]`, index nothing and are [T-Index].
A name that reaches nothing is reported once, as [N-Undefined] or the rule that
refused it, and its brackets are read as neither.

Naming them is optional. A call names every type parameter its function
declares or none, and one naming a different number is [T-Bound]. The
parameters of a generic implementation's head and a trait operation's `Self`
are not among them: the receiver or the path the call is written through
settles those. Arguments match parameters by position. Each argument for a
type parameter must be a type ([N-NotAType]) and must satisfy its
parameter's bounds ([T-Bound], reported at the type written); each argument
for a length parameter is a constant expression or a length parameter in
scope ([T-LengthParameter]), and a type where a length is declared, or a
length where a type is, is [T-Bound]. It
settles its parameter before any argument is read, so an argument of a
different type is [T-Mismatch]: `same[UInt8](true)` names `T` as `UInt8` and
passes a `Bool`
([ADR 0181](adr/0181-a-call-may-name-its-type-arguments.md)).

**[T-UnknownOperation]** A postfix call `x.name(…)` must reach an operation:
one the receiver's type declares and the call could take, or one a visible
trait the type satisfies declares with `Self` first. A trait a bound on the
receiver names is visible for that receiver. A field named `name` does not
answer. Where the type has one the call's module can read, the report says so,
and where that field holds a callable value it spells the call that reaches the
value, `(x.name)(…)`. Where a trait out of scope declares the name, the report
names the trait and the `use` that brings it into scope, and so does a name
written after a type's name, `UInt64.hash(seat)`, that only a trait out of
scope would answer. The `use` names the trait through a module the file imports
that declares it or passes it on, spelled as that import binds it; where no
import does, it names the module enclosing a nested library module, as `std.io`
encloses `std.io.core` and passes its public traits on, and otherwise the
declaring module, together with the `import` that reaches it. Which module that
is depends only on where the trait is declared. Where a trait in scope
declares it only for other receivers, the report names that trait. Where the
type's own implementation declaring the name has a head the receiver does not
match, `c.send(v)` on a `Chan[Recv[UInt64, End]]` where `send` is declared in
`impl[T, N: Protocol] Chan[Send[T, N]]`, the report names the receiver's type
and the head as written. A call on a
sealed type reaches no part of its representation, so it is refused under this
rule and never under [M-Opaque].

A free function is not an operation of any type, so `n.double()` does not call
`fn double(value: UInt8)`. Where a postfix call's name reaches a free function
from the call's module (its own, or a public one of a module the file imports)
the call is refused under this rule, and the report writes the call that runs
the function, `double(n)` or `scores.double(n)`, where the function's first
parameter takes the value and the arguments that settles meet the function's
bounds; otherwise it names the function without a call. A call refused so names
the function and the import, so neither is reported unused, and so does a call
on a value whose type was already refused. A call that reaches an operation of
the same name names neither, and a function or import nothing else uses is
reported unused.

**[N-Shadowed]** A warning. A trait implementation for a type supplies an
operation under a name the type declares itself and a postfix call written in
the implementation's own module could take, so postfix calls on that type reach
the type's own and the trait's is reached only as `Trait.op(x)`. It is reported
once, at the implementation's member, and does not stop the build. An
implementation for every type, `impl[T] Shut for T`, names no type to ask, so
it draws no warning even where a type it covers declares the name. A member
whose body is only a call of the type's own operation, written `Door.close(x)`
or `x.close()` with the member's parameters in order, draws no warning either:
whichever one a postfix call reaches, the same code runs. This is how a type
keeps its own operation, callable without an import, and supplies it to generic
code through a trait.

**[N-Ambiguous]** A postfix call is ambiguous when two visible traits declare
the operation for its receiver type and the type declares no operation of its
own under that name. A name written after a type's name, `Meal.blank()`, is
ambiguous when two visible traits the type implements declare it and the type's
own namespace does not hold it. Either report writes the call through each
trait, `Starter.blank(…)` and `Empty.blank(…)`, and spells a trait the module
reaches only through a bound through its module, `gauge.Gauge.zero(…)`. The
same diagnostic applies to an associated type available through two applicable
trait keys, whether exposed by visible traits on a structural base or by
bounds: either different traits or one trait with different arguments, such as
`[C: Index[UInt64] + Index[FromEnd]]`. The compiler reports ambiguity rather
than choosing a trait. An explicit trait call, such as `Measure.of(a)`,
resolves a call; for an associated-type reference, retain only the intended
bound.

**[N-Aliased]** A place mutated by one argument must not overlap any place
accessed by another argument, whether that access mutates or only reads it.
Mutation includes passing a place with `&`, assigning to it, and lending it
`inout` to a closure written in the argument, which the callee may call:
`observe(total, inout [inout total] || { … })` reads and writes `total` in one
call. Places
overlap when they share a root and one path is a prefix of the other; path
steps are treated as equal whenever they may select the same place. The check
uses only the arguments at each call site, without inference or lifetimes.
Assigning includes every compound assignment, so `pair({ value += 1; 0 }, value)`
is refused as the same call written with `value = value + 1` is. Evaluating a
lent place or an assignment's target runs the indexes along its path, so a write
made in one counts: `set(&cells[bump(&value)], value)` writes `value` beside a
read of it. A name or a field step computes nothing.

Mutation counts anywhere inside an argument. Both `f(g(&p), p)` and `f(&p, p)`
access one place twice, as does `f(p, { p.x = 9  0 })`: an assignment inside a
block still occurs within the argument. A variant's payloads and a structure
literal's values, its base included, are checked as one argument list:
`Counter { hits = next(&counter), ..counter }` mutates the place its base
reads.

An index is a path step, like a field selection. `a` is a prefix of `a[0]`, so
`f(&a[0], a)` accesses overlapping places. Two array indexes overlap unless
both resolve to different elements: `f(&a[0], a[1])` is disjoint, while
`f(&a[i], a[j])` may overlap. An unresolved index is treated as possibly
selecting any element. Indexing from the end uses the same rule: `a[^1]` and
`a[3]` select the same element of a four-element array, so `f(&a[^1], a[3])`
overlaps. Swizzle names use the same component identities as indexes:
`a.x`, `a.r` and `a[0]` overlap. A multi-component read overlaps a mutation
only when their selected component sets may intersect; `a.yz` is disjoint
from `a.x`.

For a projection, `b[i]` refers to the place selected by the implementation's
path. That place may be any part of `b`, including the receiver itself, and an
implementation may ignore the index or map different indexes to one place. Two
indexes into the same container are therefore treated as overlapping even when
both index values are known; `f(&b[0], b[1])` overlaps.

**[N-Immutable]** A binding declared with `var` may be assigned again; one
declared with `let` may not. Mutability is a property of the binding rather
than of its type.

A projected place may be written only if its implementation permits it. An
assignment through `b[i]`, or a lend through `&b[i]`, violates this rule when
the implementation declares `read self`. The diagnostic points to that `self`
convention. §4.2 defines the access limit; this rule diagnoses writes that
exceed it.

A binding shadows an earlier one of the same name. The earlier binding is
unaffected and must still satisfy [N-Unused] on its own.

An assignment names an existing binding and does not introduce one, so it
resolves by [N-Undefined] like any other name: an assignment inside a block
reaches a binding declared outside it, and a shadowing binding is assigned
without touching the one it shadows. Assigning to a binding is not reading it,
so a binding only ever assigned still fails [N-Unused]. Both binding forms
require an initialiser at their declaration.

### §3.7 Modules

A module is a directory. Every `.lin` file directly inside it belongs to that
module and sees every other file's declarations, regardless of order. The
directory determines membership; source files contain no module declaration.
A `.lin` entry that is a symbolic link to a file is a source read through the
link; one that leads to no file is not a source.

A compilation accepts a file or a directory as its entry. A file entry forms a
single-file module, so unrelated programs stored in one directory do not become
one module with multiple entry points.

```
import util.hash;
import crypto.hash as ch;
```

Dots in imports separate directories. Within the primary root, `util.hash`
names `util/hash` relative to that root, regardless of the importing module.
`std.hash` uses the standard-library root; no primary-root directory may
capture `std`. An import binds the path's last element, or the alias supplied
by `as`. An alias is required to import two paths with the same last element
into one file. The imported name is visible only in that file.

An imported name is shadowed like any other outer binding. In an expression
within the scope of a local, a parameter, a loop or pattern binder, a closure
parameter or capture, or a type parameter of the same name, the name is that
binding: inside `fn parse(text: Str)`, `text.find(":")` searches the
parameter. A `let`'s initializer precedes its scope, so `let text =
text.ParseError.Syntax(0)` reaches the module on the right. An `as` alias for
the same import still reaches the module. A type path, `text.ParseError` or a
struct literal's head such as `shapes.Thing { size = 2 }`, names the module
unless a type parameter of that name is in scope, because a local names a value
and never a type. A trait path, in an `impl` header, a bound or a `where`
clause, always names the module, because a type parameter is never a trait.

**[M-Import]** An import names a root-relative directory holding at least one
`.lin` file. An import path starting with `std` names the `std` dependency, the
library whose manifest gives it the name `std`, wherever it appears. It
therefore cannot name a primary-root directory even where one has that name;
such a directory is part of its program but no import reaches it. When the root
being compiled is itself the library named `std`, the path names that root's own
modules: a package is never its own dependency. An import path whose first
element is the name of a library the importing root depends on (below) names
that library's root module, and its remaining elements a directory beneath the
library's source; a directory of the importing root spelled the same way is not
reached. A directory beneath a root that holds a manifest of its own is another
root, never a module of the enclosing one, whether or not another root has
loaded it, and an import reaching it by a directory path is refused; where it is
a library the importing root depends on, the help names the library to import
it by. Only the importing root's own manifest
decides what a first element names: a library another root depends on leaves
this root's directories of that name importable, and an import that reaches
neither a dependency of this root nor a directory of it, but names a library
another root depends on, is refused with that said.

**Dependencies.** A manifest names the libraries its root depends on, by the
name every import of each starts with and the directory holding its manifest,
relative to the manifest that writes it:

```
{ "dependencies": { "shapes": { "path": "../shapes" }, "sqlite": { "path": "../sqlite", "extern": true } } }
```

Each dependency is its own root ([M-Vis]): its `internal` declarations stay
inside it, and it may name its own dependencies, which its consumer reaches
only by naming them too. A library two manifests name is one root, so a type it
declares is one type wherever it is named; a library is identified by the
directory it sits in as the filesystem resolves it, however a manifest spells
the path to it. A library's `source` names a directory inside the one holding
its manifest, as any root's does. A dependency and its consumer are compiled together from source,
and testing a root runs that root's tests alone.

**[M-Dependency]** An entry under `dependencies` names a library this root may
depend on. Its `path` is read as the file system reads it, so a `..` after a symbolic link
leaves the directory the link names. It is refused, at the entry in the
manifest that writes it, when its `path` holds no manifest, or is a symbolic
link that leads back to itself; when that manifest does not say `"kind": "library"`;
when the library's own `"name"` is absent or differs from the entry's name;
when the name is `std`, or is written twice in one manifest; when the name
already names a library in another directory anywhere in the compilation; when
the library reaches itself through dependencies, the cycle named in the help;
when the library's `source` is not a path down from the directory holding its
manifest, or
shares modules with another root's source (both would read one module file:
they are one directory, or one holds the other and no directory below the outer
source, down to the inner one, holds a manifest, since a root's walk stops at
every directory holding one); or when the library's manifest grants `extern` to any of its modules and the
entry does not consent with `"extern": true`, or the entry consents and the
manifest grants nothing. The program links every root's `extern`
declarations, so the primary root's manifest also names every library in the
graph whose manifest grants `extern`, with `"extern": true`, however deep it
sits; the primary root's entry through which such a library is reached is
refused until it does. A refused entry is left out of the compilation, and an
import naming it reports nothing further.

Root-relative imports may form cycles. Names can refer across a cycle in either
direction, independent of declaration order. An import cycle does not imply
infinite layout; a cycle in value containment does, and [T-InfiniteLayout]
rejects it regardless of the declaring modules. A directory identifies one
module regardless of how many routes reach it.

**The prelude** is the standard library's root. Its public re-exports are in
scope in every module without an explicit import. It publishes two groups of
names. The first is what the language's syntax requires:

| Name | Syntax requiring it |
| --- | --- |
| `Str` | a string literal has this type |
| `Range` | `lo..hi` constructs this type |
| `Option` | `?` propagates this type |
| `Result` | `?` propagates this type, and an entry point may return it |
| `Display` | `{}` uses it for rendering, as does an entry-point failure |
| `Debug` | `?` in a format spec selects diagnostic formatting in interpolation |
| `Sequence` | `for` obtains an iterator through this trait |
| `Iterator` | `for` requests each next item through this trait |
| `Equatable` | `==` calls this trait |
| `Comparable` | `<` calls this trait |
| `Steppable` | `..` uses this trait to step |
| `Index` | `a[i]` accesses this trait's projection |
| `FromEnd` | an index counted from the end has this type |
| `Tuple2` | `(a, b)` constructs this type |
| `Tuple3` | `(a, b, c)` constructs this type |
| `Tuple4` | a tuple of four components constructs this type |
| `Tuple5` | a tuple of five components constructs this type |
| `Tuple6` | a tuple of six components constructs this type |
| `Tuple7` | a tuple of seven components constructs this type |
| `Tuple8` | a tuple of eight components constructs this type |

**The core vocabulary** is the second group. No syntax requires these names;
they are the traits and types most programs write in signatures and bounds:

| Name | Declared in | What it is |
| --- | --- | --- |
| `Release` | `std.release` | a value's one ordinary consuming operation |
| `Equivalent` | `std.cmp` | equality that is reflexive, symmetric and transitive |
| `Ordered` | `std.cmp` | a total order consistent with that equality |
| `From` | `std.convert` | a total conversion defined on its destination |
| `from` | `std.convert` | payload annotation requesting a conversion from its field type |
| `display` | `std.fmt` | variant annotation selecting a format for derived display |
| `Into` | `std.convert` | the same conversion called on its source |
| `TryFrom` | `std.convert` | a conversion that returns `None` when the value does not fit |
| `TryInto` | `std.convert` | the same conversion called on its source |
| `Default` | `std.default` | the value a type starts from |
| `Allocator` | `std.mem` | the source of owned storage |
| `Vec` | `std.mem` | a growable sequence owning its storage |
| `String` | `std.text` | growable text owning its storage |
| `Writer` | `std.io` | the sink `Display` and `Debug` write to, also re-exported by `std.fmt` |
| `Protocol` | `std.session` | a type naming what one end of a session does next, and its dual |

All other library names require an import of their module. Membership in the
first group follows from the syntax; membership in the second is a decision
about the vocabulary
([ADR 0179](adr/0179-the-prelude-holds-the-core-vocabulary-and-yields-to-a-module.md)).
Collections without a syntax of their own, such as `collections.Map`, and a
library area's own vocabulary, such as `http.Observer`, stay behind their
imports.

A prelude trait is a visible trait in every module that does not shadow its
name, so a postfix call reaches its operations wherever a type implements it,
and so does a name written after the type's name: `Limits.default()` and
`Money.from(1250)` need no import. Where a type declares an operation of the
same name, the type's own is called and [N-Shadowed] warns at the
implementation; where another visible trait also declares the name for the
receiver, the call is [N-Ambiguous] and is written out as `Release.release(x)`.
`Into` and `TryInto` are implemented for every type through their blanket
implementations, so a program trait declaring `into` or `try_into` makes a
postfix call of that name ambiguous on every receiver.

A module's own top-level declaration or `use` of a prelude name shadows the
prelude's binding in that module and is not [N-Duplicate]. The syntax that
requires a prelude name finds the prelude's declaration by identity, not by
name, so shadowing never changes what the syntax means: a string literal is
still the prelude's `Str`, `?` still propagates the prelude's `Option` and
`Result`, interpolation still renders through its `Display` and `Debug`, and
`==`, `<`, `..`, brackets and `for` still call its traits. A module that
shadows one of these names reaches the prelude's declaration through its
module, as in `result.Result[UInt8, Str]` after `import std.result`, and an
entry point may return that spelling.

A derive list names traits as every other name is written, so where a module
declares its own `Release`, `@derive(Release)` names that trait and the
standard library's is written `@derive(release.Release)`. A derived
implementation reaches the prelude's declarations by identity: a module that
declares its own `Result` or `Option` still derives `Debug`, `Display` and the
other standard traits.

**[M-Embed]** An embedded path names a regular file inside the root of the
code that writes it. The path is relative to the directory of the writing
file, and is one or more names separated by `/`. It may begin with a run of
`..`, each naming the directory above, but may not climb above the root: the
directory holding the program's or library's `linea.json`, or, for a file no
program's source holds, the file's own directory. A program whose source sits
in `src` therefore embeds `../templates/page.html` from `src/main.lin`, and the
standard library embeds only files under its own directory. The path is
refused when it is empty, begins with `/`, has an empty part (`a//b`, `a/`),
holds a `.` part, a `..` after another name, a backslash, a NUL byte or a `:`,
or climbs above the root. It names no file when no entry is spelled exactly as
it is, byte for byte, including letter case on a filesystem that ignores case;
when any directory on the way, or the file itself, is a symbolic link; when it
names a directory or anything but a regular file; and when the file holds more
than 16 MiB (16 777 216 bytes), which is refused before the file is read.

Because no link below the root is followed, a path whose spelling stays inside
the root stays inside it on disk. The root's own directory is not inspected, so
a program reached through a link above it is unaffected. A file is read once
per compilation however many expressions name it, and the code emitted for a
program depends on the bytes it embeds and not on where the file sits.

**[M-EmbedText]** A file embedded with `embed` is UTF-8 text, checked as a
source file is ([S-Encoding]), because a `Str`'s bytes are valid UTF-8. A file
of any bytes is embedded with `embed_bytes`.

### §3.8 Visibility

A declaration is private, `internal`, `pub`, or `opaque`. Private is the
default; broader visibility must be explicit.

```
pub fn open() -> UInt8 { 1 }
```

**[M-Vis]** A private name is accessible only in its declaring module. An
`internal` name is also accessible to every module in the same loaded root. A
`pub` or `opaque` name is accessible to every importing root. The primary
program or library, the standard library and each dependency library are
distinct roots; sharing a compilation or filesystem ancestor does not merge
them. Visibility is checked at qualified accesses such as `a.open()`, where an
import binds `a`.

`pub use m.Name;` binds and re-exports an imported module's public declaration.
`internal use m.Name;` exposes it to modules in the same root. Both bind the
original declaration as an alias, preserving its identity and nominal type
regardless of which spelling is used. A re-export cannot rename its target: it
always binds the path's last element.

Visibility is checked at each `use`. An alias may preserve or narrow its
target's visibility, but cannot widen it. Re-exporting a private name or using
`pub use` for an internal name violates [M-Vis]. A missing declaration or an
unimported module violates [M-Import].

Public re-exports are exempt from unused-name checks because they provide
access for unloaded roots. Private and internal aliases are checked.

**[M-Entry]** A library declares no entry point. A root whose manifest names it
a library and which declares `main` is refused where the `main` is written,
`pub fn main` included; so is a dependency whose root module declares one. This differs from [S-Entry], which requires a program
entry point.

A manifest's `"source"` names the directory its root's modules sit in, relative
to the manifest, by a path down from it: not absolute and with no `..`
component, so every reader joins the same components and the filesystem
follows them, links included, to one directory. Absent or
empty, it is the manifest's own directory. A source of another shape stops the
command before anything is checked.

A manifest says what its root is: `"kind"` is `"program"` (the default) or
`"library"`; `"name"` names a library, and the name `std` makes the root the
standard library every program depends on, so only a library may take it;
`"extern"` lists the modules granted [M-Extern]'s capability, each spelled as
an import inside the root names it (`"store"`, `"io.core"`), with `"."` for the
root module. A grant of another shape, or one naming a directory of the root
that holds no source, stops the command before anything is checked. The
standard library's manifest is
`{ "kind": "library", "name": "std", "extern": ["fmt", "fs", "io.core", "mem", "net", "scalar", "time"] }`.
`"native"` lists C sources, relative to the manifest, that a build compiles
with the same `cc` at the same level and links into the program, and `"link"`
lists libraries the build links, each a name `cc` takes after `-l`
(`["sqlite3"]`). `"headers"` lists C headers as `#include <...>` takes
them (`["sqlite3.h", "store/shim.h"]`): a relative path ending in `.h` with no
`..`, searched first in the manifest's directory and then on the C compiler's
include path. The `native` sources and the headers are the root's C
declarations, which [T-ExternPrototype] holds its `extern` declarations to.
Each requires an `"extern"` grant, since only a granted module can call what
they build or declare. A library may name both, its sources relative
to its own manifest: a program builds and links the C of every root it loads,
its own first and then each dependency's in the order the dependency graph
numbers them; a source named twice is built once, and libraries keep each
manifest's order, named again wherever another manifest names them. A
dependency granted `extern` is loaded, and its C built, only where its
consumers consent ([M-Dependency]).
Whether a
root is the standard library is read from its manifest and never from its
directory's name or location.

**[M-Standard]** A root whose manifest names it `std` is the standard library
only where its source is the one the compiler carries: each file it loads must
hold, byte for byte, the text of the carried library's file at the same path
relative to the root, and a file that differs or that the carried library does
not hold is refused where the root is read from disk; an editor's in-memory
root keeps loading. The standard library alone may declare the runtime
functions that hand out allocations, descriptors, threads and call queues
([T-ExternRuntime]), and the checker certifies its types, so a library taking
the name with source of its own would be trusted as the standard library is.
A copy of the library's directory compiles as the library wherever it sits;
an edited copy compiles once the compiler is built from it
([ADR 0255](adr/0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md)).

A type's braces contain only its representation: struct fields or enum
variants. Behaviour is declared in `impl` blocks, which may appear anywhere in
the declaring module, with no limit on their number.

**[M-Impl]** An implementation must be declared in a module that owns its type
or trait. An inherent `impl` names only a type and therefore belongs in that
type's declaring module. A trait implementation may be written in either the
type's or the trait's declaring module.

A module may thus implement its own trait for a foreign type, or a foreign
trait for its own type. It may not implement a foreign trait for a foreign
type. A callable type has no declaring module either, so a trait is implemented
for one only in the trait's own module. Nor has an array: a trait is
implemented for `[T; n]`, over every length through a length parameter
([T-LengthParameter]), only in the trait's own module, which is how the
library gives arrays `Equatable`, `Equivalent`, `Comparable`, `Ordered`,
`Hash` and `Debug` wherever their elements have them.

Primitives have no declaring module; the standard library owns their type side.
It alone may declare an inherent implementation such as `impl UInt8 { … }`. The
loader identifies the standard library, so a program directory named `std` does
not gain that authority.

Unit is also declared by no module, but grants no type-side owner. A trait may
be implemented for `()` only in the module declaring the trait. An inherent
`impl ()` therefore has no owner and is [M-Impl], including in the standard
library.

Other modules may implement a trait for a primitive only if they declare that
trait: `impl Show for UInt8` belongs in the trait's module, never a third
module. A foreign trait's operations are reached through the trait, or through
the type's name where the trait is in scope and the type's own namespace does
not hold the name.

A declaration attribute applies exactly to the type braces it precedes.
`@opaque` controls representation access; `@linear` and `@copyable` select
ownership policy. These attributes do not affect functions, which are declared
separately; applying a representation modifier where no representation follows
violates [S-Entry].

```
struct Account {
    id: UInt8,
}

impl Account {
    pub fn open(id: UInt8) -> Account { .{ id = id } }
}
```

A type is a namespace. Its `impl` declarations are accessed through its name,
as in `Account.open(7)`, and follow [M-Vis]. Exporting the type and exporting
its members are separate decisions. `impl` has no visibility of its own; each
public member needs its own `pub`. An `impl` may be in a different file from
its type declaration because all files of a module share one namespace.

**There is no receiver.** A member sees the module's declarations and its own
parameters, just as a top-level declaration does. It has no implicit instance.
In the example, `id` inside `open` is the parameter; a bare field name would be
undefined.

A member does not enter module scope, so a type member and a module declaration
may share a name. Two members of one type may not: [N-Duplicate] applies across
all of that type's `impl` blocks.

Primitive integer namespaces expose the compiler-owned properties `min` and
`max`, each with the receiver's integer type. Concrete properties such as
`UInt8.max` are constant expressions and require no standard-library
declaration. A symbolic `T.min` or `T.max` requires Integer evidence and is
evaluated from the instantiated type's range; while `T` is symbolic, these
properties are not constant expressions or parameter defaults. Bool, the
floats and nominal newtypes do not inherit integer range properties. Declaring an
inherent member named `min` or `max` for a built-in integer violates
[N-Duplicate].

Other primitive members are declared by the standard library. Several library
modules may write inherent `impl` blocks for one primitive, and [N-Duplicate]
applies across all of them. An undeclared member violates [N-Undefined].

A trait's namespace contains its declared signatures. Implementation members
enter neither that namespace nor the type's inherent namespace. Accessing a
missing member violates [N-Undefined]. An inherent member cannot substitute for
a trait member, nor can a trait implementation supply an inherent member. A
name after the type's name that its namespace does not hold reaches the
operation of a trait in scope the type implements, as described under the
postfix rules, so an implementation can make such a name reach an operation, or
make it ambiguous where another trait already answered, but never changes what
a name the type declares means.

**A type may be named through its declaring module** in every type position: a
parameter, return type, field, variant payload, binding annotation, array
element, newtype base, type argument or argument supplied to a trait by an
`impl`. `a.T` refers to that module's `T` and is subject to [M-Vis], just like
`a.f`. The head determines the interpretation: a module qualifies the following
name, which must denote a type or receive [N-Undefined]. `use a.T` makes the
same declaration available without qualification.

An implementation's type head must be a bare name, optionally applied to type
arguments, or Unit. This applies after `impl` in an inherent implementation and
after `for` in a trait implementation. `use` brings a foreign type into scope
for that head. Trait references may be qualified in every trait position,
including before `for`, in bounds after `:`, in template and derive targets, in
supertraits and in trailing predicates.

Head lookup checks `Self` first, then an enclosing type parameter, then an
imported module. Thus `T.Item` inside `fn f[T: Carry]` resolves through `T`'s
bound regardless of neighbouring directory names. `Self` is defined by the
language and cannot be supplied by a scope.

A settled reference also uses a dot, but selects a trait member through an
implementation or bound. A path beginning with a module first selects its
declared type; any further selection must use that type's bounds. A
module-declared type has no such bounds; bounds on associated types belong to
trait declarations, which are accessed through the trait's namespace.

A newtype construction is a call naming that newtype. Qualified forms
`a.Score(9)` and `a.Score?(9)` construct the same type as the bare forms made
available by `use`, with the same `opaque` restrictions. A generic newtype's
construction takes its type arguments from the type its context expects, as
`.{ ... }` takes a struct's: a phantom parameter appears in no operand, so the
operand cannot supply them. A construction no context gives an instantiation
of the newtype is refused by [T-Infer]. Pattern heads cannot
be qualified: the matched value determines the type being destructured.

A module name is visible only as a qualifier, never as a value. Using a bare
module name as a value violates [N-NotAValue].

A `pub` or `opaque` declaration satisfies [N-Unused] because an unloaded root
may access it. Private declarations must satisfy [N-Unused] in their own
module. Internal declarations must satisfy it when their owning root is
checked with all of its sources.

### §3.9 Opaque types

`opaque` exports a type's name while hiding its representation. Outside the
declaring module, values may be held, passed and returned, but cannot be
constructed from their parts, destructured, or inspected through those parts.

```
@opaque
struct Account { id: UInt8, balance: UInt8 }
```

**[M-Extern]** An `extern` declaration appears only in a module that its root's
manifest lists under `"extern"`; any root, program or library, may grant its
own modules. A dependency's grant takes effect only where every manifest
naming it, and the primary root's manifest, consent with `"extern": true` in
an entry ([M-Dependency]). A module the manifest does not list is refused. An
`extern` is private to its module: `pub` or `internal` on one is refused,
because another module calling C directly would be trusted with C too. The
granted module publishes ordinary functions that call it. The compiler
trusts an `extern` signature without inspecting its implementation, so the
grant bounds that trust to the modules a reviewer was told to read
([ADR 0068](adr/0068-a-declaration-may-name-a-symbol-the-runtime-provides.md),
[ADR 0171](adr/0171-the-standard-library-is-an-ordinary-library.md),
[ADR 0228](adr/0228-a-granted-module-calls-c.md)). A type marked `@unshareable`
is declared under the same grant, and one in a module the manifest does not
list is refused: only a module trusted with C can write raw storage under a
`read`, which is what makes a type unshareable
([ADR 0250](adr/0250-tasks-are-structured-through-linear-sessions.md)). A
handle marked `@shareable` is declared under the grant too, and refused
outside it: only a module trusted with C can vouch that C lets two threads
read an object at once
([ADR 0260](adr/0260-a-handle-to-a-c-object-is-not-shareable-unless-its-wrapper-vouches.md)).

**[M-Foreign]** Only a module its root's manifest grants `extern` may use
`std.ffi`: import it, call any function or method `std.ffi` declares, or take
one as a value, whatever `std.ffi` value it is handed. A trait's operation
reached through one of `std.ffi`'s implementations, such as `release` on a
`CString`, reads no C memory and is not refused. A module that is not granted may
hold such a value and pass it on, which reads nothing. A granted module also
publishes none of its types, as an earlier and plainer report: no function that
is not private names one in its signature, no `pub use` or alias names one, and
no struct or enum whose representation another module can reach holds one in a
field or payload.
`std.ffi` holds what crosses to C as an address: `Bytes` lends a view's bytes,
`CText` is NUL-terminated text, `CTextList` is C's `char **`, and `CString`
owns text with a NUL after it. A `Bytes`, `CText` or `CTextList` is a copyable
newtype over the address whose dependencies originate at the value, as a
`mem.Slice`'s do, so a contract ties it to what it views: `ffi.bytes(text)`
carries `text`, and an `extern` answering a pointer into a handle declares
`borrows(handle)`. `ffi.bytes_of(view)` lends the native representation of
initialized `UInt8` or `UInt32` slice elements and carries `view`. Their
operations trust what C supplied, such as a length,
which is why they stay inside the module the grant names
([ADR 0228](adr/0228-a-granted-module-calls-c.md)).

**[M-Export]** An `export` declaration designates exactly one concrete foreign
ABI entry point. Six declaration forms are excluded.

- Only a **function** can provide an entry point; an `export` on a type,
  constant or trait cannot.
- A **generic** has no concrete entry point before instantiation.
- A **program** is entered through the compiler-generated wrapper for `main`
  and provides no foreign interface.
- An **`extern`** imports a trusted signature rather than defining a body to
  publish.
- A **`test`** is called by the compiler and omitted from shipped artefacts.

An export must also be in a library's **root module**, the interface available
to foreign callers; modules below it cannot be named externally. An export
below the root is diagnosed where declared. The published symbol uses the
declaration's name, matching the C header, and omits the prefix applied to
other Linea-defined symbols, so it must not be a symbol the runtime owns:
any name in the runtime's `linea_` namespace, its public functions and the
version marker every program references included, or one it defines outside
that namespace, such as `main`. Nor may it be a symbol the runtime calls
without defining, such as the C library's `free` or `calloc`: a C host links
one definition of each name, so the export would replace the function the
runtime calls. That set is the union of the runtime's undefined symbols on
every target it is built for (macOS and Linux, on aarch64 and x86-64), so an
export means the same whichever machine compiles it.

A dependency's `export` is not exported. Only the root being built publishes C
symbols, so an `export` in a library a program depends on gives that program's
artefact no C-visible symbol: the program calls it as an ordinary `pub`
function, and none of these rules is asked of it. Building the library on its
own publishes it.

**[S-Export]** An `export` does not sit in an `impl` or a trait declaration. It
has a dedicated diagnostic, as [S-Test] does, so the restriction is not
obscured by a generic message about permitted members. An export names a module
entry point; a member is accessed through its type, and a trait declares what
its implementations supply.

**[M-Opaque]** A sealed representation is accessible only in its declaring
module. Within that module, construction and representation access follow the
ordinary type rules. Linea resolves `.Forged(7)` and `.{ id = 1 }` from the
expected type, without looking up a constructor in scope, so [M-Opaque] checks
every operation that accesses a representation:

- a variant named from context, `.Forged(7)`
- a variant named through its type, `a.Key.Forged(7)`
- a payload-free variant, `.Closed` or `a.Door.Closed`, which builds a value
  by being named, including as a constant or a default
- a structure literal, `.{ id = 1 }`, including one built from a base,
  `.{ id = 1, ..other }`
- a `match`, whatever its arms name
- a field read, `x.balance`
- a field assigned, `x.balance = 1`
- a contract path naming a field or variant, as a source, `carries(x.balance)`,
  a retention destination, `retains(x.balance: y)`, or a result target,
  `carries(.balance: y)`

A contract written in the type's own declaring module may name its sealed
fields, including in a public signature. Such a contract publishes the
dependencies of those fields to callers without giving callers any access to
them, so renaming or restructuring a field that a public contract names changes
that contract. A contract never settles, moves or releases a value: outside its
module, a linear opaque value is settled only by calling that module's
functions.

A `match` checks **the scrutinee's type**, including when its arms name no
variant. Thus `match k { _ => 0 }` is rejected outside the declaring module
even though the catch-all names no part of the opaque value.

**[M-Unused]** An import and a `use` must each be referenced. This diagnostic
is separate from [N-Unused] because the remedy is removal. A leading `_` still
binds the module or the `use` target and does not exempt it. The rule covers
both importing a module and importing one name with `use`. A `pub use` is
exempt because it exposes the declaration to other modules.

A `use` that binds a trait is exempt: a method call can use a trait without
naming it (`a.acquire(n)` requires `Allocator` in scope even if it appears only
in the `use`), and these calls are resolved after name resolution. Unused
aliases of types and functions remain diagnosed. An import or `use` that names
nothing is refused by [M-Import], and is not also reported as unused.

Prelude imports are exempt. The prelude imports every library module so its
implementations are loaded and available for lookup, and a module that only
provides implementations may export no name for the prelude to reference.
Other standard-library modules must reference their imports like any other
module.

An imported module's name is subject to [N-Duplicate] like any other
declaration in the file that wrote it.

## §4 Types

An expression receives an expected type **inward** from an annotation, the
entry point's return type, a conversion or a condition. An expression that
determines its own type supplies that type **outward**.

A parameter's declared type supplies the expected type for its argument. A type
parameter settled by another argument supplies the same context: in
`same(n, 1)`, where `n` is a `UInt8`, the literal has type `UInt8`, just as it
would for a parameter declared `UInt8`.

Arguments that determine their own types settle type parameters; arguments that
need an expected type are then checked against those settled types. Argument
position does not affect this process, so `same(n, 1)` and `same(1, n)` mean
the same thing. If nothing settles a parameter, the dependent arguments use
their defaults, so `same(6, 6)` is a call over `Int64`
([ADR 0092](adr/0092-a-settled-type-parameter-flows-inward.md)).

A condition receives its expected type from the language: [T-Condition]
requires `Bool`. This expectation can settle a call's result type when its
arguments do not determine it.

A postfix call passes its expectation to its receiver through the operation's
result. In `let p: Option[UInt64] = make().unwrap()`, the receiver `make()`
leaves its `T` open, and `unwrap`'s result is what the receiver's `Result`
carries on success, so the annotation settles `T`. The operation is found on
the receiver's type as its arguments left it, its own parameters are bound from
that receiver alone, and its result is matched against what the postfix call is
expected to produce, projected through a `?` or an `else` written around the
call, as `make().map_err(f)?` is. This supplies only what the receiver's own
arguments left open; an operation whose result mentions none of it, such as
`is_ok`, settles nothing, and the receiver is reported as [T-Infer] reports any
call nothing determines.

Branch arms determine each other's types in the same way as arguments. When an
`if` or a `match` has no expected type, an arm that determines its own type
supplies the expectation for completing arms that need one, whichever is
written first. A qualified variant of a generic enum with no payload,
`Option.None`, names its enum but not what the enum holds, so it needs one: in
`match r { Ok(_) => Option.None, Err(code) => Option.Some(code) }` the second
arm settles the first. An arm of type `Never` neither settles a type nor
participates in agreement, so `if c { panic("stop") } else { n }` has the type
of `n` in either arm order. If no completing arm determines a type, the arms
use their defaults together: `if c { 1 } else { 2 }` has type `Int64`. If no
arm completes, the branch has type `Never`. When arms disagree, the diagnostic
identifies the arm that needed an expected type and points to the arm that
supplied it.

**[T-Never]** `Never` converts to every known expected type, and no type
converts to `Never`. This bottom conversion emits neither an operation nor a
value: it says that the expected continuation is unreachable. A `Never`
expression therefore satisfies an annotation, argument, result, branch or
statement position once that position's type is known.

`Never` does not settle an open type parameter. In `choose(panic("stop"))`,
another argument, a result expectation or a declaration fact must determine
`T`; if nothing else settles the parameter, the call is [T-Infer]. `Never`
written as a type argument is a type like any other: the argument
`certain: Result[UInt8, Never]` settles `E` in `certain.is_ok()` as `Never`.
Only an expression whose type is `Never` leaves a parameter open.

Arguments that name their own type settle a call's type parameters first, in
any order. A leading-dot variant, bare or applied to its payload, names no enum,
so like a numeric literal or a contextual struct literal it takes the type the
other arguments settle: `assert_eq(code, .Some(9), message)` and
`same(.Some(9), code)` both type the variant as `code`'s enum.

Every expression whose local continuation is unreachable has type `Never`:

- `return`, after its optional value is checked against the function result;
- `break`, after its optional value is checked against the loop's result;
- `continue`;
- a `loop` with no reachable `break`;
- `panic(message)`;
- a direct or indirect call whose settled result is `Never`;
- a conditional, match or block whose every path fails to reach its
  continuation.

A parameter or local declared `Never` supplies no runtime value; reading it is
itself a `Never` expression with no continuation. Control transfers keep their
destinations: `break` reaches the loop join, and `return` reaches the caller.
Their type `Never` means only that execution cannot continue after the
transfer expression
([ADR 0106](adr/0106-a-non-completing-expression-has-type-never.md)).

A function declared `-> Never` has no normal path to the end of its body. A
normally completing tail or bare fallthrough is [T-Mismatch]. A direct call or a
call through `fn(...) -> Never` ends the caller's current block.

`panic(message)` and `panic(message, at)` are the panic forms. `panic` is
reserved, cannot be shadowed, and is neither a declaration nor a callable
value. Its first argument must have the canonical `Str` type published by the
prelude, and its second the prelude's `Location`; a different type is
[T-Mismatch]. The panic expression has type `Never`. The message is evaluated
exactly once, then the location; if either evaluation does not complete, the
outer panic is not reached. Once both are available, panic writes and flushes
standard error, then aborts without unwinding:

```text
linea: panic: <message> at <file>:<line>:<column>
```

The message is written by its recorded byte length, not as a C string or a
format string, so every byte is
preserved, including a zero or newline. The file, line and column identify the
written `panic` expression, or with `at` the place that `Location` names. A
function whose panic should name its caller's line takes a parameter
`at: Location = caller` ([T-Caller]) and passes it on, as the library's
`Option.unwrap`, `Option.expect`, `Result.unwrap` and `Result.expect` do
([ADR 0305](adr/0305-a-call-site-is-a-parameter-default-the-compiler-fills.md)).
It cannot be caught and runs no deferred cleanup. Live Linear values are not leaks on the aborting path; values
consumed while evaluating the message follow the ordinary rules until the trap
is reached.

**[T-Mismatch]** An expression must satisfy its expected type. Integer types
have no implicit conversions, regardless of width or signedness.

A structural callable type is written `fn(parameters) -> Result`, optionally
preceded by `read`, `inout`, or `sink`; omission means `read`. Its identity
includes that invocation convention, the parameter count and, in order, each
parameter's convention, type, stable-address requirement, default presence and
folded default value, followed by the result type and normalized dependency
contracts. A parameter's name is not part of it: `fn(cents: UInt64) -> UInt64`
and `fn(amount: UInt64) -> UInt64` are one type, spelled in a message as
`fn(read UInt64) -> UInt64`, with a contract naming a parameter by its position
(`where carries(#1)`, where `#n` is defined with the contract rules). Every
component of identity is exact. The type has one code-pointer word of
representation and no runtime environment.

A parameter's name is a label a named call uses. A call to a declaration uses
the declaration's names. A call through a parameter, a field or an annotated
local uses the names of the type written there; through a parameter whose type
is a type parameter with one callable bound, the bound's; through a kept
closure `mem.Closure[S, A]`, those written in `S`. A call through a local with
no written type uses the names of what it was bound to (a function, a lambda,
another local, or a copy of one), and a capture takes its source's. A call
through a value nothing declared names for, such as a call's result or a value
joined from two arms, passes its arguments by position; a named argument there
is [T-UnknownParameter].

A message comparing two types prints both by position, as above, so what it
shows differing is what differs. A message describing one value, such as a hover
or a type to write, spells it with the labels a call through that value uses,
and by position where it has none.

Contextual conversion of an eligible named function or noncapturing lambda
checks conventions, types, defaults, stable-address requirements, invocation
and dependency contracts by position. Nested callable types are exact. There is
no variance between different signatures. For a generic declaration, parameter
and result positions both select type arguments. Disagreement is a mismatch; an
argument selected by no position cannot be inferred; each selected argument
must still satisfy [T-Bound]. Defaults are folded before selection or exact
comparison.

A lambda may write `-> ResultType` after its parameter list; its body and
explicit returns are checked against that type. Without a written result or an
expected callable signature, the body determines the result. The lambda keeps
its unique closure type; every parameter needs an annotation when no context
supplies it. Where an exact structural signature flows inward, it supplies
omitted parameter types and its result type is the expectation on the body. A
non-capturing lambda whose completed signature satisfies that interface then
converts to that one structural code-pointer type. A structural callable bound
supplies the same parameter and result context without erasing the lambda's
unique type, so two closures passed for one type parameter are two types, and
the call is [T-Mismatch]: the report says each closure has its own type and
names a type parameter for each, with the same bound. Callable-bound
satisfaction also compares outer parameters by
position, independently of their binder names. Label differences require no
runtime adapter and introduce no parameter or result type variance.

A callback parameter is one declared with a structural callable type or with a
type parameter carrying a callable bound. Both take part in the same call
inference; a structural parameter then converts its argument to the settled
structural type, while a bound keeps the argument's own type. When a callback
parameter has known input types and an undetermined result, its lambda body,
named function signature, or stored callable signature can determine the
remaining result parameters. A lambda's written parameter types settle the
callee's type parameters through the callback parameter's callable type before
the lambda's body is checked, as an argument whose own type is determined
does: with `fn start[P: Protocol, F: sink fn(sink me: Chan[P]) -> UInt64](sink
body: F)`, the call `start(sink [] |sink me: Chan[Worker]| me.id)` settles `P`
as `Worker`. A written type is read as an argument in its place: one that
disagrees with what an earlier argument settled is [T-Call] at the lambda's
parameter, and an argument after the lambda that disagrees with it is
[T-Mismatch] there, as between any two arguments. A type parameter whose one
callable bound fits the callback parameter's settles the callee's parameters
the same way: inside `fn launch[G: sink fn(sink me: Chan[Worker]) ->
UInt64](sink body: G)`, `start(body)` settles `P` as `Worker`. Known result
structure still supplies context to constructor payloads. Callback constraints within one call may supply another
callback's input types, independently of argument order; each body is checked
once, and runtime evaluation order is unchanged. A dependency cycle with no
known input does not infer types from the callback bodies. The completed
signature must still satisfy the callable bound, including its source promises.
A trait operation's callable bound may name `Self` and the types `Self`'s
implementation settles, `F: fn(sink reading: Self.Reading) -> U`; a call reads
the bound at the `Self` it settled, so `tank.reading_as(|sink r| r * 2)` takes
`r`'s type from `Tank`'s implementation.

Within a `Result`-returning function, each propagated `Result` supplies the
enclosing error type to open error types in its operand. A callback result is
open when its argument leaves it for context: a lambda without a written
result, or a leading-dot constructor. A type parameter that is the declared
type of an integer literal argument is open too, and takes the enclosing error
type where that is an integer type: in a function failing with `UInt16`,
`fail(5)?` settles `fail`'s error parameter on `UInt16`. A named function, a
qualified constructor, an annotated lambda, or a value with its own type fixes
the result, so propagating a different error converts through `From` or is
[T-TryAnswer], exactly as when the call is bound first and propagated
afterwards. Nested propagation applies that constraint at each corresponding
carrier depth. An open error type settles on the enclosing error type before
any conversion is considered, so a `From` implementation never makes an open
error ambiguous, and conversion applies only to an error type already known to
differ. The context does not cross an `Option` carrier or enter a lambda whose
own return type supplies its context.

**[T-Literal]** An integer literal takes its expected type. With none supplied,
its type is open, and so is the type of a range whose ends are both open,
arithmetic or negation over open operands, a group of an open expression, and a
`let` or `var` binding whose initializer is open.

An open type settles on the first integer type it must equal: an expected type
flowing into it, including a parameter or an annotation; the other operand of
an arithmetic or comparison operator; an assignment's target; a demand inside a
callback on a parameter whose type is open; the other end of a range; a sibling
array element; the key of the container it indexes, `UInt64` for an array; and
another argument settling the same type parameter. Two open types that meet
become one. Settling is equality: no integer type converts to another.

An open type still open when its body finishes becomes `Int64`. The body is a
function body, a constant's initializer or a parameter default, and a lambda
belongs to the body it is written in. A method call or field selection on the
value itself, a `match` on it, a conversion of it, and a generic argument
nothing else settles each need a type at once, and give it `Int64` there. A
method call on a value whose type only holds an open type, `(0..3).map(f)` on a
`Range` of literals, reads the call's receiver by its known head and leaves the
open type to the call's arguments, as a call of a generic function does:
`(0..3).map(|sink i| Row.of(i))` walks a `Range[UInt64]` where `Row.of` takes a
`UInt64`. A `match` or `match read` on such a value, and a `let ... else` or
struct pattern over one, takes it apart by its known head in the same way:
`match Iterator.next(&pending) { Some(i) => total += i, None => ... }` over a
`Range` of literals binds `i` at the open type, which `total` then settles. A
`match` on the binder itself is a match on an open integer and falls back
there, so `Some(x) => match x { ... }` compares `x` as an `Int64` unless
something settled it first. A trait question about a literal's type is asked of
what the type settled on, whether an integer type or a type parameter. While it
is still open, it implements a trait exactly when every integer type does. The
same holds for a literal a closure captures: a closure capturing `let fee = 499`
is `Release` whether `fee` is still open or has settled on an integer type, and
is not when `fee` settled on a parameter `T: Integer`, which does not promise
`Release`. An implementation query that no implementation answers while an open
type stands in it gives each such open type `Int64` and asks again.

An open type that settled and then meets a different type is refused at the
second meeting under that site's own rule, with a label where it settled or
fell back. The literal's value must lie within the range of the type it finally
has; a value outside it is refused at the literal, labelled where the type was
settled. A negation or an arithmetic result folded over open operands is
checked the same way, as [T-Literal] and [T-Overflow].

When the expected type is a symbolic Integer parameter, the literal must fit
every admitted type: 0 through 127, the intersection of the eight integer
ranges. An explicit conversion supplies a runtime range check instead.

A float literal is typed the same way, among the float types: it takes its
expected type, and with none supplied its type is open, settled where it meets
a float type at the same sites an open integer settles, and `Float64` when
nothing settles it. The same operations that give an open integer `Int64` give
an open float `Float64`. An open float and an open integer never settle as one:
`1 + 1.5` is refused by [T-Operands]. A float literal converted to a float
type settles on that type, written bare, inside parentheses or under any
number of minus signs: `Float32(0.1)`, `Float32((0.1))`, `Float32(-0.1)` and
`Float32(-(-0.1))` each round the literal once, to `Float32`. Any other
operand of a conversion is typed before the conversion applies, so an open
float there falls back to `Float64`: after `let tenth = 0.1`, `tenth` is a
`Float64` and `Float32(tenth)` narrows it, as `Float32(0.1 + 0.2)` narrows a
`Float64` sum.

A float literal is rounded once, to nearest with ties to even, at the type it
finally has. The type must hold it: a literal that rounds to an infinity, or a
nonzero literal that rounds to zero, is refused at the literal, labelled where
its type was settled. Inexact rounding of any other value is admitted. A
literal too large for `Float64` is too large for every float type and is
refused before its type is known. A float literal is a constant expression
under [T-Const] once its type is settled. Scalar negation preserves its exact
rounded bits apart from the sign; explicit conversion of a float literal under
parentheses and signs settles the written literal at the selected float width.
Other float arithmetic and numeric conversions involving floats run where they
are written.

The `Float64` math methods are library operations and are not constant
expressions; their results, including the special values, are defined with the
standard library ([scalar/float.lin](../std/scalar/float.lin)). `Float32` has
no math methods. Both float types have `to_bits` and `from_bits`, which
reinterpret a float as the unsigned integer of its width and back, keeping
every bit, and `total_less`.

**[T-Convert]** `T(e)` explicitly converts its single argument `e` to the
primitive type named by `T`
([ADR 0018](adr/0018-the-integer-model.md)). A conversion uses call syntax.
Newtypes also use `T(e)` for construction, and a refined newtype's
construction is checked under [T-Refine]; struct and enum type names are not
callable ([N-NotCallable]).

A symbolic source or target with Integer evidence admits the same explicit
numeric conversions. The conversion is not a constant expression while either
numeric type is symbolic. `T(256)` is valid under `T: Integer` and traps when
evaluated at UInt8, while directly written `UInt8(256)` is rejected at compile
time. Explicit float endpoints remain permitted; this does not make a float a
member of Integer.

A conversion to a float is defined for every value and may round. An integer
outside the exact representable values of the target becomes the nearest
representable value, with round-to-nearest, ties-to-even. `Float64(x)` of a
`Float32` is exact. `Float32(x)` of a `Float64` rounds the same way; a finite
value beyond `Float32`'s range becomes the infinity of its sign, and NaN stays
NaN. A `Float64` value converted to `Float32` has been rounded once already,
so a decimal reaches `Float32` through it by two roundings; a literal written
in the conversion is rounded once.

A conversion from a float truncates toward zero. It traps if the target cannot
hold the truncated value, or if the input is NaN; NaN is diagnosed separately
from an out-of-range number. Float conversion is the only trapping operation
over floats; IEEE 754 arithmetic defines a result for every input.

**[T-Overflow]** An arithmetic operation's result must lie in the range of the
type it produces. Remainder follows the overflow rule for division: `a % b`
overflows whenever the quotient `a / b` is unrepresentable, even if the
remainder would be zero.

**[T-Operands]** Scalar arithmetic operands must be numeric and have the same
type. The left operand determines the type and the right is checked against it;
a disagreement is diagnosed at the differing operand. Enum tags, `Bool` and
aggregates other than the numeric arrays and fixed matrices described below are
not numeric. Unary `-e` requires a numeric scalar, numeric array or numeric matrix.

Binary `&`, `^` and `|` take two values of the same concrete built-in
unsigned integer type and produce that type. They compute AND, XOR and OR
on corresponding bits. Prefix `~` inverts every bit of its operand's
unsigned type. `<<` and `>>` take the same unsigned type for their value
and shift count. They discard bits shifted out, fill empty positions with
zero and produce zero for a count at least as large as the type's width.

All binary bitwise operators evaluate their operands in source order and
associate left to right. Integer literals take context from the result or
another operand. From tightest to loosest, the infix levels are `* / %`,
`+ -`, `<< >>`, `&`, `^`, `|`, comparisons, `&&`, `||`, and ranges.
A prefix `^` within an index still counts from the end, and prefix `&`
still marks an exclusive argument or invocation.

Fixed arrays of unsigned integers support the same bitwise operations
elementwise. Binary operands can be equal-length arrays or an array and
a scalar of its element type. An `@simd` request uses the ordinary array
representation and selects packet width for the compilation target.
Parenthesize an OR inside a bar-delimited lambda parameter default so the
closing bar can be read as a delimiter.

A fixed array of numeric scalars supports elementwise `+`, `-`, `*`, `/` and,
for integer elements, `%`. Two array operands have the same element type and
length. One operand may instead be a scalar of exactly the array's element type,
on either side; its value is used at every position without changing either
operand's type. The result has the array type. Literal context reaches the
element type; no numeric conversion or tensor-shape broadcasting is implied.
Unary negation and compound assignments apply the same scalar operations to
each element.

Both binary operands evaluate once, left to right, before element operations
visit positions in increasing order. They are observed, and the result owns
new values. Evaluating an aggregate place selects its storage; its components
are read after both operands finish evaluating. To preserve the earlier
contents across a later operand's mutation, bind an explicit copy before the
operation. Argument-list exclusivity still applies to ordinary function calls.
An empty result evaluates its operands but performs no scalar operation. Each evaluated lane retains the scalar overflow, division and
floating-point rules. Integer-array arithmetic on constant expressions is a
constant expression, with invalid scalar results diagnosed at the operator.
Array arithmetic promises no particular SIMD width or hardware register layout
([ADR 0311](adr/0311-numeric-arrays-apply-scalar-arithmetic-elementwise.md)).

The library `num.Matrix[T, r, c]` has nominal numerical operations when `T`
is a supported numeric scalar. `num.matrix(nested_rows)` constructs an inline
value whose dimensions and element type follow its input. Matrix addition and
subtraction require identical types. Matrix multiplication
`Matrix[T, r, k] * Matrix[T, k, c]` yields `Matrix[T, r, c]`; multiplying a
matrix by `[T; k]` on the right yields `[T; r]`, and `[T; r]` on the left of
`Matrix[T, r, c]` yields `[T; c]`. A scalar of exactly `T` may multiply either
side. Scalar addition, division, remainder and incompatible dimensions are
[T-Operands]. Compound assignment requires the resulting destination type.

Matrix operands evaluate once from left to right; results own independent
components. Every product cell starts at positive zero and visits the inner
index in increasing order. Scalar multiplication and addition round separately,
with ordinary integer checks and no contraction or reassociation. An empty
inner dimension produces zero; empty output dimensions still evaluate operands.
These operations are not constant expressions. `num.dot` applies an ordered
array dot product through Additive and Multiplicative; `num.hadamard` multiplies
corresponding matrix components through Multiplicative. Matrix indexing uses the
ordinary tuple-key Index protocol and runtime bounds checks. The compiler
certifies the standard declaration and its generic representation; a same-named
user type has no built-in arithmetic
([ADR 0314](adr/0314-fixed-matrices-have-nominal-arithmetic-and-ordered-products.md)).

`@simd [T; lanes]` requests SIMD lowering for a fixed array. It preserves the
logical type, physical storage layout and scalar alignment of the array.
Construction uses ordinary array literals, copies and generic functions. There
is no separate vector wrapper, constructor, conversion or compatibility API.

**[T-SoaLayout]** `@soa [T; N]` requests columnar storage for a fixed
array of owned, copyable records. Each top-level field occupies a contiguous
column in declaration order. Each column starts at its field's alignment and
uses the stride of the field's declared storage. Final storage is rounded
to the aggregate alignment. The compiler refuses an unsupported row or a
layout it cannot represent. A qualified record field contributes its actual
layout to its owner. A column of qualified array fields holds each field
as a complete columnar array at that stride.

Columnar and ordinary fixed arrays share a logical type. An unqualified
local annotation checks that type and preserves the initializer's layout.
Fresh unqualified construction uses ordinary rows. An explicitly qualified
binding, field, parameter, or result requires columnar storage. A local
assignment keeps the destination's layout, and incoming values at a join
or return must agree. Known Linea calls specialize for actual argument
layouts. A callable boundary with a fixed physical convention requires the
matching layout. A runtime observation preserves the layout of its referent.
An alias of an explicitly qualified array carries that qualification through
other aliases and generic arguments. Applying the alias has the same storage
requirements as writing the qualified array at that site
([ADR 0336](adr/0336-array-aliases-preserve-storage-and-infer-lengths-at-bindings.md)).

An explicit SoA request visible on the base's type or binding permits its
named column projection. A column and its corresponding indexed row field
name the same underlying places. A columnar row can supply an owned record
value under the ordinary move and copy rules. An observation of a whole row
or a whole-row lending walk requires a contiguous address and is refused.
Individual fields and whole columns can be observed. A row assignment obtains
the complete source value before writing destination fields. An array's
`as_slice()` requires the ordinary contiguous element representation. A
column with that element representation can supply its own slice.

`mem.to_soa` and `mem.to_aos` consume a fixed array and produce the requested
layout. Relayout preserves observable field bits and allocates no heap
storage. A conversion to the current layout can forward the value.
Storage qualification is independent of SIMD intent. An existing SIMD
operation can run on a contiguous column. The qualifiers may be combined
in either order. An indexed scalar field of a requested record array
carries that execution request into the enclosing loop. The initial
record admission proves affine accesses through a fixed array lent
`inout`, including checked arithmetic with ordered replay. A loop whose
accesses or effects cannot be proved is subject to [T-SimdExecution]
([ADR 0334](adr/0334-fixed-array-columnar-storage-is-a-qualification.md)).

A known Linea function may qualify a `std.mem` `Vec`, `Slice` or `View`
parameter or result with `@soa`. The qualification requires the matching
columnar descriptor at each call or returning path. A borrowed result
preserves its backing dependency under the ordinary callable contract.
A written callable type may qualify the same parameters and result. The
callable type fixes their physical ABI, including the layout of any
caller-owned return buffer. A function value must match these qualifications
when stored, passed, or returned under that callable type. An indirect call
requires each argument to supply its declared representation and preserves
the result's declared representation and backing dependency.
On a parameter or result, `@soa Option[P]` and `@soa Result[P, E]` use
the canonical columnar layout when the success payload is an eligible
collection. `@soa Result[(), E]` selects the error payload when it is an
eligible collection. The other variant uses the same wrapper layout and
keeps its own payload's ordinary representation. A fresh alternative in
a conditional or match returning such a result uses that result's written
layout. An already formed ordinary wrapper retains its layout.
The canonical `Vec.new()` and
`Vec.new_in()` constructors can form columnar storage in a qualified binding
or return. Other functions supply the representation of their own result.
A qualified binding or result checks that representation. A record may declare
a qualified collection field. The record uses the field's physical layout
after substituting type arguments. The initializer must supply that layout,
and a borrowed field retains its backing dependency during record transfers. Reading
a named column of a qualified growable collection yields an ordinary
`mem.Slice` of the field type over its live rows. Narrowed row ranges project
their own origin and count. The slice inherits the backing loan and its
field identity. A field whose element storage is itself qualified cannot
supply an ordinary column slice. An `inout` argument marked `&` can lend a
column of a mutable vector or writable row range as an ordinary `mem.View`.
That descriptor is temporary at the call site. It permits element writes
through the loan while the vector controls storage, length, and capacity.
Disjoint columns can be lent together.

The same `mem.to_soa` and `mem.to_aos` operations consume an owned
vector and return a `Result`. A change of layout preserves the allocator,
length, live field bits, and capacity when the destination can represent it.
If only the spare capacity exceeds the destination's extent limit, the
conversion can use the live length as capacity. Extent overflow of the live
rows or allocation refusal returns the original owner with `mem.Oom`.
For a refused `to_soa`, the error's `value` is the original vector.
For a refused `to_aos`, `into_vec()` recovers the original columnar vector
from the error owner, and `reason()` reports the allocation error.
Requesting the current layout forwards ownership without allocation.

`Vec.into_row_allocation()` consumes a contiguous vector, and
`Vec.into_columnar_allocation()` consumes a columnar one. Both hand off
the live storage in an opaque typed owner. Its allocator, length, capacity,
and backing byte extent travel with it. `into_vec()` checks that geometry
and restores the corresponding vector without allocating. Releasing an
allocation settles its rows in the same order as releasing the vector, when
the row implements `Release`. Otherwise `finish()` can dispose an empty
allocation and returns the original owner if rows remain live. An individual
column cannot be handed off from the shared allocation.

`gpu.submit_rows` takes a qualified slice, `gpu.submit_vector_rows` takes a
qualified vector, and `gpu.submit_view_rows` takes a qualified view. A
statically selected row callable can enter the typed binary GPU path when
its only uses of the row are reads of two distinct scalar fields and the computation
passes device admission. The source layout and live range determine which
elements are copied. The copy finishes before submission returns, so the
pending job does not borrow the host collection. A refused callable
returns `.UnsupportedFunction`. An admitted job follows the existing GPU
ownership and settlement contracts.

**[T-SimdExecution]** A requested data-parallel numerical computation must lower to explicit vector
operations independently of automatic vectorization. If its operations cannot
be lowered while preserving their scalar semantics, compilation diagnoses the
blocking operation and provides a remedy. If a request reaches the standard
library through a written application call, the report points to that call
and identifies the blocking operation where applicable. When the target
planner cannot supply a cost estimate, the driver reports a toolchain failure.
Ordinary scalar bookkeeping, genuinely
sequential computation, remainder handling and target legalization remain
permitted; failure to lower is not evidence of a sequential dependency.
For example, a read-only scan that uses each observation to decide whether
to return can preserve the first matching index or first reported failure
through scalar execution. The compiler must account for the effects of the
scan's predicate helpers, including helpers called transitively. This exception
requires a read-only scan whose result or failure depends on traversal order.
An unproved predicate effect still prevents admission under this exception.

After the compiler has constructed an explicit vector implementation, it may
check borrowed memory extents and overlap at runtime. If those checks establish
bounds and independence, complete packets execute as vectors. Otherwise the
original scalar traversal preserves its access and failure order. A compiler
that cannot construct the vector implementation must still diagnose the request.
When a lifted loop has a lane-dependent exit, each lane preserves its own
iteration order, state and exit result. A packet can stage writes until its
checks succeed. A checked failure or exhaustion of the speculative loop budget
discards the staged writes and replays from the first uncommitted element in
scalar order. Replay retains the original success and failure behavior
([ADR 0327](adr/0327-callers-request-a-general-simd-execution-domain.md)).

The qualifier does not change typing, inference, constant folding, indexing,
swizzles, ownership, trait selection or settlement. The existing array rules
above determine which operations are valid, including empty arrays, nonnumeric
elements and compile-time arithmetic errors. `@simd [Bool; lanes]` has ordinary
Boolean-array semantics; it does not make Boolean values numeric.

An ordinary function accepting `[T; lanes]` accepts either form without an
adapter. Concrete compilation retains SIMD requests separately from logical
types, through statically known arguments, results, components and control-flow
joins. Distinct argument and component positions remain independent. An opaque
foreign boundary uses its declared ABI and does not promise specialization of
an unavailable body. No runtime request tag or hidden transfer is introduced
([ADR 0323](adr/0323-simd-qualifies-an-ordinary-array.md)).

A requested nonempty numerical array lowers to actual vector operations for
Float32, Float64 and the eight fixed-width integer types. Each operation retains
its scalar semantics: integer checks precede unsafe machine operations, and the
first invalid element in increasing order determines the failure kind. Floating
operations round separately, canonicalize computed NaNs and preserve subnormal
values. Negation and copying preserve the scalar bit rules. No reassociation or
contraction is permitted. The binary64 square-root intrinsic can participate
in an admitted SIMD computation. Each lane uses the scalar operation with the
scalar nearest-even and canonical-NaN result contract and restores the
ambient floating-point environment, including when helper lanes are inactive.

CPU lowering proves requested execution over the exact logical extent, then
selects vector widths from the compilation target separately from source
qualification. Admitted computations become vector operations before automatic
vectorization; the target backend legalizes those operations and exact tails.
It never rounds a three-element object's access up to four elements. Checked
integer intermediates retain enough information to detect the original scalar
operation's overflow. The backend may use widened arithmetic, overflow-reporting
operations or equivalent legal instructions. Physical vector register alignment
does not change the array's public storage alignment.

A numeric array selects components with one to four letters from `xyzw` or
`rgba`; the two naming families cannot mix in one selection. The letters
name positions zero through three, and every selected position must exist
([T-Index]). A single component is a scalar place. Multiple components gather
an independent fixed array in written component order; repeated reads are
permitted. A gather is a value, not a contiguous mutable projection: borrowing
it or marking it `&` is [T-Lend]. Bind it first to observe or mutate that new
array. An unmarked `inout` argument may mutate the gathered temporary without
changing the source array.

A swizzle assignment requires a mutable array place and distinct destination
components; a repeated destination is [T-Lend]. Evaluate the right-hand side
completely before evaluating the destination base, each once, then write the
selected components. Compound assignment takes the same right-hand-side
snapshot before reading and updating the selected components. Component copies
preserve scalar bits, including NaN payloads and signed zeros
([ADR 0312](adr/0312-array-swizzles-gather-values-and-scatter-distinct-components.md)).

A symbolic type needs Integer evidence at its declaration, including an
associated type constrained by a `where` predicate; an unconstrained parameter
does not defer that requirement to instantiation. A concrete float retains its
arithmetic rules.

Floats support `+`, `-`, `*` and `/`, but not `%`. Each operation is rounded
to nearest, ties to even, in its operands' type: `Float32` arithmetic is
binary32 arithmetic, with no wider intermediate. `Float32` and `Float64` do
not mix. Every NaN that arithmetic, a conversion between the float types or a
math method produces is the positive quiet NaN, whatever NaN went in, on every
target and at every optimisation level
([ADR 0249](adr/0249-a-float-has-a-total-order-and-a-computed-nan-is-canonical.md)),
and so is every NaN C hands a program: an `extern`'s result, a parameter of a
function C calls, and a value C writes through an `inout` parameter.
Negation flips the sign bit and nothing else, and copies keep every bit, so a
NaN's sign and payload are what the program made them. Integer `/` truncates toward
zero, and `%` is the remainder of that division, `a - (a / b) * b`, so a nonzero
remainder has the sign of the dividend. Floating-point remainder is a different
operation and does not share the operator. Float arithmetic requires no
checks: IEEE 754 defines a result for every input, including a zero divisor;
[T-Overflow] and the division rules apply to integers. There is no implicit
conversion between a float and an integer, in either direction: `1.0 + 1` is
refused by this rule.

An operand disagreement is [T-Operands] when no surrounding context imposed a
type. If a context supplies an expected type, both operands are checked against
it and a failure is [T-Mismatch].

Comparison takes two operands of the same type and produces `Bool`. The traits
declared by `std` determine which operand types are supported. Each of the six
operators is a trait call:

| written | means |
| --- | --- |
| `a == b` | `Equatable.equals(a, b)` |
| `a != b` | `!Equatable.equals(a, b)` |
| `a < b` | `Comparable.less(a, b)` |
| `a > b` | `Comparable.less(b, a)` |
| `a <= b` | `Comparable.less(a, b) \|\| Equatable.equals(a, b)` |
| `a >= b` | `Comparable.less(b, a) \|\| Equatable.equals(a, b)` |

An operand type missing the operator's trait implementation is rejected by
[T-Bound], which names that trait. The four ordering operators require
`Comparable`; its supertrait requirement also guarantees `Equatable`. Neither a
structural callable type nor a generated closure type implements `Equatable`.

`<=` and `>=` combine ordering **or** equality. Under [T-Logical], `||` calls
`equals` exactly when `less` returns false. `Comparable` defines a strict
partial order, so a pair may be ordered in neither direction while
`!less(b, a)` is true; negating the reversed comparison would give a different
result.

A `Comparable` type's inherited equality is symmetric and transitive, disjoint
from `less`, and substitutive for `less` on either side. Reflexivity is not
required: `Equivalent` adds that promise. An unequal pair that compares less in
neither direction is incomparable, and lexicographic comparison does not
consult later components after finding one.

Each float type uses this partial order. NaN is equal to nothing and ordered before
or after nothing: `less` and `equals` return false when either operand is NaN,
including when both operands are the same NaN. Thus `!=`, defined by negating
equality, is the only comparison that returns true for NaN. `Ordered` adds the
stronger requirements of a total order.

`total_less` is IEEE 754's `totalOrder` and is not `Comparable.less`: it orders
bit patterns, so `-0.0` comes before `0.0`, NaNs of one sign order by payload,
and the order runs from the negative NaNs through `-inf`, the negative numbers,
`-0.0`, `0.0`, the positive numbers and `inf` to the positive NaNs. Two values
tie only when their bits are equal.

The compiler provides primitive comparison implementations, which use the same
lookup and bound discharge as written implementations. A primitive belongs to
no module, so a module that implements a trait for one violates [M-Impl] unless
it declares the trait itself. The trait's module may write the head, but a
relationship already supplied by the compiler is [N-Duplicate].

**[T-Impl]** An implementation supplies exactly the members its trait
declares. Omitting a member leaves a trait call without an implementation.
Adding a member makes it unreachable: the trait namespace does not declare it,
and members of a trait implementation do not belong to the type's namespace.

A trait's braces hold signatures, provided operations, projection signatures,
associated type declarations and tests, and nothing else: a constant or a
`struct` written there is refused under this rule. A test is the one of them
the trait does not declare ([S-Test]): it is a member of nothing, so no
implementation supplies it.

A trait's operation written with a body is **provided**: every type
implementing the trait offers it, reached as any trait operation is, and runs
the trait's one body with `Self` settled to that type. The body is checked once
over the trait's symbolic `Self`, so it may call the trait's operations, itself
included, name the trait's parameters, and read the types an implementation
settles, `Self.Iter`, but nothing a particular implementation holds. A body
provided by a trait with parameters, `Scale[K]`, runs at the arguments of the
implementation it was reached through. An implementation does not supply a
provided operation, and one that does is refused under this rule. A member
refused for being there at all is dropped by the fix, so its body is not checked
for ownership: what it would return or keep is not a mistake of its own.
`Sequence` provides `map` this way:

```linea
pub trait Sequence {
    type Iter: Iterator

    fn iterate(sink self: Self) -> Self.Iter where carries(self)

    fn map[U, F: inout fn(sink item: Self.Iter.Item) -> U](sink self: Self, sink transform: F) -> Map[Self.Iter, U, F] where carries(self, transform) {
        .{ iterator = self.iterate(), transform = transform }
    }
}
```

`impl Index[I] for Wrapper via field` supplies Index's associated element type
and projection by delegation to one direct stored field. It occupies the whole
implementation: no member block or overrides accompany it. Only the standard
Index trait admits this form; delegation of another trait is [T-Impl]. Generic
heads, bounds and qualified trait references retain their ordinary rules. The
wrapper's defining module must declare the implementation under [M-Impl]; the
field's visibility does not change. Handwritten and delegated implementations
participate in the same coherence relation and neither overrides the other.

A trait with no members is satisfied by an empty implementation, such as
`impl Equivalent for Str {}`. A marker trait adds no operations; it promises
properties of the operations named by its bounds and carries those bounds.

Traits declare associated types as well as function signatures. A declaration
such as `type Item` requires an implementation member such as
`type Item = UInt8`. Omitting a declared type leaves it unresolved; defining a
type absent from the trait makes it unreachable through either namespace. An
implementation member must also have the declared kind: a function cannot
satisfy an associated type declaration, and a type cannot satisfy a function
signature. An associated type declaration that requires only a type to exist is
satisfied by any supplied type; function members are checked parameter by
parameter and by return type. A supplied associated type with declared bounds
must satisfy them in its own implementation's scope, including the
implementation's `where` equalities. A bodyless `type Item` in an implementation
supplies no definition and is a missing member.

A settled reference reads an associated type from the selected implementation.
`Self.Item` means that implementation's definition of `Item`. Inside an
implementation, it uses the enclosing implementation; in a called trait
signature, it uses the implementation selected for `Self`. A trait declaration
has no selected implementation, so its signature's settled references cannot be
checked against a concrete definition there; each call determines them.

A generic implementation defines associated types in its own parameters, which
the complete coherence key supplies. In `impl[T] Give[T] for Holder[T]`, a
definition `type Item = T` becomes `UInt8` for `Holder[UInt8]` and `Bool` for
`Holder[Bool]`, by the same substitution as fields of a generic type.

Inside a trait's braces, its associated type names may stand alone. A signature
written `-> Item` refers to the adjacent `type Item` and means `Self.Item`. A
bare `Item` outside the trait is undefined unless another declaration supplies
it.

A settled reference is a postfix selection from a written type. Its base may be
a name, application, grouped type, array or callable; `Wrapper[T].Item` and
`(Wrapper[T]).Item` select from the same applied type. `Self` selects through
its enclosing trait implementation. A bare type parameter requires a bound
declaring the selected member; it cannot acquire one by searching
implementations. Chained selections use the preceding associated declaration's
bounds while its result remains opaque.

For a known structural base, visible trait declarations can supply the member
through ordinary implementation selection under the enclosing constraints.
Exactly one associated declaration and complete trait key must be determined. A
trait-only parameter that cannot be inferred from that base remains
undetermined; the desired result type does not guess it. No applicable key or
missing bound/member is [T-Impl], and more than one applicable key is
[N-Ambiguous]. Visibility and opaque representations retain their ordinary
rules. Argument lists on associated types are [T-Bound], because associated
types declare no parameters; module-qualified nominal types still take their
ordinary arguments.

The shared written-type nesting bound includes selections, and an incomplete
suffix is recoverable [S-Type]. A name absent from the trait cannot be selected,
regardless of implementation members; an operation name is not a type. `Self`
without an enclosing implementation is [N-Undefined]. Its opaque structural step
remains part of [T-PolyRec]'s measure even when a known implementation could
settle it.

A settled reference through a type parameter is opaque while the generic body is
checked once; each instantiation determines its concrete type. Values may be
bound, moved, passed and returned, but the body may assume no fields, variants
or operations beyond those promised by the associated type's bounds. A bound
that only declares the type's existence promises no operations. Capability
bounds are checked at each associated type definition and therefore apply to
references to that type: `type Iter: Copyable` permits a body to copy and drop
`S.Iter` without knowing its concrete type. Without a capability bound, the
reference is noncopyable and potentially requires settlement, as an unbounded
type parameter does.

The exception is an implementation headed by a bare parameter that the type
parameter's bounds select, `impl[I: Iterator] Sequence for I` for
`I: Iterator`. Coherence admits no other implementation of that trait any
instantiation could reach, so the reference is that implementation's definition
while the body is checked: `I.Iter` is `I`.

Each instantiation settles a reference using its type arguments. Lookup uses
the trait named by the bound, the supplied trait arguments and the concrete head
type: the unique coherence key. The reference then reads that implementation's
associated type definition. Thus `fn measured[T: Measure](v: T) -> T.Item`
called with a `Counter` returns the type defined as `Item` by `Counter`'s
implementation. Fields use the same substitution: in
`struct Holder[W: Measure] { v: W.Item }`, the field of `Holder[Counter]` uses
`Counter`'s definition, and the field of `Holder[Flag]` uses `Flag`'s. These
instantiations are distinct types. A field of a type with no parameters may
name a concrete type's settled reference, `struct Sample { reading:
Celsius.Reading }`, and holds the type that implementation defines.

A settled reference retains the arguments of its declaring trait bound. A type
may implement a parameterized trait at different arguments and define the
associated type differently in each: `fn first[C: Lookup[UInt64]](c: C) -> C.Elem`
selects `Elem` from `Lookup[UInt64]`, not from `Lookup[Range[UInt64]]` for the
same type. Arguments may remain open: `[I, C: Lookup[I]]` carries `I` into
lookup and each instantiation supplies its concrete type.

A parameter without a trait bound supports no settled reference. With several
bounds, the reference uses the one whose trait declares the name:
`fn measured[W: Measure + Show](v: W) -> W.Item` takes `Item` from `Measure` if
`Show` declares no such name. A name absent from all bounds is unresolved. A
name declared by two distinct bound traits is ambiguous and rejected; there is
no qualification syntax to select one, and a parameter bounded by only one of
them avoids the ambiguity. Repeating a trait at identical arguments still gives
one bound, so `[W: Measure + Measure]` permits `W.Item`. Different argument
lists are distinct bounds with independently defined associated types:
`[C: Lookup[UInt64] + Lookup[Bool]]` cannot resolve `C.Elem` through either.
Source order never selects a bound.

An associated type definition may read another type its own implementation
settles through `Self`: `type Item = Self.Other`, `type Held =
Option[Self.Item]` or `type Second = fn(value: Self.First) -> UInt8`. There
`Self.Name` is what the enclosing implementation settles `Name` to, read through
that implementation's own trait and arguments, so it names that
implementation's definition even where another trait implemented for the type
declares the same name. It is decided as a definition reading another
implementation's is, below, and a definition that reads back to itself through
`Self`, `type Item = Self.Item`, is the same cycle. An implementation defines
each associated type exactly once; duplicate definitions are [N-Duplicate].

What a part, a settled type, a delegated element or an alias names never
depends on the order declarations are written in: each is decided once, after
everything it names is decided. A type's parts may not depend on the type's
own capabilities. A capability question asked about a type -- whether it can
be copied or discarded -- whose answer depends on one of its parts, or of the
parts it owns, that names a settled type and is being decided because of
that question, is [T-Bound]: `struct Tray { held: Chooser[Tray].Out }` with
`impl[T: Discardable] Pick for Chooser[T]` asks whether `Tray` can be
discarded in order to decide `Tray`'s part. The part may name the settled
type in any way: written, through an alias, or through a parameter's default,
`held: Holder` with `struct Holder[T = Chooser[Tray].Out]`. Writing the
part's type removes the question. The cycle may close through an
instantiation: `type Item = Ch[W[S]].Out` with `struct W[T: Tr] { v: T.Item }`
asks whether `W[S]`, which holds `S.Item`, can be discarded, and is refused at
the settled type. Each part is refused whose cycle remains once the parts
already refused read as nothing: two parts asking about one holder of both
are two errors, and two types whose parts ask about each other are one. A question the type's declaration answers
is not refused: a type not declared `copyable` is never copied, and one
declared `linear` is never discarded. A recursive type whose parts name no
settled type, such as `struct Node { log: Ledger[Node] }` with
`Ledger[phantom T: Discardable]`, is answered from its written parts under the
rule for recursive types.

**[T-AnswerDepth]** A chain of declared answers passes through at most 1000
links, where a link is a settled reference (`S1.Reading`, `B.Elem`,
`Chooser[S1].Out`) or an alias. A settled reference counts where it is
written and also where a template's is read at an argument: `type Item =
H[S1]` with `struct H[T: Tr] { v: T.Item }` reads `S1.Item`. A reference read
through a parameter's bounds, `T.Item` itself, reads no other answer and is
no link. Parts, the
members and delegations a reference reaches, and capability questions add
none. The count is the most
links any answer rests on, so it is the same in every declaration order. A
chain of 1000 settled references, each implementation settling `Reading` to
the next one's, is accepted, and one of 1001 is refused where the chain
starts; so are delegations, aliases and parts selecting through one another's
capabilities. A plain chain of 1001 aliases is refused as well, wherever it
is written: an implementation's head and a derive's argument count it as a
binding's annotation does. As with
[S-Nesting], the limit makes acceptance independent of optimisation level and
stack size, and reports the depth instead of overflowing. Writing a type
directly anywhere along the chain shortens it.

A definition may read another implementation's settled type, `type Dual =
Pong.Dual`, and means what that definition means, whichever implementation is
written first. A definition that reads back to itself through such references,
`Ping.Dual` reading `Pong.Dual` reading `Ping.Dual`, or `type Dual = Echo.Dual`
or `type Dual = Self.Dual` inside `Echo`'s own implementation, defines no type and is [T-Impl], reported
once per cycle at the definition on it written first, naming each definition
and the type it is written as. The reference may sit inside an argument:
`type D = Option[B.D]` with `type D = Option[A.D]` is the same cycle. A
definition that only reads into such a cycle is that report's consequence. A
cycle that passes through a type's field rather than through definitions,
`type Iter = S[Box]` where `S[T]` has a field of type `T.Iter`, defines `Iter` as
an ordinary type; it is the layout of `S[Box]` that contains itself, and
[T-InfiniteLayout] reports it.

**[T-Dual]** An implementation of `Protocol` (`std.session`) for `X` names
`X.Dual`, what the other end of a session does while one end does `X`, and
`X.Step`, what `X` does next. It must satisfy two equations:

- `X.Dual.Dual` is `X`;
- `X.Dual.Step` is `X.Step.Dual`.

Each side is read through the implementations that answer it, one projection
at a time. A named protocol is compared by the dual its implementation names
and is never unfolded, so the check ends however protocols recur: a `Worker`
whose step is `Offer[Recv[Str, Worker], Send[UInt64, End]]` and a `Boss`
whose step is `Choose[Send[Str, Boss], Recv[UInt64, End]]` name each other as
duals and satisfy both equations. A pair that does not is refused at the
definition that breaks it: `Liar.Dual = Boss` with `Boss.Dual = Other` is
refused at `Liar`'s `Dual`, naming both definitions, and two protocols that
name each other but whose steps disagree, one sending `Str` where the other
receives `UInt64`, are refused once, at the `Step` written first, naming the
first part where the two differ. An implementation that breaks the first
equation is not also reported for the second. A named protocol's dual is
named: `type Dual = Recv[UInt64, End]` for a protocol whose step is
`Send[UInt64, End]` is refused, since the dual of that receive is a send and
not the protocol. A generic implementation is checked over its own
parameters: `impl[N: Protocol] Protocol for Quiet[N]` with `type Dual =
N.Dual` is refused, since its dual's dual is `N` rather than `Quiet[N]`.

**Dual normalisation.** For every `P` bounded by `Protocol`, `P.Dual.Dual` is
`P`, and `P.Dual.Step` is `P.Step.Dual`. [T-Dual] proves both equations at
every implementation, which is what makes them true for whatever settles `P`;
a generic implementation is checked through them, so `impl[N: Protocol]
Protocol for Fwd[N]` with `type Dual = Fwd[N.Dual]` and `type Step = N.Step`
is accepted. A generic function relies on them too, so
`fn same[P: Protocol](sink tag: Tag[P]) -> Tag[P.Dual.Dual]` returns `tag`
unchanged, and a call that settles a parameter `Q` as `P.Dual` reads `Q.Dual`
as `P`. A `Dual` defined through other definitions that never reach a type,
`type Dual = Pong.Dual` beside `type Dual = Ping.Dual`, is the definition
cycle above and [T-Impl].

An implementation supplies the trait's type arguments, as in
`impl Holds[UInt8] for Coins` for `Holds[T]`. A wrong argument count is rejected
before checking members.

An implementation may declare type parameters in the same position and with the
same bounds as a function. A generic nominal head applies a distinct, ordered
subset of those parameters, filling the constructor's full arity.
`impl[T: Display] Display for Option[T]` describes a family, one instantiation
for each admitted `T`, and `impl[A, T] Build[A] for Holder[T]` has receiver
`Holder[T]` while `A` is determined by the requested trait argument. `Self`
denotes that receiver, not the complete implementation parameter vector. A
concrete implementation declares no parameters.

Every trait implementation parameter must be recoverable from injective
structure in the receiver and requested trait arguments together. Nominal
applications, array elements, observation referents and callable signature
structure can determine parameters. An associated projection cannot be inverted
to recover its subject, and bounds alone determine no parameter. A settled
type's name in the key is the type it is settled to, so a parameter written
beside one is recovered as it is beside that type:
`impl[T] Weighs[Two[T, Probe.Reading]] for Scale` recovers `T` from the first
argument of `Two`. The same holds where the settled name is written over the
parameter: with `type Element = T` settled for `Wrap[T]`,
`impl[T] Gives[Wrap[T].Element] for Scale` has the key `Gives[T]` and recovers
`T` from it, and with `type Element = UInt8` the key names `T` nowhere and
recovers nothing. An undetermined
implementation parameter is [T-Impl]. The canonical complete key supplies
implementation arguments in binder declaration order to member checking,
dispatch and instantiation.

Unit is a concrete head and can carry trait-only parameters:
`impl[A] Build[A] for ()` determines `A` from Build's argument, while
`impl[T] Trait for ()` leaves `T` undetermined and is [T-Impl]. A parameter
absent from both receiver and trait arguments is refused. Parenthesized
type patterns cannot be written directly as implementation heads,
though a parameter-headed family can match their types when its constraints are
satisfied.

Receiver arguments remain bare distinct parameters in their relative
declaration order. Partial patterns such as `Pair[T, UInt8]`, repeated
parameters such as `Pair[T, T]`, and reordered parameters such as `Pair[U, T]`
for binders `T`, `U` are refused. Inherent implementations and explicitly
marked defaults retain their own head rules.

A type's own implementation writes each declared parameter exactly once in
its head's arguments, at any depth: as a whole argument, an argument of a
named type, a tuple's component, an array's element or length, an observation's
referent, or a callable type's parameter or result. Every other position holds
a type or length naming no declared parameter.
`impl[P] Router[(), P]` is admitted, and its members belong to the
instantiations whose first argument is `()`; so is
`impl[T, N: Protocol, H] Chan[Send[T, N], H]`, whose members belong to every
endpoint whose protocol argument is a `Send`. "Once" counts every position the
parameter's name stands in as a type, the base of a selection such as `T.Dual`
included, and not its bounds or the block's `where` clause. A parameter
written a second time is [T-Impl] at the second position; one the head never
writes, or writes only as the base of a selection, cannot be recovered from
the key and is [T-Impl] as for any implementation.

A receiver matches a head by one structural walk: a nominal type matches the
same declaration and then each argument, a tuple, an array of the same length
and an observation match their own form and then their parts, a callable
matches the same invocation and the same convention at each parameter and
then each parameter's type and its result, and a declared parameter matches
whatever stands at its one position and is settled to it. Nothing is unified,
since no parameter has a second position. A receiver the head does not match,
through any observation of it, is not one of its instantiations, and a postfix
call that reaches a member only through such a block is [T-UnknownOperation].
Member names stay unique per constructor ([N-Duplicate]), whatever the heads,
so two inherent implementations of one type never offer two members for one
call
([ADR 0182](adr/0182-a-types-own-implementation-may-fix-its-type-arguments.md),
[ADR 0252](adr/0252-a-types-own-implementation-may-write-a-parameter-inside-an-argument.md)).

An ordinary trait implementation may instead use a declared parameter as its
entire head. `impl[S, D: Build[S]] Adapt[D] for S` recovers `S` from the
receiver and `D` from the trait argument. Every declared parameter must be
recoverable from that complete key, outside associated-type projections; a
missing parameter is [T-Impl]. A parameter head grants no type-side module
owner, so the implementation belongs in the trait's module ([M-Impl]); an
inherent parameter-headed implementation is invalid.

An implementation's type parameters are in scope over its whole
head and body, so a head spelled as one of them names that parameter. A
parameter takes no type arguments, and a head applying one to some, as in
`impl[Pair] Show for Pair[Pair]`, is [T-Bound].

A structural callable type may head an implementation of a trait,
`impl[S] Handle[S] for fn(inout state: S, input: UInt64) -> UInt64`. It has no
declaring module, so the implementation belongs in the trait's module
([M-Impl]); an inherent implementation for a callable type is a parse error. The
head is written exactly as a callable type is, with its own parameter
conventions, result and contract, and the implementation's parameters are
recovered from it as from any other head. A callable head is filed and found by
its **shape**: the invocation and each parameter's convention, in order.
Implementations at different shapes never meet, and a head of any number of
parameters has a shape of its own. Two heads of one shape are held to the rules
every head is held to. They are one head where they are one callable type: the
same invocation, the same convention, type and default at each parameter, the
same result and the same contract; a parameter's label is no part of the type.
So `fn(input: UInt8) -> UInt8` beside `fn(value: UInt8) -> UInt8` is one
implementation written twice ([N-Duplicate]), `fn(x: UInt8) -> UInt8` beside
`fn(x: Bool) -> UInt8` or beside `fn(x: UInt8) -> UInt16` is two, and
`impl[T] Run for fn(x: T) -> T` beside `impl Run for fn(x: UInt8) -> UInt8`
overlaps ([T-Impl]). A contract is part of a callable type only
where it names a dependency: `carries` drops out where the result is a scalar
(an integer, a float, `Bool`, `()`, `Never`, or a newtype over one that seeds
no dependency of its own), and a contract that borrows nothing and whose
source is a parameter drops out where that parameter is one. So a contract
written over a type the implementation leaves as a parameter, or as a settled
type's name, may stand or not, according to what that type is settled to, and
it proves no two heads apart: `impl[T] Run for fn(a: T) -> Str where
carries(a)` and `impl[U] Run for fn(a: U) -> Str where carries()` are both
`fn(a: UInt8) -> Str` at `UInt8` and overlap. Two heads' contracts differ, and
the heads are disjoint, only where a contract that stands whatever the open
types become on one side has none the same on the other that stands or may
stand: `fn(a: Str, b: T) -> Str where carries(a)` and
`fn(a: Str, b: U) -> Str where carries()` never meet. The same holds of a
callable type written as a trait argument. A function
value implements the trait where its signature matches the written head exactly,
contract included, binding the head's parameters: a function taking `read` where
the head writes `inout` does not match. A closure never does, because its type
is its own and not a structural signature; passing one where the trait is
required is [T-Bound].

Two implementations of one trait overlap if a substitution over both
declarations' parameters makes both their heads and trait arguments
structurally equal. A settled type's name written among a head's arguments
or as a trait argument is the type it is settled to: with `Probe.Reading`
settled to `UInt8`, `impl Weighs[Probe.Reading] for Scale` overlaps
`impl Weighs[UInt8] for Scale` and `impl[T] Weighs[UInt8] for T` alike.
Overlap is checked at declaration time and rejected
([T-Impl]) without ranking either declaration by specificity among ordinary
implementations. Two ordinary implementations of one trait that do not overlap
may both be written, whatever their heads have in common. Two heads that
declare no parameters and are settled to different types have no such
substitution, so `impl Weigh for Crate[UInt8]` and
`impl Weigh for Crate[UInt16]` are both valid, as are
`Crate[Option[UInt8]]` beside `Crate[Option[UInt16]]` and `(UInt8, Bool)`
beside `(UInt8, UInt16)`. What is compared is the type each head is settled
to and not its spelling: with `S.Reading` settled to `UInt8`,
`impl Weigh for Crate[S.Reading]` beside `impl Weigh for Crate[UInt8]` is one
type given two implementations and is refused. A family and a type it could be
settled to overlap, so `impl[T] Weigh for Crate[T]` beside
`impl Weigh for Crate[UInt8]` is refused in either order, naming `Crate[UInt8]`
as the type both answer for. Where both are written in one file the report stands at the
later of the two; a derive is written where its attribute is. An
implementation whose head is refused for its form is compared with no other
([ADR 0272](adr/0272-two-applications-of-one-type-may-each-implement-a-trait.md)).
An explicitly marked default
occupies a separate fallback tier, described below. For example,
`impl[T] Give[T] for Holder[T]` and `impl[U] Give[Bool] for Holder[U]` agree
when `T = U` and both are `Bool`, so both would implement the trait for
`Holder[Bool]`. Parameters from different declarations remain independent even
when their names match. Open trait predicates do not prove two headers disjoint,
with one exception: a head that is a bare parameter bounded by a trait does not
overlap a constructor-headed implementation when no implementation of that trait
could answer for the constructor, since every implementation of the trait is in
the program. `impl[I: Iterator] Sequence for I` and
`impl[T] Sequence for Slice[T]` are disjoint because nothing implements
`Iterator` for a `Slice`, while an `impl Sequence for Pages` beside
`impl Iterator for Pages` overlaps the first and is refused. Integer is an
optional closed constraint on a parameter head, not a prerequisite for it. The
closed Integer constraint does exclude noninteger receiver constructors; its
domain is fixed by
the language rather than extensible through user implementations.

An overlap between a program's implementation and a standard-library
implementation is reported at the program's. The library implements `Into[U]`
for every `T` where `U: From[T]`, so a direct `Into` implementation overlaps
that bridge; a conversion is implemented through `From`.

Trait arguments may be independent of the head's parameters.
`impl[T, A] Index[UInt64] for Vec[T, A]` and
`impl[T, A] Index[FromEnd] for Vec[T, A]` are both valid: `UInt64` and `FromEnd`
are distinct ground types, so no substitution makes the trait arguments equal.
Ground types, including primitives and names from other modules, cannot change
under substitution; either declaration's parameters can. Settled references are
also open: their definitions vary by implementation, and distinct associated
types may be defined identically. A settled reference is therefore treated as
possibly equal to any type, so a given trait and head may have at most one
implementation whose trait argument is a settled reference, regardless of the
selected name: `impl[T: Pair] Give[T.A] for Holder[T]` and
`impl[T: Pair] Give[T.B] for Holder[T]` overlap because some `T: Pair` may
define `A` and `B` as the same type. This is a deliberate conservative
restriction.

An equation requiring a type to contain itself has no finite solution:
`impl[T] Give[T] for Holder[T]` and `impl[U] Give[Box[U]] for Holder[U]` do not
overlap, because matching their heads gives `T := U` and matching the arguments
would require `U` to equal `Box[U]`. Recursive instantiation of a declaration is
governed by [T-PolyRec]. By the same rule
`impl[T] Give[Pair[T, T]] for Holder[T]` and
`impl[T] Give[Pair[T, Bool]] for Holder[T]` unify at `T = Bool` and are rejected
([ADR 0081](adr/0081-an-implementation-is-generic-over-its-head.md),
[ADR 0093](adr/0093-two-implementations-that-could-answer-once-are-refused.md)).

Method discovery may find a parameter-headed family before every trait argument
is known. So may an implementation for the receiver's own head whose trait
arguments the receiver does not fix: `impl[P] Watch[P] for Tally` makes
`&tally.observe(true)` a call at `Watch[Bool]`, settled by its argument as
`Watch.observe(&tally, true)` is. This exposes a candidate name, not proof that
its bounds hold. The call's arguments and expected result must determine the
full key before implementation selection succeeds; missing target context is
[T-Bound]. Unrelated traits offering the same method remain subject to ordinary
name ambiguity, and discovery does not partially solve user predicates while
some implementation parameters remain unresolved, so an unrelated method can
require trait qualification even when a receiver-only user predicate would
eventually refuse the open candidate
([ADR 0148](adr/0148-parameter-heads-match-complete-trait-keys.md)).

Inside an implementation, `Self` is its head: **an instantiation with the
implementation's parameters still free**. Writing `Self` or `Option[T]` there
gives the same type. A call substitutes the complete implementation key, making
`Self` equal to `Option[Str]` at one call and `Option[UInt8]` at another.

An explicit `default impl[T: Bound] Trait for T { ... }` supplies a fallback for
a trait with no type parameters. It has exactly one implementation parameter,
used as the entire head. It may define ordinary functions and associated types;
it is not an inherent implementation, a template, or a delegated implementation.
Invalid default heads are [T-Impl]. Defaults must be declared in the trait's
module ([M-Impl]), and a second default for that trait is [N-Duplicate].

Ordinary implementations retain precedence by their structural key, before
checking bounds. A matching ordinary implementation whose bounds fail blocks the
default. Ambient implementations, conditional closure Release, declared trait
bounds and transparent observation forwarding keep precedence as well. Only when
those paths supply no implementation and no ordinary key blocks it does lookup
check the default's bounds. Defaults never rank two ordinary implementations or
make ordinary overlap legal.

A bare type parameter or unresolved associated-type projection cannot select a
default. A nominal generic receiver may select one only when its constructor has
no ordinary implementation of that trait. Generic code requiring query behaviour
therefore declares `K: Key` and uses `K.Query`; it cannot assume `K.Query`
equals `K`. For example, `std.hash` declares a default `Key` implementation for
`Hash` types, using the same type and equality for queries, so derived struct
hashes work as `Map` keys without a `Key` block, while `String`'s explicit `Key`
implementation continues to query with `Str`. The compiler recognizes neither
name ([ADR 0139](adr/0139-default-implementations-follow-ordinary-selection.md)).

An implementation function must match its trait signature's parameter count,
parameter conventions and types, and return type. Both sides interpret `Self` as
the implementation's head and substitute the supplied trait arguments. Parameter
names must match the signature, and the implementation member may declare no
defaults of its own: named arguments use the signature's names, and omitted
arguments use its defaults ([T-Default]).

A leading `_` on a member parameter may mark non-use under [N-Unused] without
renaming the signature's parameter. This applies only to the member: a leading
underscore in the bodyless signature is part of the callable name, and the
member cannot drop it. A member named `_` alone is rejected unless the signature
also names that parameter `_`.

A generic trait operation requires a generic implementation member. The member's
k-th type parameter corresponds to the signature's k-th parameter; their
declaration identities need not be identical. Corresponding member type
parameters must carry the same bounds: an added bound would let the body rely on
a requirement that no caller checks, a dropped bound would check the body
against less than the signature promises, and an added `Copyable` bound would
permit copying an argument without a caller ever proving it Copyable ([O-Copy]).
Bound comparison uses declaration identity. Repeated bounds resolving to one
trait represent one requirement, regardless of order or repetition; identical
spellings resolving to different traits represent different requirements.
Capability bounds are compared by the strongest requirement the complete list
demands ([T-Bound]); Copyable includes Discardable.

A member and its signature must also require the same type equalities after
substituting the receiver and the supplied trait arguments. An equality
already proved by the enclosing implementation holds for the member. The order
of the clauses and which side is written first do not change this agreement.

At most one ordinary implementation may answer a given trait declaration, trait
argument list and receiver type: a program in which two could is refused where
the second is declared, by one of two reports. Writing the same implementation
twice is [N-Duplicate], reported at the second and naming its head as written:
the same trait, the same head and the same trait arguments as written, up to
the names of the parameters each declares. Two implementations that declare no
parameters are the same where their heads and their trait arguments are written
as the same types, however each is spelled: through an alias, a qualified name,
a tuple's long form, a callable type's labels or a length that folds to the
same value. Two that declare parameters are the same where the head and the
arguments of one, with its parameters read as what the other's head applies in
the same positions, are the other's, so `impl[T] Show for Holder[T]` and
`impl[U] Show for Holder[U]` are one implementation. An implementation written
three times is reported twice, and an implementation reported as a repetition
takes part in no overlap report and no further repetition report. Every other pair that could answer for one type
overlaps, as described above, and is [T-Impl]: an implementation that declares
parameters beside one that declares none, and two headers written differently
that are settled to the same types. Distinct heads and distinct concrete trait
arguments describe distinct relationships, so `Weigh for Crate[UInt8]` may
coexist with `Weigh for Crate[UInt16]`, and `TryFrom[Int64] for UInt8` with
`TryFrom[UInt8] for UInt8`. Compiler-provided implementations also count when
detecting repetitions.

A generic implementation describes a family of its instantiations; its own
bounds determine which family members it supports, but do not distinguish
overlapping implementations or choose between them. A type that no
implementation's head matches does not implement the trait: with `Weigh`
implemented for `Crate[UInt8]` and `Crate[UInt16]` only, requiring it of
`Crate[Bool]` is [T-Bound]. A default is considered only under the separate
fallback rules above. Specialisation among ordinary implementations is
forbidden: `impl Weigh for Crate[UInt8]` cannot stand beside
`impl[T] Weigh for Crate[T]` to answer in its place
([ADR 0272](adr/0272-two-applications-of-one-type-may-each-implement-a-trait.md)).

Trait identity is declaration identity. Two modules may each declare `Measure`;
implementing one does not implement the other. Bound checking and call dispatch
use the declaration resolved at the reference's lexical site.

**[T-Template]** `template impl Trait { ... }` declares a structural template
for `Trait`. Every trait position accepts `trait_ref`, whose final
name resolves through any preceding imported module path. A template is not
itself an implementation. A template must belong to the trait's module, declare
one parameter per trait parameter, and apply those parameters to the trait
exactly once in declaration order. Parameter names may differ; their bounds must
match the trait declaration under positional substitution. A zero-argument trait
needs no template parameters. Specialized arguments and ordinary trailing
constraints are not admitted. A trait may declare one unrestricted template, or
one template for each explicit `reflect.target` shape. An unrestricted template overlaps every shape; a second
template for the same shape or a declaration outside this form is rejected here.

An admitted template supplies exactly one function for every required function
signature and one type definition for every associated type the trait declares,
matched by name. It supplies no provided operation, as an ordinary
implementation supplies none. A trait without required members takes an empty
template. Generated implementations use the trait's provided bodies,
including their defaults, constraints and ownership contracts. A template's
associated type answer is an ordinary written type or a structural product
type fold. Each generated answer is checked by the ordinary associated type
rules. Each template function is checked against that signature
with an open symbolic `Self`, including its parameter count and names,
conventions, defaults, parameter types and result. Generic member parameters
match positionally rather than by name: each side has the same arity, and the
bound set on the member's k-th parameter is the signature's bound set after
reading that member parameter as the signature's k-th parameter. A member cannot
add or drop a bound, including a capability bound or a trait bound whose
arguments mention another member parameter. An ordinary trailing `where`
predicate on a template member is not admitted. Its body may refer to its
parameters, locals, `Self`, primitive and ambient names, and declarations that
are members of or re-exported by the trait module with reach at least as broad
as the trait: `module <= root <= public`. A file-local import is not such a
member. A template with another member shape, an unmatched or repeated function
or a narrower free reference is refused once here, whether or not any derive
names it.

A template may write `where reflect.components: Required + Other[Argument]`.
Each bound names a trait. Its explicit arguments may use accessible closed types
and template parameters, including nested applications justified by the
template's bounds. They are checked once in that symbolic scope and substituted
with each derive entry's trait arguments before discharge. `Self`, reflection
descriptors and member-local parameters are not admitted in requirement
arguments; capabilities and structural callable bounds are not traits. Every
trait application and nested type application supplies exactly the parameters
its declaration requires. One source component requirement containing any
invalid bound or argument is refused once here, however many bounds, components
or derives would read it. Name-resolution errors retain their own rule.

A component requirement applies to every component of every structural case:
all struct fields, each enum variant's payloads, or the single newtype base.
Every component must implement each listed trait at its written arguments. An
empty product and an uninhabited enum satisfy the requirement vacuously.
Repeated requirements retain source order and imply only their named traits.

A template may also state one `reflect.target: struct`, `reflect.target: enum`,
`reflect.target: type` or `reflect.target: trait` requirement. It selects the
target declaration kind. `type` means a newtype. Repeated or malformed shape requirements are
[T-Template]. A target of the wrong kind is [T-Derive] for that entry, before
its generated bodies are checked. The requirement grants no construction
privilege.

The template-only requirement `reflect.supertraits: derived` requires derived
evidence for every direct supertrait. Both the target trait and its direct
supertraits must take no type arguments; a generic direct supertrait is rejected
once here. The predicate checks provenance. It neither requests a new
implementation nor adds a bound to the generated header.

Declaration-policy attributes form a closed set. Site annotations carry separate metadata and do not declare a policy. `@opaque`, `@linear`, `@copyable`,
`@carrier`, `@unshareable`, `@shareable`, and `@derive(Traits...)` may be written separately or
as items of one `@(...)` group. Every group precedes the struct, enum, or
newtype it modifies, before ordinary visibility. An empty group, unknown item,
a repeated policy, `carrier` or `unshareable`, `linear` combined with `copyable`,
`unshareable` combined with `copyable`, an attribute before another
declaration, or `carrier` on a newtype violates [S-Entry]. `@unshareable`
marks a type that is not `Shareable` (§5.3); it states no ownership policy and
is declared only where [M-Extern] grants it. It excludes `copyable` because
copies of a value reach what it reaches: a copyable type reaches shared state
through a borrow of an `@unshareable` owner, whose observation every copy
carries, as `mem.Handle` borrows its `mem.Arena`. `@shareable` marks a
sealed newtype that names a C object ([T-ExternHandle]) as safe for several
threads: on a handle it vouches that C lets two threads read the object at
once, and on a copyable sealed newtype that C lets any number of threads use
the object through its copies, a promise the compiler believes as it believes
an `extern` signature. It is declared only where [M-Extern] grants it, and
only on a sealed newtype; written on a struct or an enum, on a newtype
without `opaque`, on a sealed newtype whose base is not `Shareable` (the type
would stay unshareable), beside `unshareable`, or twice, it violates
[S-Entry]. It lifts only the declaration's own reason: a type holding a
`@shareable` handle is `Shareable` where its other parts are. `@carrier`
marks a struct or an enum; it states no ownership policy and combines with
either. What it means is under the callable source clauses
([ADR 0216](adr/0216-a-carrier-type-supplies-its-signatures-default-contract.md)).
Bare `opaque`, `linear`, and `copyable` declaration prefixes are not accepted.

**[S-Derive]** A derive is requested only by a `derive(...)` attribute item on
the declaration of the type it is for
([ADR 0303](adr/0303-a-derive-is-requested-only-by-an-attribute-on-its-type.md)).
A standalone `derive Trait for Type` declaration is refused, whatever it
writes. Its help writes the attribute requesting the same implementation: the
traits alone where the request's head applies the type to its own parameters
and its bounds are the ones the type declares, with `where` and the bounds
and predicates it wrote, its parameters spelled as the type names them,
where it states more, and with `for` and the head where it declares no
parameter and applies the type to types; a parameter its head does not apply,
which only a trait argument names, becomes a binder. `derive[U: Equatable +
Copyable] Equatable for Cell[U]` beside `struct Cell[T]` is answered with
`@derive(Equatable where T: Equatable + Copyable)`, written above `struct
Cell`, and `derive[A] Count[A] for Plain` with `@derive[A](Count[A])`. A bound
the type's declaration already writes on a parameter, after its `:` or in its
`where`, is left out of the clause bound by bound, so beside `struct
Cell[T: Copyable]` the same request is answered with `@derive(Equatable where
T: Equatable)`. A trait an attribute of the type already requests the same way
is left out too, and is reported as repeated; a request naming only such
traits is answered by removing it, and one whose attribute would write neither
binders nor a clause adds its traits to the type's item that writes neither.
Where the file declares the type, the help writes the attribute there and
removes the request; where it does not, the help names the declaration. A
request for a primitive or for unit is answered that a derive targets a
concrete declaration, and one for a name nothing declares names no
declaration, beside the [N-Undefined] for the name. A request
naming an application with a `where`, and one whose binder would be spelled
as one of the type's own parameters, have no attribute the help can write,
and it says what to write instead. A refused request still requests what it
spells where it can: the program is checked as though the attribute were
written on the type of its own module, without its environment, so a use of
what it would derive, and an import only it names, report nothing more. Every
name it writes is read, in its bounds, its predicates and its traits'
arguments, so a name it misspells is reported beside the refusal.

**[T-Derive]** A derive request is one `derive(...)` item attached to a nominal
type ([S-Derive]). It is not an implementation by itself. An item may write
binders in `[...]` after `derive`: parameters of every implementation it
requests that the type does not declare, which only its traits' arguments
name, so `@derive[A](Count[A])` on `struct Plain` requests `Count[A]` for
every `A`. A binder spelled as one of the type's own parameters is refused
here, since those are in scope in the attribute already, and stands for that
parameter; its help removes it, with the `[...]` where it is the only one. Every trait of the item must name each binder in its arguments, as
an implementation's parameters are recovered from its key ([T-Impl]). An item
names one or more traits and may end with one clause, which applies to every
trait it names:
with none, the request is for every application of the type, conditional on
its field types as described below; with `where`, it is for every application
under the environment the clause states, the type's written constraints and
the predicates written, with nothing inferred from the fields; with `for`, it
is for the one application the clause names. The type's own parameters are in
scope in the clause. `for` names the annotated type applied to as many types
as it declares, none of them one of its own parameters, and its trait entries'
arguments name none of them either; another head, a head of another arity, and
one naming a parameter are refused here, at the head. Each trait entry
independently names a trait, its ordinary type arguments and its structural
template. A request is for one implementation, and `@derive(Score for
Mark[UInt8])` beside `@derive(Score for Mark[UInt16])` is two requests. Each
implementation of a trait taking no arguments is requested once ([T-Derive]);
aliases and qualified spellings of the trait do not evade that rule, and
neither does another spelling of the application: two `for` heads request one
application where they are written as one type, so after `@derive(Score for
Mark[UInt8])` each of `@derive(Score for Mark[ UInt8 ])`, `@derive(Score for
Mark[(UInt8)])` and `@derive(Score for Mark[Byte])`, with `Byte` an alias of
`UInt8`, is the request repeated. A trait with arguments may be requested once
per argument list. The implementations different requests generate are held to
the rules of ordinary implementations: two that are one implementation are
[N-Duplicate], and two that could answer for one type overlap ([T-Impl]), as a
request for every application does with a request, or a written
implementation, for one.

A library can declare variant annotations with `@annotation(variant)`.
Within a variant's interpolated format the holes designate payload positions.
The consuming template selects the declaration and supplies the matched
subject. A payload marker declared with `@annotation(payload, derive: Trait)`
requests the named trait with the type of the variant's single payload
as its argument. The marker's module supplies the trait identity.

An enum variant may carry `@display("…")` immediately before its name.
The enum must derive the standard library's `Display` trait, and each
variant has at most one annotation. Its format is a quoted string or an
interpolated literal. Each hole is a zero-based decimal payload ordinal,
optionally followed by an ordinary interpolation format spec. It names a
field of that variant, so a missing ordinal or an arbitrary expression is
[T-Derive] at the hole. A payload-free variant permits a literal message
with no holes. The existing structural requirement that every component
implements `Display` applies to annotated variants too; any additional
format requirement is checked as an ordinary interpolation. An annotation
without an applicable consuming derive is [T-Reflection] at the annotation.
The derived member observes the variant's payload through its ordinary
read pattern, renders the message through the supplied writer and preserves
the writer's failure. Variants without an annotation retain structural
formatting. `Debug` continues to show the variant's structure and payload.

`@derive(From[S])` on an enum requests the implementation `From[S]` for it that
wraps the source in the one variant whose only field has type `S`
(`std.convert` declares the template with `reflect.wrap`). The entry names the
source, so no variant converts without being named, and each entry names one
conversion: two entries of one source are refused as two implementations of one
key are. A struct or newtype target, a source no variant holds, and a source two
variants hold are [T-Derive] at the entry; a conversion that does more than wrap
is written as an `impl`. A variant may alternatively write `Variant(@from S)`:
the marker requests the ordinary attached derive for the standard library's
`From[S]` trait, in the same generic environment as the enum declaration.
A local trait with that name does not change the marker's meaning. The marked
variant must have exactly one payload field ([T-Derive]); even if another
variant holding the same type is unmarked, source selection is still ambiguous.
The existing implementation coherence rules also reject a duplicate explicit
derive or overlapping written conversion. An unmarked payload alone introduces
no implementation. The source is a written type and is held to what any
written type is held to, whether or not a variant holds it: a source refused as
a type, such as an array whose length is not a count ([T-ArraySize]), is
reported as that, once, and not as a missing variant. That holds for every
refusal of the source: an argument that does not meet the bound it is written
under ([T-Bound]), a callable that writes a unit result ([S-UnitResult]), and
an alias whose own type was refused, which is reported where the alias is
declared. The source is the argument the template wraps; a mistake in another
argument of the entry is independent of it, an undefined name included, so both
it and a source no variant holds are reported. The report names the type the
template wraps with the entry's arguments in its parameters' places, which is
the type a variant would have to hold. Unit is a source like any other, wrapped by a variant whose
only field is `()`. Source and payload are one type when they settle to one
type, which is the identity two implementations' arguments overlap at: an
array length is compared by what it counts, so `[UInt8; 2]` and
`[UInt8; 1 + 1]` are one source; an alias is the type it names; and a settled
reference is the type its implementation settles it to, so with
`impl Measure for Celsius { type Reading = Kelvin }` the source
`Celsius.Reading`, an alias of it, and `Read[Celsius]` with
`alias Read[T: Measure] = T.Reading` all select `Hot(Kelvin)`, and a payload
written `Celsius.Reading` holds a `Kelvin`. Two variants that settle to the
source's type, `Hot(Kelvin)` beside `Warm(Celsius.Reading)` with
`From[Kelvin]`, are the two variants [T-Derive] refuses. A payload read
through one of the enum's own parameters, `Held(T.Reading)` in
`enum Box[T: Measure]`, is settled by each instantiation and holds no type
the generic conversion could wrap. An entry refused because no variant, or
two, holds the source still declares its conversion, so a call of it is not a
second mistake. The generated
implementation is the same as a
handwritten one, so `?` finds it through the function's error type's `From`
([T-TryAnswer]) and `source.into()` through the `Into` bridge.

The trait and its template may belong to another loaded module than the type
the request is attached to. A request's implementation is generic over the
type's own parameters, or over none for an application, and over the item's
binders after them; the template's parameters are determined by the entry's
trait arguments. Inline bounds and
predicates form the ordinary normalized written constraint environment. A
missing template, ineligible target or unsupported trait application is
refused here for the affected trait entry only.

A non-generic trait may request a template explicitly selecting
`reflect.target: trait` through an inferred attached derive. If `Catalog`
derives `Inspect`, the expansion declares `CatalogInspect[Implementation]`
with the source trait's visibility and a phantom parameter constrained by
`Catalog`. The generated implementation of `Inspect` is for this companion.
Its name is the concatenation of the two declaration names. A conflicting name
is [N-Duplicate]. The companion contains no value of the implementation type.
A trait derive must supply the template trait's own arguments as usual.
A trait template may state `reflect.implementation: none` once to generate
the companion without the phantom implementation parameter. In this case
`CatalogInspect` requires only the signatures of `Catalog` and the template
cannot use `component.implementation`.
A trait template can state `reflect.project: Descriptor` to give the
companion a field for each signature. The named struct belongs to the
template's module. For a method `fn lookup(id: Id) -> Entry`, its field
is `lookup: Descriptor[Id, Entry]`. The field type uses the declared
parameter types in order followed by the return type, or unit for a
method returning nothing. A module qualifier in a copied signature uses
the imports of the file declaring the trait. The ordinary checker enforces
arity, visibility and bounds. The template can construct this companion with
`reflect.construct(reflect.product, ...)`; the recipe produces each
projected field in declaration order. A method descriptor can also select
`method.projected(Other, expression)` from a companion generated for
`Other` on the same trait. The expression is checked against that companion
with the same implementation parameter when one is required. A template
without an implementation parameter can only project a companion that also
omits it. `reflect.product.projected(Other, expression)` checks and returns
the whole companion, so a template can bind it once before traversing the
methods. A written `borrow` supplies a loan of the companion. The selected
field retains its declared type.
When a template projects a whole signature-only companion for a trait
without type arguments, that companion is also derived. The dependency
is shared across projections and an explicit request for the same companion.
The consumer may take its own type arguments. Its implicit dependency has
an independent, empty argument list. Dependencies are followed transitively.
Diagnostics for an implicit dependency point at the requesting derive.
With `reflect.parameters: packed`, a signature projection supplies two
type arguments. The first is unit for no parameters, the written type
for one parameter or a tuple of parameter types in declaration order
for several. For more than eight parameters, divide the sequence into
consecutive groups of size `ceil(count / 8)`, with a possibly shorter
last group. Pack each group recursively. Nine arguments therefore form
`((a, b), (c, d), (e, f), (g, h), i)`. The second type is the result
type. Packing requires
`reflect.project` and may be stated once.

A trait template may select `reflect.parameters: excluding_leading(inout)`,
`excluding_leading(read)` or `excluding_leading(sink)`. The selection omits
the first parameter only if its convention matches. The projection, count,
indexed types, metadata and traversal use the same remaining parameters,
in order, with ordinals starting at zero. The implementation callable
still receives the full signature. A traversal can use this selection
without declaring a projection. The shorter `reflect.parameters: inputs`
is equivalent to `reflect.parameters: excluding_leading(inout)`.

Inside a trait product traversal or construction recipe,
`for parameter in method.parameters`
walks the method's declared parameters in source order. A method with no
parameters contributes no iterations. Each parameter supplies `name`,
zero-based `ordinal`, written `Type` and `convention` (the string `read`,
`sink` or `inout`). These describe the signature and do not bind a value
of the parameter's type. The enclosing method remains the diagnostic site
and may anchor a requirement using the parameter's name.

A method descriptor also supplies `method.Input`, the type of the packed
parameters. `method.pack(|parameter| expression)` expands the expression
once per selected parameter in signature order. It produces unit for zero
parameters, the expression itself for one, or a tuple for several. The
descriptor has the same scope and metadata as in a parameter traversal.
Use `method.pack(|parameter| expression, release: true)` when later
expressions can fail after an earlier one acquires a resource. For two
or more parameters the expansion evaluates each expression into a local
of the parameter's type. It uses `defer let` for every local except the
last, then moves them together into the tuple. An early exit releases
the earlier values in reverse order. Ordinary Release and defer checks
apply, including [O-DeferDead] if a scheduled release can never run.
`parameter.of(input)` selects the corresponding place in a named packed
value. A template with an implementation can use `method.invoke(input)`
to call that implementation on the unpacked places. A second argument,
as in `method.invoke(input, &state)`, supplies a leading argument before
the unpacked parameters. Expansion leaves ownership, parameter conventions,
argument types and results to ordinary call checking. Each selected
`inout` parameter lends its place using `&`. The packed value must have
exactly the projected input type. Each tuple in a pack obeys the
component limit [S-Tuple]. The same grouping determines the type,
the value and each selected place.

For each admitted trait entry the template produces an independent ordinary
trait implementation in the target's module and copies each template function
into it. A foreign trait is reached through an ordinary generated import; a
same-module entry emits none. An empty marker template produces an ordinary
empty implementation; a function template produces ordinary members reached
through the trait's normal dispatch. One rejected group entry neither admits nor
rejects a sibling. Coherence and member compatibility apply to every generated
header exactly as to one written by hand, so a generated and a handwritten
implementation with overlapping keys conflict in the ordinary tier. Defaults
remain the lower selection tier.

For an application, target substitution maps each of the type's parameters to
the argument `for` writes in its position. Template substitution independently
maps each template parameter to the corresponding trait argument.

Before checking generated bodies, the compiler applies those substitutions to
target component types and template requirements. Every component requirement
must then be discharged by the ordinary implementation relation under the
derive's normalized written constraints.

A request with a `where` clause states its whole environment, and one with
`for` names every type: no bound is inferred for either from fields,
requirements or generated calls. A request with no clause on a generic type
instead makes its implementation conditional on its fields. For each struct
field or variant payload whose written type names one of the type's parameters,
the generated header gains one trailing predicate: that type, bounded by every
trait the template's component requirements name, at the entry's arguments.
`@derive(Equatable) struct Labelled[T] { label: Str, value: T }` therefore
implements `Equatable` for `Labelled[T]` where `T: Equatable`; a field
`tag: Tag[T]` contributes `Tag[T]: Equatable`, which asks nothing of `T` when
`Tag`'s implementation does not. Equal field types contribute one predicate. A
field naming no parameter, such as `label: Str`, and a phantom parameter, which
no field names, contribute none; such fields are checked once, at the derive, as
every field of a request with a clause is. The type's own written bounds still apply at every
use, and a template with no component requirement adds nothing. The predicates
are ordinary implementation predicates: coherence, selection and diagnostics
read them as they read written ones, and a use whose field type lacks the trait
is [T-Bound] at the use, naming the field type that fails. When the type at the
use is sealed from there, the note names the sealed type's own parameter and
argument instead of a field type the reader cannot see. A field whose type is an
instantiation of a declaration that implements the trait for no arguments at
all, such as `items: Vec[T, A]` for `Equatable`, would leave an implementation
that never applies, so the derive is [T-Derive] at that field.

A template for a single-operation trait may additionally name a function
with `reflect.discardable: function` when its component requirement names the
same trait without arguments. This selects an alternative for a component
whose type is discardable and lacks evidence for that trait under the
derive's constraints. The selected call is checked against the ordinary
function signature, including its ownership contract. A component with
declared evidence uses the trait operation. The fallback cannot satisfy
a requirement for a component that owes settlement.

A derived `Release` settles each component, the last component first. Each
component is decided once, at the derive, under the derive's own constraints:
the type's written bounds for a request with no clause, and the environment a
`where` clause states for one with it. A component whose type implements `Release`
there is released. One whose type is discardable there and not proven to
implement `Release` is discarded: it adds no requirement to the implementation
and is settled by `release.discard`, which runs nothing. Any other component is
released, which for a type naming a parameter is the field requirement above and
for a closed type is [T-Derive] at that field. So
`struct Pool[A: Allocator] { allocator: A, items: Vec[UInt64, A] }` derives
`Release` for every allocator: `A` is copyable because every allocator is, so
the allocator is discarded and the vector is released. A discarded component
whose type has an effectful `Release` at some instantiation is still discarded,
because the choice does not depend on the instantiation; bound the parameter by
`Release`, or state the environment with `where`, to release it instead;
`where T: Copyable` instead discards a component of type `T` whose field
types would otherwise require `T: Release`. A discardable
component adds no `Release` requirement to a request with no clause whichever way it
is settled, so whether a component's type implements `Release` is answered
against every derive's final requirements, and the order of declarations never
changes the choice.

A diagnostic about generated code is reported at the derive's trait entry in the
program's source. Where the code was generated for one component, the diagnostic
also points at that field or payload and names it as the source spells it
(`Pair.first`, `Shape.Circle.radius`, `Slot.Held.0` or `Meters.0`), never by a
binding name expansion chose. Two such diagnostics that say the same thing about
the same source are reported once.

When derived supertraits are required, each direct supertrait must have an
ordinary implementation generated by a derive request for the same normalized
head. The dependent derive's written constraints must discharge the
prerequisite's constraints, independently of parameter spelling and source
order. Handwritten implementations do not count as derived evidence, and the
predicate does not create missing prerequisites. Grouped entries remain
independent requests; none implies another.

The first undischarged component requirement for one trait entry is refused
here. Its primary location is that exact trait entry in the derive; secondary
locations identify the field, variant payload or newtype base and the template
bound. For an open component type the diagnostic states that the written derive
environment does not prove the capability. Rows are considered in case order,
component declaration order and then template-bound order. Different group
entries report independently.

An invalid template requirement is reported once under [T-Template] and
suppresses every body generated from that template, including one for an empty
target. An undischarged valid requirement suppresses only the affected trait
entry's generated bodies. Suppression prevents causally downstream type and
ownership diagnostics but does not remove the generated header from coherence or
implementation lookup, suppress sibling entries, or skip unrelated bodies. A
prerequisite derive suppressed by its own failed component requirement remains
poisoned provenance evidence, so its own diagnostic is not followed by a
dependent provenance cascade. Every generated body that passes these checks
receives the ordinary ownership and call rules.

**[T-Reflection]** Structural reflection is available inside a function member
of `template impl`, or in a product type fold answering an associated type
of that template. The complete answer in the latter case is
`reflect.product.fold[Constructor, reflect.component.Type]`, optionally
selecting one associated type from the component type as
`reflect.component.Type.Item`, or mapping it through a unary type alias as
`Project[reflect.component.Type]`. The alias must name a declaration taking
one type parameter. Its own generic bounds settle associated types, so a
template can express its lexical trait evidence across module boundaries.
The direct selection form uses ordinary trait visibility at the expansion
site; expansion adds no trait to the target module's scope. The constructor
is a type declaration taking exactly two type parameters, supplied without
arguments. The template must
require `reflect.target: struct`. A product of one field yields that
field's written, selected or mapped type; a product of three fields
with element types `A`, `B` and `C` yields
`Constructor[Constructor[A, B], C]`, in declaration order. An empty
product cannot derive it ([T-Derive]). The compiler renders ordinary
type applications, with the selected field's source identity. Each application
and associated selection is checked by existing rules. The fold is not a
runtime value or a way to construct values.
`reflect.case` is a pattern consumed by a `match`
arm and expands once for each structural case. Within that arm, a nested match
may use `reflect.same_case` for one named subject and an optional final
`reflect.other_case`; the former selects the enclosing concrete case and the
latter denotes all other cases. An independent `reflect.case` may not appear
while another reflected case is active.

An observed component loop iterates over exactly `reflect.components` or
`reflect.components.reversed` inside an active reflected case. Its `of`
operation takes exactly one argument naming a subject matched by the active
case or same-case arm. Subject identity follows the resolved binding, not its
spelling.

A type-only product loop iterates over exactly `reflect.product.components` or
`reflect.product.components.reversed` in a template declaring
`reflect.target: struct` or `reflect.target: type`, outside any active reflected
case or component recipe. It reads the struct's declaration-ordered fields or
the newtype's single positional base at ordinal zero without a subject value. Its descriptor has no `of` operation. The descriptor's
`component.Type` denotes the substituted written field type and is valid in
type positions without arguments, as in a construction recipe. There is no
active case metadata in a type-only product loop.

In a template declaring `reflect.target: trait` the same product loop visits
the trait's function signatures in declaration order. It excludes tests,
associated types and projections. The descriptor's `name`, `ordinal`,
`documentation` and annotation selectors refer to that method. Its `Type`
is the written result type. `component.implementation` denotes the selected
member of the companion's implementing type. A call or a conversion to a
callable is checked against that signature, including its ownership contract.
`component.parameter_count` counts the written parameters.
`component.Parameter[0]` names the first parameter's written type. The
index is a zero-based decimal literal. An index outside a selected
signature's parameters is [T-Reflection] at that signature. For a unary
signature `component.parameter_name` is the declared parameter's name.
A `require_text` check using `one_span` can supply `span_name` to compare
the enclosed spelling against a literal, a reflected component name or a
unary parameter name.
A schema may select `@annotation(method)` for a trait method or
`@annotation(component)` for a field or method. An annotation on a method
must be consumed by an applicable derive as for a field.

A method's `has_parameter_annotation` uses the same selectors as
`has_annotation` and tests whether at least one selected parameter has
the marker or argument. It follows the same projection as the parameter
traversal.

A library can declare `@annotation(parameter)` for a trait method's
parameters. The method may be a signature or have a default body in the trait.
Ordinary function declarations and implementation methods have no parameter
metadata. Write the annotation before the parameter's passing convention and
name. Inside `for parameter in method.parameters`, the selectors
`parameter.has_annotation(marker)`, `parameter.annotation(marker, "key")`
and `parameter.annotation_count(marker, "key")` read the annotation on
that parameter. The same target, argument and
consumption checks apply as for method metadata. The parameter keeps its
declared passing convention and the callable's type is independent of
the annotation.

A template traversing a trait product may use
`for marker in method.result_chain(Family, 1)` to read annotations on
result type arguments. Supply a nominal family and a zero-based literal
index into its declared arguments. The traversal starts at the method's
written result and follows the first written type argument at each
nominal application. It reads aliases with their substitutions. At each
application of the selected family it visits the nominal declaration of
the selected written argument, if present. The walk visits the outside
wrapper first and preserves repeated occurrences. It uses the existing
answer depth bound.

The descriptor supplies `ordinal`, `has_annotation`, `annotation` and
`annotation_count`. The ordinal counts visits from zero within the
method. The annotations belong to the selected type declaration. A
uniqueness check in the walk is scoped to the method, as in a parameter
loop. Appending `.cases` visits the variants of each selected enum in
declaration order. Other arguments contribute no cases. The ordinal counts
all visits in the method, including repeated occurrences. The same selectors
then read variant annotations. A requirement anchored to an annotation
argument points at its original source. A result descriptor also supports
`matches_literal` on its own annotation values.
See [ADR 0471](adr/0471-reflect-annotations-on-result-type-arguments.md)
and [ADR 0472](adr/0472-reflect-cases-of-result-arguments.md).

A type-only sum loop iterates over `reflect.sum.cases` or
`reflect.sum.cases.reversed` in a template declaring `reflect.target: enum`,
outside any reflected case, component loop or construction recipe. Its
descriptor's `name`, `ordinal`, `components_named` and `component_count`
have the same meaning and types as observed case metadata, and
`lower_name` is its ASCII lowercase name as a `Str`. Within a static
case, a component loop over `reflect.components` or its reversed form
provides type-only component metadata, with no `of` operation or subject.
The static case descriptor can select its own case as the first argument
to `reflect.construct`; the usual recipe and finalization rules apply.
The descriptor's `value` constructs the selected case without a recipe
and requires every declared case of the target enum to have no components.
A static case descriptor has no runtime representation and cannot escape
its lexical traversal. Reflection loops cannot receive a break or continue;
an ordinary loop inside their bodies can receive its own control transfers.

All reflection loops use an ordinary `for` with one binder name, never a tuple
pattern or a lending convention. Only a static case may contain a type-only
component loop. The binder is a descriptor with no runtime representation.
Expansion writes one ordinary block per case or component, in forward or
reversed order; an empty product or sum writes an empty block.
When a member call's brackets use a descriptor, the type projection and value
metadata are substituted before the ordinary generated call is checked.

Inside an active case, `reflect.case.name`, `reflect.case.ordinal`,
`reflect.case.components_named` and `reflect.case.component_count` are
respectively a `Str`, `UInt64`, `Bool` and `UInt64`. Inside a component loop,
`component.name` and `component.ordinal` are a `Str` and `UInt64`. The
`component.kebab_name` descriptor is its name with ASCII letters lowercased
and underscores replaced by hyphens. Inside an
active case, `reflect.case.has_annotation(marker)` is a `Bool` descriptor that
says whether the selected enum variant carries the declared annotation.
`reflect.case.annotation(marker, "key")` selects its typed argument.
A static case in a loop accepts these same two selectors on the loop binder.
`reflect.case.interpolate(subject, marker)` expands to the annotation's literal or
ordinary interpolation using the selected case's bound payload places.
It takes the active named subject outside a component loop or recipe.
An unannotated case yields empty text. The operation is an ordinary value
in the generated body, not a compile-time text descriptor. Struct
component names are field names; positional enum and newtype components use
the decimal spelling of their ordinal. A component descriptor also exposes
`component.documentation` as a `Str`. A static enum case descriptor exposes
`variant.documentation` as a `Str`. These denote the text of the consecutive
`///` comment tokens immediately preceding the name, stripped of their marker
and one optional separating space, joined with a newline. Whitespace between
tokens does not change that association. An annotation before an enum variant allows an immediately preceding
documentation comment to describe the variant as well. Any other token
interrupts the association. An undocumented name or positional component
yields the empty string.

Type-only product components and product construction recipes expose
`component.has_default` as a Bool and `component.default` as the field's
written expression. The latter requires a declared default. They expose
`component.optional`, `component.boolean` and `component.payloadless_enum`
for the corresponding resolved structural shapes. A field can compare its
nominal type declaration with `component.type_head_is(Type)`, and the sole
type argument's declaration with `component.argument_head_is(Type)`. These
predicates follow aliases and apply substitutions before comparing declaration
identities. The second predicate is false for a field without exactly one
type argument. Neither predicate compares the arguments of the named
declaration. A product exposes
`reflect.product.documentation` as its declaration's documentation.

A site annotation names a schema declaration or a module constant and
supplies positional or named expression arguments. A library can mark
a function with `@annotation(field)`, `@annotation(product)` or
`@annotation(both)` for a field or product, or `@annotation(sum)` for an enum. Its parameters declare the argument names, types and
defaults. An `Option[T]` parameter admits omission and checks a supplied
expression against `T`. An omitted optional parameter has no selected value.
Each site instantiates the annotation signature once. Supplied values,
including tuple elements and array lengths, settle shared parameters
together. A later argument can establish the type of an earlier unqualified
case. The checker verifies their bounds even when a template only queries
presence. A structural name selected as a field name is not a
value argument. A parameter depending on the annotated field's type is checked in the
generated consuming operation, which supplies the context for its values.
A dependent array or tuple literal must still have its declared shape.
Check the closed parts of its type even if the template only tests presence.
The target restriction and argument list are checked at the site. The
schema function is never called by the annotation. An omitted
argument with a default can be read by its parameter name. Presence and
count selectors describe arguments actually written. Qualify the declaration through an import, its alias or
the declaring module's own name. The resolved declaration is unique on its
site and named argument keys are unique. A type-only product or component
selects metadata with `has_annotation(declaration, key?)`,
`annotation(declaration, key?)` or `annotation_count(declaration, key?)`.
An enum template uses the same selectors and `require` on `reflect.sum` for its declaration.
The selector names the same declaration through normal name resolution. The
optional key is a literal identifier spelling known to expansion.
For product and component presence checks, a nonempty array of declarations
or keys selects alternatives. The check visits declarations and then keys
in written order and stops at the first match. Only visited selectors count
toward consumption.
An absent key selects the
annotation itself for presence and its positional argument for value access.
Count is zero for no matching argument, one for a scalar expression and the
element count for an array or tuple literal. Value access to absent metadata
is refused. `component.annotation_name` instead reads a name or string,
including a bare name that has no lexical binding. A value selector still
requires a lexically resolved value. For a typed annotation, checking
presence alone cannot establish a structural use of an unbound name. Each site and each supplied argument
must be selected by an applicable derive or construction order selector.
Only the branches actually expanded count. An unkeyed presence check
acknowledges the site. A keyed check selects only that argument. Reading
one field's default does not account for another field's default. The
observations of every applicable derive on the product are combined.

Within a structural product component loop, `component.require(condition,
message, label)` evaluates a descriptor condition using the same rules as a
statically selected branch. The last two arguments are literal strings.
When the condition is false, the derive fails with [T-Derive] at the field
name and reports the template's message and label. A satisfied requirement
expands to unit and has no runtime validation work. An optional fourth
argument, `at: component.annotation_name(...)`, `at: component.annotation(...)`
or `at: component.default`, places the diagnostic at the selected argument
or default. `component.is_constant(value)` asks whether an annotation value
or field default folds to a value during expansion. It answers false for
an absent expression, a computation that needs execution or a constant
expression without a value. The test never runs the initializer.
`component.matches_literal(value, literal)` compares a selected
annotation value or field default with a Boolean, unsigned integer or
variant literal. An integer literal must fit in UInt64. The comparison
uses the folded truth or integer value, including named constants, and the
written spelling for a variant. A value that cannot be folded does not
match a Boolean or integer literal.
An absent expression does not match. A component name, annotation name or
active case name, including its lowercase spelling, may be compared with
another name or a string literal using `==` or `!=`. A sum requirement inside
a case loop points at the offending case unless it selects a different anchor. In a product component loop,
`reflect.product.has_field(name)` checks for a field whose declared name
matches the selected name. The lookup accepts a component name or an
annotation name and compares the decoded spelling.

A product component may also use `component.require_unique(name, message,
label)`. The first argument selects the component's name, an annotation name
or an annotation argument containing constant names. A string literal can
also supply a fixed key. A value selector uses the folded value, including
through aliases and module imports. An explicit name selector reads the
declared spelling. A value that cannot be resolved during expansion is
refused. A list contributes each
name separately. The template member shares one set across its selected
branches and fields. An already selected spelling fails with [T-Derive] at
the later occurrence. The other arguments supply the diagnostic text. The
message or label may include `{name}` in a raw literal to identify the repeated spelling.
An optional `group:` identifier string selects an independent set.
A literal `prefix:` is prepended to each name, including one selected by
`component.kebab_name`. An `element:` integer selects a zero-based tuple
position from each supplied element. The optional pair `delimiters:` removes
text inside the two literal delimiters for comparison. A literal
`preserve_suffix:` retains a matching suffix inside each span. The original
value is still available to the generated implementation. A uniqueness
check inside a parameter traversal can select `parameter.name` and groups
names within the enclosing method. With `folded: true`, the comparison folds ASCII letters.

`component.include_schema()` incorporates the selected field's structural
contributions for the same trait in declaration order. A handwritten group
continues to use the library's ordinary runtime checks. Nested conflicts
point to both declarations. A literal `nested:` may supply a different
message for an inherited collision. A numeric `rank:` permits repeated
keys in nondecreasing rank order. No runtime name set is constructed.

`reflect.product.has_field(name, without: marker)` admits a field only if
it lacks that annotation. With `via: marker, key: "name"` it instead tests
whether the named argument on that field refers back to the current field.
Each marker or key selector also accepts a nonempty array of alternatives.
An exclusion rejects any matching marker. A reverse lookup succeeds for
any matching marker and key. It does not consume the other field's metadata.
A component can ask `reflect.product.common_source(name, via: marker,
key: "link")` whether some field reaches both the current field and the
named field. The selected structural names give directed links among the
product's fields. Every field reaches itself. A `symmetric:` key makes
links selected by that key bidirectional. The check follows each link at
most once per search, including on cycles, and leaves consumption to the
field that declares each link.
The product itself may use `reflect.product.require` with a product
annotation as the diagnostic anchor. Both the product and a component may
use `require_text(value, message, label)` on an annotation argument.
An absent value fails this requirement at the field or product name.
A prefix restriction accepts a nonempty constant string or an array of
nonempty constant strings. The selected value must start with at least one
listed prefix. Optional literal restrictions specify minimum or maximum
scalar count, forbidden bytes, rejected spellings and tuple element projection.
`forbid` checks the entire value. With a prefix restriction,
`forbid_after_prefix` checks only the text following the longest matching
prefix. The two checks may be used together. `alphabet` takes nonempty
constant text and requires every byte of the value to occur in it.
`reject_folded` takes a nonempty constant array of nonempty strings and
rejects any exact match under ASCII case folding.
`reject_parts` rejects any listed substring. `reject_suffixes` rejects a
value ending in any listed string. `one_span` takes a pair of
nonempty literal delimiters and requires exactly one nonempty span without
stray or nested delimiters. With `separated_by` the span must be a whole
item in the separated text, and its contents cannot include the separator.
Alternatively, `unique_spans` takes a delimiter pair and requires
`separated_by`. Each item may be plain text without delimiters or a
single nonempty delimited name. Names must be distinct within the value.
A `final_suffix` is permitted at the end of the last item's name only.
The suffix is excluded from the name when testing for emptiness and
duplicates. `span_name` applies only to `one_span`. In a method
template, `unique_spans` also accepts `span_names: method.parameters`.
The delimited names must then form a nonempty prefix of the signature's
parameter names, in declaration order. A leading mutable context is
excluded when the template selects `reflect.parameters: excluding_leading(inout)` or its shorthand `inputs`.
With `span_names: method.parameters.excluding([marker, other])`, compare
the whole sequence to the names of the selected parameters without those
annotations, including an empty sequence when every parameter is excluded.
A single marker can be written without the list.

A product template can use `reflect.product.exclude_bounds(marker, key?)`
to omit its structural component requirements for fields selected by an
annotation or argument. This applies to the whole template. The generated
body still has to type-check and settle every owned value.

Copied defaults and annotation expressions retain source bindings through
expansion and are checked as ordinary generated expressions. The descriptor
has no runtime representation. Struct-level CLI metadata and field CLI
metadata require the canonical `std.cli.Arguments` derive. It checks literal
schema spellings and statically decidable range contradictions, then emits
ordinary typed registration and decoding calls. For range ordering, integer
constants compare exactly. A floating literal with an explicit primitive
type is rounded once at that width before comparing it, even when reached
through another constant. A literal whose width still depends on the
generated call cannot establish an order that differs across widths. A bare `@cli.subcommand`
selects a command enum or optional command enum as the record's one child
group. It cannot combine option or positional metadata. An optional command
may default to None. A field's documentation
may precede its site annotations. Command metadata uses `@cli.command`,
option fields use `@cli.option` and positional fields use `@cli.positional`.
These rules extend ADR 0443 and revise it through ADR 0462.

An interpolated literal whose every value is a descriptor written without a
format spec is the plain `Str` literal it spells: each value is written as
`Display` writes it, and the text around the values keeps its escapes and
doubled braces. So inside a component loop over `Point`'s first field,
`"{reflect.case.name} {{ {component.name}: "` is the literal `"Point {{ x: "`.
A literal with any other value, or a format spec, is an ordinary interpolated
literal.

An `if` whose condition reads at least one descriptor and is built only from
`Bool` and `UInt64` descriptors, integer and `Bool` literals, `!`, `&&`, `||`,
`==` and `!=` between two `Bool` or two integer operands, `<`, `<=`, `>` and
`>=` between integers, and parentheses is decided during expansion, separately
for each
case and component. Expansion writes only the selected branch: its block, the
`if` an `else if` selects (decided in turn when its own condition qualifies),
or an empty block when the condition is false and there is no `else`. An `if`
without `else` has type `()` whichever branch is kept, so its block must be
`()` as an ordinary one's must. The branch
not selected is not part of that case's generated code, so it is neither
checked nor run there. A `let` or `var` of the template whose every use in one
generated copy sat in branches that copy does not select is spelled with a
leading `_` there, as a parameter whose uses expansion dropped is, so it is not
unused.
A descriptor's value does not depend on traversal order, so a condition decides
the same branch in a `reflect.components.reversed` loop as in a forward one.
An integer comparison is decided only when an operand is a descriptor, which
gives a literal on the other side the descriptor's type `UInt64`; two literals
compared are `Int64`, as anywhere, so that comparison is ordinary code and a
condition holding one is not decided.

A structural `if` or `require` condition may also be a direct call to an
ordinary scalar predicate, optionally negated. The function must be a
non-generic top-level function without a where clause. Its read parameters
are `Bool` or `UInt64` without defaults, and its result is `Bool`. Its body
contains just a single expression using those parameters, the literals and
the operators above. In that expression a parameter acts as a descriptor
of its declared type. The positional arguments must be decidable expressions
of the corresponding types and together must read at least one descriptor.
Expansion uses the function's own parameter names and evaluates its arguments
once, in source order. The ordinary function is still checked as declared.
An unsupported call is ordinary code in an `if`, and cannot supply a
`require` condition. See [ADR 0470](adr/0470-scalar-predicates-in-structural-templates.md).

Any other condition is ordinary code over the descriptors' values. Case and
component ordinals follow declaration order. `reflect.ordinal_of(value)` is
available only outside reflected cases and component loops and evaluates its
argument once before selecting that value's case ordinal.

`reflect.wrap(parameter)` constructs the one variant of an enum target whose
only field has the written type of the member's parameter `parameter`, applied
to the value `parameter` holds, as that variant's ordinary constructor does. It
is available outside reflected cases and component loops, in a template
declaring `reflect.target: enum`, and its argument is a parameter of the member.
The variant is selected when the generated implementation is checked: the
parameter's type, with the template's parameters standing for the entry's
trait arguments, is compared with the type of each variant of one field, and
two are one where they settle to one type, as two implementations' arguments
are where coherence decides whether they overlap. A variant with no field,
several fields, or a different type is not selected. No variant selected, or
two, is [T-Derive] at the entry; any other use is [T-Reflection]. The
generated text a tool shows, and the text a derive is compared with when it is
replaced by its expansion, names the selected variant's constructor.

Bare reflection roots, bare descriptors, unsupported selections, and descriptor
uses in any other position are refused. A `break` or `continue` may not target
a reflected loop; a transfer targeting an ordinary loop nested in its body
remains ordinary.

`reflect.construct(selector, |component| { ...; local }, { ... })` constructs a
target from declaration-ordered component recipes. The selector is
`reflect.product` for a struct, the active `reflect.case` for a struct or enum
variant, or the lexical descriptor of the enclosing static sum case.
These selectors exclude newtypes, including active newtype cases. A template
declaring `reflect.target: type` may select `reflect.checked_newtype` outside
reflected cases and loops. This selector prepares the newtype's single base
component and answers the prelude's `Option[Self]` through its ordinary
constructor. A refined target uses its fallible constructor; an unrefined
target constructs the nominal value and wraps it in `Option.Some`, using the
prelude declaration even where a module shadows `Option`. The ordinary
constructor checks apply, including type argument inference and visibility.
An invalid selector or construction shape is [T-Reflection].

A template explicitly selecting a struct product may supply a fourth named
argument, `first_annotation: declaration`, naming the annotation constant.
The expansion
materializes fields carrying that annotation first, preserving declaration order
within both the selected and remaining groups. Each field's original ordinal,
local binding identity and final constructor position are preserved. An invalid
selector is [T-Reflection]. This extends [ADR 0450](adr/0450-reflected-construction-can-prioritize-annotated-fields.md).
The first three operands are positional. A structural operation cannot use a
callable lending or fallible construction marker.

The recipe has exactly one unannotated descriptor and a block body. It has no
explicit captures, passing/callable convention, return annotation or contract.
Its descriptor exposes `name`, `ordinal` and written `Type`; `component.Type`
denotes the substituted field or payload type and is valid only in type
positions, without arguments. A construction descriptor has no observed subject
and therefore no `of` operation. A recipe's final expression must name a local
let, var or destructured binding declared directly in that recipe; parentheses
may group the name. Arbitrary expressions, the descriptor, outer bindings and
nested-scope bindings are refused under [T-Reflection].

Expansion places each recipe's top-level statements in one ordinary block,
renaming declarations and references by binding identity, shadows, shorthand
fields and capture sources included. Nested lambda parameter labels and capture
aliases retain their spelling; shorthand captures become explicit aliases when
their source is renamed. Expansion preserves outer bindings and gives each
component distinct locals. The finalization
block runs once after all recipes succeed and before the constructor consumes
each yielded local exactly once. It must fall through with unit under ordinary
[T-Mismatch] checking and cannot refer to recipe locals. Empty products skip the
recipe and still run finalization. Structs use contextual literals; a selected
enum case uses its exact ordinary variant constructor and payload order.
Checked newtype construction also runs finalization before the constructor;
a refinement refusal answers `None`.

A recipe's `?`, `return` or panic leaves the enclosing generated function along
ordinary paths; it is not a runtime callback. Written defers remain active
across later recipes and finalization. Success consumes the completed values
into the result and cancels their defers. Failure runs remaining defers in
reverse order. Expansion inserts no release, defer, default or rollback; missing
cleanup, moved results and dead defers receive ordinary ownership diagnostics.
Nested construction recipes and reflected component loops inside a recipe are
[T-Reflection]; ordinary nested blocks and loops retain their scope rules.

`reflect.fold(reflect.components, |field| seed, |previous, field| { ... })`
folds a nonempty struct's components in declaration order, inside its observed
`reflect.case`. The template requires `reflect.target: struct`. The seed is
an expression evaluated for the first field. The step body is a block whose
first statement directly initializes a local binding from `previous`; the
placeholder may occur only as that initializer. Both recipes admit the
active observed field's `of`, `name`, `ordinal` and written `Type`. These
parameters are structural descriptors and placeholders, with no callable
annotation or explicit capture. The three operands are positional and no
call or fallible-construction marker may prefix the structural operation.
The fold expands each step by placing the
already folded ordinary expression in its first initializer, with distinct
recipe-local names and component origins. The expansion preserves the fold
call's grouping as an expression. One field evaluates only the seed;
a product with no fields cannot derive the trait ([T-Derive]). The first
binding can use `defer let` to settle an owned prefix before additional
fallible operations. The ordinary checker decides every generated expression,
including ownership and any failures. A recipe cannot nest a reflected fold,
construction or reflected component loop. Ordinary scoped blocks and loops
retain their existing rules.

Template expansion erases every reflection operation: reflection roots,
descriptors and reflected control constructs do not reach type checking,
ownership or lowering. The generated body is ordinary source, and
`component.of` produces a place whose position determines whether it is read,
moved or mutated.

A struct has one named case whose components are its fields, an enum has one
case per variant whose components are that variant's payloads, and a newtype has
one named case whose sole positional component is its base. `.reversed`
reverses component order and nothing else. An empty struct retains an ordinary
`Empty {}` pattern, so a consuming match still consumes the zero-component
product as a whole. An uninhabited enum expands to `match value {}`; an ordinary
empty match is admitted only for a scrutinee with no values, `Never` or an
enum declaring no variants, has type `Never`, and ends that ownership path.
An empty match over any other type is [T-Cover].

**[T-Where]** A type predicate in a trailing `where` clause constrains a type
expression that depends on an open type or length parameter. The parameter may
belong to the declaration carrying the clause or to an enclosing generic scope. A concrete
subject such as `where UInt8: Copyable`, and a type predicate where neither
scope supplies an open parameter, are refused because they constrain no generic
declaration. Ownership contracts in a callable's `where` clause do not require a
generic parameter and are checked by [T-BorrowContract].

A trait's implicit `Self` is open on the same terms as a written parameter. An
implementation's `Self` is open only where its head depends on an open
parameter; a concrete implementation does not turn its head into a generic
constraint subject merely by spelling it `Self`.

Functions, bodyless function and projection signatures, structs, enums, traits
and implementations may carry the clause. Its subject may be a parameter,
another open type expression or an associated projection such as `I.Item` or
`Self.Error`. Its requirements are the existing bound grammar: named traits with
arguments, an exact structural callable type, a capability, or a `+` list of
them. A predicate may instead equate two types, [T-Equal]. The clause adds no
negative, region or value predicate.

An inline parameter bound is shorthand for a constraint whose subject is that
parameter; both forms contribute to one per-declaration set of subject type
expressions and requirements. All constraints are collected before projected
subjects resolve, so predicate order is irrelevant: `where I.Item: Copyable,
I: Iterator` and its reverse define the same set. Resolving an associated name
requires a declaring bound in that set. A bound declares the name when its
trait does or, where its trait does not, when a supertrait does: the search
follows the trait's supertraits transitively and stops at the nearest
declaration on each path. So `I.Item` under `I: DoubleEnded`, where `trait
DoubleEnded: Iterator`, is `Iterator`'s `Item` read at the key (`Iterator`,
`Item`, `I`), the same type `I: Iterator` names, and the supertrait is read at
the arguments the requirement chain gives it. `Self.Item` inside a trait, and
inside an implementation of it, resolves the same way through the trait's own
supertraits; in an implementation it is what the supertrait's implementation
for the same type settled. One trait reached along two paths is one
declaration. No such bound gives the ordinary unresolved-name error at the
projection, naming the trait the bound wrote; two declaring traits, whether
named by two bounds or reached through supertraits, and one supertrait
required at two argument lists give [N-Ambiguous]. No qualification selects
between them; a parameter bounded by one of the traits alone reads its
declaration.

**[T-Equal]** A predicate `A == B` in a `where` clause says the two types are
one type. At least one side is an associated projection read through a bound in
the declaration's set (`I.Item`, `Self.Iter.Item`). An equality between two type
parameters, or between a type parameter and a type written without one, is
refused: the declaration has a parameter too many, and writes the one type for
both. So is a projection equated with a type that holds it
(`I.Item == Option[I.Item]`), and an equality that would make one projection two
different types that are not projections (`I.Item == UInt8, I.Item == UInt16`).
Equalities are judged together: two that make a projection hold itself
(`I.Item == Vec[J.Item], J.Item == I.Item`) are refused, and so is a type
written on one side that holds a projection another equality settles
(`I.Item == Option[J.Item], J.Item == UInt8`, where `Option[UInt8]` is the type
to write). A trait's own `where` clause cannot equate types; the equality goes
on the operation or implementation that needs it. `where A = B` is [S-Type],
with the help to write `==`, and is one report.

Inside the declaration, and inside the members of an implementation that
writes it, the equalities form classes, and every member of a class reads
as one representative: the member that is not a projection, where there is one,
and otherwise the right-hand side of the first equality that formed the class.
Under `where B.Item == A.Item` a `B.Item` is an `A.Item`, in the signature and
in the body, and a bound written on either side is a bound on both. Which side
is written first changes only which name a message prints.

Wherever the declaration's parameters are settled -- a call, a type's
instantiation, a provided operation read at its receiver's `Self`, an
implementation chosen for a key -- both sides are read at that settling and
must be one type; otherwise the use is refused, naming both settled types and
citing the clause. A value such a use built is not refused again, for the same
two types, where the body uses it. A type written with a parameter's default
is filled before the check. At a call, after the receiver and the arguments
have settled what they settle, a side still holding a parameter of the callee
is matched against the other side's settled type, and settles the parameters
it holds as an argument would. A member's equality is read through both its
own arguments and the enclosing implementation's arguments, or its selected
trait key, so an associated type of its receiver can determine an open type
or length parameter of the method. If the receiver itself is unknown, its
associated type does not determine which implementation it names. A default
fills only a parameter neither the arguments nor an equality settles:
`fn split[L, R, S: Sequence](sink s: S) where S.Iter.Item
== (L, R)` settles `L` and `R` from the items. A settled side whose shape the
other cannot take is refused at the equality. A parameter settled this way can
settle another equality, regardless of their written order. An implementation's equality
restricts the keys it serves, as its bounds do; it does not make two
implementations disjoint, so two that differ only by an equality overlap.

Instantiation substitutes a concrete type for each constraint subject, and
[T-Bound] checks every requirement. When a generic declaration passes an open
parameter or projection to a bounded position, its context must already promise
enough to discharge that bound, without waiting for a concrete instantiation.

Implementation predicates restrict the instantiations supported by the unique
implementation. They cannot distinguish overlapping implementations, rank
candidates or enable specialisation
([ADR 0107](adr/0107-a-trailing-where-predicate-constrains-any-open-type-expression.md)).

**[T-Bound]** A type argument must satisfy its parameter's bounds, and a generic
type must receive its declared number of arguments: all of them, or all but the
trailing parameters that declare a default ([T-ArgumentDefault]), in which case
the diagnostic says the type takes `N to M` arguments. A substituted `where`
subject must satisfy every requirement of its predicate. Applying arguments to a
type that declares none also violates this rule, and so does a call naming a
number of type arguments other than the number of type parameters its function
declares, as `double[UInt8](2)` does where `double` declares none. A bound
supplies as many arguments as its trait declares and one list of bounds names
no capability twice, whatever it bounds: `where Box[T]: Mark` is held to the
trait's arity and `where Box[T]: Copyable + Copyable` is refused, as the same
bounds written on `T` are.

Where the unmet requirement is `Discardable` written on a function's own `where`
clause for a subject the clause spells out, such as `Self.Iter.Item`, the help
says that the function may dispose of a value of the type, so it requires the
type to be Discardable, and the fix is to give the value to an operation that
keeps it or to settle it before. A bound written on a type parameter,
`[T: Discardable]`, states what the parameter must be and keeps the general help.

Where the unmet requirement is a trait, whether at a bound, at an operation
reached through `Self`, or at an operator, the help offers only edits the
program can make:

- For a type parameter inside a generic body, which implements only what its
  bounds promise, it offers adding the trait to the parameter's bounds.
- For a closure and `Release`, which a closure implements when every capture it
  owns does, it names the first capture that does not and offers the edit that
  capture's type needs.
- No `impl` head can name a closure's type or an array's type, so for those it
  says so and offers passing another value.
- When a module of the program owns a side of the implementation under
  [M-Impl], it offers implementing the trait, naming the modules that may write
  it when the module reporting the error may not.
- When neither side is the program's, as with `Ordered` and `Float64`, which
  the library declares, it says so and offers a type the program declares that
  wraps the type and implements the trait; [M-Impl] gives the same help where
  such an `impl` is written. For unit, a callable type or an observation, whose
  only implementations are the trait module's, it says that only the library
  may write one.

It offers dropping the bound only where the program wrote the bound, not where
the library or a derive did.

Where an implementation matches the type but one of its own requirements is
unmet, a note names that requirement, following it down to the last one unmet,
and implementing the trait again would overlap that implementation. The help
then names the edit that last requirement needs, under the same rules: a trait
to implement for a type, a bound to add, or `@copyable` to mark on a type the
program declares. A capability the library's type lacks cannot be added, and
neither can an implementation that would overlap one already matching the type,
as when the requirements never end; the help then offers another value.

The closed `Integer` bound admits exactly Int8, Int16, Int32, Int64, UInt8,
UInt16, UInt32 and UInt64. It excludes Bool, the floats, nominal newtypes and
user-defined types. It takes no arguments and cannot be implemented by a user. A
declared trait named Integer shadows the built-in bound and supplies only that
trait's ordinary promises. Inline, trailing and inherited Integer bounds provide
the same evidence. Every member is Copyable and Discardable, so the bound
entails those capabilities without changing the explicit-copy rule for authored
symbolic types. They are also Owned, so a value of an Integer-bounded parameter
carries no dependency (§5.3).

The `Owned` bound admits a type whose values can carry no dependency (§5.3). A
type argument for an Owned parameter must carry nothing, which is decided by the
type's representation, private fields included; a type parameter passed on
meets it only when it is itself bounded Owned. A trait named at arguments meets
its parameters' bounds the same way wherever a bound names it: on a type
parameter, in a `where` clause, in a supertrait list, on an associated type,
and in a trait signature at `Self` or `Self.Item`. The refusal names
a path from the argument to what it carries, such as a field holding a `Str` or
a `borrow`, through parts the program can select: it stops at a type whose
representation is sealed and at a newtype's base. Its help offers only edits
the program can make: adding `Owned` to the bounds of a parameter the path ends
at, or `where I.Item: Owned` for an associated type, and dropping the bound where
the program wrote it. `Owned` written twice on one subject is [T-Bound].
The `Shareable` bound admits a type two tasks may read one value of at once
(§5.3), decided the same way and refused the same way: the refusal names the
path to the part that is not shareable, such as a field holding a
`mem.Handle`, the `@unshareable` type it reaches, or the type parameter
not bounded `Shareable`. `Shareable` is written, promised in a `where` clause
and refused on an enclosing declaration's parameter exactly as `Owned` is.
The `Isolated` bound admits a type whose values hold no end of a session
(§5.3), decided and refused the same way: the refusal names the path to the
`session.Chan` it reaches, the erased `mem.Closure` that may hold one, or the
type parameter not bounded `Isolated`, and is written, promised and refused on
an enclosing declaration's parameter exactly as `Owned` is.
`Owned` is written on a type parameter, inline or in its declaration's own
`where` clause, or in that clause on an associated type read through one of the
declaration's own parameters: `where I.Item: Owned` under `[I: Iterator]`, or
`where Self.Item: Owned` on a trait signature, whose `Self` is its own. On a
parameter of an enclosing declaration, such as an implementation's `T` written
in a method's `where`, in a trait's bound list or on an associated type's
declaration it is [T-Bound]: the promise would hold in declarations that never
made it. Since every `Integer` is `Owned`, `where I.Item: Integer` under
`[I: Iterator]` promises what `where I.Item: Owned` does, and a type holding an
`I.Item` there carries nothing. For the same reason `Integer` on an associated
type read through an enclosing declaration's parameter, such as an
implementation's `S` in a method's `where S.Item: Integer`, is [T-Bound], and
the help is to write it where `S` is declared.

`Copyable`, `Discardable`, `Linear`, `Integer`, `Owned`, `Shareable` and
`Isolated` are decided by the compiler, and an implementation of one, such as
`impl Owned for Label`, is
[T-Bound]. A program that declares a trait of one of those names implements its
own trait.

An implementation head that applies arguments must supply exactly the number its
constructor declares. A head with no arguments on a generic type supplies none
of them, and is refused like any other use of that type without its arguments. A
type's own implementation writes its parameters, `impl[T] Cell[T]`, or fixes
arguments, `impl Cell[UInt8]` or `impl[P] Router[(), P]`.

Bounds are checked wherever a type is written or resolved, including
annotations, signatures, fields and payloads. Errors are reported at the use.
Passing an unbounded parameter to a bounded parameter is rejected at the
declaration that passes it, without waiting for an instantiation.

A trait bound is discharged by an implementation for the argument, or by an
enclosing declaration's parameter carrying the same bound. That parameter's
bound guarantees an implementation for every admitted instantiation, which
permits both type uses such as `Holder[S]` and calls through `S`.

A call through such a parameter takes the trait's arguments from its bound.
Where `H` carries exactly one bound on `Watch`, `H: Watch[P]`, a call
`&watcher.observe(event)` on an `H` is a call at `Watch[P]` before any argument
is read: a variant written without its enum, `.Retried(3)`, takes its type from
the parameter, and an operation whose parameters never mention `P` is still
settled. One argument list reached along two paths, as round a cycle of
traits, is one bound. A parameter bounded on one trait at several argument
lists leaves the call's arguments and result to settle which list it means, and
the call is checked where the generic body is written: a list its bounds do not
carry is [T-Bound], so `Scale.scale(s, true)` under `S: Scale[UInt8] +
Scale[UInt16]` is refused there rather than at an instantiation. A literal
fits a list where the list's type can hold its value, as [T-Literal] decides:
one fitting exactly one of the lists takes that list's type, so `s.scale(300)`
under those bounds is a call at `Scale[UInt16]`; one fitting several,
`Scale.scale(s, 1)`, does not say which implementation runs and is
[N-Ambiguous]; and one fitting none, `s.scale(70000)`, takes its default type
and is [T-Bound] for the list that names it.

A bound may instead be a structural callable type. Its parameter and result
types must match exactly; result dependencies must fit the promised upper bound,
and retention contracts must match exactly. A `read` callable also satisfies an
`inout fn` requirement; `sink fn` requires a sink callable. This capability
relation does not change structural type identity or insert a function-pointer
adapter. A parameter carrying the required callable promise also discharges the
bound. It is not a trait, enters no implementation lookup, and grants no trait
transitively. A parameter carrying a named trait bound also carries every
callable promise that trait requires, including those required through another
named trait bound.

A generic implementation applies to the instantiations admitted by its bounds.
The complete receiver and trait-argument key binds the matching implementation's
parameters together, then those arguments are checked against its bounds. A
failure means the implementation does not apply and is diagnosed at the use.
Thus `Option[Str]` implements `Display` when `Str` does; `Option[Key]` does not
when `Key` lacks that implementation.

Implementation bounds use the same discharge rules. A capability bound is
satisfied by the argument's copying or settlement permissions; a trait bound is
satisfied by an implementation or an existing bound on that argument. For
example, `fn wrap[T: Show](h: Holder[T])` may pass `Holder[T]` to an operation
requiring `Show` when `Holder`'s implementation requires exactly `T: Show`. A
promise discharges only the bound it states.

Recursive prerequisite lookup requires progress. Re-entering an implementation
already active in the proof must strictly reduce the structural size of its
complete receiver and trait-argument key. Its size is the sum, over the receiver
and each trait argument separately, of distinct reachable type nodes. Traverse
applied arguments, borrow referents, array elements and callable parameter/result
types; symbolic parameters and unresolved projections are leaves. Nominal
storage fields do not contribute. Shared nodes count once per root, so a fixed
trait argument does not hide progress in the receiver. Exact, mutual and growing
cycles do not prove a bound and are [T-Bound], with one exception: an exact
cycle that passes through a derived implementation holds, whichever of its keys
was asked first, and the answer then rests on the requirements outside the
cycle. A derived body recurses only through the fields of the value it is given,
and a value is finite, so assuming the cycle admits exactly the recursive types
whose fields support it: `struct Tree[T] { value: T, children: Vec[Tree[T], A] }`
releases when `T` does, and so does `Vec[Tree[T], A]`. An answer that rests on a
cycle still being decided is not reused for any other question. Shrinking
container or trait-argument requirements may recurse. Failure of an ordinary
implementation's prerequisite does not enable a default.

Head arguments bind positionally. Bound checking examines the type supplied at
each position, not types or bounds nested inside that argument.

Associated type bounds are checked where an implementation defines the type.
`type Iter: Iterator` requires every definition, such as `type Iter = Counter`,
to supply a type implementing `Iterator`. A `Copyable` bound requires the
supplied type to permit copying; `Discardable` requires it to have no settlement
obligation. Each `Self.Iter` then reads the checked definition without
rechecking its bounds. Associated type bounds retain their trait arguments:
`type Elem: Lookup[UInt64]` requires a type implementing `Lookup` at `UInt64`; an
implementation only at other arguments is insufficient. A reference `C.Elem`
through `[C: Holds]` therefore discharges `Lookup[UInt64]`, but no other argument
list. These arguments resolve in the trait declaration's lexical context, where
neither the trait's own parameters nor `Self` is in scope for them.

A trait's own bounds constrain every implementing type and are checked at its
implementation. Trait arguments must match: `trait Fancy: Lookup[UInt64]`
requires `Lookup` at `UInt64`, and an implementation only at other arguments is
insufficient. Repeating the same trait bound behaves as it does for a type
parameter. A trait bound grants the trait's transitive requirements, preserving
the arguments written on each requirement: a parameter bounded by `Fancy`
discharges `Lookup[UInt64]` and no other `Lookup` argument list. Arguments
referring to the requiring trait's parameters are substituted from the bound
that reaches it. Trait bounds may not cycle; a cycle is diagnosed at its
declaration, on the bound that closes it, and only there. A trait whose bounds
name itself is reported once, and so is each group of traits that require each
other, however many bounds close cycles inside it. The report names the
shortest cycle back to the group's trait whose name sorts first, following each
trait's bounds in the order it writes them, so it reads the same whichever
order the traits are declared in. Every bound on the
cycle is still read as written: an implementation of a trait on it owes what
the trait requires, and a parameter bounded by one is granted what that trait
requires, whichever bound the report fell on. A requirement reached again at
the same arguments is not followed a second time. A bound that puts a
parameter of its trait under a constructor where that parameter's argument
flows back to the same parameter round the cycle grows the arguments at every
turn; such a bound is followed only from a requirement that no such bound
reached, so `trait Grow[T]: Grow[Option[T]]` is refused once and grants
`Grow[Option[T]]` but not `Grow[Option[Option[T]]]`. Which bounds grow is read
from the bounds as written, so neither what a bound grants nor what is
reported depends on the order the traits are declared in.

Capability requirements are inherited through the same transitive trait bounds.
`trait Replicable: Copyable` requires every implementation of `Replicable` to
permit copying, so a body with `T: Replicable` may explicitly copy lent values
and discard them. A trait requiring only Discardable grants abandonment without
duplication. Bounds with neither requirement grant neither permission.

Repeating an explicit capability bound, or explicitly restating one already
inherited through a trait, is rejected at the declaration. An explicit
Discardable bound is redundant when Copyable is already required. Linear adds no
capability requirement and cannot add information beside Copyable or
Discardable. `Owned`, `Shareable` or `Isolated` written twice on one parameter,
or beside `Integer`, which implies all three, is rejected the same way. Reaching a capability through two different trait bounds does not
make either trait redundant: each trait also grants its own operations.
Diagnostics identify the bounded name and the redundant requirement, including
an inherited source where applicable.

Call inference first uses arguments that determine their own types, then the
expected result type, before defaulting remaining literals. An expected result
does not override a known argument type. No context is inferred from later
statements.

A bound guarantees that a type implements a trait; a call must also settle the
trait's arguments to select an implementation. If that lookup key still contains
a type parameter in a generic body, selection occurs at each instantiation. A
concrete key with no implementation is diagnosed at the instantiation, where all
key components first become known.

A trait's `Self` is implicitly bounded by that trait. Argument types determine
it through the same structural inference used for explicit type parameters,
including matching generic constructors, arrays, borrows and callable shapes.
Associated projections are not inverted. The resulting type must implement the
trait. The same selection supplies both the bound evidence and the called body.

When no parameter supplies `Self`, the expected result type may determine it.
This makes constructors such as `fn zero() -> Self` callable, with the same
trait-bound requirement. A call is rejected if neither arguments nor expected
result settle `Self`, including a signature that mentions `Self` nowhere in its
parameters or result.

Result expectations infer `Self` and trait arguments by structurally matching
resolved types, including nested constructors. Constructor identities and fixed
components must agree; inference does not search arbitrary subparts for an
implementing type. A success-payload expectation under `?` uses the same matcher
without supplying an error type.

Trait type parameters are also determined by argument positions or, when present
only in the return type, by the result expectation. Lookup uses these settled
arguments: an implementation of `TryFrom[Int64]` does not answer a call
requiring `TryFrom[UInt8]`. A parameter settled by neither source is diagnosed
at the call because no implementation can be selected.

Inside a generic body, `Self` may settle to a type parameter. Its bound provides
enough evidence to check the call without selecting a concrete implementation.
Each instantiation then selects the body for its supplied type.

**[T-PolyRec]** Recurring generic calls must have a finite structural bound on
their type arguments. Calls with constructor-growing arguments are checked
through the declarations and trait suppliers they can reach. The arguments
include the function's parameters and every implementation parameter determined
by the complete receiver/trait key. A call between different receiver
constructors is still part of a recursive family when it can return to the
original declaration. If no complete implementation substitution is known, both
the receiver and trait arguments participate in discovering growth.

Naming a declared function as a value is held to the rule as a call of it is:
the value's body is built for the type arguments it is named at whether or not
the value is ever called, so `let next = spin[Wrap[T]]` inside `spin[T]` is a
recurring instantiation that grows.

Let H be the maximum structural height of the original caller's type arguments.
Every reentry argument must be bounded by `max(H, C)` for some finite closed
constant C. A positive root-dependent increase, an unbounded contribution or a
reachable positive-weight cycle that can affect reentry is rejected. A helper
that eventually calls back at one fixed closed type can therefore be accepted;
repeatedly wrapping that type cannot. This criterion bounds instantiations, not
the number of times a function may execute at run time.

Symbolic trait dispatch uses canonical implementation selection when it proves
one body. Otherwise all possible source suppliers remain in the analysis. A
provided operation has one body and no suppliers, so a call of one reaches that
body as a direct call does, whatever `Self` it is reached at; that `Self` is one
of the body's arguments, so a provided operation reached again at `Self.Up`
grows as `walk[S]` calling `walk[S.Iter]` does. Each implementation parameter's
injective position in its checked key bounds that parameter whenever the
supplier applies. Visible children are selected before subtracting any remaining
constructor depth from an unknown subtree. Height contributions retain their
outer constructor: a known
`Slot` contribution cannot become a `Document` merely because an unrelated
unknown argument reaches the same helper. Unknown heads, unknown nested
structure and associations between separate parameters remain conservative and
may cause refusal where the finite bound cannot be established.

`f[T]` calling `f[Wrap[T]]` grows and is ill-formed; a stationary `f[T]` call is
well-formed. Mutual recursion such as `Left[A]` calling `Right[Wrap[A]]` and
`Right[A]` calling `Left[A]` grows as well. A structural helper may temporarily
introduce a wrapper when the returning arguments remove that structure.

Each selected associated name is an opaque structural step when identifying
growth. Thus `walk[S]` calling `walk[S.Iter]` grows, including projections from
applied bases such as `Wrapper[S].Item`. An unresolved projection stands an
unknown height above what it is selected from: it is bounded wherever its base
and trait arguments are. `S.Item` inside `drain[S]` reached only as
`drain[Tap]` is selected from a fixed type and leaves a recursion it joins
bounded, while a projection of a recurring argument counts as an increase that
no later descent undoes. That is not a claim that every projection grows: a
projection the check cannot resolve is treated as no smaller than its base,
because what a declaration states cannot prove that it decreases for every
implementation the program may hold. So a directly recurring projection
remains rejected even when every implementation in sight settles it to a
smaller type. `drain[S: Source]` recurring at `S.Item` is refused beside
`impl[T: Source] Source for Tap[T] { type Item = T }`, whose item shrinks,
because a later `impl[T: Source] Source for Grow[T] { type Item =
Grow[Grow[T]] }` would make `drain` instantiate without end. The route to
accepting such a recursion is a decreasing measure the trait states and each
implementation is checked against, not reasoning over the whole program or a
limit on instantiation depth.

A length argument cannot grow: a length is a constant the source writes or a
length parameter passed on, since a length in a type is never computed
([T-ArraySize]), so lengths need no measure of their own and `f[n]` calling
`f[n]` is stationary.

Generic type parts retain the structural non-growth rule: each argument on a
recurring part must contain none of the declaration's parameters or be exactly
one of them. A part is a struct's field, an enum's payload or a newtype's base.
`struct S[T] { v: S[Wrap[T]] }` and `type G[T] = Vec[G[Option[T]]]` are
rejected. Reachability includes
cycles through multiple declarations, not only immediate self-reference.

Argument growth is separate from layout. A declaration that stores nothing from
its parameter may still instantiate itself at unboundedly growing types;
[T-InfiniteLayout] cannot detect that case.

**[S-Bracket]** Brackets delimit array types `[T; N]`, array literals
`[a, b, c]` and indexes `a[i]`. An unclosed bracket, or an array type missing
`;` between its element type and length, is ill-formed. The diagnostic
identifies the expected closing position, and the parser recovers and
continues.

Indexing may follow any expression that produces an indexable value.
`[1, 2, 3][0]` and `make().x` are projections from expressions; neither
requires the base to name a binding.

**[T-ArraySize]** An array's length is part of its type. An explicit length must
be a non-negative numeric constant expression, or the name of a length
parameter in scope ([T-LengthParameter]); an expression that computes with a
length parameter, such as `n + 1`, is neither, and nor is a local initialised
from one. A binding initialized with an
array literal may instead write `[T; _]` to infer the count from that literal: a
local `let` or `var`, a module constant or an `impl` constant. Grouping
parentheses around the literal are allowed. An array alias may leave its outer
length as `_`, with or without a storage qualification. For example,
`alias Bytes = [UInt8; _]` can annotate bindings of different lengths, each
inferred from its own literal. A use of such an alias without a literal to
count is refused
([ADR 0336](adr/0336-array-aliases-preserve-storage-and-infer-lengths-at-bindings.md)).

A length that is not a constant, or not a count, is reported for its form and
its value, and is silent only where a report already made explains why a
constant expression has no count: a name nothing declares ([N-Undefined]); a
part the parser refused; a constant or a local binding whose own declaration
was refused, for whatever reason, a ring of constants included, which is
reported where it is declared, once, whichever declaration reads it first, or
a constant worked out from such a one; and an operand of an expression of a
constant form that was itself reported, as the `true` of `1 + true` is
([T-Operands]). A length is read once, after the constants are checked, so what
it reports does not depend on which declaration is written first. That holds in a
binding, a parameter, a field, a payload, an alias and a derive's argument. An
expression of a form no constant expression has, such as a call of a closure,
or of an operation, is no count whatever else is reported inside it, so it
keeps its [T-ArraySize] beside that report. An initialiser is not held against
an annotation that was refused: a constant whose annotation holds a refused
length, or a refused type, reports that, and of its initialiser only what is
wrong with it as written.

The element type supplies context to every literal element. For example,
`let readings: [Float64; _] = [32.0, 104.0]` has type `[Float64; 2]`, and
`let empty: [UInt8; _] = []` has type `[UInt8; 0]`. At module level,
`let weekday_names: [Str; _] = ["Sunday", "Monday"]` has type `[Str; 2]`; a
constant may also omit its annotation entirely ([T-Const]), so
`let seasons = ["spring", "summer"]` has the same shape. The marker is syntax,
not a variable, constant expression, unsized array or length parameter.
It is rejected in signatures, fields, parameter defaults and nested generic
arguments. An initializer that is missing or is not an array literal cannot
supply an inferred count, even if its resulting type has a known count.
Diagnostics point to the unresolved marker
([ADR 0198](adr/0198-array-literal-bindings-infer-written-lengths.md)).

Directly nested array annotations may infer more than one dimension. The first
literal row establishes an inner count, and ordinary element checking requires
all rows to have that same concrete array type. Thus
`let grid: [[UInt8; _]; _] = [[1, 2], [3, 4]]` has type `[[UInt8; 2]; 2]`,
while ragged rows are [T-ArrayLength]. An empty outer literal cannot establish
an inferred inner count: write `[[UInt8; 2]; _] = []` instead. The count is
settled before ordinary element checking; elements keep source-order
evaluation, consuming positions, linear obligations and borrowed dependencies.

Array lengths use exactly the constant expressions admitted by
[§4.1](#41-constant-expressions). Both module constants and block-local `let`
bindings qualify when their initialisers are constant expressions.
`let n: UInt8 = 3` followed by `[UInt8; n]` is valid; `[UInt8; n]` with a `var`
or a binding initialized from a parameter is not. Names in explicit array
lengths use ordinary resolution; a name with no declaration is [N-Undefined].

A constant expression must also have a numeric value: `[UInt8; true]` is
rejected. The maximum length is 4294967295; larger values are diagnosed at the
length. The compiler must be able to determine the length's value at its use;
syntactic constant expressions can still lack values, as with cyclic constants
([T-Const]).

**[T-ArrayLength]** An array literal has as many elements as its type says. The
expected type supplies the required count, as it supplies a braced literal's
type: for `let xs: [UInt8; 3] = [1, 2]`, both the two-element literal and
`[1, 2, 3, 4]` are ill-formed. A literal cannot initialise an array whose length
is a length parameter, `let xs: [T; n] = [a, b]`, since a literal's count is
fixed and `n` is any length; `mem.filled(value)` builds one of `n` copies of a
copyable value.

An array literal always has an array type. An expected type that is not an
array supplies nothing to the literal: its type is its elements' type and their
count, and that type must satisfy the expected one ([T-Mismatch]), so
`let n: UInt8 = [1, 2]` is ill-formed. An empty literal where a type that is
not an array is expected is [T-Mismatch] too. A literal with an element of type
`Never` has type `Never` and builds no array.

An array place `values: [T; N]` provides the explicit call
`values.as_slice() -> mem.Slice[T]`. It observes all N initialized elements in
index order without copying, consuming or allocating. The call accepts no
arguments and no mutable invocation marker. An observed array receiver supplies
its referent's storage. The receiver must supply a stable place; an array
literal or a function's temporary array result cannot be used as the backing
owner. A constant array is a stable place whose storage is static, so its view
may be returned from any function. Ordinary [O-Borrow] and [O-Escapes] rules
govern the view and any observations derived from it. An empty array produces an
empty Slice; an array of zero-sized elements retains its full element count and
index bounds
([ADR 0137](adr/0137-arrays-expose-checked-borrowed-slices.md)).

An array `values: [T; N]`, or an observation of one, provides
`values.length() -> UInt64`, which is N. It accepts no arguments and no mutable
invocation marker. The receiver is read and evaluated in order, and need not be
a place: `row().length()` runs `row` and yields its type's count. When the
receiver is a constant expression whose value is an array, the call is a
constant expression ([§4.1](#41-constant-expressions)), so
`let open_days: [Bool; weekday_names.length()]` sizes one table from another
([ADR 0172](adr/0172-an-array-reports-its-length.md)).

**[T-LengthParameter]** A generic parameter list may declare a length
parameter, `let n: UInt64`: a struct's, an enum's, an alias's, a function's or
an implementation's, never a trait's. Its type is written and is `UInt64`,
the type of `length()` and of an index. Its name is a value's, so it starts
with a lowercase letter ([N-Case]). It may stand as the length of an array
type, `[T; n]`, and as a length argument of a type that declares one,
`Ring[T, n]`; in a value position it is a `UInt64` holding the instance's
length, and it is not a constant expression ([§4.1](#41-constant-expressions)),
for the reason a symbolic `T.max` is not.

A length parameter is settled like a type parameter: by matching parameter
types against the arguments' types, at any depth, and then the result type
against the expected one, or by a length argument written in the call's
brackets by position (`total[3](xs)`). An argument for a length parameter is a
constant expression or a length parameter in scope, and it must fit the
largest array length. Two positions settling one length differently are
[T-Mismatch], reported at the second; a length nothing settles is [T-Infer].

A trailing length parameter may supply a constant default ([T-ArgumentDefault]).
A struct or enum can declare an unused length as `phantom let n: UInt64`
under [T-Phantom].

A generic body is checked once, for every length, zero included. An index
into a `[T; n]` is checked when the program runs, even where its value is
known, and an array literal cannot initialise one ([T-ArrayLength]). Each
distinct length a program reaches makes its own instance of the declaration.

**[T-Index]** An array index must be a whole number or a count from its end. A
compile-time index must identify an existing element: `xs[9]` on a `[UInt8; 3]`
is diagnosed at compile time when the index is known; otherwise a runtime check
traps if the index is out of bounds. Over an array whose length is a length
parameter, every index is checked when the program runs, since the body is
checked once for every length. Brackets before a call holding what only a
type list can be, such as `rack.steps[UInt8, Bool](1)` where `steps` is a field,
index nothing: only a generic function's or method's call takes types. A tuple
key consists of values; type names written as its components are [N-NotAValue].
An integer tuple containing open integer components takes their types from the
receiver's one compatible integer-tuple key. Components whose types are already
known constrain that lookup and are never converted. Several compatible keys
are [T-Infer]; with none, the remaining open components take their ordinary
defaults. Non-integer tuple keys retain ordinary tuple typing.

`a[^k]` selects the k-th place from the end: `a[^1]` is the last element and
`a[^2]` the preceding one. The caret is allowed only in index position. It
constructs `FromEnd`, an ordinary library structure; an explicitly built and
passed `FromEnd` value selects the same place. Its count is an ordinary
`UInt64` expression, so `a[^(i + 1)]` is valid. `^k` selects the index at length
minus `k`; `^0` is past the last element, and a count greater than the length is
before the first. Known invalid counts are [T-Index] at the source site. Unknown
counts are checked against one and the length at runtime, before subtraction, so
an excessive count traps without wrapping.

An index bracket may hold a tuple key directly: `value[row, column]` means
`value[(row, column)]`. Its components use ordinary tuple typing and the same
two-through-eight arity bound ([S-Tuple]). That bound applies when the bracket
is selected as an index; generic function type and length argument lists retain
their own arity. Explicit tuple parentheses and written trailing-comma layout
are preserved. A nested array still needs one integer index at each level;
a tuple key does not flatten its storage
([ADR 0313](adr/0313-index-brackets-can-hold-a-tuple-key.md)).

The language indexes arrays directly. For another head type, brackets select the
place projected by its `Index` implementation. Lookup uses the trait, the index
expression's type and the head type, as bound discharge does. Other expressions
determine their own index types, and an already typed key is never converted. A
missing implementation is [T-Bound], as for a comparison whose operand type lacks
`Comparable`.

An integer literal, including a negated or parenthesized one, takes the head's
integer key when exactly one applies. The candidates are the integer arguments of
the head's own `Index` bounds and of the implementations lookup would select for
it; `FromEnd` and other non-integer keys are not candidates, and an
implementation whose prerequisites fail does not apply. With one key, `week[0]`
and `week[Int64(0)]` select the same place for reads, writes and `inout`
arguments, and the literal must fit that key, or every integer type a symbolic
key admits. With several keys the literal is [T-Infer], even when its value fits
only one of them; write a typed key instead. A head that still names a type
parameter counts every implementation its constructor could match after
substitution, so a generic body refuses the literal a concrete instance would
refuse. With none, a nonnegative literal is a `UInt64`, a negated one keeps its
ordinary type, and the missing implementation is [T-Bound]. A forwarded
traversal chooses its key by the same rule. A type parameter indexes through its
`Index` bound.

The compiler supplies array implementations of `Index[UInt64]` and
`Index[FromEnd]`, covering the array constructor for every element type and
length, so a generic `Index` bound accepts both arrays and written containers.
The language still defines direct array indexing and checks from-end counts
against the length in the array type.

The compiler also supplies array implementations of `Equatable`, `Equivalent`,
`Comparable`, `Ordered`, `Hash` and `Debug` through the array's view,
`mem.Slice[T]`. Each covers the array constructor for every element type and
length, and applies exactly where the view's own implementation of the trait
does. An array's operation is its view's, given a view of every whole-`Self`
argument, so `==` compares the elements in index order, `<` orders by the first
element pair that differs and stops at an incomparable pair, `Hash` covers the
length and each element's hash in order, and `:?` renders `[1, 2, 3]`. A struct
or enum with an array field therefore derives these traits where the element
type implements them. `Release` is not supplied: releasing a view settles none
of its elements, so no array implements `Release`. A derived `Release` discards
an array field whose elements are discardable, as it discards any discardable
component without `Release`. A missing element implementation makes the array's
use [T-Bound].

Compile-time bounds checking applies to the array reached by an implementation's
projection path, using the index written at the call site. If the path reaches a
four-element array, `b[9]` is rejected wherever `xs[9]` on `[UInt8; 4]` would
be, whether the place is read, written or lent. A runtime check inside a
projection's path, or inside a traversal's expression, traps at the use that
reached it: `view[at]` past the end of a `Slice` reports `view[at]`'s line and
column even though `Slice`'s projection is written in the library. The check
follows composed projection paths through any number of container
implementations: if each passes the site's index to the next bracket, the index
is checked against the final array's length. It follows how the path interprets
the index: a site using `^k` with a container that forwards the count selects
length minus `k`, and a plain index passed to an implementation whose path uses
`^i` also selects from the end.

**[T-RangePlace]** A range-indexed place has the array type determined by its
known bounds. It supports only whole-place copy or assignment. Other uses, or
bounds that cannot be determined where the place is formed, are diagnosed with
the failed requirement.

For an array `[T; N]`, `a[lo..hi]` has place type `[T; hi - lo]`, and
`a[lo..=hi]` has place type `[T; hi - lo + 1]`. This uses ordinary bracket syntax
with a range index and the `Index[Range[UInt64]]` capability, which arrays
implement alongside `Index[UInt64]` and `Index[FromEnd]`. Index position
supplies `UInt64` as the range ends' expected type, as for a bare index literal,
so `a[0..2]` and `a[0..k]` use the same trait key.

Ordinary rules for the resulting array type govern the operation. `copy(a[0..2])`
copies a `[T; 2]` and is [O-Copy] if its element is Linear. `a[2..4] = pair`
assigns a `[T; 2]`, consuming `pair`; overwriting live Linear elements is
[O-Leak]. Moving from the range is an unsupported partial move under [O-Move].
A range place has no value form: binding the place, passing it, or reading it as
a value to write elsewhere is rejected here.

Bounds must be known where the place is formed, before any later generic
substitution: `[T; ?]` is not a type. Over an array whose length is a length parameter, the place's type is still settled by its bounds, `xs[0..2]` is a
`[T; 2]`, and whether the range fits is checked when the program runs: an
instance whose length is too short traps as an index past the end does. A bound is determined exactly when it is a
constant expression ([§4.1](#41-constant-expressions)), as an array length is:
digits, module constants, block-local `let` bindings whose initialisers are
constant expressions, `e.length()` on a constant array, and arithmetic over
them, written in the bracket or through a binding alike. A `var`, a parameter,
a binding initialised by an ordinary function call and a range that arrives as
a value determine nothing, and the one report names every bound that is not
determined. [T-Index] checks the first and last elements selected by the range.
An exclusive end may equal the array length; an inclusive end identifies that
element itself. Empty and reversed ranges are rejected for range places. Range
places do not reverse their elements.

Bounds are evaluated as indexes: `a[i]` reads `i` and `a[^k]` reads `k`. A range
place uses two known numbers without constructing a range value, so using a
binding as a bound does not consume it. Outside index position, a range is a
value and consumes each end like a structure literal consumes its fields.

**[T-Infer]** An expression whose type cannot be determined is ill-formed. A
generic type without determined arguments is a template, not a concrete type,
and is also covered by this rule. An expected type determines all its arguments.
Without one, a constructor infers only parameters mentioned in the selected
variant's checked payload types. Any remaining parameter is [T-Infer]:
`Option.Some(3)` determines a type, but `Option.None` does not, and
`Result.Ok(3)` leaves the error type unknown.

An argument built by another constructor than the one its parameter's type
writes around a parameter the call leaves open can never settle it, and is
[T-Mismatch] rather than [T-Infer]: `Chan[Recv[UInt64, End]]` passed for
`Chan[Send[T, N]]` is reported against `Chan[Send[UInt64, N]]`, with what the
call settled filled in and the open parameter by its name.

Inference does not use later statements, with two exceptions: an integer
literal's open type ([T-Literal]) and a function value's open type parameters
([N-NotAValue]) are settled by their uses within the body. `let x = Option.None;`
is ill-formed even if a subsequent use could determine its type. An open type
reaches no further than its body, and is reported where it was written.

A leading-`.` variant also requires an expected type. Without that context, name
the enum or annotate the binding. Other expressions determine their type from
operands, and literals have defaults.

A call refused for its callee (a name nothing declares, an operation the
receiver lacks, a free function written as an operation) has no parameter to say
what a callback's inputs are. Its arguments are still checked, and a lambda
among them whose parameter types are unwritten is not reported under this rule:
the refusal of the callee is the report.

**[T-DivideByZero]** A division or remainder must have a nonzero divisor.

**[T-Condition]** A condition must be `Bool`. Integers cannot serve as
conditions, and no other type converts to `Bool`.

**[T-Arms]** The arms of a conditional have the same type, and that is its type.
Arms of type `Never` do not participate in agreement; if every arm has type
`Never`, so does the conditional. A conditional with no `else` has an `else` arm
of type Unit, so it can complete and does not become `Never` merely because its
written arm cannot. `else if` nests a conditional in the `else` arm under the
ordinary arm rule; without a final `else`, the innermost conditional has an
implicit Unit arm, so the entire chain must have type Unit.

**[T-Logical]** `!e`, `a && b` and `a || b` have type `Bool`. Each operand is a
condition and must satisfy [T-Condition]. `a && b` **is** `if a { b } else { false }`,
and `a || b` **is** `if a { true } else { b }`. The right operand is conditional
on the left, and any value consumed by it is consumed on only that path. The
existing conditional rules govern both operators, and a conforming compiler
generates the same code for each operator and its explicit conditional form.

**[T-While]** A completing `while` has type Unit regardless of its body, because
it may run zero times. The body is evaluated for its effect under [T-Discard]. If
evaluating the condition cannot complete, the whole expression has type `Never`
under [T-Never].

**[T-For]** A `for` consumes a value implementing `Sequence` and obtains an
iterator implementing `Iterator`. Its binder, a name or a tuple pattern that
takes the item apart, receives the iterator's `Item` once per element and is
scoped to the body. A tuple pattern requires the item to be a tuple of the
pattern's arity ([T-Arity], [T-Mismatch]), its components may be patterns of
their own ([S-Match]), and it must match every item ([T-Refutable]). A lending
walk's binders each name their own component of the element, so a write to one
component while another is in use touches a different place.
The expression after `in` is in consuming position, so the value cannot be
referenced afterward.

A slice yields `borrow` items, and a tuple pattern cannot take a borrow apart, so
`for (a, b) in pairs.as_slice()` is refused:

```
error[T-Mismatch]: this takes a tuple apart, and the value is a `borrow (UInt8, UInt8)`
 --> pairs.lin:6:9
  |
6 |     for (a, b) in pairs.as_slice() {
  |         ^^^^^^ a tuple pattern takes a tuple apart
```

`for read (a, b) in pairs` lends each pair and binds both components.

A `Vec` is not a sequence, so a plain `for` over one is refused: taking a vector's
elements out is a separate choice. The report names the walks the refused value
does offer (`for read` and, over a writable place, `for inout` where a traversal
reaches it, `for x in v.as_slice()`, and `v.drain()`). A refused walk never runs,
so it takes nothing from its head.

Every iterator is a sequence of itself: the standard library declares
`impl[I: Iterator] Sequence for I`, whose `iterate` returns the iterator, so a
`for` walks an iterator directly. A type that implements `Iterator` has no other
`Sequence` implementation, which coherence refuses, so the bound `I: Iterator`
says what walking `I` means: `I.Iter` is `I`.

The library's pipeline operations (`map`, `filter`, `fold`, `zip` and the rest)
are provided operations of `Sequence`, so a pipeline
is written as a chain on what it walks. An operation that walks at once
(`fold`, `find`, `any`, `for_each` and the like) takes its callback `inout`: a
closure written in the call is lent as a temporary ([O-Temporary]), and a named
callback is lent with `&` and stays with its caller, `xs.fold(0, &add)`. An
adapter that keeps its callback (`map`, `filter`) takes it
`sink` and consumes it, so a named callback is moved by its first use (a second use
is [O-Move]) and a copyable one is passed as `copy(f)` to be used again.

Arrays use direct traversal instead: the array is recognised before `Sequence`
is consulted and its elements are visited in index order, each bound as the
element type. Arrays do not implement `Sequence`. The loop consumes the array;
each visited place transfers its element to the body, which must consume a
Linear element exactly once. An iterator must be Discardable under
[O-LinearWalk]; array traversal creates no iterator, so that requirement does
not apply. Its unvisited elements at an exit are governed by [O-LinearTail].

`for x in &it` lends the iterator `it` to the walk instead of taking a sequence.
`it` must be a place holding a value that implements `Iterator`; the loop calls
`next` on it through a writable lend for each element, and the binder receives
the iterator's `Item`. A value that is no `Iterator` is [T-For], and a head that
is not a place is [T-Lend]. The loop takes and abandons nothing, so
[O-LinearWalk] does not apply and the body may leave with `break`, `return` or
`?`. The iterator stays with its owner, whose remaining obligations [O-Leak]
checks at every exit, so a linear drain is settled after the loop by `finish`,
`release` or a written `defer`. The lend lasts for the loop: under [O-Lent] the
body may neither read nor write `it` by its name. The `&` has the meaning it has
on an argument: the walk changes `it` by calling `next` at the head of every
iteration, so under [O-Borrow] an observation of `it`, or a closure reading it,
made before the loop cannot be used once the walk begins, inside the loop or
after it, exactly as it could not across `&it.next()`. Inside
`for inout x in xs`, `for y in &x` advances the lent element through that lend,
as `&x.next()` would.

`for read x in xs` and `for inout x in xs` borrow the traversed value. The
expression after `in` is read, not moved, and remains available afterward. The
binder is a **place** within that value. `read` lends the place read-only;
`inout` lends it writably. Uses of the binder follow the same position rules as
parameter uses. Writable traversal requires a mutable binding and an `inout`
capability at every projection, just as assignment through a bracket does.
[T-Lend] defines the type requirements for a lending traversal. The binder has
the place's element type, is rebound once per position, and is scoped to the
body.

A walked value may observe the storage its places sit in rather than own it: a
`mem.Slice[T]` views elements another value owns, and a type whose projection
indexes a slice it holds reaches them the same way. Each binder of such a walk
then depends on what the walked value observes, as `view[i]` depends on
`view`. Writing, growing or releasing that storage while a binder, or a borrow
of one, is still used is [O-Borrow]. A slice's projection declares `read self`,
so `for inout` over a slice is [N-Immutable].

A range takes its endpoint type from an expected `Range[T]` or a known opposite
endpoint. Otherwise numeric literals use their ordinary default. Known endpoints
must agree without numeric coercion, and each literal must fit the selected type.
Endpoints are evaluated from left to right.

The range syntax produces one `Range` value, and consumers interpret its bounds
according to their operation. A traversal uses their ordering to decide a
direction; a pattern treats them as an interval. So a backwards interval matches
nothing, while a backwards traversal walks toward the lower bound:
`for x in 4..0` yields `4, 3, 2, 1`, and `match n { 4..0 => ... }` is the empty
interval [T-Unreachable] answers for. An index position takes neither reading: a
range there names the run of elements a place is formed over, and ends the wrong
way round name no run, so they are refused rather than reversed.

A `for` has type Unit if every exit carries no value. If a reachable `break e`
supplies a value, the loop has type `Option[E]`: exhaustion produces `None`, and
`break e` produces `Some(e)`. Break sites must agree on `E` under the ordinary
loop rule. The body is evaluated for its effect under [T-Discard].

**[T-Tuple]** `(A, B)` is a positional aggregate whose identity is the
prelude's `Tuple2[A, B]`, likewise through `Tuple8`. The canonical type
spelling is `(A, B)` and its values are built with positional literals
such as `(a, b)`. Two
tuple types are one type exactly when their components are, in order. A
literal's components take the expected tuple's component types where one is
expected, and otherwise their own. A tuple's copyability, discardability and
settlement are those of its components under [O-Universe]: copyable where every
component is, linear where any is. Select a component with its decimal
position after a dot, such as `t.0` or `t.1`. Indices start at zero, have no
leading zeros, and stay on the same line as their dot. A component follows
the same place and ownership rules as a field, and a contract can name it
with the same selector. A tuple pattern binds each component by position to a
name or `_`, must name exactly as many as the tuple
has ([T-Arity]), and consumes or lends the whole value as a struct pattern does;
a component bound to `_` is not settled by the pattern, so a linear one is
[O-Leak], reported by its position or field name; in a `match` the pattern is one
irrefutable arm. A tuple implements `Equatable`, `Equivalent`, `Comparable`,
`Ordered`, `Hash`, `Default` and `Release` wherever every component does,
through the standard library's derives, comparing, hashing and defaulting
components in positional order and releasing them last first; and `Debug` and
`Display`, which write `(1, "a")` and `(1, a)`.

A tuple written against a library whose prelude declares no `Tuple` of its arity
names no type, and is refused by [T-Literal] as text is where no `Str` is
declared.

**[T-Arity]** A call may supply no more arguments than the function has
parameters. A variant construction or pattern must supply the count required by
its declaration. Arity is checked before argument types. A variant that carries
values, named without them where a value of its enum is expected
(`let mode: Mode = .Exact` or `Mode.Exact`), is a construction supplying none
and is [T-Arity]; where a callable is expected it is a constructor value
instead. Where nothing is expected, as in `let make = Mode.Exact`, neither
reading is selected and the name is [T-Infer]. Parentheses around a
construction's callee do not change it: `(Mode.Exact)(5)` builds the variant as
`Mode.Exact(5)` does. [T-Arity] diagnoses surplus arguments; an unfilled
parameter is [T-MissingArgument]. A postfix call `x.f(a)` counts only the
arguments written between its parentheses, since its receiver fills `self`
unwritten; a call through the type, `T.f(x, a)`, writes the receiver as its
first argument and counts it.

**[T-UnknownParameter]** A named argument must name a parameter declared by the
callee. Conversions and variant constructions have no parameter signatures and
reject every named argument. A call through a value nothing declared labels for
passes its arguments by position ([T-Mismatch]); a named argument there is
reported once for the call.

**[T-DuplicateParameter]** Each parameter receives at most one supplied
argument. Both repeated names and a name targeting a parameter already filled by
the positional prefix violate this rule.

**[T-MissingArgument]** Every parameter must receive an argument or have a
default. The diagnostic names the unfilled parameter. An omitted defaulted
argument is filled with the declaration's default value.

**[T-Cover]** A `match` must leave no value of its subject untaken: some arm
matches every value, or it ends with `_` for the rest. Coverage looks inside
every pattern, so a pair of options is covered by its four shapes and an arm
`Some(0)` covers only the `Some` that carries zero. A struct, a tuple and a
newtype have one shape, so a pattern taking one apart with a binder or `_` at
every part covers it; an integer's arms cover the values their literals and
ranges name, and a `Bool`'s arms the values `true` and `false` name, so arms
for both cover it. The diagnostic names the values no arm takes, each written as a
pattern: `(None, Some)`, `Some(10..=255)`, `Wood`. It names at most nine of
them, then says "and more", in declaration order compared column by column.
Where arms leave several variants of one column to `_`, as `(_, One(0))` leaves
`Off` and `Idle`, the values of the later columns are found for those variants
together, so the nine may name `(Idle, Unset)` before every missing value that
goes with `Off`. A variant whose payload the
pattern would leave unnamed is written bare. A variant remains in the exhaustive
set when its payload contains `Never` or an enum declaring no variants;
`Option[Never]` must still account for `Some`. Only those two types have no
values: a struct or tuple holding one is still a product with one shape, so
`match` over `(Nothing, UInt8)` needs an arm such as `(_, n)`, and a `match`
with none is told that no arm takes a value of its type. The arms of a `match`
over a value of either type are checked against it as any arms are, and since
no value ever reaches them the `match` has type `Never`. Text, a type parameter and any
other type no pattern takes apart are covered only by a binder or `_`.

Coverage is decided in one pass over the arms (Maranget's usefulness): it
answers, for each arm, whether some value matches it and no arm before it, and
which values match no arm, by splitting the arms' patterns position by position
along the constructors each position's type has.

**[T-CoverLimit]** Checking a `match`'s coverage builds rows of its arms'
patterns, one cell per pattern position, and a `match` whose check would build
more than 2^20 cells is refused. Deciding whether nested patterns cover a type is
NP-complete, so without a ceiling the cost of checking one `match` could grow
exponentially with the width of its patterns. A `match` refused this way is
split into nested `match`es, each covering one part. The pattern of a `let`,
`let read`, `let ... else`, `for` or parameter is checked the same way
against a wildcard ([T-Refutable]); one pattern costs about its own size, so
only a pattern of about a million parts reaches the limit, and it is taken apart
in more than one step.

**[T-Unreachable]** A match arm that no value can reach is ill-formed: every
value it matches is taken by the arms before it. This includes an already
covered variant, `_` after coverage is complete, an arm after a pattern that
takes the whole subject apart, `Some(Some(x))` after `Some(_)`, and a range
written backwards, which matches nothing. An unreachable arm and a value no arm
takes are separate mistakes, so a `match` with both reports both ([T-Cover]).

**[T-Bind]** Variant payloads are accessible only by matching. A pattern must
name all payload values or none; a partial prefix is rejected as a miscount.
Binders are scoped to the arm, and a pattern declares each name once however
deep it sits ([N-Duplicate]).

**[S-Literal]** A leading `.` uses the expected type: `.Red` selects its variant,
and `.{ x = 1 }` initializes its fields. A named structure literal writes a named
type before its brace (a name, optionally qualified by dots, and its type
arguments): `Point { x = 1 }`, `Cell[T] { value }`, and
`geometry.Point { x = 1 }`. It constructs exactly that nominal type,
independently of the expected type. A contextual literal without an expected type
is [T-Infer]. The named literal's opening brace must be on the same line as its
type head. In an outer control header, the following brace opens the control body
unless the literal is inside a delimited expression.

Within a structure literal, `field` abbreviates `field = field` and may be mixed
with explicit initializers. Its value resolves to the visible binding with that
name and follows the same consumption rules. Initializers evaluate once in source
order; shorthand introduces no binding, default or copy. Dotted field
initializers are not part of the grammar. Structure patterns keep the
`field: binder` spelling.

A structure literal may end with a **base**, `..base`, after its written fields:
`Limits { read_timeout_ms = 500, ..Default.default() }` or
`.{ depth = 2, ..tall }`. The base is an expression of the literal's own type
([T-Mismatch] otherwise), and every field the literal does not write takes its
value from it. A base does not supply the literal's type: a contextual literal
still needs an expected type ([T-Infer]). The base is written last and evaluates
last, after every written initializer, so an initializer may read the value the
base then takes: `Counter { hits = counter.hits + 1, ..counter }`. The base sits
in a consuming position (§5.4): the literal takes it whole, moves each field it
does not write into the new value, and drops each field it does write
([O-Leak]). A base that should stay usable is copied, `..copy(defaults)`. A
literal with a base is refused outside a sealed type's module as any literal of
it is ([M-Opaque]). A trailing comma may follow the base. A literal that writes
no field and names a base, `Pair { ..pair }`, is that base, moved.

**[S-BaseLast]** A structure literal's base comes after every field it writes,
and a literal has at most one base. An item written after the base is reported
once, and the rest of the literal is still read: a field after the base is
matched to its name, and a second base is checked as an expression, so a name in
it that no binding declares is still [N-Undefined].

**[T-UnknownField]** A selected field must exist on the type. `p.x` and
`Colour.Red` share syntax but select different members: a value selects a field,
and a type selects a variant. Resolution distinguishes them by the left-hand name
in the language's single symbol space. A type parameter selects an operation its
bounds' traits declare, so `T.name` that no bound's trait declares is refused
under this rule.

A selection that is not called and names an operation a sealed type declares, or
one a trait in scope declares, reaches no part of its representation, so it is
refused under this rule, as it is for any type, and never under [M-Opaque].

**[T-MissingField]** A literal without a base must initialize every field. There
are no field defaults; a literal that writes only some fields takes the rest from
a base.

**[T-DuplicateField]** A literal must initialize each field exactly once.

**[T-UnusedBase]** A structure literal's base must supply at least one field. A
literal that writes every field would take its base only to drop all of it, so
the base is refused.

**[L-Layout]** A value's parts are laid out in declaration or positional order,
each at the next offset allowed by its alignment. A type's alignment is the
maximum of its parts' alignments, and its size is rounded up to that alignment,
which also aligns successive elements in an array. Five properties hold:

- a part's offset is a multiple of its own alignment
- a type's alignment is the greatest of its parts' alignments
- a type's size is a multiple of its own alignment
- no two parts overlap
- parts appear in declaration order

An enum's tag occupies a full word, followed by its payload. All variants share
that storage, whose size accommodates the largest variant. Layout is not
observable because memory access requires a typed path, so reordering structure
fields cannot change program results.

**[L-Size]** A type is at most 4294967295 bytes (2^32 - 1, just under 4 GiB)
wide; the limit is the largest offset the representation can hold. Larger types
are diagnosed. The limit
applies to every reachable type, including instantiations discovered only inside
generic bodies, so successful checking includes monomorphisation. A type that
holds one too wide is too wide because that one is, so the report names the type
at which the width crosses the limit, once; two types that cross on their own
are each reported. A declared type and an instantiation are reported at the
declaration; an array type, which no declaration names, is reported at the type
that first writes it. An array no place writes, made by settling the parameter
of a declaration that holds an array of it, is reported at that declaration,
naming the application and the part: `struct Row[T] { items: [T; 4294967295] }`
applied as `Row[UInt16]` reports that `Row[UInt16]` is wider, because its part
`items` is `[UInt16; 4294967295]`. An array made by settling the parameter of
an array written anywhere else, in a body or a signature, is reported where
that array is written: `let held: Option[[T; 3]]` in a function applied at
`[UInt8; 2000000000]` is reported at `[T; 3]`, naming
`[[UInt8; 2000000000]; 3]`.

A type still written with a type parameter has no width, so the limit is asked
of each type that settles the parameter and not of the one that holds it:
`struct Row[T] { items: [T; 1073741824] }` is accepted, and so is `Row[UInt8]`,
which is 2^30 bytes wide. A generic declaration is too wide whatever its
parameters are where it crosses the limit with every parameter occupying
nothing, that is, instantiated at `()`. Such a declaration is reported once,
where it is declared, whether or not the program applies it, and none of its
instantiations is reported as well.

**[T-InfiniteLayout]** The graph formed by traversing inline type parts must be
acyclic. A value that contains itself inline has no finite size. An indirection
with a fixed-size representation can break a layout dependency: a pointer, box
or opaque handle need not store the referenced value inline, and library handles
store addresses without storing the addressed values in their inline parts. The
rule therefore rejects inline cycles rather than recursion by name.

Generic declarations are checked with their parameters substituted into their
parts, not only at explicitly named instantiations. A part that contains its own
declaration is invalid for every argument. For example,
`struct Rec[T] { a: T, b: Wrap[Rec[T]] }` is invalid when `Wrap` stores its
argument: each `Rec` would contain another `Rec`. The argument does not grow, so
[T-PolyRec] admits the finite set of instantiations; the layout cycle is what
makes this declaration invalid.

Whether a type stores an argument depends on its transitive parts, not merely on
whether its head mentions the parameter. If intermediate declarations store
nothing at that parameter, `struct S[T] { b: Mid[S[T]] }` can reach `S` without
containing it and can have a finite size, regardless of the number of
intermediate declarations.

A settled reference stores the type selected by its implementation, so a layout
cycle can depend on the instantiation. Given
`struct S[T: Holder] { a: T, b: T.Iter }`, an implementation defining `Iter` as
`S[Box]` makes `S[Box]` contain itself, while other arguments can leave `S` with
a finite size. The error belongs to `S[Box]`, not the generic `S` declaration.
The diagnostic identifies the cycle so the programmer can locate an inline edge
to remove.

**[T-Loop]** A `loop` exits only through `break` and takes the type agreed on by
its reachable break sites. `break e` supplies `e`; `break` supplies Unit. The
first completing break site determines the type, and later sites must match it.
If a break operand cannot complete, that break never reaches the loop join and
contributes no result type. A `loop` with no reachable break site does not
complete and has type `Never`. It is compatible with a known expected type
without producing a value of that type; `let x: UInt8 = loop {}` never creates an
`x`.

**[T-Call]** A call passes an argument per parameter of the normalised target,
and each argument has that parameter's type: the type flows inward, so a literal
argument takes it exactly as it takes an annotation's. A declared call has the
function's declared return type, whatever its body computes. A call through a
closure value has its closure signature's result type. A call through a
structural `fn` value has that signature's result type. A call through a type
parameter with a structural callable bound uses the bound's signature while the
generic body is checked and the concrete target after instantiation. Where that
settled result is `Never`, the call produces no value and has no local
continuation, for a direct and an indirect target alike.

[S-Args] maps arguments to the signature once. Positional arguments fill a prefix
in declaration order, and named arguments fill their named parameters.
Expressions then evaluate in the callee's parameter order, regardless of written
argument order, so reordering named arguments preserves the program even when
they have effects. The callee expression is evaluated once before any argument.

A parameter is immutable within the body, as a `let` is. `read` is the default
convention; writing it on a function or lambda parameter violates [S-Entry].
Structural callable signatures may spell their parameter conventions explicitly.

A function normally returns its body's trailing expression. `return e` returns
`e` early, and `return` returns Unit. The value must satisfy the function's
declared result type, independently of the surrounding expression. A body that
always exits before its end needs no trailing expression. For `-> Never`, every
path must avoid normal return; a completing tail or bare fallthrough is
[T-Mismatch].

**[T-Assign]** An assignment's value must have the assigned binding's type. The
assignment has type Unit, so `f(x = 3)` is not a value-producing comparison.

In a compound assignment such as `p += e`, the operands must satisfy
[T-Operands] for the corresponding arithmetic operator, and its result must
have exactly the type of `p`. The assignment has type Unit. It evaluates `e`
first, then evaluates the destination place once, reads it and writes the
arithmetic result through that same place. An effectful index therefore runs
once. Ordinary overflow and division checks apply.

**[T-Discard]** An expression evaluated for its effect must satisfy Unit. A
`Never` expression does through bottom compatibility and never reaches the next
statement. Any completing value computed and not bound is discarded, which
`let _ = e` says deliberately.

**[T-DiscardFailure]** A `Result` may not be bound to `_`. It must be matched,
handed on with `?`, returned, or passed to something that takes it. A `Result`
reports whether the computation succeeded, so this binder cannot discard it
without acknowledging the alternatives. [T-Discard] governs expression
statements, while [T-DiscardFailure] governs binders; a bare call in statement
position is covered by [T-Discard], and an unread name by [N-Unused]. Both
reports offer `?` only where it would be accepted ([T-TryAnswer]): the function
answers with a `Result` whose error the failure is or converts to, or, for a
failure that settles to such a reason, `.settled()?`. Otherwise they offer
`let … else |_| { … }`, which handles the failure where it happens.

Explicit acknowledgement is sufficient. A `match` with only a `_` arm satisfies
this rule by deliberately treating all alternatives alike; intentionally ignoring
a failure is valid, as in the standard library's debug-tier printing, but
`let _` is not the syntax for that choice. The compiler recognizes `Result` by
the prelude's declaration identity, as it does for `?`
([ADR 0070](adr/0070-explicit-failure-is-acknowledged.md)).

**[T-Const]** A constant's initializer must be a constant expression whose value
does not depend on itself. No code runs at a constant declaration. Constant
expression forms are defined syntactically in
[§4.1](#41-constant-expressions).

A constant's type must be discardable. A constant is copied wherever it is read,
and nothing there takes ownership of the copy, so a type that owes settlement (a
`linear` enum, or an enum whose payload propagates such an obligation even when
the selected variant carries nothing) cannot be a constant.

A constant may declare its type or infer it from its initializer. An annotation
provides the expected type; without one, the initializer determines the binding's
type using the ordinary literal defaults. Later uses do not change that type.
This rule is uniform for module and `impl` constants and for every visibility. A
constant cannot carry `opaque`, `linear` or `copyable`. `pub` has its ordinary
reach.

**[T-Default]** A parameter default must be a constant expression
([§4.1](#41-constant-expressions)) of the declared parameter type. It is computed
once at the declaration, using the same table as [T-Const]. No code runs in the
parameter list and no call-site scope is available, so calls and parameters of
the same declaration are invalid default expressions. A default's type must be
discardable, for the reason [T-Const] gives. The one default that is not a
constant is `caller`, the location of the call ([T-Caller]).

A default built from a type's parts, such as `Percent(10)` or `.{ amount = 7 }`,
is built again at every omission, so the type it builds must be Copyable. The
report names that type and, where the program declares it, says to mark it
`@copyable`; a library type that is not copyable is written where it is used
instead. [T-Const] reports a constant built from the parts of a type that is not
copyable the same way.

An omitted argument is filled with the computed default value; writing that
constant argument explicitly produces the same program. Only the value crosses a
module boundary, so a default may name an unexported constant without exposing
its name to callers. Omitting the argument evaluates nothing and adds nothing to
argument evaluation order.

A lambda default is folded at the lambda expression's outer lexical site before
the lambda parameter scope opens. It may therefore name an immutable enclosing
binding whose initialiser is a constant expression, and doing so creates no
capture. In a structural callable signature the folded type and value, and the
fact that a default is present, are part of exact callable identity.

A parameter whose type is a type parameter cannot have a default, including an
Integer-constrained parameter with a uniformly representable literal, unless
that type parameter writes a default of its own ([T-ArgumentDefault]):
`fn serve[S: Release = ()](sink state: S = ())`. The default is then a constant
of the type parameter's default, and a call that settles the type parameter as
another type cannot omit the argument ([T-Mismatch]). Otherwise defaults
require a concrete declared type; a type that mentions a type parameter, such as
`Choice[T]`, is not concrete either, so `.Empty` cannot be its default. The same
holds for `Self` in a trait signature, where it is a parameter bounded by that
trait ([T-Bound]). A trait operation declares defaults only on its signature
([T-Impl]); every call uses that declaration.

**[T-Precondition]** A function declaration, including a trait function method,
may write `where requires(predicate)`. A place projection has no function entry
and cannot declare a requirement. Test, benchmark, lambda and written
callable-type headers do not admit requirements. A
predicate must be a `Bool` expression over scalar integer or Boolean parameters,
integer counts, constants and integer properties, checked integer arithmetic,
unsigned bitwise operations, comparisons, and short-circuit Boolean logic. Primitive integer conversions and
a fixed array's length are admitted; arbitrary calls, mutation, effects and
record scalar-field predicates are not. A fixed-array length can read a pure
parameter or field path without admitting other operations on that aggregate.
An array literal used as a count receiver may contain admitted scalar leaves
and recursively grouped or nested fresh array literals. Placing an existing
aggregate value in that literal would introduce an ownership operation and is
outside this initial domain.

A direct call with an accepted declared target is rejected when its scalar
inputs make a required predicate provably false. This includes generic counts
made concrete by the caller's accepted instantiation. Borrowing an array does
not make its fixed extent dynamic. A count still evaluates its receiver; an
unknown or failing literal computation does not prove a predicate false.
Otherwise predicates run
at function entry, after arguments have been evaluated once in declaration
parameter order. A false predicate raises the normal located `precondition
failed` trap. Arithmetic and short circuit retain their ordinary behavior. An
inherited predicate and its arithmetic operators retain their authored source
locations.

This restricted value proof does not enlarge the general constant-expression
domain ([§4.1](#41-constant-expressions)). An actual argument that is not
provably known remains a runtime input; its effects and normal language rules
are unchanged. An indirect structural-callable invocation has no declared
target requirement in its callable type and retains the actual body's entry
checks, even when its arguments are literals.

Requirements belong to declarations, not callable type identity. Trait
implementations inherit omitted requirements. Explicit requirements must match
the signature's normalized parameter-position template; different formulas
are not compared by implication. Extern requirements are not admitted.

**[T-Caller]** A parameter declared `at: Location = caller` defaults to the
location of the call: every call that leaves the argument out receives a
`Location` naming the file, line and column of the name of what it calls, the
operation's name in `value.op()` and in `value.op[T]()`. Unlike any other
default, the value is not computed at the declaration, and two calls omitting
it receive two values. A call that passes the argument passes its own location
on, so a helper that takes `at: Location = caller` and hands `at` to `expect`
reports the line that called the helper. `caller` is read as the location only
when it is the whole default of a parameter; anywhere else it is an ordinary
name. The parameter's declared type must be the prelude's `Location`, not a
type parameter defaulting to it, and the parameter must belong to a declared
function: a lambda's default is folded where the
lambda is written, where no call is, so `caller` there is [T-Caller] too. A
call through a function value, a callable parameter or a field fills in the
location of that call, since the default is part of the callable type
([ADR 0305](adr/0305-a-call-site-is-a-parameter-default-the-compiler-fills.md)).
For the same reason a function with such a parameter is no value of the
callable type that leaves the parameter out ([T-Mismatch]). A callable type
that writes `at: Location = caller` takes it; a lambda fits the shorter type
and calls the function in its body. Where a signature writes no `where`
clause, a parameter defaulted to `caller` is weighed as a source of the result
only if no parameter without that default could be one, so adding it to a
function leaves the source that function had, and a function that returns the
location it was given needs no clause. A function that returns part of the
location beside another source names its sources in a clause ([O-Escapes]),
and two such parameters that could both be the source are ambiguous
([T-BorrowContract]).

A `Location` is copyable and opaque: only the compiler builds one, and
`file()`, `line()` and `column()` read its parts. It displays as
`file:line:column`, the form a panic reports.

**[O-DeferDead]** A deferred expression is ill-formed if it is skipped on every
scope-exit path because its consumed value has already moved. Such a schedule
never runs, just as the copy rejected by [O-CopyDead] has no effect. Deferred
expressions run in reverse scheduling order, so if two consume the same value,
the second consumes it first, and the first schedule never runs.

**[S-Defer]** A `defer` must contain an expression that does not leave the scope.
`return`, `break`, `continue` and `?` cannot transfer control out of a deferred
expression during scope exit. A deferred expression may not hold a `defer`,
`defer let` or `defer var` either: it runs while its scope is ending, and
nothing written inside it schedules. A function it calls is a scope of its own
and may schedule, and so is the body of a closure written inside it, where a
`return` or a `?` leaves the closure. A capture's initialiser is not part of
that body: it is evaluated where the closure is written, so it may not leave.
An empty `defer` is also rejected.

Deferred expressions run at every enclosing scope exit, last scheduled first. The
compiler selects their execution sites and verifies that the written schedule
discharges the scope's obligations; it inserts no unwritten disposal. Control
flow never implies disposal: an operation that may dispose of a value itself, as
`Sequence.zip` does with an item when the second sequence ends first, says so by
requiring the value's type to be Discardable in its bounds. A schedule is skipped
on any path where its consumed value has moved away; where paths rejoin they must
agree about that value ([O-Merge]).

**[S-DeferLet]** `defer let x = e` and `defer var x = e` bind one name, and that
name is what the schedule releases. A pattern takes a value apart into several
bindings and a `let read` pattern owns nothing, so neither has one release to
schedule: each is refused where it is written, and the help says to write `let`
and `defer` the release of each part by hand. There is no block form.

**[T-DeferLet]** For a type that implements `Release`, `defer let x = e` is
`let x = e` followed by `defer x.release()`, scheduled at the statement's own
position
([ADR 0208](adr/0208-defer-let-binds-and-schedules-its-release.md)). The
`release` it schedules is `Release.release`, found by the lookup a written
`x.release()` is answered by, so the type of `x` must implement
`std.release.Release`: a derived or a written implementation is accepted, and
whether the type is linear is not asked. A type that does not, because it has no
`release` or only one of its own that is not the trait's, is refused where the
binding is written. A transaction is committed or rolled back, and the compiler
chooses neither, so the report names the type, says it has no single ending, and
points at the explicit form: write `let`, then `defer` the operation that ends it
on every path.

Everything else is what the second statement already is. The release runs at
every exit from the block, in reverse scheduling order, and once per iteration in
a loop body. A move of `x` cancels it on that path, so [O-DeferDead] and
[O-Merge] answer for `defer let` as for the written pair, and [O-DeferDead] says
the binding is moved on every path and that `let` is what the program means. An
initialiser that leaves by `?` or by its `else` block binds nothing and schedules
nothing: the schedule begins once the name is bound. `defer var` releases the
value the place holds at each exit.

**[T-ArgumentDefault]** A struct, an enum, an alias or a function may give a type
parameter a default, `struct Vec[T, A: Allocator = SystemAllocator]`: the argument a written
type may omit. A type written with fewer arguments than the declaration has
parameters takes each missing one from its default, read where the declaration
is, so `Vec[Str]` is `Vec[Str, SystemAllocator]` in every position a type is
written: annotations, fields, signatures, aliases and the head of an inherent
`impl`. It is one type, with one identity, and the two spellings are the same
implementation key wherever the language compares written types
([N-Duplicate]). Arguments are filled only where a type is written with brackets
or a bare name in a type position; a path head such as `Vec.new_in(allocator)`
takes its arguments from the call. A parameter of the implementation that nothing
in the call determines, neither an argument nor the expected type, takes the
default of the type parameter it stands alone for in the implementation's head:
with `struct Router[S = (), P: Allocator = SystemAllocator]` and
`impl[S] Router[S]`, `Router.new()` is a `Router[()]` unless the context names
another state. A parameter the head writes inside a larger type, or whose type
parameter has no default, is left to [T-Infer]. The fallback applies to members
of an inherent implementation; a member of a trait implementation stays
[T-Infer]. A mismatch against a type holding an argument the fallback filled
names the call that left it to the default. The fallback is subject to
[T-DefaultedAllocator].

A length parameter may take a default the same way, a constant expression
written after `=`: with `struct Ring[T, let n: UInt64 = 16]`, `Ring[UInt8]` is
`Ring[UInt8, 16]`. Its default trails and names no parameter of its own list,
as a type parameter's does.

The rule has four parts, each a refusal at the declaration:

- Defaults trail: a parameter without a default may not follow one that has one,
  so the arguments a written type must give are a prefix of the list. A
  declaration's parameter list that puts the defaulted parameter last (state
  first, allocator last, as `Router[S = (), P: Allocator = SystemAllocator]`
  does) lets the other parameters be written and the allocator omitted.
- Only a struct, an enum, an alias or a function declares one. A trait's and an
  implementation's arguments are settled by the head they key
  on, so a default there would fill nothing. A function's type parameter that no
  argument, expected type or callback determines takes its default (an
  unsuffixed literal alone does not determine it), and a parameter typed by it
  may default to a constant of that type ([T-Default]).
- A default is a type that names no parameter of its own list, so it means the
  same type for every argument that is written beside it.
- A default meets its parameter's bounds, checked where a type omits it
  ([T-Bound]).

A trait implementation's head and a derive's `for` head name every parameter of
their type: the head key is the constructor applied to its own parameters, and
an omitted argument is no parameter. `impl[T] Trait for Vec[T]` is [T-Bound], and
a `for` head that omits one is refused at the head ([T-Derive]). A
bare name omits every argument, so it is refused the same way where every
parameter has a default: with `struct Crate[T = UInt8]`, `impl Weighed for Crate`
is [T-Bound], and `impl Weighed for Crate[UInt8]` is the implementation for a
crate of the default. An
inherent implementation's head may omit them, so `impl[T] Vec[T]` declares
members of the system form.

**[T-DefaultedAllocator]** A type written without the argument of a defaulted
allocator parameter, or a call whose allocator parameter only that default would
fix, is refused inside a declaration that declares an allocator parameter of its
own: any type parameter bounded by `Allocator`, on the declaration or on the
implementation or trait it is a member of, whether the bound is written on the
parameter or in a `where` clause, and whether it names `Allocator` or a trait
that requires it. `fn f[A: Allocator](v: Vec[T, A]) -> Vec[T]` would otherwise
return a system vector silently, where the declaration says it is generic over
where memory comes from. The help says to write the parameter, or to write the
default out where the system allocator is meant. A declaration with no allocator
parameter writes the short form freely, unless it is a public signature of a
library. A member a derive generates is held to the rule where each part of
its text was written: a template's expressions in the template, a component's
type in the target, a template argument in the derive, and its signature in
the trait, so a record that is not generic may derive `json.Decode[mem.Handle]`
with fields of `String[mem.Handle]`.

A library's public signatures state their allocator. In a library root (the
standard library, a dependency, or a primary root whose manifest says
`"kind": "library"`), a type written without the argument of a defaulted
allocator parameter is refused in every position a signature publishes to
another root: a `pub` function's parameters, result, bounds and `where` clause;
a `pub` trait's signatures; the head of an inherent implementation of a public
type that has a `pub` member, and those members' signatures; a type a public
type settles for a trait; a `pub` struct's fields and a `pub` enum's payloads; a
`pub` alias, newtype or constant, a type parameter's default included. A
wrapper's arguments, a tuple's components and a callable type's parameters and
result are written types in the same position. A private alias the signature
names counts as what it writes, and so does the default a signature leaves a
private declaration's type parameter to; the report shows where the alias or
the default leaves the allocator out. The signature writes the
allocator as a parameter, `Vec[Str, A]` with `A: Allocator`, which keeps it
usable with any allocator, or spells out `mem.SystemAllocator`, which makes the
restriction deliberate: `Vec[Str]` and `Vec[Str, mem.SystemAllocator]` are one
type, and the written argument is what tells them apart. A public library
function's type parameter bounded by `Allocator` takes no default, since a
caller leaving the argument out would take the system allocator without
writing it; such a function is a pair, `x` over the system allocator and
`x_in` taking the allocator first, which is what that report's help says. Function bodies, calls, private and
`internal` declarations, an `@opaque` type's representation and the members of
a trait implementation are not signatures another root reads, and keep the
short form. A declaration that is generic over an allocator is held to the
clause above, whose help names its parameter. The report reads "Public library
signature uses the default allocator for `Vec`." with the help "Specify
`mem.SystemAllocator` to make this restriction intentional, or make the
allocator a generic parameter to preserve allocator polymorphism." A type a
trait implementation settles cannot take an allocator parameter, so there the
help offers `mem.SystemAllocator` alone.

**[T-Phantom]** A type parameter absent from every struct field, enum variant,
newtype base and trait signature must be declared `phantom`, and so must a
struct's or enum's length parameter that no field's type mentions
(`struct Units[phantom let n: UInt64] { value: UInt64 }`). It contributes to
type identity without appearing in the stored representation. An unused-name spelling,
including a leading underscore, does not express this role. Conversely, a
parameter that does occur in those positions cannot be `phantom`. Phantom
parameters carry ordinary bounds, checked on their arguments
([ADR 0099](adr/0099-a-phantom-parameter-carries-its-bound.md)). Functions,
including trait function signatures, cannot declare phantom parameters. A phantom
argument does not contribute to the instantiation's ownership because no stored
part contains it, and it carries none of its argument's dependencies; a type
that should carry them holds a `mem.Carried` field instead (§5.3). An instantiated aggregate derives ownership from its
substituted fields and payloads. A type argument occurring only behind `borrow`
is observed, so its referent contributes no ownership obligation to the
aggregate.

**[T-Extern]** An `extern`'s parameters and result cross the foreign boundary,
and the result may also be Unit. What crosses is an integer of 8, 16, 32 or 64
bits, a `Float64`, or an unrefined newtype whose base crosses, which crosses as
its base:
every bit pattern of these is a value on both sides, so nothing C hands back
is a value Linea does not define. Integer width and signedness define the
integer's representation, and an 8- or 16-bit integer is extended to a full
register by whichever side produces it. A `Float64` is a C `double`; a NaN C
hands over arrives as the positive quiet NaN, as every NaN arithmetic produces
does. A newtype
crosses whatever its ownership policy, because the parameter convention says
what C does with the value: `read` and `inout` lend it for the call, and
`sink` hands it to C, which consumes it. An `inout` parameter crosses as the
address of its slot, which is C's `T *`: C reads the value there and may write
another, as an out-parameter does. The compiler believes these statements as
it believes the rest of the signature, so a linear newtype over `UInt64` is how
a module holds a C object it must release, and a `UInt64` lent `inout` is how
it receives one from a function that writes it through a pointer. An `extern`
whose result can carry a dependency, such as a `std.ffi` view, writes a
contract saying what the result points into, `borrows(handle)` or
`carries()`: no body is read to infer one, and a handle parameter carries none
by default, so a declaration that writes none is refused. A `borrows(p)` contract names
a parameter `p` that is a handle ([T-ExternHandle]) whose type is not
`copyable`, or a `std.ffi` view: an integer, an unsealed newtype or a type of
an untrusted module could be copied or rebuilt to name the memory after `p`'s
place changed, so it is refused. A refined newtype cannot cross,
because C could hand back a value outside its range. `Bool` cannot cross,
because no C ABI fixes which bytes are true. Aggregates cannot cross because
doing so would expose the layout kept private by [L-Layout]. A callable crosses
only as an `extern`'s callback, in the form [T-ExternCallback] checks; nothing
else hands C a code pointer, because the convention a Linea function is called
in is not part of the foreign ABI contract.

An `extern` may instead answer `std.ffi`'s `Errno[R]`, where `R` crosses as a
result does. C's function returns `R`, and the call evaluates to an `Errno`
holding that value and the `errno` the call left set, read with no other
evaluation between the call's return and the read. `Errno` is an opaque
copyable type: its value is `value()`, and its code is reachable only through
`failed_at(failure)`, which is `.Err(code)` when the value equals `failure` and
`.Ok(value)` otherwise, or `failed_when(failed)`, which is `.Err(code)` when
`failed` is true. `Errno` is not itself a type that crosses, so it is never a
parameter and never an exported function's result. The compiler builds each
`Errno` itself, so the library must declare it as `struct Errno[R]` with the
fields `value: R` and `code: Int32`, in that order; a declaration of any other
shape is [T-Extern] at the declaration, and an `extern` answering it is not
checked further.

The private `std.mem` declarations `slot_stride`, `slot_relocate_rows`, `slot_take`, `slot_put`,
`slot_place`, `address_in`, `owned_address_in`, `slice_address` and
`number_address` are typed storage primitives, not foreign calls. A recognized primitive must retain its
compiler-defined private signature, its contract included; violations are
[T-Extern]. Another module's declaration of the same spelling
receives no exemption. A slot primitive reads the slots' address and extent
from the storage it is given, whose address names the element type, so a
value kept in bytes is always held by a type that names its own
([ADR 0255](adr/0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md)).

The ordinary vector's private reserve growth member alone calls the
private compiler-lowered primitive
`slot_relocate_rows[T,A]`, with an exclusive destination and exclusive
source of the same storage type and the source's live count. Its
`retains(destination: source)` contract transfers the carried element
dependencies without lending the previous backing allocation. A different
signature or effect is [T-Extern]. Source calls outside reservation and
direct source calls of its foreign runtime entry are [T-RawAddress]; naming
an extern as a function value is refused by [N-NotAValue], and a function
address that reaches the raw-storage checker is [T-RawAddress].
Lowering reads both typed storage addresses and their extent fields, supplies
the settled element representation size and the live count, and interprets the
registered runtime entry's nonzero result as success. It does not invoke
a caller-defined body. Verification holds the emitted call to the two
ordinary typed storage headers and exact paired address and extent fields,
the owned local destination and exclusive Vec parameter's storage and length
field projections, the concrete element size and the registered ABI.

The runtime checks overflow against the signed address offset range, both
complete live extents, eight-byte backing alignment, pointer wrap and
disjointness before writing. The checking allocator also validates the actual live ranges. Zero-sized elements occupy logical slots but have no representation
bytes to move. No spare row is copied. Refusal leaves both ranges untouched.
Reserve settles the old backing allocation only after its live prefix has
moved; it calls no element release and publishes the original length.
Refused replacement allocation or relocation leaves the original vector header untouched.
The public borrow checker continues to prohibit a live observation of
the old backing across reservation
([ADR 0459](adr/0459-ordinary-vector-growth-relocates-typed-live-prefixes.md)).

The private `std.mem` primitive `slot_type_identity[T]` takes a phantom
`SlotType[T]` and answers a UInt64 naming T's canonical settled type in
the current executable. The compiler checks that exact generic signature
and lowers the call to a constant. It has no foreign definition, carries
no observation, names no address and grants no operation on a value of T.
The internal `mem.type_identity[T]` seals it in opaque `mem.TypeIdentity`,
whose equality proves canonical nominal type identity. The command schema
uses this storage witness to prove its decoder agrees with its declaration.

The private `std.mem` primitive `slot_column_extent` takes a row shape and
a capacity. It answers the padded byte extent of the columns, or `.None`
if the row cannot be laid out in the backing buffer or the extent exceeds
the target's signed pointer offset range. The query forms no address and
acquires no storage.

The private `std.mem` primitive `slot_relocate_columns` takes a row shape,
an exclusive destination buffer, an observed source buffer, both backing
capacities and a live row count. It checks both geometries and complete
buffer extents before moving any live field. It answers false on refusal
without writing either buffer. It runs no user release operation and never
moves spare rows.

The private `std.mem` primitives `slot_put_columnar` and
`slot_take_columnar` transfer a complete owned row between its ordinary
value and the columns in an exclusive backing buffer. Insertion checks
capacity. Taking a row checks the live count and cannot reach spare
capacity. Both check the buffer geometry before moving any field.
The private `slot_empty_columnar` primitive forms the owned value of a
zero-sized row without a backing address.

The private `std.mem` primitive `slot_release_is_empty` takes the element
shape and a consuming function value. The compiler answers whether the
function directly names an empty body and the slot stride is aligned for
that element. Only the vector's internal release walk may call it. An
explicit release runs its selected operation.

The private `std.mem` selectors `linea_gpu_function`,
`linea_gpu_reduce_function`, `linea_gpu_zip_uniform_function` and
`linea_gpu_matmul_function` are checked compiler primitives. They
return `UInt64`. The first takes `fn(value: Float32) -> Float32`,
the second takes `fn(left: Float32, right: Float32) -> Float32`,
the third takes `fn(left: Float32, right: Float32, scalar: Float32) -> Float32`, and
the fourth takes no arguments.
Their private, nongeneric signatures, read conventions and absence of defaults
or contracts are certified under [T-Extern]. A malformed declaration is refused
by that existing rule. Their result selects an immutable compiled device image;
zero means that no image is available for the requested function and profile.
An ordinary user declaration does not acquire this primitive capability.

The private `std.scalar` declarations `linea_math_sqrt`, `linea_math_sin`,
`linea_math_cos`, `linea_math_ln`, and `linea_math_exp` have the exact signature
`(value: Float64) -> Float64`; `linea_math_pow` additionally takes
`exponent: Float64`. These checked primitives are compiler-owned rather than
foreign calls. They are private, nongeneric externs with read parameters, no defaults and no
contracts or where predicates. A malformed trusted declaration is [T-Extern],
even when its substituted signature would fit the ordinary integer boundary. A
declaration of one of these symbols anywhere else, even in a root granted
`extern`, is [T-Extern]: the symbols are compiler-owned. An ordinary body with
the same name remains an ordinary function. The runtime symbols are reserved
against exports.

The host library's `bench.black_box[T](sink value: T) -> T where carries(value)`
returns the value with the same bits, ownership and carried observations. The
private standard-library extern `bench.benchmark_barrier[T](inout value: T)`
is checked under [T-Extern] for this signature, with one unconstrained type
parameter and no defaults or contracts. It materializes that value's storage
for an opaque host operation. A descriptor retains its original referents;
a benchmark that measures their contents must read those contents itself.


**[T-ExternCallback]** An `extern` may take a callback, a parameter of a plain
`fn` type that C calls during the call through a C function pointer. Its
parameters and result cross the boundary, apart from a leading `inout`
parameter, which is a context: the `extern` takes exactly one `inout` parameter
of the same type, which C receives as a `void *` and hands back on every call.
The callback is declared without a convention, is a plain `fn` rather than an
`inout fn` or `sink fn`, and promises to retain nothing. At a call, its
argument names a function or is a lambda that captures nothing, because C calls
an entry generated for one fixed function; a function value whose target is
known only at run time is refused. The entry takes the callback's parameters in
their C widths and calls the function, and nothing but an `extern` call is
handed one. The compiler believes the declaration: C calls a callback that
takes a context only during the call, on the calling thread, with the context
it was lent. A callback without a context holds nothing but its fixed
function, so C may keep it and call it later, from any thread; the standard
library's `task` hands the runtime the function a task's thread runs this
way.

```linea
struct Tally { total: Int64 }

extern fn squares_visit(count: Int32, visit: fn(inout tally: Tally, square: Int32) -> Int32, inout tally: Tally) -> Int32

fn add_square(inout tally: Tally, square: Int32) -> Int32 {
    tally.total += Int64(square)
    0
}
```

`squares_visit(5, add_square, &tally)` lends `tally` for the call, and every
call C makes to `add_square` receives it.

**[T-ExternHandle]** A handle is a newtype that is not `copyable` and is either
sealed (`@opaque`) in a module its root's manifest grants `extern`, in any root,
or a newtype over a handle. An `extern` parameter whose type is a handle names
an object C holds, whichever root's `extern` takes it. A `copyable` newtype is
never a handle. Written `read`, the parameter promises that C only reads the
object. Only an `extern` may write `read` on a parameter, and only on a handle
or on a copyable sealed newtype, described below;
on any other parameter it is redundant
([S-Entry]). A handle parameter taken by a plain lend, without `read`, lets C
change or free the object, so a call lends its argument's place exclusively,
as an `inout` argument is lent, although C receives the handle by value. The
argument must be a place that may change: a mutable binding, an `inout`
parameter, a mutable capture, the binder of a `for inout` walk, or a field of
one. Every observation of the place made before the call, such as a `CText`
read from the object, ends at the call, and a later use of it is [O-Borrow];
another argument of the same call naming the place is [N-Aliased]. A handle
taken `inout` is lent as any `inout` argument is, and one taken `sink` is
moved. The compiler believes a
written `read`, and believes that each handle is the only one naming its
object: an `extern` answering a handle answers a new or handed-over object,
and the module trusted with C never builds a handle from an address another
handle holds. A handle taken `sink` beside a `read` or plain lend of the same
handle moves what the call still lends, which is [O-Move]. The innermost
handle, the sealed one, is not `Shareable` (§5.3) unless its declaration is
marked `@shareable`, since a read of it may reach C, and C has not said two
threads may read the object at once. A `copyable` newtype sealed in a module
its root's manifest grants `extern` is declared only with `@shareable`: every
copy names what the sealed number names and crosses to any task whole, so no
rule about readers keeps two threads apart, and the wrapper must vouch that C
allows concurrent use; without the mark it is [T-ExternHandle]. Since every
copy names the object, the object must outlive every copy: an `extern` takes
such a newtype, or a newtype wrapped around one at any depth (sealed or not,
copyable or not, a linear wrapper included, since it does not own what the
copies name), only as a `read` parameter, which promises that C neither
keeps nor frees the object. It crosses at no other position: not as an
`extern`'s result, nor as the `R` of an `ffi.Errno[R]` result, nor as a
parameter or result of a callback an `extern` takes, nor as a parameter or
result of an exported function; each is [T-ExternHandle]. The `inout` context
an `extern` lends a callback is exempt: C receives the address of the Linea
place, not the value, and hands it back only during the call. A wrapper whose
C object is freed keeps it in a handle that is not `copyable`. Safe Linea code
cannot violate the lifetime and concurrency invariants of a correctly
implemented wrapper, and a module granted `extern` is trusted to preserve
them: `Shareable` and `@shareable` concern concurrent reads only, not
lifetime and not thread affinity, so a value that is not Shareable may still
move whole to another task. The compiler also believes that a wrapper keeps every C
object reachable from more than one task, by a read or through a copy, in a
non-copyable handle, or that its read paths are safe for concurrent use, and
that it never frees the object a copyable sealed newtype names through an
address it took out of one: an address kept in a plain integer field of a record, or C
state a granted root keeps in a sealed newtype of a library that is not
granted, is not followed. A handle moved whole into another task is
accepted, so a C object that must stay on the thread that created it is
kept in an owning task by its wrapper
([ADR 0260](adr/0260-a-handle-to-a-c-object-is-not-shareable-unless-its-wrapper-vouches.md)).

**[T-ExternPrototype]** An `extern` of a granted module naming a C function,
the standard library's included, is held to the prototype its own root's C
declarations give that function: the root's `"native"` sources and the
`"headers"` its manifest names. Two kinds of `extern` are held to the
compiler's own tables instead: a symbol in the runtime's `linea_` namespace
([T-ExternRuntime]), and a storage primitive of the standard library whose
calls lowering replaces. A function none of the C declarations declares is
refused, and so is every `extern` of a root whose C declarations the C
compiler cannot read, with the reason it gives. Every C declaration that
declares the function is compared. A function C declares `static`, a macro
of its name and a symbol C defines as an alias of another function are
refused. Where C reaches the function under another symbol than its name,
through an `__asm__` label or `overloadable`, as glibc sends `lseek` to
`lseek64` under `_FILE_OFFSET_BITS=64`, the `extern` calls that symbol; every
C declaration must give it the same one, and a symbol no Linea declaration
can be emitted under is refused, as is one in the runtime's `linea_`
namespace, one the runtime owns, and one Linea or LLVM emits its own code
under (`lin.`, `lcb.`, `llvm.`). A symbol C makes an alias, a variable or
anything but a function it declares or defines is refused. A symbol C makes an
`ifunc` is held to the function type C declares for it, as a function is; the
`ifunc` does not say how C extends an enumeration narrower than 32 bits, so
such an enumeration matches nothing there. Every
`extern` of one name must reach one symbol in every root that declares it,
and every `extern` reaching one symbol must imply one prototype. An
`export` is held to the same rules wherever its root's C declarations declare
it, under its name or through a label naming its symbol, and is not refused
where they do not. Each position of C's prototype
must be what lowering passes there, compared by representation rather than
by C's type identity: for an `IntN` or `UIntN`, or an unrefined newtype over
one, an integer of `N` bits and the same signedness, or an `enum` C passes
at that width, and where the target's convention extends one narrower than
32 bits, extended by the same signedness; for a `UInt64` or a newtype over
one, which is how a handle, `ffi.CText`, `ffi.Bytes` and `ffi.CTextList`
cross, also any pointer; for a `Float64`, `double`; for an `inout` parameter,
a pointer to a type the parameter's type would match by value; for a
callback's context, `void *`; for a callback, a pointer to a function whose
prototype is held to the callback's by the same rules; for `ffi.Errno[R]`,
what `R` matches; and for no result, `void`. The widths of C's integer types
and the signedness of plain `char` are the target's, so `long` and
`long long` are both 64-bit integers on every supported target. The number of
parameters must be C's, and the function must use C's own calling
convention. A function declared or defined without a prototype, `long f();`
or `long f(x) short x; {…}`, a variadic function, an `enum` behind a pointer
or in a callback, and C's `bool`, `float`, `long double` and a structure by
value match nothing. What C defines without a declaration the
compiler reads, a symbol a top-level `__asm__` defines included, is
believed. A `read` parameter does not require a `const` pointee:
what C does through the address remains the wrapper's promise
([T-ExternHandle]). The check runs for `linea check`, `build`, `run`, `test`,
`emit-mlir` and `dump-asm` once the program is otherwise accepted, and reads each
prototype from the C compiler, which describes a pointer to each declared
function after including each C declaration
([ADR 0262](adr/0262-a-hand-written-c-declaration-is-held-to-the-c-compilers-prototype.md)).

**[T-ExternAgreement]** Every `extern` declaration of one symbol names the one
function the runtime provides under that symbol, so each module may declare the
runtime functions it calls: `std.time` and a program granted `extern` may each
declare `linea_clock_sleep`, and both call the same function. The declarations must agree on every parameter's
type and convention and on the result. Parameter names and defaults belong to each
declaration and need not agree. A declaration whose signature was already refused
is not compared again
([ADR 0156](adr/0156-every-declaration-of-an-extern-symbol-is-one-function.md)).

**[T-ExternRuntime]** The `linea_` symbol namespace is the runtime's. An `extern`
naming a `linea_` symbol must have the signature the runtime declares for that
symbol (the same parameter types, conventions and result, and for a parameter
the runtime calls back through, a function type taking and answering exactly
what the runtime passes and expects) in whatever root
declares it, and a `linea_` symbol the runtime does not declare is refused. The
standard library's declarations are held to the runtime's signatures exactly as
any other root's are. The compiler-owned symbols above are [T-Extern]'s instead,
and the typed storage primitives have no runtime definition and are refused
wherever else they are declared. A runtime function that takes or answers a
number something must own is declared only by the standard library module
whose types keep that number: `task` for a parked thread and an owning task's
call queue; `session` for an endpoint's choice and close; `mem` for the
functions that copy typed bytes between tasks, the allocator's `linea_alloc`
and `linea_free`, `linea_close` and every call that reads, writes, opens or
names a file through a descriptor or the address of a buffer's bytes, the
decimal parsers that read bytes at an address, the argument and
environment entries that answer one, the spawn of a child process and the
reads and writes of its pipes, and the TLS calls, each of which takes or
answers the address of a rustls configuration or session that a linear
`mem.TlsConfig` or `mem.TlsSession` keeps
([ADR 0300](adr/0300-tls-runs-over-rustls-linked-into-the-runtime.md)); `fs`
for `linea_set_mode`; `net` for the socket calls, each of which takes or
answers a descriptor; and `process` for `linea_process_wait` and
`linea_process_kill`, which take the process ID of a child not yet reaped.
Each such number is held by a linear value and each such address by a buffer
or a slice, so a declaration anywhere else, in any root, is refused: through
the runtime's own entry points it could free an allocation or a queue twice,
close a descriptor the standard library still owns, have the runtime read or
write bytes at a number no value holds, leave a parked thread unjoined, close
an endpoint it made up, or reap or signal a child twice, the second time a
process that took its number. The rule reaches only the runtime's `linea_`
symbols, so it is defence in depth and not a guarantee: a module granted
`extern` may declare a C library function such as `close` or `free` itself
and misuse a number through it, which no rule refuses. What the rule gives is
that the runtime's entry points taking or answering such a number are
reached only through the standard library's checked wrappers. A module granted
`extern` may still declare the functions that take and answer no such number:
argument and environment counts and lengths, `linea_errno` and
`linea_io_category`, `linea_random_words`, the clocks, and the float
formatting that reads only a float's bits. The compiler's table states for
every symbol which declarations may name it, and marks every parameter or
result that is such a number, so a symbol added to the runtime is confined or
opened by a decision, not by omission. The diagnostic invocation identities
and association calls are confined to `std.profile`. Their registered
UInt64-returning runtime boundaries lower to zero without native effects in
an ordinary compilation, and operate on the current logical continuation in
a profiling compilation ([ADR 0361](adr/0361-profiling-origins-link-recorded-and-executed-operations.md)). Which root is the standard library is
[M-Standard]'s to say. A declaration
agreeing with the runtime's
signature agrees with every other declaration of the symbol, so
[T-ExternAgreement] does not also report a `linea_` symbol
([ADR 0171](adr/0171-the-standard-library-is-an-ordinary-library.md),
[ADR 0255](adr/0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md)).

**[T-ThreadStart]** A runtime function that runs Linea code as a separate task,
on a thread or as a fiber, `linea_task_start`, may be named, as a callee or as a value, only inside
`task.Slot.start`. A body handed to such a function keeps running after the
call returns, and `Slot.start` alone answers a handle that carries what the
body captured until `close` joins the task, so the body's reads and lends
last as long as it runs ([O-Cross]). Anywhere else they would end while the
body still ran, so no other function of the standard library's `task`, which
alone declares the symbol ([T-ExternRuntime]), can start a task with it, and
no library can offer an unjoined or detached task. The rule reads the symbol a
declaration names, so a declaration [T-ExternRuntime] refuses is held to it
too
([ADR 0250](adr/0250-tasks-are-structured-through-linear-sessions.md)).

**[T-RawAddress]** `std.mem.address.Address[T]`, the address of values of `T`
kept in bytes, is an opaque newtype over `UInt64`. Its module provides the
address of no bytes and `raw`, the number in an address. Its internal
`advance` operation is confined to `View.split`, which checks the split
index against the parent extent before deriving the suffix address. A call of `raw` is
accepted in two places: as the argument for a runtime parameter the compiler's
table marks as an address of bytes, which the runtime copies to another task
before the call returns, writes with bytes another task sent, keeps for a task
it starts, hands a system call, parses or frees; and as the `at` of a
`mem.Closure` construction, the one type certified to erase what it holds.
The standard library makes the address of a buffer's bytes with `address_in`,
which checks the offset against the buffer, and of a slice's with
`slice_address`, so a runtime call that reads, writes or frees bytes is handed
only an address made from what owns them. An address carries dependencies, so
it lives no longer than what it was made from: `address_in` declares
`where borrows(buffer)`, `slice_address` declares `where carries(view)`, and a
function answering an address is held to its contract like any other, so an
address used after its buffer or its slice's owner is released is [O-Borrow].
`owned_address_in`, the same address for a value that takes the buffer and
keeps the address beside it, declares `where carries(buffer)`, so it outlives
the buffer's place but not what the buffer carries. A raw type is one whose
fields are an address, an extent of bytes or what those bytes hold, which the
slot primitives, the runtime or lowering trust: `mem.Storage`, `Buffer`,
`Slice`, `View`, `Closure`, `Vec`, `Kept`, `session.Chan`, `task.Owner`,
`task.WaitSet` and `task.Registered`. Every field of one is named --
read, written, lent, used as a method's receiver, passed, bound by a pattern
or given in a literal -- only in a member of an implementation for that type,
in a test written inside one, and in the declarations the compiler's table
lists for it: for a storage, those that keep a task body and `Closure.erase`;
for a buffer, the members of an implementation of `mem.Allocator` for a
buffer of that allocator, the test allocators and arena handle the table names
for their backing allocator's buffers, `Storage.from_buffer` and the
declarations that hand its bytes out as numbers; for a slice,
`foreign_address`; for a view, `Vec.split` and the standard library’s internal
`Vec[Float32, A].initialize_reserved_tail`, which lends only spare slots within
allocated, initialized backing storage and publishes their length after its
fill succeeds; for a vector, the
declarations that make a byte vector from a buffer and take it back; and for a
kept body, `keep_body` and `task.Slot.start`. A `Storage` literal with no
buffer, `at = address.nowhere()` and `len = 0` is written anywhere. Everything
else reaches a storage's address through `Storage.address`, which declares
`where borrows(self)`. `owned_address_in` is named only by
`Storage.from_buffer` and `keep_body`; `closure_entry`, `closure_settle` and
`closure_size` only by `Closure.erase`; `keep_body`, `release_kept_bytes` and
`task.run_body` only by `task.Slot.start`; `take_kept_body` only by
`task.run_body`; and the slot primitives, `Storage.dispose` and
`Storage.into_buffer` only by the members of `Storage`, `Vec` and `Drain` and
the declarations the table names, each of which settles or hands on every
value it puts; `release_from`, which trusts the counts it is given, only by
`Vec`'s and `Drain`'s members; and `mem.keep_value` and `mem.take_value`,
which move a value into bytes whose type no longer names it and back out as
the type asked for, only by the members of `task.WaitSet`, which takes a value
out under the `task.Registered` key its registration minted. A key's fields
and a wait set's are named only by their own members, and `Registered.minted`
only by a wait set's, so a key names a value of the type it says. A call through a field's value names the field; only a callee
the checker resolved to a method is not one. Each of these elsewhere is
[T-RawAddress]
([ADR 0264](adr/0264-an-address-lives-no-longer-than-what-it-was-made-from.md)). Every runtime parameter the
runtime's sources name as an address (`at`, `from`, `to`, or a name ending in
`_at`) is marked, which a test of the table holds, so one added later cannot
take a plain number. The raw loads and stores lowering replaces are marked as
well, so every byte the library reads or writes outside a slot primitive is
read at an address that carries what owns the bytes, and every marked symbol
is named only by the members of `Buffer`, `Storage` and `Chan` and the
declarations the compiler's table lists, since it trusts the extent passed
beside the address. `send_payload`, `receive_payload`,
`receive_payload_until`, `Chan.opened`, `call_owner` and `next_owner_request`,
which trust that an endpoint or queue carries the type asked of it, are named
only where that table says. A number becomes an address only through
`number_address`, named only by `record_release` and by `foreign_at`, which
only the members of `ffi.CText` and `ffi.CTextList` name; and a C view (`ffi.Bytes`, `CText`,
`CTextList`) is built from a number only in its own members, in the
declarations the table lists, or from the literal `0`. Anywhere else, the call, or `raw` named
as a value, is refused, because a number would stand for values of a type no
type names. The argument for a marked parameter is a call of `raw` and nothing
else: any other number, or a default the declaration gives the parameter, is
refused, since the runtime would read or write values at an address no type
names. An `extern` or `export` whose parameters, result or callbacks reach
an address, through a newtype's base, the `R` of an answered `ffi.Errno[R]`
or a place lent `inout`, is refused too,
since C could keep one or write a number where one belongs; a callback's
context, which C hands back unread, is the one place exempt. A function passed for a runtime
callback the table marks may declare the marked parameter as an address,
which crosses as its `UInt64`, so no source form turns a number into an
address
([ADR 0255](adr/0255-an-erased-value-is-reached-through-an-address-that-names-its-type.md)).

**[T-Export]** An `export`'s parameters and result cross the foreign boundary
as an `extern`'s do, and the result may also be Unit. It applies the same
boundary restriction as [T-Extern], using the same predicate; the separate rule
names the export site that violates it.

**[T-Try]** The operand of `?` must be the prelude's `Option` or `Result`,
recognized by declaration identity. A user type with variants named `Ok` and
`Err` is not a `Result` and cannot use `?`.

String literals and interpolations accept postfix chains, including method calls
and indexing. Numeric and Boolean literals take no suffix, so `7?` is a syntax
error before this rule applies.

An expected success-payload type constrains generic call results beneath `?`,
including grouped expressions and the result positions of blocks and branches.
Nested `?` applies successive success projections. This context does not select a
carrier or an error type; independent whole-result context still applies.

**[T-TryAnswer]** The enclosing function must return the same type constructor as
the operand of `?`, and a `Result`'s error must be the function's error type or
convert into it. Success payload types may differ: a function returning
`Option[String]` may use `?` on `Option[UInt8]` because failure returns no
payload. There is no conversion between `Option` and `Result`. Using `?` in a
function returning `UInt8` violates this rule; the report names the result type
that would carry the failure, `Result[UInt8, E]` with the operand's error. Where
the `?` is the whole of a statement, it also offers handling the failure there:
`let count = … else |_| { … }` for the initialiser of `let count` (`var` for a
`var`), and
`let _ = … else |_| { … }` for an expression kept for its effect. `else` stands
nowhere else, so a `?` inside a larger expression is offered only the signature.
A destructuring `let` is offered `let … else` with its own pattern,
`let (a, b) = … else |_| { … }`. A closure that writes no result, and is given
none by a callable type it is passed as, answers with what its body gives, so a
`?` in it is held to that type once the body is checked, and the report offers
the closure's result, `|| -> Result[UInt8, E] { … }`.

A failing `Result` returns its error. An error of the function's own error type
passes through unchanged and needs no implementation. An error of a different
type is converted with the prelude's `From`: where the operand's error type is `A`
and the function's is `B`, `?` returns `.Err(From.from(error))` through the
implementation `From[A] for B`. Only the function's error type is ever the
target, so a conversion is never ambiguous. The implementation may be declared,
or supplied by a bound in scope: inside `fn load[E: From[ParseError]]() -> Result[T, E]`,
a `?` over `Result[T, ParseError]` converts through the bound, and each
instantiation calls its own implementation. Where no implementation or bound
supplies `From[A] for B`, the `?` violates this rule, and the diagnostic names the
missing implementation. The trait is the library's, by declaration identity; a
program's own trait named `From` does not convert. The library supplies no
identity implementation, so `From[A] for A` exists only where one is written.

The error is moved into `from`, so a Linear error is settled by the conversion,
and the converted error is the function's to settle. The conversion runs on the
failing path before the function's scheduled operations, as the operand of a
`return` does. The converted error carries what `From.from`'s signature says its
result carries: the trait declares `where carries(source)`, so the converted error
keeps the dependencies of the error it was built from, as far as its type can hold
any; a payload-free enum keeps none.

The library declares no `From` that drops a value a failure hands back, and `?`
calls only the `From` implementations that are declared, so a `?` gives up an
owned value only through a conversion the program wrote. A refused `push`,
`insert` or `collect` therefore needs `.settled()` before `?`, which releases
the value and converts the reason
([ADR 0218](adr/0218-the-library-gives-up-no-value-at-question-mark.md)).

**[T-LetElse]** `let pattern = e else { … }` unwraps the prelude's `Option` or
`Result`, recognized by declaration identity as for `?`
([ADR 0167](adr/0167-a-binding-handles-its-failure-with-else.md)). On success the
pattern binds what `Some` or `Ok` carries. On failure the block runs:

```
let listener = net.listen(address) else |error| {
    io.eprintln("cannot listen: {error}")
    return 1
}
let first = values.first() else { return 0 }
let port = parse(text) else |_| { 8080 }
```

A failed `Result` carries its error into the block, so `else |error|` names it and
`else |_|` discards it; a `Result`'s `else` without a binder is refused. A failed
`Option` carries nothing, so its `else` takes no binder. An initializer of any
other type is refused. The binder is a name or `_` and never a pattern; its scope
is the block.

The block either does not complete or yields the success type in the value's
place. A block of type `Never` (one that ends in `return`, `break`, `continue`, a
panic or a call that does not return) leaves the binding's scope, and the binding
is never made. A block that completes supplies the value the binding takes. Any
other block type is [T-Mismatch], and the diagnostic names both shapes the block
may take.

The binding's annotation is the expected success type, and it constrains a
generic initializer's result as a success-payload expectation does under `?`. The
pattern is any binding pattern: a name, or a struct, tuple or newtype pattern that
takes the success apart, nested as deep as it needs, such as
`let Entry { name, span: (start, end) } = find(key) else { … }`. It must match
every value of the success type ([T-Refutable]): the `else` runs when the
initializer is `None` or `Err`, and never because a part of the pattern failed. `let read` observes a place, and an `else` construct is not one
([T-Lend]). A constant's initializer runs nothing, so a constant with an `else` is
[T-Const].

The construct is a `match` with two arms written where the binding is, so its
ownership is a consuming `match`'s: the initializer is taken, the error binding
owns the error, and everything the function still holds where the block leaves is
checked by [O-Leak] at that exit as it is at any `return`.

**[T-Refutable]** A pattern in a `let`, `let read`, `let … else`, `for` or
parameter must match every value of its type: there is no arm to take the
values it misses. `let Some(n) = found` misses `None` and is refused, with
`match` or `let n = found else { … }` as the two ways to handle the other case.
A pattern nested inside the head is held to the same rule, so
`let (key, Some(value)) = pair else { … }` is refused too: the `else` of a
binding runs when its `Option` or `Result` initializer fails, never when a part
of the pattern does ([ADR 0224](adr/0224-a-pattern-nests-wherever-a-binder-stands.md)).
The diagnostic names a value the pattern misses, at the part of the pattern
that first leaves it out. A part that matches no value at all, a literal
outside a refinement or a range written backwards, is reported here as well,
as "this pattern matches no value"; in a `match` arm the same part is
[T-Unreachable].

**[T-Refine]** Every violation of a newtype's refinement contract is reported
under this rule. An empty range is rejected at its declaration:
`type EmptyRange = UInt8 where it in 5..=4` admits no value. A construction with a
known out-of-range value is rejected at the construction and reports the value and
range: `error[T-Refine]: 150 is not in 0..=99 for Percent`. Construction also
requires proof that an unknown value is in range. Without that proof it is
rejected, with `Percent?(n)` suggested as the fallible construction.

A refinement requires an integer base; non-integer refinement, such as
`@opaque type Email = Str where ...`, is rejected here. `it` is the sole
refinement value name, matched by identifier text as `Self` is. The `lo` and `hi`
bounds must be integer literals. The lower bound is inclusive. `..` excludes the
upper bound, while `..=` includes it. A range reaching past what the base can
hold, such as `UInt8 where it in 0..=300`, is rejected at its declaration.

A rejected refinement is reported once, at its declaration. Patterns of its type
are judged by the values the range admits within what the base can hold, so
`Level(0..=255)` covers the `UInt8` refinement above ([T-Cover]). Where no such
value is left, because the range is empty or the base is not an integer, a `_`
or a binder at that type, bare or inside the type's name as `Closed(_)`, still
takes any value it holds, so the rest of the pattern is judged as usual. A pattern that names a value of the type is not
judged, and neither are the other arms of its `match` nor its `let`.

### §4.1 Constant expressions

Aggregate data follows [ADR 0140](adr/0140-aggregate-constants-retain-checked-construction-plans.md).

A **constant expression** is:

- an integer or floating-point literal;
- a truth value, `true` or `false`;
- a string literal without interpolation, raw or not;
- an embedded file, `embed(path)` or `embed_bytes(path)`;
- the unit value `()`;
- a structure literal, fixed-array literal, tuple literal or enum variant
  construction whose stored components are constant expressions and whose
  complete concrete type is Copyable with no owned obligation or runtime
  observation. A tuple literal `(0, 0)` is the structure literal of its
  positional fields ([T-Tuple]), so it qualifies as one does. A variant is
  written qualified (`Mode.Preserve`) or selected from the type expected where
  it stands (`.Preserve`), and carries constant payloads such as
  `Mode.Exact(384)`. A payload-free variant stores nothing, so it qualifies
  whenever its enum owes no settlement, even where a sibling's payload leaves
  the enum affine. A structure literal with a base qualifies when its base is a
  constant expression too: `.{ width = 8, ..small }`, where `small` is a
  constant, supplies `small`'s other fields;
- `min` or `max` selected from a concrete built-in integer type;
- a parenthesised constant expression;
- a negation or conversion of a constant expression;
- a newtype construction `Name(e)` whose operand is a constant expression of the
  base type and whose newtype is Copyable
  ([ADR 0157](adr/0157-a-newtype-built-from-a-constant-is-a-constant-expression.md));
- an arithmetic or bitwise operation whose operands are constant expressions;
- a length call `e.length()` whose receiver `e` is a constant expression whose
  value is a fixed array; its value is that array's element count;
- a reference to an immutable binding whose initialiser is a constant
  expression.

Float arithmetic other than scalar negation is not constant. Numeric conversions
involving floats are not constant except for the explicit contextual conversion
of a written float literal under parentheses and signs. Arithmetic, negation and
conversion with a symbolic numeric operand or result type are not constant
expressions: their checks execute against the instantiated type. Parentheses do not change this classification, and such expressions cannot
supply parameter defaults or implementation constants. Range properties selected
from a symbolic Integer parameter are likewise nonconstant.

Only these forms are constant expressions. `!ready`, `ready && ready`, ordinary
function calls and blocks, including an empty `{}`, remain excluded even when the
compiler can evaluate them without running the program
([ADR 0078](adr/0078-a-truth-value-is-a-constant-expression.md),
[ADR 0146](adr/0146-payload-free-variants-are-constant-expressions.md)).

A newtype construction's value is its operand's, typed as the newtype. A refined
newtype's range is checked where the construction is written, as [T-Refine]
checks every construction: `let cap: Percent = Percent(150)` and a default
`by: Percent = Percent(150)` are both refused with
`150 is not in 0..=99 for Percent`, and neither is also reported as non-constant.
The fallible form `Percent?(n)` produces an `Option` and is not a constant
expression. A newtype's constant is not a number: it cannot be an array length or
an arithmetic operand, even where its base is an integer.

Truth values cannot be negated or converted ([T-Operands], [T-Convert]), and have
no arithmetic operations. A `Bool` constant is a literal or a reference to one,
optionally parenthesised. Its value is `true` or `false`, distinct from every
integer value, and a Bool cannot serve as a numeric bound or array length.

A string constant is a string literal, an embedded file read with `embed`, or an
immutable reference to one, optionally parenthesised. Its value denotes static
decoded bytes with the same UTF-8, escape and byte-length rules as a direct
string literal; an embedded file's value is the file's bytes. A byte constant is
an embedded file read with `embed_bytes`, or an immutable reference to one: its
value is the file's bytes, as a `mem.Slice[UInt8]` viewing static storage. An
embed the loader refused is a constant whose value does not exist, so it is
reported once, by [M-Embed] or [M-EmbedText], and not again by [T-Const].
Embedded NUL and empty strings are admitted. String equality, concatenation,
slicing, length calls and interpolation are not constant-expression forms, and
text does not become an integer count, an arithmetic operand or a numeric
conversion operand because it is constant. Function defaults admit these same
string constant forms.

Aggregate literals obey ordinary contextual typing, field completeness,
uniqueness, extent, payload, range and opacity checks. The annotation on a named
constant or parameter supplies context; an alias retains its initializer's type.
A variant construction is data construction, not an ordinary function call.
Qualified and contextual variant spellings denote the same value when their
checked types and payloads agree. Open generic aggregate defaults are refused; a
concrete generic instance may qualify. An empty fixed array owns no elements,
even when its element type is Linear.

A constant variant's value is the variant together with the enum type it has:
`First.Preserve` and `Second.Preserve` are distinct values even where both are
the first variant, and a generic enum's constant has the instantiation its
binding or parameter declares. A contextual variant is selected once, from the
type expected where it stands: a constant's own annotation, or the type of the
parameter it defaults. A later use never retypes it, and a constant without an
annotation cannot take a contextual variant ([T-Infer]). An enum constant is not
a number and cannot be an array length or an arithmetic or conversion operand.

Copyable eligibility does not make an arbitrary observation static. A record
containing literal-backed Str, or the byte slice of an embedded file, can be
constant; the same record containing a
runtime text view or `borrow` expression cannot. Resource owners, allocator calls
and user-defined copy operations cannot appear inside constant values. A
constant's value is laid out from checked data, without executing a constructor,
initializer, copy implementation or cleanup operation, and held in **static
storage** that lasts as long as the program and is never written, replaced or
released ([ADR 0178](adr/0178-a-constant-is-a-static-place.md)). Each read of a
constant by value and each omitted argument yields an independent copy, exactly
as writing the value there would. A constant is also a place ([T-Lend]): a borrow
of it, or of a field or element of it, observes the static storage itself, so it
depends on no owner and may be kept, stored or returned anywhere ([O-Escapes]).

Constants of the same type and value may share one storage; no program can tell,
since an observation's address cannot be compared.

Constant and default identity includes the checked type and structural value.
Record field spelling order does not matter; array and payload order and variant
choice do. Aliases do not change identity. User equality and hash implementations
are not involved. The same rules govern ordinary, lambda and structural callable
defaults, including comparison during implementation coherence.

Module and `impl` constants are immutable bindings. A reference to one is a
constant expression regardless of its spelling: `Limits.high` qualifies just as a
local `let` bound to a literal does
([ADR 0059](adr/0059-one-table-answers-both-questions-about-a-constant-expression.md)).
A `var` does not qualify because it can be reassigned.

Declaration order does not matter ([§2](#2-grammar)). A constant may reference
another declared above or below it, with the same result. A direct or indirect
reference back to the constant being initialised creates a dependency cycle,
which the second half of [T-Const] rejects. A cycle is reported once, at the
reference that closes it, and not separately as a non-constant initialiser for
each member. Dependency chains have no length limit.

[T-Literal], [T-Convert], [T-Overflow] and [T-DivideByZero] are checked at
compile time for constant operands and at runtime otherwise. Constant-expression
validity depends on this definition, not on how much a compiler can prove, and
no later pass may reject a program the definition accepts
([ADR 0020](adr/0020-a-constant-expression-is-defined.md)). An admitted form
remains a constant expression even if evaluation fails: `200 + 200` typed as
`UInt8` produces [T-Overflow], with no additional [T-Const] error.

The minimum of a signed type is a constant expression even though its magnitude
alone is not: `-128` is an `Int8` and `128` is not. A negated literal is one
constant, not a negation applied to another, and parentheses do not change this:
`-(128)` and `(-128)` are both the `Int8` minimum, and `-(129)` reports the value
`-129` as out of range.

### §4.2 Projections

A **projection** is a member that yields a place, declared with `proj` alongside
`fn`. A function body executes when called; a projection body specifies a place
path substituted at each use.

```
pub trait Index[I] {
    type Elem
    proj at(inout self: Self, i: I) -> Elem
}
```

**[T-Projection]** A projection's body must be a place rooted at `self`, reached
through field selection and indexing. A body that computes a value, branches or
calls ordinary functions is rejected. Each index expression may use parameters,
literals, arithmetic over them or other places in scope, but may not call or
branch, because the body is substituted at every use and such code would execute
once per use where the caller did not write it.

An Index implementation written `via field` forms the same place path as
`self.field[i]`. Its target must be a direct stored field of the implementing
type, and that field must support the declared key type. Missing fields,
unsupported backing keys and recursive delegation are [T-Projection], including
a field whose type reads the delegation's own element,
`struct B { values: [B.Elem; 2] }` with `impl Index[UInt64] for B via values`,
directly or through settled types and other delegations. After
generic substitution, the backing indexing operation supplies `Elem` and the
receiver access ceiling. Delegation cannot widen read-only access. The key is
forwarded unchanged, with the same single evaluation, bounds checks, FromEnd
interpretation and owner dependencies as a handwritten projection. It grants no
permission to move an element out of its owner. The private `std.mem.slot_place`
primitive may instead form the projection's tail; it checks the index against the
live element count and retains the receiver's root and projection ceiling.

A projection implements a projection declared by a trait; an implementation
cannot add undeclared projections or specify a mode ceiling above the trait's.
Projections are accessed through brackets and cannot be called. Direct or
indirect recursive expansion, including brackets beneath field selections and
within other index expressions, is rejected with a diagnostic naming the cycle.

The index expression written at the use site executes there exactly once, even if
the expanded path uses its result several times or never uses it.

A container supports indexing from its end through `impl Index[FromEnd]`, with a
projection path subject to the same rules. The array reached by the path
interprets the from-end count using the length in its type, and the projection
forwards the count rather than calling an operation to compute a length. A
container backed by an array can therefore forward `^k` to that array; an
ordinary field-and-index projection without such an array cannot define from-end
indexing.

Only brackets access a projection: `v[i]` names a place, while `v.at(i)` and
`Index.at(v, i)` are rejected calls. Projection paths stay visible to ownership
checking, and a Linear part cannot leave its container through a call.

Other member rules apply unchanged. A missing projection is [T-Impl]; a duplicate
is [N-Duplicate]. Its result type must match the trait's after substituting the
implementation's declared types: with `type Elem = UInt8`, both
`proj at(…) -> UInt8` and `-> Self.Elem` match. A projection receives its generic
arguments from its trait and declares its output type; it cannot declare type
parameters of its own. Projections may appear only in trait implementations: an
inherent `impl` cannot declare one, and a projection cannot implement a trait
function or vice versa.

Projection access has three distinct properties:

- **Evaluation access**: the access needed to locate the place. This is always a
  read, regardless of the mode, since address arithmetic and bounds checks do not
  mutate the container.
- **Place access**: what the use site does with the resulting place. Position
  determines this: a reading position reads, an assignment writes, and a marked
  argument lends `inout`.
- **The ceiling**: the mode on the implementation's `self`, which limits access
  through the resulting place. A marked argument is a write the callee may
  make whatever is called: a declared function, a callable value, or a closure
  held in a local, so `change(&f[0])` needs the same ceiling as `set(&f[0])`.

| Site | Evaluation | Place access | Requires |
| --- | --- | --- | --- |
| `let x = b[i]` | read | read | ceiling ≥ `read` |
| `b[i] = x` | read | write | ceiling ≥ `inout`, `b` mutable |
| `f(&b[i])` | read | `inout` lend | ceiling ≥ `inout`, `b` mutable |
| `copy(b[i])` | read | read | ceiling ≥ `read` |

The trait sets the maximum ceiling an implementation may offer; an implementation
may choose a lower one. `Index` permits `inout`, while a container that exposes
elements only for reading may declare `read self`. A write exceeding that ceiling
is [N-Immutable], with `read self` identified as the reason the place is not
mutable. Evaluating the path itself needs no mutable receiver.

Every projection in an expanded place path constrains its access: if one
container's path indexes another container, the use site must satisfy both
implementations' ceilings. Places used within an index expression are read only,
regardless of nesting depth. `sink self` exceeds every permitted trait ceiling,
so a projection cannot move an element out; removing an element leaves a hole
that the container must handle through an operation with a body.

### §4.3 Traversals

A **traversal** specifies the order in which a type's places are visited. `trav`
declares one in an `impl` naming only the type:

```
impl Grid {
    trav positions = 0..4
}
```

The bound expression must produce an `Iterator` with an integer `Item`, giving
one bracket index at a time. It is evaluated at each walk over the type, not at
the declaration, so every walk gets its own iterator.

A traversal whose positions depend on the walked value may declare one read
receiver:

```linea
impl Grid {
    trav positions(read self: Self) = UInt64(0)..copy(self.len)
}
```

The receiver is an ordinary parameter scoped to the initializer. Its type is
written `Self`, it has no default, and its convention is `read`; `sink`, `inout`,
and additional parameters are [T-Lend]. The receiver name follows the ordinary
unused-name rule. The initializer is checked by the ordinary ownership rules, so
reading its receiver cannot move a Linear part. A lending walk evaluates its head
once, supplies that value to the initializer, and uses the same value for the
projected places.

A traversal implements no trait and has no visibility modifier. Walks find it
through its type, so `pub` would have no effect and its name is exempt from
unused-declaration checks. Only the type's declaring module may specify a
traversal, under the same [M-Impl] rule as an inherent `impl`. A type may declare
only one traversal.

**[T-Lend]** A traversal must produce an `Iterator` whose `Item` is an integer. A
lending `for` requires both a traversal and a projection indexed by the
traversal's item type: the traversal chooses positions, and the projection maps
each position to a place. The iterator and item requirements are checked at the
traversal declaration, so an invalid traversal produces one diagnostic instead of
one per loop.

A lend needs storage that outlives it, so the operand of `borrow` and the
initializer of `let read` must each be a place: a local, parameter, capture or
binder, a constant, a field, index or dereference reaching one, or an existing
observation's referent. A constant is a place whether it is named bare or reached
through its module or a type, and its storage is static, so a lend of it has no
limit. A temporary, such as a call's result or a field of one, is rejected rather
than given a longer life. `let read Point { x } = *seen` reads the referent of
the observation `seen`; the observation itself is a `borrow Point` and does not
match a `Point` pattern.

`trav positions via field` explicitly chooses ascending positions from a direct
fixed-array field. This form has no receiver, initializer or body. The wrapper
must supply exactly one applicable integer Index key; FromEnd is not an integer
candidate. That key determines the range's integer type. Zero or multiple integer
keys are [T-Lend]; an ordinary typed traversal, such as
`trav positions = UInt64(0)..UInt64(4)`, states the choice explicitly. A non-array
field is also [T-Lend]. The array length must fit as the exclusive upper bound of
that integer range; an unrepresentable bound is diagnosed, never truncated. An
empty array supplies no positions. An integer key determined by a generic receiver
may remain a type parameter; the endpoint must then fit every integer type
admitted by its bounds.

A forwarded traversal still indexes the wrapper through its selected Index
implementation and preserves that projection's access ceiling. It neither
bypasses indexing policy nor supplies consuming Sequence iteration or cleanup.

Arrays need neither declaration: their length is part of the type, their positions
already denote built-in places, and traversal and projection are resolved before
a declared traversal is looked for.

A traversal's iterator is abandoned when a walk ends, just like the iterator
produced by a `Sequence`, so [O-LinearWalk] applies, checked at the traversal
declaration. [O-LinearTail] does not apply to lending walks: a lending walk moves
no elements, and unvisited places retain their values. Both consuming and lending
walks can visit Linear elements: a plain `for` transfers each element's
consumption obligation to its body, while `for read` and `for inout` leave the
obligation with the container's owner.

## §5 Ownership

Copyability and mandatory consumption are separate capabilities. A value is
Copyable when duplication is permitted, Affine when duplication is forbidden but
omission is permitted, and Linear when it must be consumed exactly once.
Discarding a value invokes no operation.

User-defined structs, enums, and nominal newtypes are affine by default.
`copyable` conditionally permits explicit duplication when all owned parts are
Copyable. `linear` imposes mandatory consumption regardless of representation.
Owned Linear parts propagate mandatory consumption through concrete and generic
wrappers. Observed referents do not count as owned parts.

`Copyable` is the built-in duplication bound. `Discardable` admits Copyable and
Affine values. Neither is an implementable trait. An unbounded type parameter may
not be copied or discarded; a checked bound grants the corresponding permission.
The `Linear` bound retains its unrestricted type-argument meaning.

Built-in numbers, Boolean values, unit, observations, and noncapturing callables
are Copyable. Arrays compose their actual elements; an empty array owns none.
`Never` has no values, so its vacuous capabilities create no successor state.
Nominal newtypes are affine unless explicitly declared copyable or linear.

A declaration policy and its instantiated capabilities are different facts.
`@copyable enum Option[T]` remains valid for Linear T: that instantiation is
Linear and cannot be copied. An ordinary struct containing a File is Linear
without requiring a redundant modifier. An explicit linear type may contain only
a UInt64 if it represents a protocol obligation.

`Release` is an optional ordinary trait, independent of those capabilities.
Linear values may require a choice among terminal operations and omit Release.
Discardable values may implement effectful Release. Such an operation runs only
when explicitly called or scheduled by a written defer, never on discard.
Unused-binding and fallible-result acknowledgement rules remain independent.

`Settle`, declared in `std.release` as `trait Settle: Release`, is the library's
operation for a failure that holds an owned value: it consumes the failure, releases the
owned part and returns the reason. Like `Release`, it is never scheduled and runs
only where it is called.

### §5.1 Conventions

| Convention | Consumes | Universe | |
| --- | --- | --- | --- |
| `read` | no | any capability category | a lend; may never be moved from |
| `inout` | no | any capability category | may be moved from, must be refilled |
| `sink` | yes | any capability category | the callee takes ownership |

`read` supports every capability category: `fn tag(k: Key)` is legal for a Linear
`Key` because the parameter cannot be moved from. `sink` transfers a value to a
callee that may perform any terminal operation its interface provides; the
argument's Linear consumption obligation passes to the callee's body. No
convention distinguishes `release` from `commit`, `rollback` or another
consuming operation. Neither `read` nor `sink` uses `&` at the call, because that
marker permits writeback through the argument, which neither convention allows.

### §5.2 Matching

A plain `match` consumes its scrutinee. `match read` does not, and binds each
leaf as a lend.

```
match k { Forged(n) => n }        // consumes `k`
match read k { Forged(n) => n }   // does not; `n` is lent
```

The construct decides how every binder holds its part, at any depth. Under a
plain `match`, `let` or `let ... else` the value is taken whole, and each binder
owns the part its path selects: in `Some((name, value))` each `String` moves to
its own binder, which must settle it. Under `match read`, `let read` or a lending
walk each binder lends exactly that part, so `Some((name, port))` over a lent
option lends `name` from inside the pair inside `Some` with nothing copied; a
scalar binder still reads a snapshot and other duplication still needs `copy`.
There are no partial moves and no per-binder modes. `_` settles nothing at any
depth: a linear part a consuming pattern binds to `_` is [O-Leak], and a variant
whose linear payload a consuming pattern leaves unnamed is [O-Leak] as a `_` arm
is. Each arm tests its pattern outer part first, so a payload is read only once
its variant's tag is tested.

The unit value `()` is not a pattern: the unit type has one value, so matching it
tests nothing. `_` matches it; a bare name in an arm is a variant, not a binding.
A variant's payload binder, as in `Dot(u)`, binds a unit payload.

An arm's body may be an expression or a block, as in an `if`. An empty block
computes nothing and has the value `()`, allowing an arm to do nothing:

```
fn release(sink k: Key) {
    match k { Forged(_) => {} }
}
```

**[O-Capture]** A closure may observe only explicitly declared captures from its
enclosing body. `read name` observes that place; `read alias = place` gives the
observation a different name in the closure body. The source must be a place.
References to other enclosing locals, parameters or capture bindings are
rejected. Module constants and declarations require no capture. Capture sources
evaluate once, left to right, when the closure value is constructed. Parameter
defaults are evaluated outside the closure parameter scope.

A read capture aliases the observed source and does not copy it. Its owner
dependencies survive closure movement and storage; the observed owner must remain
live. The closure body may read a capture but may neither mutate nor move from
it. Scalar value reads produce the ordinary independent snapshots. Nested
closures must declare their own captures. A read invocation may run repeatedly
without consuming the environment.

A sink capture transfers its value into the environment. Read invocation lends
owned fields without consuming them. Inout invocation may mutate owned fields and
must leave them initialized on every completing path. A sink invocation consumes
the closure and must settle or transfer every mandatory owned capture on every
completing path. Constructing or discarding a callback runs no cleanup; partially
constructed environments obey the ordinary transfer obligations. Results cannot
borrow closure-owned storage.

An `inout` capture lends its source place to the closure exclusively
([ADR 0193](adr/0193-a-closure-may-hold-a-place-lent-inout.md)). The source must
be a place that may change, as for `&` ([N-Immutable]); a value that is not a
place is [T-Lend]. The environment stores an observation of the place, and the
capture binding names the place itself, as an `inout` parameter does: the body
may read and write it and must leave it initialized. Only a closure called
`inout` or `sink` may hold one ([O-Capture]), because a closure called for
reading may be reached through several observations at once. The lend lasts until
the last use of the closure or of any value that carries it, such as an adapter
holding the closure; until then the place is reached only through the lend
([O-Borrow]), and afterwards it holds every update the closure made:

```
var inspected = UInt64(0)
let accepted = arrivals.filter(inout [limit, inout inspected] |parcel| {
    inspected += 1
    *parcel <= limit
})
// ... the last use of `accepted` ...
io.println("{inspected} inspected")?
```

Lending a place `inout` ends every earlier observation of it, as a write does. A
value holding the lend cannot leave the function that lends the place
([O-Escapes]). No contract clause may name an `inout` capture
([T-BorrowContract]), and a closure's result never depends on one. `carries`
forwards a lend unchanged, so a value whose contract carries a closure, or an
adapter holding one, holds its lend; `borrows` observes the argument's own place
and never forwards a lend. A value whose type can hold no closure, function value
or type parameter's value cannot write through a lend, so a lend it carries is a
read observation there: a vector of borrowed items collected from a counting
filter leaves the count readable, and refuses only a write, move or new lend of
it until the vector's last use. A closure cannot store in a place lent to it a
value that may observe another place, since no contract can name the `inout`
capture as a retention destination; in generic code that refuses storing a copy
of a `T` value there. An environment holding an `inout` capture is never Copyable
and may be dropped: dropping a lend settles nothing. A Linear place may be lent;
its owner settles it after the lend ends.

Captured sources may be named in explicit `carries` and `borrows` clauses after
`->` and a `where` separator, with an optional result type between them. These
clauses preserve external owner dependencies; `carries` does not authorize
borrowing the capture's own storage. A `retains(destination: source)` clause may
name an owned capture as its destination only under `inout` invocation. New
argument observations stored there remain dependencies of the closure and of its
recovered environment. An undeclared retained dependency is rejected. Stored
observations cannot be used to mutate their referents through a contract
destination.

A lambda without authored clauses may inherit contextual parameter and captured
result sources. Generic callable bounds permit external dependencies carried by
the callable environment in addition to their parameter sources, unless explicit
`where carries()` requires result independence. The normalized generic callee
source carries existing external dependencies; it never borrows callable storage.
Authored result clauses must fit the contextual upper bound; retention
requirements remain exact. Captured effects are never erased to satisfy an
independent-result requirement.

`callback.into_captures()` consumes a concrete closure and returns a record whose
fields are named by its capture aliases. Read and `inout` fields remain
observations (an `inout` field becomes a read observation of its place, since the
closure that could write through it is consumed); owned fields retain their
settlement obligations. Recovery preserves each field's owner dependencies. A
noncapturing closure returns an empty record. Recovery does not invoke the
callback, copy captures, or release resources.

A closure implements `Release` exactly when every owned capture implements it. An
explicit release consumes the closure and releases owned fields in reverse
capture order without invoking the callback. Read captures do not release their
observed owners. An owned observation is still an owned capture and must satisfy
the same Release bound. Empty environments also support explicit release; no
release is scheduled implicitly. A structural function value owns nothing, so it
implements `Release` as well, and releasing it does nothing: a `Vec` of function
values releases as a vector of numbers does.

A capturing closure has a concrete inline environment, and its field ownership
determines its copyability and settlement capability. Copying observations
requires explicit `copy`; no capture or closure construction copies an owner
implicitly. A capturing closure cannot convert to a structural function pointer,
because a code pointer holds no environment. Noncapturing closures may convert to
an exact structural code pointer.

A closure is kept behind one type by `mem.Closure`, whose first argument must be a
`fn` or `inout fn` type and whose callback must be callable as that type; its
rules follow from the contract and capture rules above and are stated with the
standard library ([mem/closure.lin](../std/mem/closure.lin)).

**[O-Universe]** A concrete copyable declaration cannot contain a known
noncopyable owned part. Report the part that prevents copying. Generic copyable
declarations are conditional: a substituted affine or Linear part removes
copyability without invalidating the generic declaration. Ordinary wrappers
inherit mandatory consumption from their owned parts. Declaring linear does not
grant copying, and linear and copyable modifiers cannot be combined.

### §5.3 Copying

```
let snapshot = copy(a);
let n = a.balance;
```

`copy(p)` produces a value **independent of `p`**: no later operation on either
value is observable through the other. Independence begins when `copy(p)` is
evaluated, regardless of when its result is consumed, so `f(copy(p), …)` cannot
receive changes made to `p` before the call begins.

Built-in numeric and Boolean values and copyable payload-free enums take implicit
snapshots in value-consuming positions, including indexed, field, and borrowed
places. The scalar source is not moved and its owner's lifetime is not retained in
the snapshot. Place-demanding operations still select storage. Records, arrays,
views, observations, callable descriptors, and nominal newtypes do not receive
this scalar exception.

**[O-Copy]** Explicit copying requires Copyable permission. Affine and Linear
values cannot be duplicated, including through generic instantiation.

**[O-ScalarCopy]** An explicit copy of a concretely known snapshot type is
rejected; read that scalar directly. Authored types are checked before
specialization: a symbolic `T: Copyable` can be copied even when later
instantiated with a scalar, while a concrete scalar expression in a generic body
is rejected. Generated code follows the same rule.

**[O-LinearWalk]** A `for` with a Linear iterator is rejected. The loop abandons
its iterator when iteration ends and has no written operation to consume it.
[T-For] checks whether the walked value implements `Sequence`; [O-LinearWalk]
checks whether the iterator it produces may be discarded. The report says what
the abandoned iterator owes, read through its type arguments: linear items it has
not handed over, or storage from an allocator. It teaches the lent walk,
`for x in &name`, after which the owner settles the iterator with an operation it
chooses, such as `finish()`; a head that is not a name is bound to one first. A
lending walk also creates and abandons an iterator through its traversal; the
same rule applies, checked at the traversal declaration instead of at each walk.

**[O-Lent]** While a construct lends a place, another operation on an overlapping
place is rejected if either access may write. The lend lasts for the `match read`
arm or the body of a `for read` or `for inout`, where its binder remains
available. A `let read` binder is not enclosed by such a construct; its lend ends
at its last use and [O-Borrow] checks it instead. Multiple `read` lends and other
reads may coexist. A read through a pattern binder of the lend, such as
`let read P { x } = p` inside `for inout p`, is a use of that lend. A lend that
may write requires exclusive access: no separate read, write or lend may overlap
it. Each binder of a pattern lends the part its path selects, at any depth, so
two binders of one pattern lend different places and a write through one leaves
the other's part alone; a binder the body never names lends nothing. Access
through the binder uses the existing lend, so `for inout x in xs { x = x * 2 }`
is allowed.

The overlap relation is the same as [N-Aliased]. That rule compares places passed
to one call; [O-Lent] compares an operation's place with places lent by enclosing
constructs. A `match read` binder names the part selected by its pattern,
allowing writes to disjoint parts: `pair.1 = 7` beside a binder of
`(Some(first), _)` writes a part the binder does not name. A walk's element is a
position not known statically, so the check conservatively treats it as every
position in the container, and any write to those positions overlaps it; a
binder of a walk's tuple pattern names its own component of that element. All
overlap checks occur at compile time, with no generated runtime check.

**[O-LinearTail]** A `for` over an array with Linear elements is rejected if
control can leave before the last position. The walk moves each element as it
visits it. A `break`, `return` or `?` can leave later elements unconsumed;
`return` and `?` leave every enclosing loop. The whole array was already consumed
at the loop head, so no remaining binding can be destructured to consume those
elements. [O-LinearWalk] concerns the iterator abandoned at the end of iteration;
[O-LinearTail] concerns elements abandoned by an early exit. Exhausting the array
satisfies [O-LinearTail]: each element has moved to the body, which is
responsible for settling its obligations. Discardable elements create no such
obligation, so the check depends on the element's settlement capability.

**[O-CopyRead]** `copy` in a reading position is rejected. The position does not
consume a value, so the copy has no effect.

**[O-CopyDead]** `copy` whose source is never read again is rejected. The copy
has no effect; use a move instead.

Both are errors because `copy` is a semantic assertion that the result is an
independently usable value, not a performance hint or a copy the compiler may
implicitly insert. Copied observations still
depend on their backing owners. Rejecting ineffective copies ensures that every
written assertion has an effect on the program's meaning.

### Read-only observations

`borrow T` is a `Copyable`, pointer-sized observation of an existing `T` place.
`borrow place` introduces the observation; it does not consume or copy the
referent. Its source must have storage, including an owned pattern binder or a
selected field. A temporary value cannot supply its own escaping storage.

For `b: borrow T`, `*b` names the observed `T` as a read-only place. One
dereference crosses one observation layer. Field selection follows observation
layers transparently: `b.field` selects the referent's real field, including a
field named `value`; there is no synthetic `value` member. Postfix selection
binds more tightly than dereference: `*b.field` means `*(b.field)`, while
`(*b).field` selects a field after one explicit dereference. Field and index
selections through an observed place remain read-only: they cannot be assigned,
passed `inout`, or moved out of. A `Copyable` non-scalar referent still requires
explicit `copy(...)` to duplicate it. There is no implicit conversion from
`borrow T` to `T`. `copy(b)` duplicates the observation. `copy(*b)` duplicates
the observed value when copying that value is permitted; contained observations
preserve their backing dependencies.

An observation protects its source until the last use of every live value that
contains or forwards it. The protected place cannot be reassigned, moved,
disposed, or relocated during that interval. Separate fixed record fields are
disjoint. Borrowing an element of a container protects the whole container; the
language does not promise disjointness between dynamically selected indices. A
value cannot own storage and contain an observation of that same owned storage.
These rules also apply to arrays, enum payloads, closures, returned values, and
dynamically stored collection elements.

Callable signatures introduce source contracts with `where`, after their result
type. Contracts and generic type predicates share one comma-separated clause:
`-> T where carries(input), T: Copyable`. A lambda with an inferred result may
write `-> where borrows(source) { borrow source }`; an explicit result uses
`-> borrow T where borrows(source) { borrow source }`. Bare source clauses and an
empty `->` annotation are rejected. Contract keywords keep the same meaning for
named functions, structural callable types, and lambdas.

Callable source clauses describe dependencies at a boundary:

| Clause | Effect |
| --- | --- |
| `borrows(source)` | The result observes the source place and preserves its contained dependencies. |
| `carries(source)` | The result preserves dependencies already contained in the source value. It does not observe the source descriptor's storage. |
| `retains(destination: source)` | An `inout` destination can retain dependencies already contained in the source. |
| `retains(destination: borrow source)` | The destination can additionally retain an observation of the source place. |

Source paths name parameters and fixed fields and can dereference observations.
A message that prints a `fn` type's contracts names a parameter as `#n`, its
position counted from 1, because a parameter's name is not part of the type;
a program names the parameter, and a mismatch that prints such a clause says
so. What a callable requirement's result may carry from the callable itself is
implied by the requirement and written by no program, so a message leaves it
out. `carries(reference)` preserves the descriptor's
dependencies; `carries(*reference)` preserves those contained in its referent.
Retention destinations cannot cross readonly observation storage. A clause can
list several sources. `borrows` and `retains` require a source; only `carries()`
admits an empty source list. A result with one eligible source can omit its
result clause; multiple eligible sources require an explicit clause, except that
the one carrier among them settles the choice with the contract of `carries` of
that parameter. `carries()` explicitly promises an independent result and
suppresses source inference. A callable type whose sources would otherwise be
inferred is written with `carries()` in diagnostics, so its text reads back as the
same type. Retention is declared explicitly. A `sink` parameter cannot supply its
own place to an escaping observation. Bodies are checked against these contracts,
including explicit returns, trailing expressions, and writes through `inout`
destinations. Callable types retain source contracts as part of their signature.

**A place lent `inout` comes back with its parts merged.** A callee may move
what an `inout` parameter held from one of its parts to another, through its
own writes, through a callee it lends the parameter to, or by rebuilding the
parameter from a call that carries it, and no clause says so. After a call
lends a place `inout`, the caller therefore takes every part of that place to
hold what any part of it held before the call; what the whole place held is
unchanged, and nothing any part held is dropped. This holds for every place
that can be lent: a local, a field at any depth, an element, a `for inout`
binder, an `inout` capture, a method receiver (the place its observations
reach), the iterator a lent walk advances, and every place a callable holds lent
`inout` when it is invoked, however it is called. A callable lent or given to
a call may be invoked there, so every place it holds
lent `inout` is merged too, and a write through a binding that lends another
place, such as a `for inout` binder, is a write into that place. The call's
own result is read from the lent place as it stood before the call, since the
callee's exit check holds what it returns to the sources its contract names by
where each dependency came from; every later reading sees the merge. A
`retains` clause between parts of one `inout` parameter therefore states
nothing a caller does not already assume, and a contract naming one part of a
parameter, such as `carries(.Err: self.reader)`, cannot be kept by a body that
lends `self` onward before reading that part; it names the whole parameter. [O-Borrow] refuses the use of a part
whose merged dependency's owner has ended
([ADR 0291](adr/0291-a-place-lent-inout-comes-back-with-its-parts-merged.md)).

A **carrier** is a struct or enum declared `@carrier`: values built from it live as
long as it does. A signature that writes no `where` clause and has exactly one
parameter whose type is a carrier, after alias expansion and for any
instantiation, whatever the parameter's convention, and several eligible sources
for a result that may carry dependencies, means exactly what
`where carries(that parameter)` means. The carrier settles a choice among several
dependency sources; it never overrides a single inferred source, and never a lent
place: where a parameter other than the carrier lends the place the result
observes, the signature stays ambiguous, and where the carrier is the place the
result observes, the contract is `borrows` of the carrier. This is a property of
the signature, so it holds for a bodyless declaration, a trait signature, a
function value and a callable type alike. Any written clause, `carries()`
included, replaces the default. With two or more carrier parameters there is no
default, and an ambiguity that remains is [T-BorrowContract], naming the
carriers. The body is checked against the default as against a written clause, so
a result that comes from another parameter is [O-Escapes], reported with the
carrier that supplied the contract and the clause that would describe the source.
Nothing is inferred from the body.

A member of a trait implementation that writes no clause adopts the contract its
trait signature declares, instead of inferring one
([ADR 0164](adr/0164-a-trait-implementation-adopts-its-traits-contract.md)). The
signature's sources and destinations name the member's parameters in the same
positions, whatever the member calls them, so a generic trait's contract reads
through the implementation's arguments like the rest of the signature. The rule
covers every implementation of the trait: ordinary, `default`, and those a
`template` supplies. The signature's own contract, written or inferred, is the
one adopted; if its inference is ambiguous or a clause it wrote is refused, that
is its only error and the member is not checked against a contract. Nor is a
member that does not match its signature: the mismatch is its error. Otherwise
the member's body is checked against the adopted contract, and a result it does
not cover is [O-Escapes], naming the signature it adopted. A member that writes
its own clause keeps it and may promise less than the signature; it cannot
introduce effects outside the signature's promise ([T-BorrowContract]). A call is
checked against the trait signature in both cases. Inherent methods and free
functions infer as above.

A result clause can target a contained component: `carries(.Ok: allocator)` or
`borrows(.Ok.view: source)`. Targets follow fixed record fields and named enum
variants with exactly one payload. They never cross an observation into external
referent storage. Multiple sources share one target, and clauses can be repeated.
Dependencies assigned to `.Ok` do not contaminate the `.Err` payload.

`carries` and `retains` are upper bounds on possible dependencies, including for
`sink` parameters. An independent result is permitted under a carried-source
bound. The ordinary consuming position transfers or disposes the owned input; a
source clause does not impose a second pool-preservation obligation. A single
generic callback API can therefore accept both an input-consuming conversion and
an identity that forwards borrowed data.

Allocator handles obey these same rules: copying an allocator preserves its owner
dependencies, and a handle that borrows an arena conflicts with moving or
releasing the arena while it is live.

**Owned values.** A type is **Owned** when none of its values can carry a
dependency: nothing reachable through its fields, variant payloads, array
elements, newtype base, closure environment or stored container elements is an
observation, a view, or a value holding one. Built-in scalars, a struct of them,
a linear file owner and `Vec[UInt8]` over the system allocator are Owned; `Str`,
`mem.Slice[T]`, `borrow T`, a closure holding a lent place and
`Vec[UInt8, mem.Handle]`, whose allocator borrows its arena, are not. Being Owned
is independent of copying and settlement. A type parameter carries dependencies
unless it is bounded `Owned` or `Integer` ([T-Bound]), and so does an
associated type read through one unless the declaration bounds it `Owned`;
inside the declaration
that bounds it, a value of that parameter is never an eligible contract source
and adds nothing to a result or to an `inout` destination, so copying an element
of `items: mem.Slice[T]` into a vector needs no `retains` clause when `T` is
Owned. The bound narrows only that parameter: another source the body stores
must still be declared ([O-Escapes]). A dependency never comes from an Owned
type, so substituting any admitted argument keeps a body checked with the
parameter unseeded correct.

**Shareable values.** A type is **Shareable** when two tasks may read one value
of it at once, because no read of it writes. A type is not Shareable when it is
declared `@unshareable`, when it is a handle to an object C holds whose
declaration is not marked `@shareable` (the innermost handle of
[T-ExternHandle]: a newtype that is not `copyable`, sealed in a module its
root's manifest grants `extern`), or when anything reachable through its fields, variant
payloads, array elements, newtype base, closure environment, the referent of an
observation, the values an address, storage or slice names, what a
`mem.Carried` carries, or the callable a `mem.ClosureEntry` stands for, is
not: an observation lets whoever reads it read its referent. A type argument that names
nothing the value holds, a phantom one such as a session's protocol, is not
followed, so a `task.Client[S]` of an owning task is Shareable whatever `S` is:
the state lives on the owning task's thread, and a client holds only a borrow
of its queue. `mem.Arena` is `@unshareable`, since a handle's `acquire`
takes the handle by `read`, advances the arena's cursor and may record a
chunk it acquired from the arena's parent; `mem.Handle`
borrows its arena, so it, `Vec[UInt8, mem.Handle]` and `borrow mem.Arena` are
not Shareable;
`testing.TestAllocator` is `@unshareable` too, since its handle writes the counts
under a `read`. A handle to a C object is unshareable because its reads reach
C, which may keep state inside the object (an error message, a cache, a
cursor) that a call taking it `read` rewrites: the compiler cannot see C, so
it does not assume two threads may read one object at once until the
wrapper vouches with `@shareable`. A record holding the handle, such as a
wrapper's `Database`, is unshareable through its field. The rule follows
handles only: a wrapper keeps every C object reachable from more than one
task, by a read or through a copy, in a non-copyable handle, or vouches that
its read paths are safe for concurrent use ([T-ExternHandle]). An owning task keeps
such a value on its own thread, so its client is still Shareable. A type
parameter is not Shareable unless it is bounded `Shareable` or `Integer`. A
function value is Shareable, since it names a function and holds nothing a
closure would capture; a closure is Shareable unless one of its captures is
not, it is invoked `inout`, or it lends a capture `inout`. Being Shareable is
independent of being Owned: an arena owns its memory and carries nothing yet
is not Shareable, and `borrow UInt64` is Shareable and not Owned. It is
independent of copying too: a `mem.Handle` is copyable, and every copy borrows
the one arena and reaches its cursor. Being unshareable restricts only observation: an unshareable
value moves, copies and settles as its declaration says.

**Isolated values.** A type is **Isolated** when no value of it holds an end of
a session, so nothing reached through it can make its holder wait on another
task. A type is not Isolated when it is `session.Chan`, which every endpoint and
every task's handle is, or `mem.Closure`, whose type does not say what the
callable it erased holds, or when anything reachable through it over the edges
Shareable follows is not, except what a `mem.Carried` carries: it holds no
value of its argument, so a `Carried[Chan[P]]` is Isolated. A `task.Owner` holds the handle of its task, so it is
not Isolated, and neither is a `task.Client`, which observes one. A type
parameter is not Isolated unless it is bounded `Isolated` or `Integer`; a
function value is Isolated, and a closure is Isolated unless one of its
captures is not. Being Isolated is independent of being Owned and Shareable: a
detached endpoint `Chan[P, ()]` is Owned and Shareable, and is not Isolated.

An owning task (`task.own`) bounds its state `S: Owned + Isolated`, and a call
(`Client.call`) bounds its job `F: Owned + Isolated`. The job and the state are
the only values the owning task's thread reaches, and the job's release runs
there before its caller is answered, so with neither holding an endpoint a call
never waits on a task that is itself waiting for a call queued behind it
([ADR 0261](adr/0261-an-owning-task-holds-nothing-that-waits.md)). A job holding
a record that waits on a session when released, or a state holding an endpoint,
an owner or a closure capturing one, is [T-Bound] at the `own` or `call` that
takes it. A job may still start a task of its own and join it, since that
task's body captures only what the job owns.

**Carried dependencies.** `mem.Carried[H]` is a zero-sized field type that
carries every dependency a value of `H` may carry, read observations and
exclusive `inout` lends alike, without holding or owning an `H`
([ADR 0250](adr/0250-tasks-are-structured-through-linear-sessions.md)). A value
holding one, at any depth (a field of a nested structure, an enum payload, a
tuple, a type argument such as `Option[T]`, or a closure capture), may carry
whatever `H` may, and may hold a writer exactly where `H` may, so a lend it
carries stays exclusive where `H` is a closure. `Carried[H]` is Owned exactly
when `H` is. The holder gets the dependencies through its constructor's
contract:

```linea
import std.mem

struct Ticket[F] {
    number: UInt64,
    held: mem.Carried[F],
}

fn issue[F: sink fn()](sink body: F) -> Ticket[F] where carries(body) {
    body()
    .{ number = 1, held = .{} }
}
```

A ticket issued for `sink [inout seen] || { seen += 1 }` keeps `seen` lent
until the ticket's last use, so a read or write of `seen` before then is
[O-Borrow], and the ticket cannot leave the function that lends `seen`
([O-Escapes]). A dependency is held by the parts that can carry it, so reading
the ticket's `number` does not use the lend; passing, matching or settling the
whole ticket does. `Carried[H]` has no fields, so it adds nothing to a layout
and nothing to settle, and it is Copyable and Discardable whatever `H` is: it
owns no `H`, and the holder's own declaration decides whether the holder may be
copied or dropped. Each copy of a copyable holder carries the same facts. A
holder whose `H` keeps running after the holder is gone must be linear, so that
its settlement comes after that `H` has finished.

Dependencies form conservative sets. A collection can retain views from several
independent owners. Removing an element transfers its contained observations
without borrowing the container's own storage; its dependency set may
conservatively include the other owners represented in that collection. Replacing
a fixed field replaces that field's dependency set.

A `read` parameter whose place supplies a returned or retained observation
receives the caller's stable storage address, including for a scalar. A constant
is a place, so the observation it supplies depends on nothing. An argument that is
not a place is evaluated into a temporary whose address the parameter receives,
and the temporary lives until the end of the call's statement ([O-Temporary]). An
`inout` parameter is lent a temporary the same way, whether or not anything
borrows it. A
parameter used only by `carries` may receive a temporary descriptor: the returned
view observes its backing storage, not the descriptor temporary.

A trait is structurally forwarded through `borrow T` only when every occurrence
of `Self` across its complete surface and supertraits is the entire type of a
`read` parameter. Returning, nesting, consuming, or mutating `Self` prevents
forwarding of the whole trait. Generic inference keeps the type `borrow T`;
selected calls read the observed value and invoke the underlying implementation
without creating an owned value. An observation can also have its own trait
implementation, declared in the trait's module using
`impl[T] Trait for borrow T`. An explicit implementation takes precedence before
forwarding through each observation layer. Associated member types come from that
selected implementation; a generic function cannot assume that an observation and
its referent have equal associated member types. Readonly methods can also adjust
their whole-`Self` read receiver through an observation when other methods
prevent whole-trait forwarding. Dot and qualified calls use the same candidate
rules, including ambiguity and explicit observation implementation precedence.
This does not grant mixed-trait conformance at a generic bound or allow writes or
noncopyable consumption through an observation. The observation's `Release`
implementation discards only the observation and requires no `Release`
implementation for the referent.

`mem.Slice[T]` is a read-only span over initialized contiguous elements. Only
checked storage operations can introduce its backing address, and a copy or a
subspan keeps the original backing dependencies. Its iterator yields `borrow T`
observations that carry the backing owner's dependencies rather than borrowing
the iterator ([mem/slice.lin](../std/mem/slice.lin)).

### §5.4 Positions

Every occurrence of a value occupies either a consuming or a reading position.
Its position determines whether it moves.

**Consuming positions** take the value: the right-hand side of a `let` or plain
assignment, an argument to a `sink` parameter, an argument to an `inout`
parameter that is not a place ([O-Temporary]), a `return` operand, a function's
trailing value, a variant payload, a structure field initialiser, a structure
literal's base, and the scrutinee of a plain `match`.

**Reading positions** observe the value: operator operands, conditions, arguments
to `read` parameters, places lent to `inout` parameters, the scrutinee of `match read`, the initializer of
`let read`, and the subject of field access. Where a part is taken out of a
value no place names, as in `(if first { near } else { far }).items.release()`,
the subject is consumed: each place a branch names is given up, and what is
left of the value, which nothing can take, must owe nothing ([O-Leak]). The right-hand side of a compound
assignment is an operator operand, so `a += b` leaves `b` unchanged just as
`a = a + b` does.

Expressions that supply a construct's **value** inherit that construct's
position. These include `if` branches, `match` arms, block trailing expressions
and `break` operands. Thus `record(if c { p.x } else { p.y })` observes the
selected field just as `record(p.x)` would.

A consuming position moves an aggregate regardless of its category. Its source
becomes `moved`, and subsequent reads are errors. A Copyable aggregate may be
duplicated first with `copy`; an Affine or Linear aggregate may not. Scalar
snapshot types produce an independent scalar instead of moving their source. At
scope exit, Discardable bindings may be omitted without running code; a Linear
binding still holding a value is a leak.

A move takes a **whole binding**. Partial moves are forbidden. Reading a part
observes its containing value regardless of the part's type: `a.balance` reads
`a`. Moving a part is [O-Move] because the place is not a whole binding. A scalar
part produces a snapshot in a value position. Use `copy(a.details)` to obtain an
independent Copyable aggregate part.

### §5.5 What is checked

**[O-Move]** The following are rejected: using a moved or uninitialised binding;
moving part of a binding; moving from a `read` parameter; moving from a
`match read` or `let read` binder; and moving a binding that another argument
of the same call lends. Use-after-free and double-free both access a moved
root, so they share this rule and diagnostic code. A selection whose root is a
value, such as a call's result, evaluates that root before its bracket indexes,
so in `row(token)[at(token)]` the index reads a `token` that `row` has taken.

A call lends every argument it does not take, and its receiver, for as long as
the callee runs, which is after every argument has been evaluated. A place such
an argument names, or that a branch of it yields, is held from where the
argument is evaluated until the call is made, so taking it in a later argument
is a use after a move whichever way the arguments are written:
`both(v, v)` with the second parameter `sink` would have the callee read `v`
after it took `v`, and is rejected exactly as `both(v, v)` with the first
parameter `sink` is. A take anywhere inside a later argument counts: a nested
call, a `let` in a block, or a structure literal's field; a take on a path that
leaves before the call is made, such as a branch ending in `return`, lends
nothing it takes from. An operator is a call of the operation its trait
declares, so `a == b` lends both operands until the comparison runs, and
`p == same(p)` with `same` taking `p` is rejected the same way. A field lent beside
its whole, `f(s.items, s)`, names the root the move takes. Two lends of one
place share it, and `f(p, copy(p))` lends `p` beside a copy of it. A scalar
snapshot lends nothing. A view or a capture of the place passed beside its
owner is an observation, and the take that ends it is [O-Borrow].

Writing a field uses its containing binding: `p.f = v` reads `p` to locate the
field. The read is invalid if `p` has moved, even on the left-hand side of `=`.
Only whole-binding assignment reinitialises a moved binding; writing one field
cannot restore the rest or permit a second consumption.

An expression typed `Never` has no local successor ownership state. Its operands
are checked in evaluation order, and `return`, `break` and `continue` transfer the
resulting state to their destinations. Panic and other traps have no destination
and run no deferred cleanup. Live Linear values do not leak on a path that
terminates the process.

**[O-Leak]** A Linear value is leaked when its binding remains initialised at
scope exit, a consuming `match` leaves its contents unnamed, a write overwrites
it, or a structure literal writes over a field of its base that holds one.
`let _ = k` is not exempt: `_` marks intentional non-use, not permission to
discard a Linear value. A consuming `_` settles a value only when nothing the
value holds owes anything, and that is asked of everything it owns directly: its
fields, a variant's payloads, a tuple's components, a newtype's base and an
array's elements, so `match keys { _ => 0 }` over a `[Key; 2]` of linear keys
leaks both. The report names the operations that settle the value,
and where it is left on an early exit and its type implements `Release`, the
schedule that settles it on every path: `defer let` or `defer var` for a
single-name binding, and `defer name.release()` where it is bound otherwise.

A consuming arm can discard a payload with `_` or by naming the variant without
binding its contents: `Has =>` and `_ =>` have the same effect. The match has
already consumed the scrutinee, so an unnamed payload has no owner. The check
uses the value's type regardless of whether the scrutinee was named or temporary.
`let … else |_|` discards a failed `Result`'s error the same way, so a Linear
error bound to that `_` is leaked.

Destructuring a Linear enum whose variants have no payload consumes it fully. A
`_` arm over that enum is therefore allowed: it abbreviates an exhaustive list of
payloadless variants and leaves no contents unconsumed. This exception does not
apply to type parameters, since the generic body is checked once for every
instantiation: `match x { _ => .. }` over `sink x: T` is a leak, just as an
unbounded `T` is treated as Linear in that body.

The overwrite check applies to every written place, whether a whole binding or
one of its parts, and to all writes, including `+=` and the other four compound
assignments. §5.4 classifies where an input value **appears**; [O-Leak] also
checks the destination where it **goes**, because the destination may already
hold a Linear value. A move transfers the consumption obligation with the value
and leaves its source `moved`; an overwrite replaces the old value without
transferring it to another owner, so its obligation cannot be fulfilled.

The destination's own settlement obligation determines whether an overwrite
leaks. Both a whole Linear binding and a Linear part of a binding are protected.
Overwriting a discardable part of a linear value is allowed because that part
needs no disposal. An overwrite in a loop can lose one value per iteration;
[O-Loop] does not cover it because overwriting does not move a binding.
Likewise, moving a `sink` parameter into a local transfers the obligation to
that local, where an overwrite can leak it.

Overwriting an `inout` parameter destroys the caller's value, so the callee is
checked. [O-Reinit] only requires the parameter to be initialised at every exit;
an overwrite may satisfy that requirement while violating [O-Leak]. Both checks
apply: the final state must be initialised, and the previous value must have
been consumed.

A structure literal with a base takes the base whole and drops each field it
writes over. Such a field is checked by its declared type, as an overwritten part
is: `Booking { ticket = fresh, ..booking }` leaks `booking`'s old ticket when
`Ticket` is Linear, and a field whose type is a type parameter is checked as the
parameter's bounds allow, so an unbounded `T` counts as Linear. The leak is
reported at the written field, with the base named beside it. A replaced field
that owes nothing is dropped silently, and fields the literal does not write move
into the new value with their obligations.

Scope exit, an unnamed payload, an overwrite and a replaced field all leave a
Linear value consumed zero times, so they share [O-Leak].

A leak is reported once per value, where the fix is written. A binding still
owned when a path leaves by `return`, `?`, `break` or `continue` is reported at
the first such exit in the source, with the binding named where it was acquired
and every other exit that leaves it owned named beside it. A binding that is
only still owned where its scope ends is reported at the binding, with the end
of the block named. An overwrite is reported at the write, and an unnamed
payload at the arm that drops it. For `let _ = k`, the `_` is labelled as not
settling the value, as the report's primary location or beside the exit that is.
The report names the binding, or for one a derive generated the field or payload
it holds, and the value's type as the function's module writes it, arguments
included.

A help line names up to three operations that a postfix call written in the
function's module runs on the value and that settle it: they take the value by
`sink` and their result owes no settlement. They are listed in the order the
postfix lookup yields them, the type's own and then those of traits in scope,
and an own operation is named only where its block's bounds hold for the value's
type. Where no operation in scope settles the value and a trait out of scope
would, the help names that operation with the `use` that brings the trait in.
Taking the value apart is suggested only where the module may do so and doing so
settles everything it holds.

A postfix call that reaches no operation is refused, and with no operation there
is no saying whether it would have settled its receiver or its arguments. A
binding such a call names is therefore not reported under [O-Leak]; the refused
call is the error.

Consume the existing value, or move it to another owner, before writing a
replacement. A `moved` or uninitialised destination has no value to lose, so
writing it is allowed and can satisfy [O-Reinit]. `k = k` also does not leak: the
consuming right-hand side takes the value before the destination is written.

**[O-Merge]** Paths into a join must agree about the state of a Linear binding,
and of a binding that a `defer` able to run after the join, before the binding is
assigned again as a whole, consumes. Other bindings merge pessimistically
(`init ⊔ moved = moved`), with any later use reported as an error. For a Linear
binding, choosing `moved` would hide a leak on one path, while choosing `init`
would permit double consumption on the other; for a deferred binding the same two
choices skip the schedule where it should run, or run it where the value is gone.
The disagreement is reported at the join, once: a later join that only inherits
it is not reported again. A path that leaves the join's scope keeps an answer of
its own, so a value given away on a path that returns is not a disagreement.

A `defer` whose schedule has already run consumed its value where it ran, as the
same call written there would. A `defer lock(k)` in an `if` body or a `match` arm
gives an affine `k` away on that path, and after the join `k` is moved, exactly
as after a direct `lock(k)`. A binding ends with the block that declares it, so a
join after a block compares nothing about a binding declared inside it.

**[O-Reinit]** An `inout` parameter must be initialised on every path to an exit.
Moving from it is allowed, but each path to a `return` or the body's end must
reinitialise it.

**[O-Uncommitted]** A `return`, `break` or `continue` cannot leave a construct
with a pending transfer of a Linear value. Transfer to a call commits when the
call begins: the source owns the value before then, and the callee owns it
afterwards. Leaving during argument evaluation would produce a reachable state
with an unowned value. Temporaries are checked too: `use2(key(), return 7)`
abandons a `Key` produced by `key` before `use2` can take it. The rule applies to
values regardless of whether the program gives them names.

Argument lists, structure literals, variant payloads and tuple literals can hold pending
transfers because they accept several values before completing. These constructs
can nest; completing an inner construct commits only its own transfers. The same
rule applies to any construct that combines several values in this way.

The lexical position of a jump determines which constructs it leaves. A `break`
exits through its target loop, including intervening loops; a `return` leaves the
whole body. Exiting a loop used as an operand need not abandon the surrounding
construct: `use2(d, loop { break key() })` is allowed by this rule, since the loop
yields and the call begins. Only a construct's own operands remain pending on it.
A `let`, assignment, `match` scrutinee or `return` receives its value at its own
location, completing that transfer there, and a later jump does not cross those
completed transfers. For a block argument, only the tail expression supplies the
surrounding construct's operand. A `break` operand supplies the loop's value at
the loop's position; from the `break` onward, that value is pending on the
construct receiving the loop's result.

Traps are not abrupt completion: they terminate execution instead of transferring
control to another reachable state, so this rule does not apply to them. The
invariant is that every Linear value has exactly one owner in every reachable
state. Abandoning a pending Discardable value creates no consumption obligation
and is allowed.

Evaluation order determines which check fails. `use2(d, return 7)` violates
[O-Uncommitted], while `use2(return 7, d)` does not; the latter still violates
[O-Leak] because `d` remains live when control leaves.

**[O-Loop]** Moving a binding declared outside a loop from within its body is
rejected at the move. A binding declared inside the loop is fresh on every
iteration and may be moved freely. This rule deliberately rejects safe programs,
including a move immediately followed by an unconditional `break`, so that
acceptance depends on a direct source rule rather than control-flow analysis.

**[T-BorrowContract]** Callable source clauses name declared parameters and
existing fields. Retention destinations are `inout`; escaping place observations
come from `read` or `inout` parameter storage, or use `*` to reach the external
referent of an observation carried by any parameter convention. Result targets
and retention destinations cannot cross observation storage. An ambiguous
inferred source requires an explicit `borrows` or `carries` clause; the ambiguity
is the only error reported, and the body is not checked against a contract nobody
declared. The report names each candidate's clause and the one clause listing them
all: `borrows` for a parameter it does not consume whose place the result may
observe, or that may hold storage of its own a view would point into and holds
no view; `carries` for one that holds a view, such as a `Str` or a struct with
one, for a type parameter its bounds make copyable, and for one it consumes. A consumed parameter ends with
the function, so no clause lets anything observe its place past the return, and
[O-Escapes] says so instead of naming one. Where several of the sources are carriers the report says so and
names them. A clause whose source, destination or target is refused is likewise the only
error: the body is not checked against what remains of the clause. A trait
implementation's member cannot promise more than its signature. Bodies must obey
these signature contracts. A clause help cannot replace a `where` clause that
also holds type predicates or entry requirements, or contains a comment; it
explains why the reader must place the clause beside those existing parts.

**[O-Borrow]** A place observed by a live read-only borrow cannot be mutated,
reassigned, moved, disposed, or relocated before that observation's last use. A
place lent `inout` to a closure cannot be used at all, read included, while a
value holding that lend is live: no read, write, move, `&`, observation or second
`inout` capture may overlap it before the lend's last use. A value holds the lend
when it carries the closure's dependencies, through any `carries` contract and in
a type that can hold the writer, such as an adapter, a closure, or a type with a
`mem.Carried[F]` field for such an `F`; in any other value the lend is a read
observation. A `let read` binder observes the part its
pattern selected in the same way, whatever that part's type, until the binder's
last use. Copies and stored observations preserve the restriction. Disjoint
record fields remain independent; an observation of a container element protects
its container, and the binders of a lending walk's pattern share the walked
element's place, so a change through one ends an observation made through
another. Scope exits and deferred actions participate in the same check.

**[O-Escapes]** A returned or retained observation must depend only on the
sources its callable contract permits. A place lent `inout` to a closure never
leaves the function that lends it: no contract permits returning or retaining a
value that holds the lend. An observation of a constant, or of a part of one,
depends on nothing, because a constant's storage is static. So do a string
literal and an embedded file, whose bytes are static storage too: a function
declaring `carries()` may return `embed("page.html")` or its `as_bytes()`.
A trait implementation's member without a clause is held to the contract it adopts from
its trait signature. An observation of local storage cannot escape that storage's
scope, and copying or embedding the observation does not remove this restriction.
Replacing a statically known array slot removes that slot's previous carried
dependencies, including dependencies inherited from a parameter or callable
result; other slots retain their dependencies. A dynamic index cannot establish
which slot was replaced, except in a one-element array. At control-flow joins, a
previous dependency is removed only where every incoming path replaced it.

Exits include explicit returns, trailing expressions and writes through `inout`
parameters. Deferred owner disposal still occurs before the recipient can use a
returned observation, so returning a view into a local owner is rejected. An
independent owned value may leave its scope through the ordinary move rules.

A report is made once per exit for the observations leaving there, and once per
lend; it is placed where the escaping value took its dependency, following a
block to its tail and a local binding back to the value written into it. It
names the edit each source calls for, spelled as [T-BorrowContract] spells it:
the one clause listing every parameter the value comes from (`where
borrows(first, second)`), the retention clause for a value an `inout` parameter
keeps (`where retains(seen: field)`), or, for a local owner, that it ends when the
function returns. Each further place the value took a dependency is pointed at
as well. The clause named is the whole clause to write, and a function has one:
every report of one function names the same clause, listing every source its
escapes return and every retention its `inout` parameters keep, so writing the
clause any report names answers them all. One the signature wrote keeps its
sources, with a `borrows` written for a consumed parameter, which
[T-BorrowContract] refuses, named `carries`; one written where the signature
wrote none replaces the contract it inferred, so it also lists the sources that
contract covered at any exit: `where borrows(self), carries(other)`.

An observation of a local owner leaving the function is one mistake: the owner
ending, or a `defer` releasing it, before the observation's use outside is that
escape's consequence, and [O-Borrow] does not report it again. Where the local is
an allocator the function opens and what leaves was built in it, the report names
the form that takes the allocator as a parameter, `load_in` with `A: Allocator`
and `allocator: A` first, so the caller's allocator decides how long the result
lives, and the owned copy in the system allocator.

A member of a trait implementation answers to its trait's signature, and a
function received by a written callable type or a callable bound answers to that
type. Where that fixed signature does not permit the clause, the report names
the clause, says it cannot be added there, and offers what the program can
change: returning or keeping what the fixed signature permits, or widening the
trait or callable type where the program wrote it, and this signature with it.

Where the type holding the observation declares `to_owned`, the report also
offers the owned copy, which observes nothing and needs no clause, naming the
type that holds it and the failure copying can report: `Result[String, mem.Oom]`
for a result that was the view, `String` where a part of the result or an
`inout` parameter held it. Where a local owner of that type supplied the view,
it offers the owner itself instead, unless a `defer` releases the owner and runs
at no other exit of the function, where moving it would leave the `defer`
nothing to release. Under a
fixed signature the result type is fixed too, so a returned view is offered no
copy; a stored view still is, which is the fix for a route handler that keeps a
request's text in its state.

**[O-Cross]** A value crosses a task boundary as a capture of the body that
`task.start`, `task.start_in`, `task.prepare` or `task.prepare_in` takes for a
new task. The task may run on another
thread while its creator runs on, so what the body carries is used by both at
once until `close` joins the task. Every observation the body carries must
observe a `Shareable` place: a `read` capture's own observation of its source,
and every observation a captured value holds, a value moved in by a `sink`
capture included, one observation at a time. Two readers of a Shareable place
cannot race, since neither may write it while the handle lives ([O-Borrow]),
and a place that is not Shareable is written by a read, or reaches an object
C holds that C has not said two threads may read. A value carrying an
exclusive lend crosses only as the body's own `inout` capture of the place:
the body is then the one writer, and the handle keeps every other use of the
place out until the join. A lend held by another value the body captures, such
as a closure moved in by `sink`, is refused. A body whose type is a type
parameter or a function value carries captures the function cannot see, so it
does not cross. The report is at the capture, names the place, and names the
part of its type that is not Shareable. An unshareable value itself still
crosses whole: a `sink` capture of a `mem.Arena` moves the arena, and only the
task reads it afterwards. A copyable value reaches shared state only through a
borrow of an `@unshareable` owner, since `@copyable` and `@unshareable` are
exclusive ([S-Entry]): every copy of a `mem.Handle` carries the observation of
its arena, so a copy moved in by `sink`, held in a record or erased into a
`mem.Closure` is refused like the handle itself.

```linea
fn main() -> UInt8 {
    defer let arena = mem.Arena.open(mem.system(), 64)
    let handle = arena.handle()
    let body = sink [read handle] |sink me: Chan[End]| {
        let _bytes = handle.acquire(8)
        me.close()
    }
    task.start(body).unwrap().close()
    0
}
```

The body reads `handle`, whose `acquire` advances the arena's cursor through a
`read`, while `main` could acquire from the arena too, so the capture is
[O-Cross]. A payload crosses under its operation's `Owned` bound instead:
`send` and `recv` take a `T: Owned`, so a session sends `text.String` and not
`Str`. A library value that writes storage another value owns observes that
owner, as the standard library's `ReleaseTag` observes the `ReleaseLog` it
writes, so the bound and this rule see the write
([ADR 0250](adr/0250-tasks-are-structured-through-linear-sessions.md) §5).

A task runs on its own operating-system thread or as a fiber on a carrier of
its selected loop. On supported backends, a guarded compiled fiber may start
on any carrier of that loop and resume on another after its context is saved
and its source-owned wait resources and references have retired. An unknown
native operation binds the calling fiber to its current carrier before native
effects, for the remainder of that fiber's execution. This preserves execution
affinity; a thread-bound foreign resource instead stays in its owning execution
context, such as a task selected with `io.system()`. Holding that owner's client
does not itself bind a fiber. `start` orders everything its creator did before
it before everything the body does; a `send` leaves the value in the session
for the other end and returns, waiting first only while the session already
holds two values the other end has not received, and orders everything the
sender did before it before everything the receiver does after the `recv`
that takes the value (values are received in the order they were sent, and a
`choose` is a send of its branch); `close`
on the handle returns once the body has returned and the task has been
joined, and orders everything the body did before everything after the
`close`. With [O-Borrow], [O-Cross] and the `Owned` payload bound, every
other location is reached by one task between two of these points, or only
read, so an accepted program has no data race and behaves at every
optimisation level as if its tasks' steps were interleaved one at a time. A
task's stack has guard pages below it, and every generated function probes a
frame larger than a page as it grows, so an overflow on any thread, `main`
included, stops the program with `linea: a stack overflowed`.

A task's waits run on an `io.Io`: the system, where an operation waits on the
kernel; a loop opened by `io.Loop.open(carriers: n)`, where a fiber's waits
let its carrier run other ready fibers; or a simulation, inside
`io.Simulation.run`, where the clocks are virtual and sockets are entries of the simulation's own table
([ADR 0265](adr/0265-waits-go-through-the-runtimes-poller-and-a-loop-runs-tasks-as-fibers.md)
§8, §12). A loop's carrier count is explicit and positive, and its resources
last until process exit. Starting and preparing tasks, owning tasks and HTTP
serving wrappers take an `on:` Io. Its constant default, `io.inherited`, is
resolved to the starting task's current concrete Io when execution is prepared;
`io.current()` instead captures that concrete Io when called. `io.system()`
selects a separate thread. HTTP dispatch runs on the caller's Io; `on:`
selects newly started workers and owning tasks. To run the dispatcher on a
loop too, start the calling task on that loop. Blocking regular-file
and foreign calls still hold a fiber's carrier.

A simulation's virtual time moves when its body advances it or its tasks wait.
Its tasks run as fibers on one carrier, with scheduling and network choices
drawn from its seed, so a run is repeated exactly by the same seed. `run` lends
the simulation to its body, so no other run enters it meanwhile; child tasks
started inside it inherit that simulation and must be joined during a run
before the simulation is closed. Pending children may remain between runs on
the same operating-system thread; moving a simulation with live tasks to another
thread traps.
The uses that would make a run depend on the machine each stop the program: an operation on a simulated
descriptor outside a run of its simulation (`linea: a simulated descriptor
was used outside its simulation`), an operation other than closing on a real
socket inside one (`linea: a real socket was used inside a simulation`),
advancing a simulation's world while another simulation runs
(`linea: a simulation's world was used outside its run`), a `task.WaitSet`
used on another loop than the one it was opened on, such as one returned from
a run (`linea: a wait set was used on a loop other than the one it was opened
on`), an `io.SignalShare` registered in a set of another loop than the one it
was taken on (`linea: a signal's share was registered on a loop other than
the one it was taken on`), and a wait with no
deadline that nothing in the simulation can end (`linea: all simulation
tasks wait forever`). An `Io` that names a simulation which has been closed
stops the program where it is used (`linea: an Io names a loop that has
ended`). A simulated descriptor closed outside a run is closed at its
simulation's next operation, in the order the program closed it; one closed
on another thread while its simulation runs stops the program as a use
outside it, and one closed after its simulation was closed is only
forgotten. An
instant read inside a run is on the virtual clock, so it is not compared with
one read outside.

**Waiting and progress.** A task waits in a session's `send`, `recv`,
`recv_until`, `choose` and `offer`, in `close` on a handle, in a call to an
owning task, in an operation on the world (a socket, a clock, a file, a
foreign call), and in `next` on a `task.WaitSet`. Three properties are kept
apart
([ADR 0265](adr/0265-waits-go-through-the-runtimes-poller-and-a-loop-runs-tasks-as-fibers.md)
§5):

1. *Session deadlock freedom.* No reachable state of an accepted program has
   a set of tasks each waiting on a session, or on several of its own
   sessions at once, whose other end is held by a task of the set. The
   sessions of a program form a forest: `start` joins a new task to its
   creator by one session, an endpoint moves only as a payload along a
   session or into the body of a task being started, and the two ends follow
   dual protocols ([T-Dual]). A task waiting in `next` waits on every endpoint
   it registered with `received` or `offered` and every handle it registered
   with `returned`, each of which was its own: `received` takes an endpoint
   whose next operation is `recv`, `offered` one whose next is `offer`, and
   `returned` a handle at `End`, so the peer's next operation on that session
   is the `send`, the `choose` or the return that makes the registration
   ready, and `next` then returns. A registration never performs the
   exchange, so withdrawing an endpoint with `take` or `close` leaves the
   session where it was, the peer's value still queued for the `recv` or
   `offer` that takes it. A `send` waits only while two values from its end
   are queued, and the other end's next operation is then the `recv` that
   takes one, so a full queue is no wait on each other either
   ([ADR 0288](adr/0288-a-session-send-leaves-its-value-queued-and-returns.md)).
   A timer, a descriptor and a signal wait on the world, not on a task. A
   wait set holds its values behind `mem.Closure`, so it is not Isolated, not
   Owned and not Shareable: it is never an owning task's state or part of a
   job, and it is never a payload, so it stays with the task that opened it or
   moves into the body of a task that task starts.
2. *Scheduler progress.* A task whose operation can complete eventually runs.
   The system is assumed to schedule thread tasks and carrier threads fairly.
   A pinned fiber yields its carrier at a wait; a computation that never waits
   can prevent another fiber on that carrier from running. No time budget or
   preemption is promised.
3. *External progress.* A descriptor's event, a timer's expiry, a signal and
   a foreign call arrive or return as the world's own contracts say, and no
   sooner.

From 1 and 2, no set of tasks waits only on each other forever. Nothing is
promised of 3: a task waiting on a socket, or in a wait set whose every source
is of the world, waits as long as the world takes, and the tasks that wait for
it wait with it. Inside a simulation a wait that nothing in the simulation can
end stops the program (`linea: all simulation tasks wait forever`). A wait
inside a live foreign frame cannot switch tasks; an impossible wait there
stops with `linea: a simulation's one task waits forever`.

A wait set delivers each registration at most once: a value registered leaves
the set by exactly one of `next`, `take`, `take_if_registered` or `close`, and
a `task.Registered` key names one registration of one set, so a key copied
and used again, or used on another set, answers `.None`. A source that
becomes ready is not lost: it is delivered by a later `next`, or handed back
by `take` or `close`.

A value is registered for its descriptor's readiness through `io.Pollable`,
whose `readiness` answers an `io.Readiness[Self]` borrowing the value. The
`io.Source[T]` it carries holds a `borrow T`, so a copy of a source kept
anywhere, in a value registered in a set included, keeps the value it came
from from being closed or moved ([O-Borrow]): a set never watches a
descriptor nothing owns.

**[O-Temporary]** A value that is borrowed where it is written without being a
place, such as `log.field("count", 3)`'s `3`, an argument `base + 2` to a
parameter the result borrows, an argument to an `inout` parameter such as the
closure in `xs.any(|x| x > 3)` or the receiver in `fresh().bump()`, or an
interpolated call whose result must be
settled, is evaluated into a temporary. The temporary lives until the end of the
statement that evaluates it, and a value borrowing it may be used only until
then: it may be passed, rendered and written within the statement, as in
`logger.info("counted", log.field("count", 3))`, but not used by a later statement
or returned. Binding such a value with `let` and using the binding afterwards is
refused; binding the borrowed value first gives it a place that lives as long as
its binding.

A statement here is an expression statement, a `let`, a `defer`'s expression
where it runs, a function's or closure's body, a `while` condition, and a loop
body, which is evaluated once per iteration. A block's trailing value, a
conditional's branches and a `match`'s arms belong to the statement around them,
so `logger.info("done", if ok { log.field("count", 3) } else { log.field("count", 0) })`
is accepted. A `break` or a `continue` ends the statements it leaves. A temporary
is discarded where it ends and runs no cleanup; one that must be settled is
refused by [O-Leak] as any unsettled result is.

A temporary lent to an `inout` parameter is written by the callee, so it owns
what its argument yields: the argument is in a consuming position, and a place
a branch of it names, as in `bump(if first { a } else { b })`, is moved into
the temporary. What the callee wrote ends with the statement. A temporary that
must be settled, such as a linear value or a closure that owns one, is
[O-Leak] at the argument: it is bound to a `var`, lent with `&`, and settled
after the call. A temporary lent to a `read` parameter is only observed
([ADR 0267](adr/0267-an-inout-parameter-takes-a-temporary.md)).

A constant is a place, not a temporary: its storage is static, so a value
borrowing it, such as `log.field("service", SERVICE)`, may be kept or returned
anywhere ([ADR 0178](adr/0178-a-constant-is-a-static-place.md)).

## §6 Execution

The entry point's result is the program's value and becomes the process's exit
status ([ADR 0024](adr/0024-a-program-is-a-list-of-declarations.md)).

No operation has undefined behaviour. Every operation produces a defined result
or a diagnosed failure, independently of optimisation level
([ADR 0013](adr/0013-no-undefined-behaviour.md)).

A non-constant operation that would exceed its type's range **traps**: execution
stops, the failure and source location are written to standard error, and the
process aborts. Traps cannot be caught and do not unwind. A trap produces no
program result or normal exit status, so abnormal termination distinguishes it
from every status the entry point can return
([ADR 0017](adr/0017-failure-is-a-trap-or-a-value.md)).

No accepted program uses storage after it is freed, disposes of an allocation
twice or at another size, or reaches outside an allocation: the ownership rules
and the checked storage accesses rule each of these out. A runtime built to check
storage, which `linea test` always links, aborts where a program would do one of
them anyway. It writes `linea: ` and what happened to standard error and aborts,
without a source location. Such an abort reports a compiler or runtime defect
rather than a failure of the program, so it names no rule, and a test expecting a
trap is not satisfied by it
([ADR 0197](adr/0197-a-checking-runtime-makes-a-use-of-freed-storage-abort.md)).

Generated programs identify six runtime trap failures by number. These numbers
are part of the runtime interface:

| | reports |
| --- | --- |
| 0 | integer overflow |
| 1 | division by zero |
| 2 | value out of range for its type |
| 6 | index out of bounds |
| 7 | misaligned access |
| 8 | not a number |

`3`, `4` and `5` are reserved for reaching unreachable code, a failed assertion
and a panic, respectively. New kinds are appended; existing kinds are never
renumbered, including around these reserved entries.

### Device tensors

`std.tensor` supplies `Tensor[T, rank, S]`, where rank is a type-level length
and `S: tensor.Storage[T]` determines storage and its error type. Sequential
`tensor.Cpu[A, T]` stores elements in an allocator-backed Vec. `T`
defaults to Float32. It also accepts Float64, Int32, UInt32, Int64, UInt64 and Bool.
Integer matrix products use checked multiplication and addition in the
element type.
`gpu.Storage[T]` stores admitted elements on a device
([ADR 0329](adr/0329-device-tensors-preserve-their-element-type.md)).
Omitting the element type in `gpu.Storage` or `gpu.ArenaStorage` selects
Float32. The device storage types admit Float32, Float64, Int32, UInt32,
Int64, UInt64 and Bool. A resident Bool occupies one 32-bit word. Upload and
shader results encode false as zero and true as one. Typed downloads decode
the words to host Bool values, and raw byte downloads expose the device
words. Numerical dispatch over 64-bit integer elements requires
shader Int64 support
([ADR 0333](adr/0333-device-tensors-admit-64-bit-integers.md)).
Tensor ownership and borrowed dependencies follow its storage: system and device
allocations require settlement, while arena-backed storage keeps the arena's
borrowing and affine rules. Rank fixes the length of `dimensions()`' runtime
`[UInt64; rank]`. Storage is contiguous and row-major.

`tensor.reshape(shape)` consumes a tensor and returns it at the new rank when
the checked element count agrees. It preserves storage, element order and
allocator dependencies. A different or overflowing count returns the original
tensor in `Err`. Rank zero holds one element, and an extent of zero makes the
shape empty even if multiplying earlier extents would overflow.

`tensor.broadcast_to(shape)` is available to storage implementing
`BroadcastStorage[T]`. It compares aligned trailing dimensions, treating any
absent leading input axis as extent one. Each input extent must equal its
output extent or be one. The output may expand one to zero. The output rank
must be at least the input rank. Shape and byte extents are checked before
allocating output storage. The result is owned, preserves element bits, and
uses the input's allocation domain. Device broadcasting copies one or two
32-bit words per element on the device and needs no 64-bit arithmetic profile.
An incompatible or overflowing shape reports the storage's shape error.
`BroadcastPlan.source_length()` reports the checked input element count.
Built-in CPU and resident storage reject a forwarded plan if its source
count differs from the buffer length, before allocating output storage.
See [ADR 0337](adr/0337-tensor-reshape-and-broadcast-preserve-storage-placement.md).

`left.zip_broadcast(right, combine)` aligns the input axes from the trailing
end, treating absent leading axes as extent one. Aligned extents agree if
they are equal or either is one. A one paired with another extent takes the
other extent, including zero. The result rank must equal the larger input
rank and can be supplied by the expected result type. Incompatible axes,
a different output rank, and overflowing element counts report the
storage's shape error before broadcast allocations or submissions.

The operation combines aligned elements with `left` as the first operand
and `right` as the second, using the existing zip arithmetic rules. Its
owned result uses the left allocation domain. Expanded temporary storage
uses the corresponding input's domain and is settled after use. Operands with
the result's element count are read by the zip in their existing flat
order. The existing `zip_with` requires identical input shapes.

`tensor.permute_axes(axes)` is available to storage implementing
`PermutationStorage[T]`. The fixed-length list maps each output axis to an input
axis. Every input axis must appear once. A repeated or out-of-range axis reports
the storage's shape error before allocation. A scalar takes the empty axis list.
An empty input preserves the rearranged extents without accessing any elements.

The operation observes the input and produces a row-major owned result in the
same allocation domain, including for the identity permutation. It preserves
element bits. Device permutation copies resident elements and retains the
allocation domain's dependencies through completion.
See [ADR 0338](adr/0338-tensor-axis-permutation-copies-within-its-storage-domain.md).

`tensor.reduce_axes_keep_dims(axes, seed, combine)` replaces each selected
extent with one. `tensor.reduce_axes(axes, seed, combine)` instead drops the
selected dimensions. Its expected tensor type supplies the result rank, which
must match the input rank less the number of selected axes. Both operations
require `AxisReductionStorage[T]`. Repeated or out-of-range axes, an
incompatible result rank, and overflowing output counts report the storage's
shape error before allocation.

Each output starts at the seed, then applies `combine` to each contributing
element in increasing row-major input order. The order in which the axis list
names axes does not affect the fold. A group with no elements preserves the
seed's bits. Results follow the input allocator and its dependencies.
Admitted Float32 device combiners execute the fold on the device. Whole-tensor
`reduce` keeps its existing tree reduction order.
See [ADR 0339](adr/0339-tensor-axis-reductions-fold-in-row-major-order.md).

Float32 matrices also expose `sum_axis_blocked(axis, block)`, an explicitly
grouped sum in the input's allocation domain. When the axis extent is
divisible by the block size and contains more than one block of at least two
elements, each consecutive block is summed from positive zero in increasing
axis order. The partial sums are then summed from positive zero in block
order. Both folds use ordinary separately rounded Float32 addition. The
selected extent becomes one. Empty axes, unaligned extents, block size one
and a single block use the ordinary ordered positive-zero fold. An invalid
axis or zero block size reports a shape error. This algorithm specifies a
different accumulation order, including the effects of cancellation,
overflow, subnormals, NaNs and signed zeros. It leaves the generic seeded
fold's numerical contract intact.
See [ADR 0365](adr/0365-blocked-matrix-sums-specify-their-order.md).

Float32 `softmax(axis: index)` preserves shape and normalizes across the
selected axis. It subtracts the group maximum before exponentiating and
divides each weight by the group's sum. The sum visits weights in axis order
and carries a Float32 correction for rounding in each addition. A finite
maximum gives negative infinity a positive zero weight. A group containing
a NaN or a positive infinity, or consisting only of negative infinities,
produces canonical NaNs. An invalid axis returns the storage's shape error
before allocation. An empty tensor keeps its shape without forming
intermediate reduction groups. The result stays in the input's allocation
domain.
CPU and resident GPU storage implement `SoftmaxStorage[Float32]`. A custom
implementation must sum Float32 weights with the same correction and return
one value per kept-axis output coordinate in plan order. The tensor attaches
the plan's dimensions to those values. Start each group's sum `s` and
correction `c` at positive zero. For each weight `w`, compute
`y = w - c` and `t = s + y` before setting `c = (t - s) - y` and `s = t`.

For a pending Float32 result, `then_masked_softmax(mask, axis)` requires an
equal-shaped resident Float32 mask on the same device. A zero mask keeps a
score. Other entries exclude it before computing the maximum. With finite
visible scores the excluded probabilities are positive zero. A fully
excluded line returns positive zeros. When a visible logit is NaN or positive
infinity, or the kept logits are all negative infinities, kept probabilities
are canonical NaNs and excluded probabilities remain positive zeros.
The kept weights use the same compensated sum as eager softmax, in axis
order. Excluded entries do not advance either the sum or its correction.
A kept exponential that rounds to positive zero still participates in the
sum. The operation consumes the pending result and retains the mask
dependency. `then_softmax_backward(saved, axis)`
consumes an upstream gradient and the corresponding saved probabilities.
Within each line it subtracts the probability-weighted sum of gradients
from each gradient and multiplies by the probability. A zero probability
contributes positive zero even for a nonfinite upstream gradient.

`tensor.fixed_matrix[rows, columns, T]` copies a host slice in row-major
order. The product of the extents must equal the slice length, or the
operation returns `None`. The copy preserves element bits.

`tensor.mean_cross_entropy_with_gradient` accepts fixed Float32 scores and
one zero-based UInt32 target per row. It returns `None` for empty axes,
nonfinite scores or invalid labels. It centers each row before exponentiation
and uses Float64 to accumulate the weights of competing classes and the
batch loss. The result contains a Float32 mean and its gradient with
respect to every score. `gpu.mean_cross_entropy_pending` takes a queued
matrix and a host slice of targets. It validates every target before
submitting the loss computation and snapshots one UInt32 column index per
row. The submitted operations retain this index storage until settlement.
The target gradient uses the negative sum of competing probabilities,
so a target probability that rounds to one can still have a nonzero
gradient. Invalid shapes and indices return
`Shape`. A nonfinite score marks its row's gradient and the loss with
NaNs, without forcing a host synchronization to inspect the scores. The
caller owns both pending results. Device reductions use Float32, so
numerical comparisons with the host require a tolerance.

`left.batched_matmul(right)` requires `BatchedMatmulStorage[T]` and two tensors
of the same rank, at least two. The leading dimensions must agree. The last
two axes have the ordinary matrix product contract. For dimensions
`[..., rows, inner]` and `[..., inner, columns]`, the result has dimensions
`[..., rows, columns]`. Each matrix reads only its corresponding batch.
`matmul` and `batched_matmul` take `policy: tensor.MatrixArithmetic = .Accelerated`.
With `.Strict`, each output starts at the additive identity and folds separate
products in increasing inner-axis order. An inner extent of zero leaves that
identity in every output element. Strict floating-point products start at
positive zero. For Float32, `.Accelerated` permits additional full-precision
binary32 evaluation algorithms satisfying [ADR 0364](adr/0364-matrix-products-select-a-numerical-contract.md).
An implementation may always execute the strict product. An algorithm using
hardware matrix instructions must check the admitted finite operand range and
contraction length, retain declared operand precision, and meet the specified
absolute error bound. Nonfinite or subnormal operands and operands outside
that region execute the strict product. Floating zero results on the admitted
accelerated path may have either sign; an empty contraction is positive zero.
Other element types retain their existing ordered evaluation.
CPU integer products use checked arithmetic. Boolean products start at
`false` and accumulate the disjunction of pairwise conjunctions.
Resident products use Float32 or device-supported Float64. A valid integer
product on resident storage returns `UnsupportedFunction`.
Incompatible shapes and overflowing element counts return a shape error
before allocation.
The result belongs to the left input's allocation domain.
An empty product with empty input storage preserves its result shape even if
the leading dimensions have an unrepresentable product. The storage method
receives four zero dimensions in this case and the actual geometry otherwise.
See [ADR 0342](adr/0342-batched-matrix-products-share-strict-contraction.md).

`tensor.scan_axis(axis, seed, combine)` retains the input shape and requires
`AxisScanStorage[T]`. It folds each independent line in increasing order
along the selected axis and publishes each inclusive prefix by default.
Pass `exclusive: true` to publish the seed at the first coordinate and omit
the current value from each prefix. The combiner does not receive the final
input of an exclusive line. An out-of-range axis reports the storage's shape
error before allocation. Empty input
produces empty output, and the result uses the input's allocation domain.
Float32 `cumulative_sum(axis)` uses the seed and combiner of `sum`, while
`cumulative_max(axis)` uses those of `max`. Both accept `exclusive: true`.
Device scans require an admitted
Float32 combiner. Missing device support reports `GpuError.UnsupportedFunction`.

Float32 `mean(axes)` and `mean_keep_dims(axes)` use the axis and shape
rules of `sum` and `sum_keep_dims`, respectively. Each row-major Float32 sum is divided by the group width
converted to Float32. Empty groups yield canonical positive quiet NaN.

Float32 `sum(axes)` and `max(axes)` drop the selected axes, while
`sum_keep_dims(axes)` and `max_keep_dims(axes)` keep them at extent one.
They follow the same row-major fold on each group. Sum starts from positive
zero and rounds each addition separately. Maximum starts from negative
infinity, produces the canonical positive quiet NaN if any element is NaN,
and prefers positive zero when both signs of zero occur at the maximum.
Empty groups return the corresponding starting value.

`tensor.slice(origin, extent)` is available to storage implementing
`SliceStorage[T]`. Both arrays have the tensor's rank. The result has the same
rank and the requested extents. Each origin and extent must describe a range
inside the corresponding axis. A zero extent may start at the end of an axis.
An invalid range reports the storage's shape error before output allocation.
A rank-zero slice uses two empty arrays and copies the scalar. The result is
owned in the input's allocation domain and preserves element bits. A device
slice uses the same word-copy kernel as broadcasting and remains resident.
See [ADR 0343](adr/0343-tensor-slices-copy-a-checked-window.md).

`tensor.gather_rows(indices)` is available to rank-two tensors whose
storage implements `RowGatherStorage[T]`. Each `UInt32` in the host slice
must be smaller than the number of input rows. The result has one row per
index and retains the input column count. An empty index slice produces
zero rows. Even when the column count is zero, each index must name a valid
row. Bounds and shape errors report the storage's shape error before output
allocation. Repeated indices copy the same row repeatedly, preserving its bits.
The result is owned in the input allocation domain.
`gpu.submit_gather_rows(input, indices)` stages the checked host indices
and returns a pending resident result. The caller can release the host
slice after submission.
See [ADR 0344](adr/0344-row-gathers-stage-checked-host-indices.md).

`updates.scatter_add_rows(indices, rows)` takes rank-two Float32 updates.
Each source row requires one host `UInt32` destination index smaller than
`rows`. The owned result has shape `[rows, updates.dimensions()[1]]` in the
updates' allocation domain. Shape and index errors are checked before output
allocation. Every cell starts at positive zero, and duplicate indices add
each contribution in ascending source-row order with ordinary Float32 addition.
An empty source leaves every result cell at positive zero.
`Pending.then_scatter_add_rows` queues the same operation after its pending
updates. Its index metadata is copied before the call returns.
See [ADR 0345](adr/0345-row-scatter-retains-source-order.md).

`argmax(axis)` returns an owned UInt64 tensor of coordinates within the
selected axis. It accepts Float32, Float64, Int32, UInt32, Int64, UInt64,
and Bool on CPU, with false preceding true. Resident device support
covers Float32, Int32, and UInt32. The output removes the selected axis.
`argmax_keep_dims(axis)` keeps the axis at extent one. Each line chooses its
first NaN if present, otherwise its first greatest value. Signed zeros compare
equal. An out-of-range axis or a zero-width line with a required output
reports a shape error. An empty set of lines produces an empty result.
Storage rejects a plan for a different input length before allocating.
The result uses the input's allocation domain. Device execution compares Float32
encodings to preserve subnormal ordering and compares integers in numerical
order. It stores each index in two 32-bit words. It requires no shader Int64 capability. Device indexing supports at
most 4,294,967,295 input elements and 2,147,483,647 output coordinates,
subject to device allocation limits.
See [ADR 0346](adr/0346-argmax-returns-first-axis-coordinates.md) and
[ADR 0357](adr/0357-cpu-maximum-selection-keeps-float64-precision.md).

`tensor.sort_axis(axis, descending: false)` returns a stable sort of each
line along the selected axis, preserving shape and element bits. An invalid
axis reports the storage's shape error, and a valid empty tensor has an
empty result. Integers use numerical order and Boolean false precedes true.
Floats use the same total order as `Float32.total_less` or
`Float64.total_less`, including signed zeros and distinct NaN encodings.
A descending sort reverses the comparison and still preserves the order of
ties. CPU `sort_axis_by(axis, less)` accepts a strict weak comparison with
the same contract as `Vec.sort_by`. The result uses the input allocation
domain. Float32 device sorts leave the result resident.

`tensor.top_k(axis, count)` returns two tensors, the greatest values in
descending order and their original UInt64 coordinates along the selected
axis. Both have the input shape with its selected extent replaced by
`count`. The comparison is the same total order used by `sort_axis`.
Equal keys favor earlier source coordinates. An out-of-range axis or a
count greater than the axis extent reports a shape error. A zero count
or an empty set of lines returns empty tensors. Both results use the input
allocation domain, and Float32 device selection keeps both results resident.
The resident sort and selection paths admit up to 1,073,741,823 Float32
input elements, subject to device allocation limits.

`tensor.random_uniform(key, shape)` generates an owned Float32 tensor in
row-major order. `RandomKey.from_seed(seed)` selects a UInt64 seed and
stream zero. `key.with_stream(stream)` selects a UInt32 stream with the
same seed and sample offset. `key.with_offset(i)` selects an absolute
UInt64 sample offset, initially zero, preserving the seed and stream.
For `key.uniform_block(n)` the first sample lies in block
`(n + floor(i / 4)) mod 2^64` at lane `i mod 4`. The next three samples
continue in order, wrapping the 64-bit block counter after its final
lane. Row-major sampling starts at block index `n = 0`. Initializer offsets
count output samples after the distribution transform, preserving the
original normal pairs. No operation advances the caller's key.

Philox4x32-10 uses the low and high 32 bits of the seed as key
words zero and one. The counter holds the low and high 32 bits of the
block number, the stream, and zero, in that order. Each block contributes
its four words in order. Each output takes the upper 24 bits of one word
and scales them by 2⁻²⁴ to produce a value in
`[0, 1)`. Equal keys produce equal row-major prefixes regardless of shape.
`random_uniform_in(domain, key, shape)` stores the result in the requested
domain. CPU and resident device results have the same bits. A zero extent
gives no samples. Rank zero gives one. An unsupported extent reports the
domain's shape error.
Resident generation admits up to 4,294,967,295 values, subject to device
allocation limits.
See the [Random123 known-answer vectors](https://github.com/DEShawResearch/random123/blob/main/tests/kat_vectors).

`GradientTape[T, rank]` records CPU Float32 or Float64 tensor operations.
The tape owns snapshots of its inputs in the system allocator. Node numbers
are local to the tape, and a position outside it reports `UnknownNode`.
Backward skips nodes with no output elements, even if they were recorded with
an operation whose nonempty form needs an explicit derivative.
Prepend singleton dimensions to record a lower-rank input in the same tape.
`binary` requires equal shapes. `binary_broadcast` aligns compatible extents
and records the result directly from the original operands. Backward visits
output coordinates in row-major order and accumulates each contribution into
the matching input coordinate. `broadcast_to` records expansion as a separate
node and uses the same coordinate rule for backward contributions.
`reshape` changes the dimensions at the recording's rank while preserving the
element count and flat order. It shares the input's stored forward values
and keeps a separate adjoint range. `permute_axes` maps each output axis to a
distinct input axis, reorders the forward values, and sends each backward
contribution to its original input coordinate.
`concat(left, right, axis)` uses the eager concatenation shape and block
order. Backward routes each seed coordinate to the operand that supplied it.
If both operands are the same node, their contributions add in output
row-major order. Empty blocks contribute no gradient values.
`pad(input, low, high, fill)` uses the eager padding shape and copies the
input and constant fill bits. Backward routes the seeds from the original
input window to their source coordinates. Padding coordinates have no
input gradient, and the constant fill is outside the tape.
`max_pool(input, window, strides)` saves the eager winner for each window.
Backward adds each seed to that input coordinate in row-major output order.
A nonfinite selected value reports `UnsupportedDerivative`, even if its seed
is zero. An empty result has no input contributions.
`mean_pool(input, window, strides)` uses the eager complete-window geometry.
Backward divides each output seed by the tap count in the element type and
adds it to each input coordinate in that window. Overlapping contributions
add in row-major output order.
`convolve(input, kernel, strides)` uses the eager convolution's reversed
window taps. Backward visits outputs in row-major order and then kernel taps
in row-major order. For each tap it adds the seed times the kernel value to
the input gradient and the seed times the input value to the kernel gradient,
in that order. If both operands are the same node, both contributions go to
its adjoint. Empty pooling and convolution outputs contribute no gradients.
`sum` returns a one-element tensor. `sum_axes_keep_dims` sums over
distinct axes, retains each selected dimension at extent one, and uses
the same row-major accumulation order as the eager reduction.
Each input coordinate receives the seed of its output group during
backward evaluation. Duplicate and out-of-range axes report `Shape`.
`sum_axis_keep_dims` is the one-axis form. An empty group sums to zero.
`mean_axes_keep_dims` uses the same groups and divides each row-major sum
by the group width. Backward divides each seed by that width before adding
it to the matching input gradients. An empty group yields NaN and has no
input gradients.
`max_axes_keep_dims` returns each group's maximum with the selected extents
at one. NaN propagates canonically, mixed signed zeros produce positive
zero, and an empty group yields negative infinity. Backward sends the
group's seed to its first greatest input in row-major order. Signed zeros
tie for gradient routing. Empty groups contribute no gradient. Backward
reports `UnsupportedDerivative` when a visited maximum node has a nonempty
group whose maximum is NaN or infinite, including when its seed is zero.
`cumulative_sum(input, axis, exclusive: false)` records a prefix sum
from zero along each independent line, keeping the input shape. An
exclusive prefix omits its current input. Backward adds each line's seeds
in descending coordinate order, including the current seed for an
inclusive prefix and excluding it for an exclusive prefix. Empty scans
and exclusive scans of singleton lines have no input contributions.
`cumulative_sum` reports `Shape` for an axis outside the recording rank.
Rank-two `matmul` records the ordinary matrix product.
`batched_matmul` takes two nodes of rank at least two with equal leading
extents and matching contraction extents. It multiplies and differentiates
each pair of matrices independently, in leading-coordinate order. A zero
contraction extent contributes zero to each output and has no input gradients.
`gather_axis(input, axis, ids)` records the CPU gather and saves the indices
needed by backward. The reverse pass adds each seed to its input coordinate
in row-major output order. Repeated indices each contribute, and unselected
coordinates retain zero adjoints. Empty results have no input contributions.
`scatter_add_axis(input, axis, ids, extent)` records the additive scatter
and saves its indices. Backward sends each update the adjoint of its
destination. Updates with the same destination each receive that adjoint.
With no updates, the result is constant and backward does not visit the input.
`gather_rows(input, ids)` and `scatter_add_rows(input, ids, rows)` are the
rank-two forms of `gather_axis(input, 0, ids)` and
`scatter_add_axis(input, 0, ids, rows)`. Both validate the `UInt32` row
indices even when rows have zero width. Repeated rows contribute in
selection order for gather gradients and in source order for scatter sums.
`exp` applies the scalar exponential to each element in its original shape.
Backward multiplies the incoming gradient by the recorded exponential at
each coordinate, using the tape's floating-point type.
`ln` applies the scalar natural logarithm in the original shape. The
Float32 tape widens the input to Float64 for the logarithm and rounds
the result to Float32. For a finite positive input, backward divides the
incoming gradient by that input in the tape's floating-point type. An
active logarithm with a nonpositive or nonfinite input reports
`UnsupportedDerivative`, including for a zero seed.
`sqrt` applies the scalar square root in the original shape. The Float32 tape
widens to Float64 for the operation and rounds the result to Float32. For a
finite positive input, backward divides the incoming gradient by twice the
recorded root in the tape's floating-point type. An active square root with
a nonpositive or nonfinite input reports `UnsupportedDerivative`, including
for a zero seed. An empty tensor has no derivative inputs to check.
`softmax` normalizes one axis without changing the shape. It subtracts each
line's maximum before exponentiation and uses a compensated sum of the
weights in axis order.
Backward multiplies each probability by its incoming gradient minus the
probability-weighted sum of incoming gradients on that line. Backward uses
the same compensation for that weighted sum when its arithmetic stays
finite. A nonfinite intermediate uses the ordinary scalar addition and
clears the correction. Empty lines produce no values or gradients.
`log_softmax` preserves the shape and subtracts the logarithm of the centered
weight sum from each centered logit. The Float32 normalization uses
`Float32.ln()` for this sum on both the eager tape and resident replay.
A finite centered logit can therefore
produce a finite log probability even when its exponential rounds to zero.
Backward subtracts the exponentiated log probability times the sum of the
incoming line gradients from each incoming gradient. It uses the same axis
order, compensation and nonfinite sum handling as `softmax`.

`cross_entropy(input, axis, targets)` records a categorical loss from logits.
It expects one in-range `UInt32` target for each line, in the row-major order
of the result. The result keeps the class axis at extent one. Each line adds
the logarithm of the centered exponential sum to the maximum minus the
target logit. This keeps a large common logit from absorbing the correction.
The tape owns the selected targets. Backward scales each class's probability
minus its target indicator by the incoming line gradient. Negative infinite
logits contribute zero probability when a finite maximum exists. Other
nonfinite normalizations propagate NaNs as in `softmax`. A missing class
dimension for a live line, wrong target count, invalid axis, or out-of-range
target reports `Shape`. An empty set of lines produces an empty result.

`backward(output)` starts with gradient one for a one-element output.
`backward_seeded(output, seed)` accepts a seed tensor of the output shape.
`backward_many(seeds)` accepts a nonempty slice of `GradientSeed[T, rank]`.
Each record names a local output, its exact shape and a row-major slice of
one derivative per element. An empty list, mismatched shape or wrong
element count reports `Shape`. An invalid output reports `UnknownNode`.
The tape validates records in caller order before the backward pass. It
copies the first seed for each output and adds subsequent seeds for that
output in caller order before propagating derivatives in reverse node order.
Each pass has fresh adjoints. `detach(node)` records a new leaf sharing the
immutable forward snapshot. The new leaf receives its own adjoints and
passes none of them back to the source node.
Backward evaluation visits active nodes in reverse recording order and
accumulates contributions at shared parents. For a division `x / y` with
incoming gradient `g`, it adds `g / y` to the left gradient and subtracts
`(g / y) * (x / y)` from the right gradient, using the rounded forward
quotient. For finite `g`, `x` and `y` with `y` nonzero, a zero `g` or `x`
makes the right contribution zero even when one division overflows.
Otherwise, if the right contribution is zero or non-finite, the tape tries
`(g * (x / y)) / y` when the incoming gradient, denominator and rounded
quotient are finite and nonzero. If the quotient rounded to zero or
infinity from finite nonzero operands and `g` is finite and nonzero, the
tape instead tries `((g / y) * x) / y`. It uses an alternative only when it
is finite and nonzero. `map_with_derivative` calls its body once per input
element in row-major order. The body returns the forward value and the
derivative with respect to that element. The tape saves both and multiplies
each incoming gradient by the corresponding derivative during backward.
An ordinary callable recorded with `map` supplies a forward value. Backward
reports `UnsupportedDerivative` if it reaches that node. Unreached nodes have zero gradients, and
`Gradients.value` returns an independently owned tensor.

On CPU Float32 and Float64 tensors, `real.fft(imaginary, axis)` and
`real.ifft(imaginary, axis)` transform the equal-shaped real and imaginary
components of each line along the selected axis. Both results retain the
input shape and use the real input's allocator. The forward transform uses
`exp(-2π i j k / n)` with no normalization. The inverse uses the opposite
sign and divides by `n`. Both work in Float64 internally and round to the
input dtype when storing results. The implementation uses radix two for
powers of two and Bluestein's algorithm for other lengths. Empty lines
produce empty results, and singleton lines preserve their bits. A shape
mismatch, invalid axis, or unrepresentable workspace reports `CpuError.Shape`.
Extreme finite lines are scaled by a power of two before the first rotation.
The scale is removed together with any inverse normalization, independently
for each line. This limits intermediate overflow and underflow. It cannot
prevent rounding or cancellation, preserve every tiny component alongside
a much larger one, or represent results outside the output dtype's range.
The `fft_axes(imaginary, axes)` and `ifft_axes(imaginary, axes)` forms
transform distinct axes in the supplied order. They round to the input
dtype after each axis, as a sequence of the one-axis forms does. Duplicate
or out-of-range axes and unrepresentable workspace are refused before
allocation. The two owned component buffers are reused between axes.
An empty axis list returns owned copies in the real input's domain.

`real.rfft(axis)` takes real CPU samples and returns real and imaginary
spectra with frequencies from zero through `floor(n / 2)` along the selected
axis. An empty axis yields an empty spectrum. The imaginary component is
positive zero at frequency zero and, for even lengths, at the Nyquist
frequency. The omitted frequencies are the conjugates of the stored ones.
`real.irfft(imaginary, axis, n)` takes that compact representation and
returns a real tensor with extent `n`. It checks both spectrum shapes and
the expected stored extent before allocating. It ignores the imaginary
component at frequency zero and, for even lengths, at the Nyquist frequency.
A singleton preserves the real component's bits. Both operations use the real
input's allocator and the same arithmetic and normalization as the complex
transforms.
See the [rocFFT Bluestein design](https://rocm.docs.amd.com/projects/rocFFT/en/docs-6.4.3/design/bluestein.html).

For CPU tensors, `tensor.gather_axis(axis, ids)` replaces the selected
axis extent with the length of a `mem.Slice[UInt32]`. Each index selects
the corresponding input coordinate for every line along that axis.
Selection preserves order, duplicates, and element bits. An invalid axis,
out-of-range index, or unrepresentable output extent reports `Shape`
before allocation, including index validation when other axes make the
result empty. The owned output uses the source allocator and carries no
dependency on the index slice.
See [ADR 0358](adr/0358-axis-gather-copies-checked-index-selections.md).

CPU `tensor.scatter_add_axis(axis, ids, extent)` requires one UInt32 index
per input coordinate on the selected axis, with each index below `extent`.
It replaces the selected output extent and starts with zeros. It passes each
input element to its destination in row-major input order using the element
type's CPU addition. Integer addition is checked, and Boolean addition is
disjunction. Repeated destinations accumulate; unselected coordinates keep
their initial zeros. Invalid geometry and unrepresentable output extents
report `Shape` before allocation. The output uses the source allocator and
carries no dependency on the index slice.
See [ADR 0359](adr/0359-axis-scatter-adds-updates-in-input-order.md).

`tensor.concat(right, axis)` joins two tensors of the same rank, element type,
and storage type. Axes other than the selected axis must agree. The selected
extent is the checked sum of both inputs. Each output block holds the left
block followed by the right block. Elements retain their exact bits, and the
owned result uses the left allocation domain. Resident operands must use the
same device, and the result stays resident there. A resident result fits
at most 4,294,967,295 32-bit words, subject to device allocation limits.
Invalid axes, incompatible dimensions, and overflowing shape or byte extents
are refused before allocating output storage. A zero extent may produce an
empty result.
See [ADR 0347](adr/0347-concat-preserves-blocks-and-placement.md).

`tensor.pad(low, high, value)` adds lower and upper extents to each source
axis. The source starts at the `low` coordinate and its values retain their
bits. Every other cell has the exact fill value. Shape and byte extent errors
are reported before result allocation. The result uses the source allocation
domain and retains any dependencies of the fill. Padding can expand an empty
tensor into a tensor of fill values. A zero output extent makes the result
empty. Rank zero has no edges, so padding copies its scalar. A resident result
fits at most 4,294,967,295 32-bit words, subject to device allocation limits.
See [ADR 0348](adr/0348-padding-copies-a-checked-interior.md).

`tensor.max_pool(window, strides)` returns the maximum of each complete
window. It admits CPU Float32 and Float64 and resident Float32. Both arrays
match the tensor rank and require positive entries. Each axis of extent `n`
produces `1 + (n - w) / s` entries when its window `w` fits, and zero
otherwise. The division by stride `s`
rounds down. The first NaN in row-major window order wins. With numeric
values, the first greatest value wins and signed zeros tie. The selected
element retains its bits. Results use the source allocation domain and
remain resident for device inputs. Rank-zero pooling copies the scalar.
See [ADR 0349](adr/0349-pooling-reduces-complete-windows.md) and
[ADR 0357](adr/0357-cpu-maximum-selection-keeps-float64-precision.md).

`tensor.mean_pool(window, strides)` uses the same complete windows. It admits
Float32 and Float64 on CPU and Float32 on device. It adds each window's
elements in row-major order starting at positive zero, converts the tap count
to the element type, and divides the sum by that count. The element type's
ordinary floating-point rules apply at each step. Empty outputs contain no
means, and a rank-zero input is a window of one element.
See [ADR 0350](adr/0350-mean-pooling-folds-in-window-order.md) and
[ADR 0356](adr/0356-cpu-mean-pooling-uses-the-element-type.md).

`tensor.convolve(kernel, strides)` contracts complete windows whose sizes
are the kernel's dimensions. The kernel must have the same rank, element
type, and storage type. For each output, kernel taps are accumulated in
row-major order from zero, paired with input samples reversed on every window
axis. Floating-point products and sums round separately. CPU integer
convolution uses checked multiplication and addition. Boolean CPU
convolution uses conjunction for products and disjunction for sums. The
result uses the input allocation domain. Device Float32 convolution requires
both inputs on one device and queues a strict matrix product after resident
window packing.
The temporary window matrix must fit the device's checked storage limits.
See [ADR 0351](adr/0351-convolution-contracts-reversed-windows.md).

CPU Float32 and Float64 matrices offer `lu()` with partial row pivoting.
At each step the first remaining row with greatest pivot magnitude wins.
The factorization exposes `lower()`, `upper()`, and `row_permutation()`,
with `P A = L U` up to floating-point rounding. Entry `i` of the permutation
gives the original index of row `i` of `P A`. For an `m × n` input and
`r = min(m, n)`,
the unit-lower factor has shape `m × r` and the upper factor has shape
`r × n`. The packed view stores lower multipliers below the diagonal and
the upper factor on and above it. The diagonal of the lower factor is one.

`a.solve(b)` factors a square matrix and solves `A X = B`. Every
column of `B` is a right-hand side. Call `factor.solve(b)` to reuse an
existing factorization or `factor.solve_vector(b)` for a rank-one right-hand
side. Pass `transposed: true` to either factor method to solve against the
transpose of the original matrix. It substitutes first against the
transposed upper factor and then against the transposed unit-lower factor,
applying the inverse row permutation to return the original coordinates.
The solution has the shape of the right-hand side and uses the
coefficient matrix's allocation domain. A zero pivot reports its zero-based
step as `LinearError.Singular`. Non-finite inputs and non-finite intermediate
results have distinct errors. Empty shapes preserve their checked dimensions.
Even a matrix with zero columns needs a representable row permutation.

`a.cholesky()` requires a finite, square, symmetric CPU Float32 or Float64
matrix and returns a lower triangular factor `L` with `A = L Lᵀ` up to
rounding. Before allocating, it reports `Shape` for a nonsquare input,
`NonFiniteInput` for a nonfinite entry, or `NotSymmetric` if any pair of
reflected entries compare unequal. A nonpositive rounded pivot reports
`NotPositiveDefinite` with its zero-based index. Nonfinite intermediate
results report `NonFiniteResult`. `a.factor_cholesky()` retains the same factor for
repeated solves. `factor.solve(b)` solves each column and
`factor.solve_vector(b)` solves a single rank-one right-hand side.
Both operations perform forward substitution against `L` and backward
substitution against its transpose. Each visits contributing terms in
ascending index order and rounds in the factor's element type. The result
retains the right-hand shape and uses the factor's allocator. Right-hand
shape mismatches and nonfinite inputs are refused before allocation.
Nonfinite substitution results report `NonFiniteResult`. Empty right-hand
sides retain their checked dimensions.

CPU Float32 and Float64 matrices also support economy Householder QR.
`a.qr()` returns `q` and `r` in the input's allocation domain. For an
`m × n` input and `k = min(m, n)`, the shapes are `m × k` and `k × n`
respectively. Within rounding error, the columns of `q` are orthonormal
and `q r` reconstructs the input. Entries below the diagonal of `r` are
positive zero. Reflectors use scaled column norms and choose the opposite
sign to the leading component, treating zero as nonnegative. An exactly
zero trailing column uses an identity reflector. Rank deficiency may leave
small rounded diagonal entries. The operation does not estimate rank.
Nonfinite inputs are refused before allocation, and nonfinite factor
results report `NonFiniteResult`. Empty inputs retain their checked shapes.

`tensor.from_slice(values, shape)` and `tensor.matrix(rows)` copy to system CPU
storage. Their `_in` forms take an allocation domain as the first argument.
`tensor.AllocationDomain` selects a Float32 storage type through `Store`.
A host allocator `A` selects `Cpu[A]` and `CpuError`, and `gpu.Device`
selects independently owned `gpu.Storage` and `GpuError`. The returned tensor
carries the domain's dependencies. A device buffer retains its native device
and can allocate subsequent results after the public device owner is released.
`gpu.ArenaHandle` selects affine `gpu.ArenaStorage`, whose handle contains a
borrow of its arena. `gpu.Arena.open(device, byte_limit)` owns an independent
linear arena; `arena.handle()` borrows it. Each reservation, including an empty
one, retains the handle. Numerical outputs use the left input's allocation
domain and retain their inputs' conservative carried dependencies. Ordinary
[O-Borrow] and [O-Cross] rules refuse resetting, moving or releasing an arena
while an observation is later used, and refuse sharing observations of its
unshareable allocation state across tasks. `arena.reset()` takes `inout` access,
parks until native use has completed and detached, and rewinds its retained
blocks. A completed native submission retains no arena metadata.

The byte limit counts actual committed device-memory allocation sizes, including
driver rounding and padding. Opening commits no blocks; reset retains the
high-water allocation for reuse, while release frees it. Each empty reservation
still consumes four descriptor bytes. Refusal to fit is `GpuError.Allocation`.
An upload failure after reservation can consume that range until reset. Host
metadata and independent system allocations are outside the cap
([ADR 0322](adr/0322-device-allocation-domains-retain-arena-observations.md)).

The constructor checks the shape before asking the domain to copy the source,
then adopts the returned storage through the same checked `Tensor.from_storage`
as other tensor operations. `device.upload(values, shape)` and
`device.matrix(rows)` call the corresponding device-domain constructors.
Slice construction checks that the entire shape's element count equals the
slice length and that its byte extent is representable. Any zero dimension
makes the count zero, including `[UInt64.max, 2, 0]`; rank zero has one element.
The nested-array constructors infer both dimensions. `tensor.matrix`
and `tensor.matrix_in` take Float32 arrays. `Device.matrix` and
`ArenaHandle.matrix` infer the admitted element type from the nested array.
Transfers preserve every source element's bits, and each completed copy
is independent of the source data. CPU tensor `values()` borrows its
resident host data. GPU storage is accessed on the host through the
explicit download operations described below.

`tensor.from_slice_typed` and `tensor.from_slice_typed_in` infer the CPU
element type from the slice. Both check dimensions, element count, and
byte extent before allocation. CPU `map_to` uses its function's result
type for the new tensor. `to_float32` and `to_float64` apply the ordinary
scalar conversions. Each conversion retains the input shape and uses its
allocator, with the original tensor available after success or refusal.

CPU `cast_exact` converts elements in row-major order to the requested
supported element type. `zip_promoted` requires equal input shapes and
applies the same conversions to both operands before invoking the callback
for each pair. Both report the first inexact conversion by its flat index
and release any partial output. Float32 and Float64 convert to Int32, UInt32,
Int64, and UInt64 only for finite, integral values in the destination range.
Both floating-point zeros produce integer zero. These four integer types
convert to one another when the destination can hold the value.
Conversion from an integer to Float32 or
Float64 succeeds when that floating-point type represents the integer exactly.
Float32 to Float64 uses the ordinary scalar widening rule, including NaN
canonicalization. Float64 to Float32 succeeds when widening the converted
value produces the original Float64 bits. This preserves the sign of zero
and accepts a Float64 NaN only when its bits are already canonical.

`zip_promoted_broadcast_to(right, shape, body)` applies the same rules to
each pair in the requested broadcast shape. Both operands must satisfy the
trailing-axis rules for `broadcast_to`. The operation checks shapes and
output byte extent, allocates the result in the left domain, then visits
the requested coordinates in row-major order, promoting the left operand
before the right for each pair. `Inexact` identifies that pair's flat index
in the output shape. Empty results evaluate neither conversions nor the
callback.

`gpu.cast(input)` converts resident elements in their original shape and
allocates its result in the input's device or arena. The expected result
type can select the destination element type. It supports Float32 to Float64
and Float64 to Float32, Int32, UInt32, Int64 and UInt64 to either floating-point
type, Int32 and UInt32 to Int64, and UInt32 to UInt64. The ordinary scalar
conversion supplies rounding and special-value behavior. Other pairs are
rejected during type checking.
Submission on a device that lacks a required arithmetic profile reports
`.Unavailable`.

CPU `zip_to(right, body)` requires equal shapes. Its operands and result
can have different supported CPU element types. The result uses the left
tensor's allocator. Boolean matrix products use conjunction as the
element product, disjunction as the sum, and false for an empty sum.

`map`, `zip_with`, and `reduce` use the input element type for callable
arguments and results. `map` applies a unary body and produces a fresh tensor of the
same shape. `tensor.uniform(body, value)` supplies a runtime Float32
argument to a binary function for each map element. `zip_with` applies a
binary body to corresponding elements of two identically shaped tensors.
It performs no broadcasting. `reduce` takes an initial element and a
binary body, then produces a fresh rank-zero tensor. `matmul` takes
rank-two `[M, K]` and `[K, N]` tensors and produces a fresh `[M, N]`
tensor. These operations leave their inputs intact. CPU callables may use
host facilities. The default Float32 map and binary bodies accept captured
closures. The additional scalar function implementations and the function
parameters of `map_to` and `zip_to` require a noncapturing function.

Completed tensor operations return `Result[Output, S.Error]`, with Output the
operation's tensor type. GPU waiting uses the calling task's existing park:
a native thread waits, and a fiber releases its carrier until completion.
Callers introduce concurrency through ordinary tasks and their execution context;
there is no separate numerical execution policy parameter, public completion
session or automatic delivery task. No operation implicitly transfers data or
falls back to CPU execution. Fence waiting releases a fiber's carrier;
device discovery, allocation, pipeline preparation, submission and host copies
are synchronous native work and are not promised to release that carrier.

For GPU storage, `GpuError.Shape` reports incompatible dimensions or a host-side
shape/byte-size overflow. `Unavailable` reports unavailable device capability,
`Allocation` reports allocation failure, and `Runtime(Int64)` preserves other
negative native error codes. `UnsupportedFunction` means no admitted device
image exists for the chosen root. A submitted command whose fence wait reports
an indeterminate failure is a fatal runtime condition: only confirmed completion
or device loss authorizes destruction of pending resources. The runtime does not
turn unknown completion into an ordinary error and free those resources.
Sequential CPU storage reports its own
`CpuError.Shape` or `Allocation(mem.Oom)`. These errors do not alter ordinary
source acceptance for functions outside the GPU profile.

Public `MapBody` and `BinaryBody` traits define only their element type and CPU
computation, with trusted admission supplied through internal sealed adapters.
The internal admission methods require an opaque witness with no public
constructor. Named-function and uniform adapters select their own computation;
user-defined bodies receive no device image. A valid token for an unrelated
function cannot be substituted through the public callable interface.
`mem.GpuKernel` also prevents constructing a native descriptor from an address.

Storage implements Release, without thereby becoming linear. Every tensor
operation validates its returned storage through the same constructor as
`from_storage`; a wrong element count settles the returned storage and reports
the storage's shape error. `Matrix[T, S]`, `Vector[T, S]` and `Scalar[T, S]` are
aliases for ranks two, one and zero, preserving the underlying type and ownership.

Device allocations keep their device alive, and pending submissions
retain every buffer they use. Releasing a caller's device or input owner cannot
invalidate submitted work. Resources referenced by pending commands are destroyed
only after completion or device loss permits it.

A compiler/runtime built with `-Dgpu=false` retains the same public device API,
but opening a device reports unavailable capability. It compiles CPU code and
CPU tensors without Vulkan headers, a loader or SPIR-V tools, and does not
prepare device images. The default build keeps GPU support enabled.

Device bodies are ordinary source functions. `Device.upload` and
`ArenaHandle.upload` infer the device element type from a host slice.
Homogeneous numerical operations admit supported bodies for their storage element.
A Float64 submission requires the corresponding qualified device capability.
`gpu.map(value, body)` applies a unary callable to each device element.
The result preserves the input shape and allocation domain and has the
callable's result element type.
`gpu.zip_with(left, right, body)` takes two tensors of the same shape on
one device. The callable's parameters match the two input element types.
The completed tensor inhabits the left input's allocation domain.
`gpu.outer_map(columns, rows, body)` takes two rank-one tensors with admitted
element types on the same device. Its result has dimensions `[rows.length, columns.length]`
in row-major order. The element at row `y` and column `x` is
`body(columns[x], rows[y])`. The result inhabits the columns' allocation
domain. Both operations infer their element type from the callable result.
An empty axis produces an empty result with the corresponding shape. The
axis lengths and their product must fit UInt32, and the device's storage
and launch limits apply.

`gpu.prepare_zip` and `gpu.prepare_outer` select the callable and retain
observations of the inputs. Preparation may report a shape or admission
error. It allocates no output and submits no work. `complete()` consumes
the pipeline, dispatches the prepared callable and returns a completed
tensor or a device error. A named function or captureless lambda can compose
ordinary functions inside the device invocation. Admission checks its entire
reachable call graph. Each invocation stores only the final result in the
output tensor.

`gpu.elementwise(body)` selects an admitted callable without borrowing a
tensor or device. Its `prepare_zip` and `prepare_outer` methods can bind the
callable independently to successive or concurrent sets of inputs. Each
binding retains only its own observations and follows the same preparation
and completion rules.
`run_zip(left, right)` completes an equal-shape pair directly.
`then_zip_compiled(right, operation)` applies the same admitted callable
to a pending result or appends it to a deferred plan. The operands follow
the shape, device, placement, and observation rules of `then_zip`.

`gpu.matmul_map(left, right, body)` checks the ordinary matrix shape rules
for two Float32 or two Float64 inputs on the same device. A unary callable
receives each completed dot product, including its separate rounding and
canonical NaN representation. Only the mapped values are written to the
result tensor. Its element type is the callable result, and its storage
uses the left input's allocation domain. Eager matrix multiplication and
map each retain their own completion boundary.

`gpu.reduce_map(value, initial, map, combine)` returns a scalar in the
input's allocation domain. Each element passed to the ordered device
reduction is the result of applying `map` to the corresponding input.
The combine order and empty input result follow ordinary device reduction.
The seed has the mapper's result type and is passed directly to the reduction.
Both ordinary callables must form a pair the compiler can establish at a
reached direct call through `gpu.reduce_map`, `gpu.compile_map_reduce`, or
`then_reduce_map`. Eager `gpu.reduce_map` and `gpu.compile_map_reduce`
report `.UnsupportedFunction` when the pair has no admitted image.
Deferred `then_reduce_map` may run the map and reduction separately when
both component kernels are available. `then_reduce_compiled` uses the
admitted combined kernel.

`tensor.compile_pointwise[I, T](body)` retains a typed CPU callable.
Running it maps each input element to one output in row-major order,
preserving the input shape and using its CPU allocator.
`tensor.compile_pointwise_chain[I, M, T](first, second)` applies both
callables to each element in that traversal. The first callable's result
of type `M` passes directly to the second. Both calls complete before
the next element. The evaluation and allocation behavior match `map_to`
with one callable that composes the two functions. The plan can be
reused across shapes and ranks.
`tensor.elementwise[L, R, T](body)` retains a binary CPU callable.
The plan's `run_zip(left, right)` accepts equally shaped inputs, combines
corresponding elements in row-major order, and allocates the result in
the left input's domain. It can be reused across shapes and ranks.
`tensor.compile_map_reduce[I, T](map, combine)` retains two CPU callables.
`run(input, seed)` uses the same 64 strided lanes and descending tree
as `reduce`. It visits lanes in order and maps each element when that lane
consumes it, interleaving the mapper and combiner calls before combining lane
results. The seed is combined once with the tree result. For an empty input
the seed is returned directly. The scalar result is allocated in the input's
domain after the fold.
`tensor.compile_zip_map[L, R, M, T](zip, map)` requires identical input
shapes. It visits pairs in row-major order, passing each intermediate `M`
from `zip` directly to `map` before visiting the next pair. Only the final
`T` tensor is allocated, in the left input's domain. An empty shape invokes
neither callable.

`tensor.compile_matmul_map[I, T](body)` retains a CPU epilogue for a
matrix product. The plan checks the input extents and the byte extent
of both the logical product and the output, then allocates the output
in the left input's domain. It contracts each cell in the original
type `I`, using the same order as `matmul`. The epilogue receives
the rounded cell before the next contraction begins, in row-major
order. An empty result invokes no epilogue. A zero-width contraction
passes the zero of `I` to the epilogue for each output cell.
`run_batched(left, right)` accepts equal-rank inputs of rank at least two,
with matching leading dimensions and contraction extents. It computes each
pair of matrices in leading-coordinate order and applies the same epilogue
rules. A wholly empty product needs no batch index, even when its leading
dimensions cannot be multiplied in `UInt64`.
`gpu.compile_pointwise[I, T](body)` selects an admitted scalar kernel.
`gpu.compile_pointwise_chain[I, M, T](first, second)` selects two
statically established callables with the same intermediate type `M`.
It passes the first result's scalar bits to the second callable within the
device invocation. The executable allocates the output in the input's
allocation domain and creates no intermediate tensor. A nonempty run
uses one dispatch. Unsupported functions or pairs report
`.UnsupportedFunction` during compilation. A compiled device pointwise
operation can also be submitted through the pending and deferred map APIs.

`gpu.compile_zip_map[L, R, M, T](zip, map)` selects a reusable binary
plan from two statically established callables. The first combines one
element from each input. Its `M` result passes directly to the second
callable within the invocation. There is no intermediate tensor. The
plan uses the same shape, placement, and deferred binding rules as
`gpu.elementwise`. Either callable being unsupported makes compilation
report `.UnsupportedFunction`.

`gpu.compile_map_reduce[I, T](map, combine)` and
`gpu.compile_matmul_map[I, T](body)` select kernels without binding a
tensor, seed, shape or device. Compilation reports unsupported callables
before submitting work. Calling `run(input, seed)` or `run(left, right)`
uses the same ordered arithmetic, shape checks, output allocation and
completion rules as the corresponding eager operation. Eager matrix
products validate geometry before selecting the epilogue. A compiled
matrix product validates geometry when its operands are supplied.
`then_reduce_compiled(initial, compiled)` uses a compiled map and reduction
as one stage of a pending chain or deferred plan. It applies the same seed,
input order, and allocation domain rules as `then_reduce_map`.
`then_matmul_compiled(right, compiled)` likewise appends a matrix product
with its compiled epilogue. It checks the matrix extents at that step and
retains the right operand's observation just as `then_matmul_map` does.

`gpu.ready(input)` creates an independent, already completed pending
chain from a published resident tensor. It shares the immutable storage
and preserves the shape, element type and allocation domain. The caller
keeps the input. Creating the chain can fail to allocate host bookkeeping
but requires no device allocation, transfer, dispatch or queue credit.
An arena-backed result continues to borrow the arena. The first operation
on the chain follows the ordinary admission and settlement rules.

`gpu.submit_map(input, body)` queues a map and returns a pending result with
the input shape and the callable's result element type.
`map(body)`, `then_zip(right, body)`, `then_matmul_map(right, body)` and
`then_reduce_map(initial, map, combine)` consume a pending result and queue
a dependent operation. Each infers the next pending element type from
the callable's result and sizes its output in the original allocation domain.
The binary operations check shape and device compatibility and carry the
right input's arena observation until the chain settles. A mapped reduction
produces a rank-zero pending tensor and preserves the ordinary reduction's
combine order and empty input result. A matrix product takes a rank-two
pending tensor and applies the callable to each completed dot product.
Each operation retains its own queue-acceptance boundary.
For Float32, `pending.then_map_uniform_pair(body, first, second)` applies
`body(value, first, second)` to each element in the original shape and
allocation domain. Both scalars are Float32 snapshots at submission.
`saved.map_uniform_pair(body, first, second)` consumes the saved input
and leaves the original producer's advancement rights intact. Both forms
consume their input on failure and report `UnsupportedFunction` when the
ternary callable has no admitted device image.
`left.zip(right, body)` consumes two pending tensors of
matching shape and queues a binary map on their results.
`left.then_broadcast_zip_pending(right, body)` consumes both chains
and broadcasts the left input to the right shape at the same rank.
`left.then_broadcast_zip_retained(saved, body)` instead consumes a saved
right dependency, leaving its producer free to advance. Both forms call
`body(left_value, right_value)` in that order and use the left allocation
domain. Incompatible dimensions give `Shape`. A trailing run of repeated
values can be read directly without allocating an expanded tensor.
`left.zip_compiled(right, plan)` uses the same join with an
admitted binary plan, including a fused zip and map. Both inputs have to
settle if the join rejects their shapes. A successful join carries both
dependencies until settlement and places the result in the left allocation
domain.
`left.matmul_map(right, body)` consumes two pending matrices of
compatible dimensions and applies the callable to each completed dot
product. `left.batched_matmul(right)` consumes two pending
tensors according to the ordinary batched matrix shape and contraction
rules. Each join requires the inputs to use the same device.
`left.batched_matmul_right_transposed(right)` accepts Float32
pending tensors with the same leading dimensions and equal final dimensions.
It contracts those final dimensions, producing the left penultimate and
right penultimate dimensions. The right operand is read in its original
row-major storage. Each output preserves the same increasing-axis sequence
of separately rounded products and sums as an explicit right transpose
followed by the ordinary product. The result belongs to the left allocation
domain; both dependencies remain live through settlement.
`left.matmul_compiled(right, plan)` uses the same operation
with an epilogue admitted by `gpu.compile_matmul_map`.
The successor retains both dependencies through settlement and uses the
left allocation domain. If its own dispatch succeeds, a failure in either
input still prevents publication.
A saved input from `retain_output()` can start a separate pending chain
with `reduce_axes_keep_dims(axes, initial, body)`. The operation consumes
one saved reference and uses the same shape, seed, order and allocation
domain as `then_reduce_axes_keep_dims`. It leaves the producer's right to
advance intact. The reduction retains the input dependencies and propagates
producer failure even when the output is empty.

A pending Float32 matrix can advance through `then_sum_axis_blocked(axis,
block)`; its saved input can independently start `sum_axis_blocked(axis,
block)`. Both use the grouped sum algorithm above and retain dependencies
through settlement. Their intermediate block sums remain resident.
The same independent submission rule applies to a saved input's
`map` and `permute_axes` and a saved Float32 matrix's `scatter_add_rows`. All three
produce new storage and follow the corresponding pending operation's
shape and ordering rules. The indices need only live through submission.
Calling `wait()` on the saved input consumes that reference and publishes
the producer's immutable device tensor without copying its contents.
It waits for the producer alone. Other pending consumers can still be
using that buffer, so the host must settle them before reading it back.
`wait()` consumes the pending chain and returns its completed tensor or
failure. The completed tensor carries the allocation domain of the
original input, so an independent right arena can reset after the wait.
Releasing a pending chain settles its queued operations and releases its
result.

`gpu.prepare_pipeline(input)` creates a deferred plan with an input
observation and no operations. `gpu.prepare_map(input, body)` starts with
one map. `prepare_pipeline_in` and `prepare_map_in` take the host allocator
for the description. `plan.map(body)` and
`plan.then_reduce_map(initial, map, combine)` consume the old description
and append an operation. `plan.then_zip(right, body)` appends a binary map
over matching shapes. `plan.then_matmul_map(right, body)` appends a matrix
product and applies the callable to each rounded dot product. Both retain
an observation of the right tensor through submission.
`plan.then_outer_map(rows, body)` takes a rank-one column result, observes
the resident row vector through submission, and produces a rank-two result
with one row per element of the row vector and one column per element of
the column result. The body takes the column element first. Maps retain the
current shape. A mapped reduction produces a scalar, and a later map reads
that single result. Preparation can report a shape, allocation or admission
failure and submits no device work. Each stage can start a plan. A plan with
no operations can be released or extended and has no `submit` operation.
`gpu.zip_deferred(left, right, body)` consumes two nonempty descriptions
of matching shapes and makes a deferred binary map of their results.
`gpu.zip_deferred_compiled(left, right, plan)` uses the same shape,
allocation and submission rules with a reusable admitted elementwise plan.
`gpu.matmul_deferred(left, right, body)` takes two nonempty descriptions
of matrices with compatible dimensions and applies the callable to each
rounded dot product. `gpu.matmul_deferred_compiled(left, right, plan)` uses
the same join with an admitted epilogue.
`gpu.outer_deferred(columns, rows, body)` joins two nonempty vector
descriptions into a rank-two Cartesian map. The body takes the column
element first. Each join keeps its operands deferred. The
resulting description can take further stages or become either branch of
another deferred join.
At submission, the left description is queued before the right. The consumer
reads both pending results on the device and uses the left allocation domain.
`plan.submit()` consumes a nonempty description and returns a pending final tensor
in the original input's allocation domain. It may queue several recordings
for one plan. Each recording pins the right operands it uses through
settlement. Earlier accepted recordings settle if a later recording fails.
An admitted fused or materialized reduction uses the same mapper result bits,
ordered combine and empty input result. A classified tiled matrix stage
produces the same rounded dot products and callable results as the ordered
matrix stage. Releasing a plan before submission releases its description
and its observation.

`gpu.download` copies a resident tensor's elements to an independently owned
host vector of their original type. `gpu.download_into` replaces an exclusively
lent typed vector with the same snapshot and reuses sufficient capacity.
`gpu.download_bytes` and `gpu.download_bytes_into` expose the device's
representations as UInt8 elements in native byte order, including four
bytes per Bool. Each `_into`
operation updates the destination contents and length only on success.
The current profile admits
Float32 arithmetic and comparisons, Boolean operations, local loads and stores, conditionals, loops,
early returns and statically named calls whose complete reachable call graph
is admitted. Float32 and UInt32 bit reinterpretations preserve every bit.
Internal helpers can pass, return and compare Int32 and UInt32 values.
Device Int32 comparisons use signed order. Admission permits Int32 addition,
subtraction, multiplication, negation, division and remainder only when all
possible operands satisfy the ordinary checked operation. Division and remainder
require a nonzero divisor and exclude the minimum Int32 divided by minus one.
Conversions between Int32 and device-representable unsigned integers require
a range proof that every operand fits the destination. Conversion from Int32
to Float32 rounds to nearest with ties to even, and conversion from Int32 to
Float64 is exact on a device that supports strict Float64. A literal used in an
explicit checked integer conversion may use a single word when the literal
fits both the destination and its device representation. On a device with
Int64 shader support, typed callables may use Int64 and UInt64 scalar
intermediates in checked integer arithmetic and integer-to-integer conversions
when each operation is proved in its declared type. Each address still
requires an independent device index proof. Typed device maps, zips and
reductions requiring Int64 may independently select qualified Float32
profiles under the same arithmetic contract
([ADR 0368](adr/0368-device-int64-and-float32-capabilities-are-independent.md)).
Internal helpers may accept fixed Float32, Int32 or UInt32 arrays and fixed Float32
matrices by read or sink and return them by value. Internal helpers may also
accept and return homogeneous records, including tuples, with nonempty fields
of a single admitted numeric scalar type and no padding. Each argument is an
independent copy. Results use caller-owned storage. Parameters that require
a stable address remain outside admission
([ADR 0316](adr/0316-device-aggregate-calls-use-independent-caller-storage.md)).
Device callables admit UInt32 AND, OR and XOR over the full word range.
The result retains all 32 bits, including when composed with Float32 bit conversions.
Local fixed Float32, Int32 and UInt32 arrays admit loads, stores and copies when
device admission proves word alignment, matching element storage and
containment within the originating allocation. A UInt32 index converted to
UInt64 retains its exact value in a single device word. Later arithmetic and
index checks still require independent range proofs. A nonempty fixed UInt32
array constant can be indexed from read-only device storage under the same
proof. Reading an array or subarray by value makes an independent copy.
Numeric conversion from Float32 to UInt32 or UInt64 is admitted when an exact
count proof bounds every possible value of the operand. The proof can follow
the result through statically named calls and joins the range at every
reachable return.
Compiler-generated counted index loops retain independently checked
MIR witnesses; their UInt64 values use a narrower device representation only
where exact ranges prove it preserves the value. Unproved indexes, narrowing
overflow and unresolved copy overlap refuse admission
([ADR 0315](adr/0315-generated-index-loops-carry-checked-bounds-witnesses.md)).
The profile excludes recursion, heap allocation, host I/O, `inout`, indirect calls in the
body and captured closures. Root function values may be selected dynamically
from ordinary named functions: the ahead-of-time table maps their CPU addresses
to admitted images. Unsupported selection is a library error, with no CPU
fallback and no additional source diagnostic rule.
The table contains only images produced from this compilation's verified MIR.
A function supplied by a separately compiled external object has no registered
image and is unsupported; there is no cross-object device-image registry.

Sequential CPU storage calls map and zip bodies in increasing flattened
row-major index order. Reduction visits lanes 0 through 63, each lane's strided
positions in ascending order, then widths 32, 16, 8, 4, 2 and 1 with left lanes
in ascending order, and combines the initial value once at the end. Matrix
multiplication visits output rows, then columns, then the shared dimension in
ascending order. These are callback invocation orders, including observable
CPU effects; GPU admission excludes those host effects. A future parallel CPU
storage implementation requires its own explicit effect/ordering contract.

Float32 arithmetic and comparisons have the same meaning on the device as in
§4: each arithmetic operation rounds once to binary32, nearest with ties to
even, preserves subnormals and produces a canonical computed NaN. Loads,
stores and copies preserve bits, and negation flips only the sign bit. Signed
zeros compare equal; NaNs are unordered and unequal, so `!=` is true when either
operand is NaN. Device execution permits neither fused multiply-add replacing
two operations nor reassociation that changes their results.

Reduction has a defined order even when its function is not associative. There
are 64 logical lanes. Lane `i` folds positions `i`, `i + 64`, `i + 128`, and so
on, starting at its first existing element and combining the accumulator on the
left with the next input on the right. A lane with no input is absent. Stages
of width 32, 16, 8, 4, 2 and 1 combine each lane below that width with the lane
at its index plus the width, again left then right. Two present lanes call the
body; a single present lane passes through unchanged; two absent lanes remain
absent. For nonempty input the result is `body(initial, tree_result)`. Empty
input returns the initial bits unchanged. No identity or associativity property
is assumed, and a sequential fold can produce a different result.

Strict matrix multiplication visits `k = 0` through `K - 1` in ascending order for
each output. Strict floating-point products start with positive zero and round each
product before the separately rounded addition. Accelerated Float32 tensor products
have the explicitly bounded evaluation contract documented in ADR 0364; generic
folds, ordinary arithmetic and fixed-order numerical APIs retain their contracts. Integer products use checked
multiplication and addition. A zero K produces positive zero for floating-point
elements, zero for integers and false for Booleans. A zero M or N produces
an empty tensor. The current
runtime uses Vulkan. Hardware validation on the Apple/MoltenVK path does not
establish CUDA or NVIDIA execution support.

## §7 Diagnostics

A diagnostic names the violated rule. For example, `error[T-Mismatch]` refers to
the rule in §4 of this document.

A diagnostic includes a second location whenever one is relevant. A type mismatch
identifies both the expression and the annotation, return type or operand
requiring the type. An impossible conversion identifies where its value was
written. Some diagnostics have no second location: a literal too large for any
representation has only its own location.

Failures outside the language, such as an unreadable file or a missing toolchain,
have no rule name because they violate no language rule.
