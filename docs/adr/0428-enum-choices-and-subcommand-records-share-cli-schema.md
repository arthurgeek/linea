# 428. Enum choices and subcommand records share the command schema

Status: Accepted — 2026-12-20

Extends [0422](0422-checked-newtype-construction-supports-derived-parsing.md),
[0414](0414-typed-command-fields-share-one-parser.md),
[0421](0421-cli-completions-reuse-command-parsing.md),
[0423](0423-derived-argument-records-share-typed-command-schema.md) and
[0425](0425-type-only-sum-cases-expand-without-a-subject.md).

Extended by [0429](0429-owned-native-paths-preserve-validated-bytes.md) and
[0430](0430-structural-reflection-exposes-documentation-text.md) and
[0431](0431-typed-repeated-fields-preserve-command-schema.md).

## Context

Typed argument records can describe simple fields, while enumerated choices,
relationships between fields and subcommand payloads need the same schema
before parsing takes place. A model or command application must preserve the
distinction between explicitly supplied values and defaults, accept its
existing aliases, and expose help and completion from the registered schema.

## Decision

A payload-free enum may derive `text.Parse` to read its canonical ASCII
lowercase variant names case insensitively, and `text.Choice` to enumerate
canonical name/value pairs by declaration ordinal. Identical lowercase
spellings that name different variants are refused by parsing. The choice
trait is independently useful and can be implemented for payload types or
other domains with custom parsers.

A command registers finite, nonempty canonical choices against an admitted
typed field. It checks that each spelling parses to its offered value,
the names are unique, and a declared default belongs to the offered values.
The complete list and its validation function are published together after
all allocations and checks succeed. Parsing accepts a value only when its
parsed representation equals an offered value, so existing aliases mapping
to that representation remain valid. Help and completion use the same
stored names, including inherited global options. Attached-value completion
identifies the literal attachment separately from raw value candidates;
the shell adapters restore or remove it according to their replacement
boundary without evaluating candidate data.

An enum deriving `cli.Commands` maps each declaration case to a child
command. A case has either no components or one record deriving
`cli.Arguments`. Component types are substituted by the ordinary static
case traversal. A derived command rejects the reserved help name and
multi-payload cases during expansion at the case declaration. Schema
construction checks duplicate canonical names, empty groups and dynamically
registered commands.
`Subcommands` requires a child selection; `OptionalSubcommands` permits
omission. The generated help child uses the existing parser's help path.
Child commands have the same checked identity and registered descriptor
count as their parent record. Their decoder borrows the actual parsed
child matches, checks the count before publishing owned fields, and retains
the original parse and allocation failure semantics.

Argument detail providers can declare one exclusive and one all-or-nothing
relationship by canonical field name. Registration resolves these names
after all fields are declared, checks the names against one command, and
uses its existing typed constraint representation. An optional positional
pair registers two related typed positionals and publishes one
`Option[(T, U)]`. Its inputs and any owned result are settled on every
failure path.

## Consequences

The existing command parser remains the sole parser. Typed and derived
commands share validation, help, positional cardinality, short clusters,
global scope and shell completion protocols. Choice and group validation
runs before the application callback. Derived help and usage document
positional descriptions and available built-in help and completion options.

Applications can migrate incrementally from handwritten command construction
to derived records, including custom argument metadata and parsing traits.
Names and relationships are checked at schema construction. The provider
types and static field descriptors remain explicit ordinary Linea types;
no new field-annotation syntax or runtime reflection is required.

## Alternatives considered

A separate parser for derived record fields would duplicate token grammar,
diagnostics, context and completion rules. Materializing enum cases with
dummy payload values would violate ownership and require construction before
schema validation. Reusing the typed command schema and static case
expansion preserves both semantic and ownership boundaries.
