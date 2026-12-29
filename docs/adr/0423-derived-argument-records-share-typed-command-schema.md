# 423. Derived argument records share the typed command schema

Status: Accepted — 2026-12-20

Extends [0414](0414-typed-command-fields-share-one-parser.md) and
[0419](0419-type-only-product-components-expand-without-a-subject.md).

Extended by [0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md) and
[0431](0431-typed-repeated-fields-preserve-command-schema.md).

Extended by [0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Context

A command with an arguments record has two related operations: constructing a
schema before parsing, and constructing the record after parsing. Handwritten
calls repeat field names and can disagree about types and defaults. The parser
already knows how to validate typed fields, handle help and generate completion
candidates. Building a second parser for derived records would discard that
work.

## Decision

A struct can derive `cli.Arguments` from its field types implementing
`cli.ArgumentField`. Type-only product traversal registers each field with
its declaration name and a generated long spelling. Construction recipes
decode those same names and types from one parsed command. The library
provides required, optional and defaulted options, flags, required or
optional positionals, and owned text options and positionals. A type-level
`ArgumentInfo` provider supplies a record with documentation, optional short
and long switch spellings, and global scope. The defaults describe an ordinary
local field with its generated long spelling. The schema checks spellings and
cardinality through the existing command builder. A defaulted typed option
registers its default with the existing checked display/parse round trip
and answers both its value and whether the argument was supplied. A defaulted
text option preserves the same supplied-state distinction. Text descriptors
own the UTF-8 argument through a fallible copy during record construction,
preserving allocation
refusal separately from malformed input.

An opaque `ArgumentSchema[T]` holds the command built for `T`. Its
nonterminating `parse` answers an owned record or an owned help string;
`parse_process` uses the same command's reporting, completion and help
entry points, answering an exit status when the application should stop.
A generated schema reserves the completion protocol spellings at construction
so a custom field cannot silently disable automatic completion.
`read_arguments[T]` wraps that process-boundary use. The schema does not
expose mutable command state. Ordinary callers receive completed records.
The low-level match wrapper is typed to the record and can be used by
handwritten `Arguments` implementations; its constructor remains sealed.
Registration counts field descriptors, and each successful decode advances
that count. Construction finalization checks the declaring command identity
and complete descriptor count before any owned fields move into the record.
The schema also checks handwritten implementations and settles a returned
record if they fail this contract.

## Consequences

Every typed value uses the same parser and the same validation and default
semantics as an imperative typed command. A required field or malformed
refinement is refused by parsing before record construction. Errors and help
settle completed fields, matches and the command under ordinary ownership
rules. The compiler checks descriptor trait evidence at the deriving field
type. This introduces no parser, compiler syntax or reflection representation.

The initial abstraction supports product records with descriptor field types.
General metadata attributes, enum choices, declarative subcommands, aliases
beyond the parser's current schema and declarative field groups need further
work. Existing imperative typed declarations remain available for those uses.
The schema currently uses the system allocator; the existing imperative
allocator-polymorphic command API remains available.

## Alternatives considered

A second derive-specific parser could construct fields directly from process
arguments, but it would duplicate argument cardinality, help and completion
semantics. Type-specific compiler sugar would make command-line parsing a
language feature and introduce a separate schema representation. The existing
type-only reflection traversal and construction recipe already express the
library implementation. Typed descriptor fields make the current capability
usable without introducing field attributes whose semantics the language
does not yet admit.
