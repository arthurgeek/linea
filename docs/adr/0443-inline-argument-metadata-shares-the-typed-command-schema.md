# 443. Inline argument metadata shares the typed command schema

The shorthand annotation and empty-member selector clauses are superseded by [0462](0462-site-annotations-name-a-member.md).

The named text and path classifiers and local field rules are revised by
[0463](0463-component-requirements-and-type-heads.md).

Relationship validation is revised by [0464](0464-reflected-product-field-names.md).

Status: Accepted — 2026-12-21.

Extends [0414](0414-typed-command-fields-share-one-parser.md),
[0423](0423-derived-argument-records-share-typed-command-schema.md),
[0430](0430-structural-reflection-exposes-documentation-text.md) and
[0434](0434-named-relationships-keep-structural-field-identities.md).
Extended by [0447](0447-deferred-cli-decoding-proves-registered-type-identity.md)
and [0450](0450-reflected-construction-can-prioritize-annotated-fields.md), and
[0455](0455-canonical-text-preserves-typed-value-spellings.md).

The default and flag validation clauses are partially superseded by [0467](0467-reflected-literal-requirements.md).

## Context

Field descriptor types express typing and ownership at the command boundary.
A metadata provider describes their names, defaults and relationships.
Ordinary applications repeat declaration structure to express common
arguments, although both the decoder and schema derive from that structure.

## Decision

Site metadata has its own source ranges and expression arguments. A product
field may write an explicit type followed by a default expression. Structural
templates can read field and product metadata, field defaults and
documentation. During expansion, presence, counts and structural shape are
decided from source and resolved type identity. Requested default and
annotation expressions are copied through the existing binding/import
rewrites and checked in the generated body. Field defaults are metadata for
a consuming derive. A struct initializer still supplies every field.

The canonical Arguments derive accepts inline CLI metadata together with
existing field descriptors. A scalar parsed value uses its Parse implementation. An owned String instead
uses the existing text argument path and copies text into system-owned
storage during decoding, preserving allocation refusal as CliError.Allocation.
Its declared default is a literal text value, which remains borrowed in the
schema and is copied only if selected. This is the same ownership and error
contract as DefaultTextOption. Option expresses optionality, and a two-name positional
group requires Option of a two-component tuple. Bool options are switches
with a false default. Payload-free enum and optional enum values can derive Choice. A named
default is typed, and fixed aliases retain its canonical field identity
and typed value. An inferred option spelling uses the field name in
lowercase with underscores replaced by hyphens. Ordinary optional fields
and fields with a declared default infer option syntax when no positional
or subcommand annotation is present. Explicit long names remain
available. An annotated native `fs.OwnedPath` field, including its optional
form, decodes the original argument bytes using the same deferred native
path validation as the advanced descriptors. A native path has no owning
schema default; an optional field may choose a default after parsing.

An enum choice may opt into `consistent_aliases: true`. Different declared
spellings may select the same value; repeated use of a single spelling and
conflicting values are refused. The typed explicit value is checked once.
The same schema supplies decoding, help, error statuses and completion.

The compiler checks literal spelling uniqueness, reserved names, annotation
shape and statically decidable range and default contradictions. Generated
calls to typed registration check values, including dynamic expressions and
refinements. Runtime validation remains authoritative for supplied input.
Ranges use the field's typed comparison. Floating-point bounds and values
must be finite. Bounds admit or refuse already registered defaults, aliases
and choices, and later alias/choice registration checks the existing bounds.

Named relationships resolve structural field identities after registration.
A directional requirement depends on explicitly supplied values. Defaults
do not satisfy it; a fixed alias does. Positional group relationships are
settled through the existing two-field Together constraint.

A fixed alias's checked rendering belongs to the schema until parsing
copies it into the resulting match's owned storage. It counts as an explicit
supply of the canonical option. Raw retrieval borrows Matches, so observing
that value cannot outlive its owner. Typed retrieval returns the parsed
value under the existing Parse contract.

Process invocation has two ordinary outcomes. Run owns the decoded argument
record; Exit holds the requested process status, including zero for help
and completion. The cli.run adapter invokes an application only for Run and
returns its typed Result unchanged. Existing read_arguments and
ArgumentSchema remain usable.

## Consequences

The high-level declaration expands to ordinary typed schema calls checked
by existing type and ownership passes. The implementation retains the
original parser, match identities, and completion protocol. Materializing
the consuming Arguments derive removes its site metadata so an equivalent
ordinary implementation is left.

Generated argument records defer value checking when every typed slot has a
matching decoder. This applies to process invocation and non-terminating
argument parsing. A specialized `ArgumentDecode` dispatch preserves the
ordinary handwritten `ArgumentField` registration and eager decode contracts.
The field decoder proves the registered type witness, cardinality, constraint
kind and its place in declaration order, then parses and validates the value
before committing the field. Repeated fields settle their owned values in
supply order. Paired inputs settle both parts before committing either.
Finalization refuses uncommitted fields regardless of descriptor count.
The private process-local `mem.TypeIdentity` witness holds neither an address
nor an erased value.

A bare `@cli.subcommand` field declares a command enum or an optional enum
using the existing Commands schema. Existing wrapper descriptors remain
available. The generated product construction prioritizes the annotated
child field, preserving every other field's declaration order. A selected
child settles its scoped schema before ancestor checks continue, retaining
first-error precedence for child values, ancestor requirements, typed values
and relationships. Every deferred ancestor slot has a proven decoder; native
byte descriptors run their registered validator before their owned decode.
Ordinary dynamic Command parsing and custom unmarked schemas remain eager.

Detailed non-terminating parsing retains a typed `ArgumentRefusal` with the
exact failure scope. Its reason borrows only the original schema and argument
source. A caller can map that reason while retaining the receipt and use
`report_detailed` to obtain structural help without reexecuting custom Parse
implementations. The bare CliError API remains available. A strict process
parse uses the same failure depth receipt; native byte input remains exact.
Plain defaulted fields hold their typed values; callers that need
explicit-supply state can use a DefaultOption descriptor.
