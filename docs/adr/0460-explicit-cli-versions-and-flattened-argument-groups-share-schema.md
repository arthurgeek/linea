# Explicit CLI versions and flattened argument groups share the schema

Extends [0414](0414-typed-command-fields-share-one-parser.md) and
[0443](0443-inline-argument-metadata-shares-the-typed-command-schema.md).

## Decision

An optional, nonempty, single-line version string belongs to each Command.
A derived Arguments record can declare that string with the record's
`@cli.version("…")` annotation or its equivalent named record metadata.
The compiler checks that metadata with the other literal schema identities.
A dynamic Command accepts the optional version in its existing constructors
and checks it during schema validation.

The parser recognizes the exact unclaimed `--version` and `-V` spellings
of the active command before the argument terminator. These are absent
unless the command supplies a version. A locally or globally declared switch
takes the corresponding spelling, consistently with built-in help. A
version request suppresses required-field and typed-value validation, as
help does, while the parser still rejects invalid argument structure.
A child supplies its own version independently of its parent. Where several
explicit requests reach nested scopes, the deepest requested version wins.
Help keeps precedence if both actions are requested.

The matched command retains the requested borrowed version. Pure derived
parsing returns owned newline-terminated `ArgumentResult.Version` text
without decoding application options. Process parsing prints the explicit
version followed by a newline and returns status zero, or status one if
writing fails. The existing Invocation and cli.run contract ensures that
an application does not execute for a version action. Help and completion
discover the same available spellings from the schema. No version is
invented from the program name or another process-global source.

## Alternatives

An unconditional version flag would consume existing argument spellings
and expose fabricated version strings. Version as a user-defined Boolean
flag would require each application to duplicate requirement settlement,
completion and exit handling. Version encoded as Help would blur the pure
parser's distinct actions. Instead the same schema and parser represent
the optional version, and the owned pure result distinguishes the action.

## Flattened argument groups

An argument record may include another argument record using `@cli.flatten`.
The enclosing command registers the leaf fields in one scope and decodes the
nested record from that same typed match. The group carries no independent
command name, description, version or argument spelling. Its own root metadata
still applies when used independently. Defaults and relationships belong to
leaf fields. The compiler rejects duplicate literal switch and positional spellings,
leaf identities, multiple subcommand groups and incompatible positional
ordering across provable derived groups, identifying both origins. The
common command schema also validates registration, including handwritten
and dynamically described arguments whose metadata cannot be proven statically. The wrapper field is required and has no default.

Only the outer construction settles deferred validation. A nested command in
a flattened record keeps the common parser's eager structural checks and
defers proven typed value validation to construction. Its group is reached
in ordinary enclosing field order: the group's own direct command is
decoded before that group's other fields. Earlier enclosing fields may
therefore refuse before a selected child's typed fields. Direct subcommands
of an enclosing record retain their existing child-first policy when every
ancestor typed field has a decoding proof. A flattened group may mix generated
fields and unproven handwritten descriptors. Only the latter are eagerly
validated on successful parsing; the proven fields use their single deferred
parse, even when only the selected child has proven fields. An eager refusal
validates any earlier skipped fields to retain diagnostic precedence, and a
refused relationship validates its typed operands before construction. A
handwritten decoder can parse again if it declares no matching typed decoding
proof; its eager validation can precede the deferred generated fields.
Handwritten argument records must implement the group registration and decoding
contract to participate in flattening. The existing direct schema interface
remains available for independently parsed records.

## Configuration projection

A caller combining configuration sources may use `cli.parse_with` to project
a successfully decoded argument record while observing the supplied option
identities, including switches, via `ArgumentPresence.supplied`. The view
is valid during projection and cannot escape the callback. Help, version and
completion retain their process-control behavior and never call the
projection. The returned record owns its values; no second argument parse
or runtime type erasure is introduced. The reusable schema's `parse_projected`
operation provides the same behavior for a supplied cursor.
