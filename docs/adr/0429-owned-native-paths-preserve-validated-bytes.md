# 429. Owned native paths preserve validated bytes

Status: Accepted — 2026-12-20.

## Context

`fs.Path` lends the original operating-system path bytes. A caller can use
that representation without allocating and without assuming UTF-8. Some
consumers need to retain a path after the storage from which it was read has
been released, for example when retaining a configuration record constructed
from borrowed command-line arguments. The existing command parser and derived
records described in [0414](0414-typed-command-fields-share-one-parser.md),
[0423](0423-derived-argument-records-share-typed-command-schema.md), and
[0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md) also
need to distinguish text input from native bytes.

## Decision

`OwnedPath[A]` is an opaque owner of the same validated bytes, constructed by
`Path.to_owned_in(allocator)` or `Path.to_owned()` with the system allocator.
These operations copy the path without conversion or a second validation.
Allocation failure remains `mem.Oom` and settles incomplete storage. `view()`
lends the validated byte representation as a `Path` for the existing file and
filesystem APIs. Display and Debug delegate to Path, preserving its escaping
of undecodable bytes. The type does not expose mutation of the validated bytes.
A view may not survive release of its owner.

The command cursor's internal token records its index, exact borrowed byte
slice and optional validated text. Process arguments use the same path as a
slice of byte slices supplied to `ArgCursor.from_byte_slices`; ordinary text
cursors retain their text behavior. `Command.bytes_option` and
`bytes_positional` declare single-valued typed byte fields, with a distinct
`Field[mem.Slice[UInt8]]`. These fields participate in the existing spelling,
identity, requirement and relationship checks. The parser accepts native
values only where their declarations admit them. Attached long and short
option values use the exact suffix of the original token, and `--` ends switch
recognition for paths beginning with a dash.

`Matches.optional_bytes` and `bytes_value` read the original byte slice
through its declaring handle. Omission remains distinct from an empty value;
text accessors retain their existing text-only contract. The command's
matched native fields hold borrowed bytes separately from its text records.
An optional byte validator reports the first invalid byte offset with the
field name through the same schema validation, before a derived record is
published. Completion uses native tokens for completed words and permits
file fallback for an undecodable prefix only in a native field.

The leaf module `std.cli.path` imports the core command schema and
`std.fs`. Its required and optional option and positional descriptors use
`Path.from_bytes` for validation, report a NUL byte's offset, and copy the
path into an OwnedPath before decoding returns. This lets a declarative
argument record outlive a cursor or the input byte slice. The core parser
has no dependency on the filesystem module and can be used for native byte
values other than paths.

## Alternatives

An owned string cannot preserve a non-UTF-8 file name. An independent byte
vector would preserve it, but each use would need to validate the bytes again
and the type would not establish the no-NUL invariant. Borrowing the original
path remains appropriate when its existing storage already outlives the caller.
Filesystem walk entries and errors already own the storage associated with
their metadata and expose a borrowed Path, so callers of those APIs need no
additional allocation.

A second parser for native values would duplicate option, subcommand,
relationship and completion behavior. Coercing the bytes into text would
lose names and change the parser's diagnostics. The shared token preserves
both representations and keeps the existing typed schema and checks.
Native fields do not replace the dynamic repeated text declarations; the new
native declarations are single-valued.

## Verification

The standard-library ownership test copies a path containing undecodable
bytes, releases its original storage, checks the exact bytes and refuses an
allocation in a zero-capacity arena. A conformance case rejects use of a path
view after its owner is released. Build10 also passed the native schema
conformance case and the process transcript for undecodable arguments through
separated and attached long options, attached short options, positionals
and completion prefixes. Actual filesystem opening of an ordinary path is
checked on each platform; the transcript also requires opening an undecodable
file name on Linux, since APFS refuses to create such names. Additional
standard-library cases cover command identity, relationships, empty values,
owned decoding and synthetic NUL diagnostics.

The corrected lending-array layout in Build11 held the full CLI unit suite
at 86 passing tests, including these seven new native-byte and path tests.
The seven file-based application migrations passed their 27 unit tests, their
five existing transcripts, and their example outcomes. For the inventory
example, the paired optimized Build10 measurement kept the JSON function
bodies unchanged while adding the command parser, schema registration,
help and completion. Its original-source module held 39,311 MLIR lines
and compiled to 244,520 bytes with the checked runtime at O2; the migrated
module held 111,346 lines and compiled to 378,072 bytes. The final Build13
field documentation increased the recorded module to 113,364 lines and its
optimized binary to 378,168 bytes. The new size gate covers the complete
application, while the original measurement remains evidence for reducing
shared CLI code size without losing those capabilities.
All six field descriptions were observed in the final compiled help output,
and the inventory size gate passed again after recording the measured count.
