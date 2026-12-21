# 443. Inline argument metadata shares the typed command schema

Status: Accepted — 2026-12-21.

Extends [0414](0414-typed-command-fields-share-one-parser.md),
[0423](0423-derived-argument-records-share-typed-command-schema.md),
[0430](0430-structural-reflection-exposes-documentation-text.md) and
[0434](0434-named-relationships-keep-structural-field-identities.md).
Extended by [0447](0447-deferred-cli-decoding-proves-registered-type-identity.md).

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
and typed value. The same schema supplies decoding, help, error statuses
and completion.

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

The process invocation path can defer initial value parsing for a leaf
command whose typed value-bearing fields all use inline or built-in derived
descriptor decoding. A specialized `ArgumentDecode` dispatch reuses the
existing public `ArgumentField` registration and eager decode contracts.
Only generated descriptor registration marks its known typed slots for
deferred decoding. The ordinary handwritten generic operation remains eager.

The decoder checks the registered field's type witness, cardinality,
constraint kind and place in declaration order before parsing. It validates
each parsed value against its registered choice or range before committing
the field. Repeated fields settle each parsed value into the owned collection
in supply order. An optional positional pair commits both fields after
both values settle. Errors leave fields uncommitted and release provisional
values. Finalization refuses a record with any uncommitted typed declaration,
even if a handwritten decoder reports the expected field count. The compiler
lowers the private storage identity from the settled type, so types with
identical storage remain distinct. Opaque `mem.TypeIdentity` values are
process-local and never hold an address or an erased value.

A strict process parse records failure depth. Diagnostic replay uses that
receipt to reconstruct structural help and suggestions without reexecuting
custom value parsers. A deferred leaf decode failure uses its matched command
directly. The public Command parser, completion, non-terminating ArgumentSchema
parse, nested commands and schemas with unmarked typed fields retain eager
checks. A failed relationship also retains eager checks, preserving typed
error precedence. A wider one-pass decoder must preserve their checked value
and diagnostic contracts. Plain defaulted fields hold their typed values;
callers
that need explicit-supply state can use a DefaultOption descriptor.
