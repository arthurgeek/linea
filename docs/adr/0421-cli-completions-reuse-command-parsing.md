# 421. Shell completion reuses command parsing

Status: Accepted — 2026-12-20.

Extended by [0428](0428-enum-choices-and-subcommand-records-share-cli-schema.md).

## Context

A command's long and short spellings, subcommands, positional counts and
repeatable options already live in its `std.cli.Command`. Shell completion
should follow the same interpretation of a partial command line as normal
parsing. A shell-side copy of the argument parser would drift whenever the
language's CLI grows another option form. Unknown-option diagnostics must also
consider the command the parser actually reached, including inherited global
switches and locally shadowed spellings.

## Decision

`Command.complete` reads completed arguments through the existing parser in a
lenient completion mode, omitting the final required-field and together
constraints so an incomplete command can acquire its remaining arguments.
Supplied typed values and exclusive relationships are still checked.
It offers prefix-matching spellings from the active command, its global
ancestors and its child commands. A nonrepeatable option already supplied
through either spelling is not offered. Fields excluded by an already supplied
field, including fields supplied earlier in an incomplete short cluster, are
not offered. A previous `--` ends switch and
subcommand completion. A pending option value and an available positional
slot identify a free argument. An invalid completed argument supplies no
candidates. Schema definitions do not currently describe value choices or
filesystem path types, so the shell adapters may offer ordinary file completion
for a free argument. Future typed schema declarations can refine this decision.

`completion_script` emits Fish, Bash and Zsh adapters for the executable
named by the command or explicitly supplied by the caller. An application
opts in with `completion_action` before its ordinary parse. The generation
request is `--generate-completions shell [executable]` and the dynamic query
is `--complete prefix [completed arguments...]`. Only the query consumes
these internal argument positions. It emits a NUL-separated mode and literal
candidate records, passed as data by the shells rather than evaluated as shell
source. An attached option value includes its literal option attachment, so
the adapter completes the value and restores the attachment without mistaking
it for a path. A pending duplicate nonrepeatable option offers no value. Both names are reserved only when a command opts in and leaves them
unclaimed in its schema. The ordinary parser and report exit statuses keep
their existing contracts. Schema strings used in shell registration are quoted
for that shell. Each executable's adapter and helper functions have their
own namespace, formed by hex-encoding the exact executable-name bytes.
Loading a completion for a different executable cannot overwrite those
functions; regenerating the same executable's script replaces its own
registration. Leading-dash executable names require an explicit path;
Zsh registrations containing `=` are refused because `compdef` interprets
them as command-to-service mappings. Fish uses non-evaluating tokenized reads of the literal command line, keeping
embedded newlines in a single word; a candidate containing a control separator
is not printed through its line-oriented completion API. Bash decodes ordinary
quotes and escapes from the shell-provided words, reconstructing adjacent
word-break fragments when the raw line matches them. Zsh removes shell quoting
with its own parameter flags and uses its current prefix. These adapters do
not evaluate arbitrary shell expansions or command substitutions. Bash
returns no candidates for expansion syntax or an ambiguous raw word boundary.
Bash can use bash-completion's optional standard helper for word breaks.
Bash registers file-style insertion quoting for candidates; older Bash
versions may consequently decorate a name that also denotes a directory.

A report may suggest a unique active long option one UTF-8 byte edit or
adjacent transposition from an unknown long spelling. It disregards an
attached `=value`, does not offer an out-of-scope switch, and offers no hint
for ambiguous matches. The structured parse error is unchanged. Reporting
reuses its existing lenient parse used to choose contextual help.

## Alternatives considered

Generating separate parser logic into each shell script would duplicate
subcommand and switch precedence, required-field rules and option value
handling. Evaluating shell snippets returned by an executable creates a code
execution channel from ordinary schema data. Adding implicit built-in actions
to every command would reserve previously usable option names and change
application control flow. A small explicit adapter keeps the current command
schema and parser authoritative and serves future typed declarations.
