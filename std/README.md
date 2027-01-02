# Using Linea's standard library

Import an ordinary module, then qualify its API or bring selected names into scope:

```linea
import std.io
use io.println

fn main() -> Result[UInt8, io.IoError] {
    println("hello")?
    .Ok(0)
}
```

The prelude puts two groups of names in every module. `Option`, `Result`,
`Str`, `Range`, `Display`, `Debug`, `Location`, the comparison and indexing
traits and the iteration traits are there because the syntax requires them. The core
vocabulary is there because most programs write it: `Release`, `Equivalent`,
`Ordered`, `From`, `Into`, `TryFrom`, `TryInto`, `Default`, `Allocator`, `Vec`,
`String`, `Writer` and `Protocol`. Everything else, including functions such as
`mem.system()` and `io.println`, requires an import of its module. A module may
declare its own type or trait under a prelude name; its declaration shadows the
prelude's there. The [prelude tables](../docs/linea-semantics.md#37-modules) are
authoritative.

Task combinators and owners inherit the caller's execution context. Use
`task.run_on(execution, sink [] || compute())` to run one computation on a
chosen executor and join it before returning its result. Preparation errors
are returned separately from the computation's own result. Create a loop
once at the application boundary and reuse it across repeated operations.
You can also start a coordinator with `task.prepare(body, on: execution)`
or pass `on: execution` to HTTP serving. `task.Policy` limits concurrent jobs;
the loop's carrier count limits their OS threads. Idle carriers can steal
eligible runnable fibers, including continuations that have already started.
Ordinary collection and iterator operations remain sequential and preserve
their callback order and laziness; use `task.map` or `task.lazy_map` for
independent jobs.

Socket waits use kqueue on macOS and io_uring on supported Linux kernels, with
epoll as Linux's readiness fallback. Timers and sessions also release a carrier
while waiting. Execution is cooperative: uninterrupted computation, regular-file
operations and blocking foreign calls can occupy their carrier. Run blocking
work explicitly on `io.system()`. A thread-bound native resource must be
created, used and settled inside its system-thread owner; other fibers can
communicate through restricted clients without acquiring that resource's affinity.

Standard-library allocation, text, JSON, numeric and process-query operations
do not bind their calling fiber to an OS thread. Unknown foreign calls do bind
it before native execution, and entering `Simulation.run` preserves the
caller's thread context across the run. Neither ownership nor shareability
alone establishes a foreign operation's migration safety.

For scheduler diagnostics, `task.current_carrier()` answers `Option[task.Carrier]`:
an opaque, equality-comparable identity for the carrier currently executing a
real fiber. System tasks and simulated tasks answer `None`. Identities are local
to the process, distinguish carriers across loops, and do not identify tasks or
provide OS thread handles. Observing placement does not suspend or pin a fiber;
placement after a suspension may differ. Use resource-owning execution contexts,
rather than carrier observations, to establish native resource affinity.

| Module | Start here | Ownership/error convention |
| --- | --- | --- |
| [bench](bench/bench.lin) | iter, try_iter, Measurement, Automatic, Completion, Schedule, black_box, measure_once, summarize | Callbacks run on the calling task. Automatic sampling waits one second after the latest strictly lower minimum, with a thirty-second overall limit and 10,000-trial cap; `Automatic.new` validates Duration limits and a finite trial cap. Limit results are explicitly not stabilized. Reports distinguish retained measured iterations from total completed invocations. Explicit Schedule counts remain fixed. Fallible batches preserve the callback error; an owned result from a single call returns to the caller. |
| [io](io/io.lin) | Reader, ByteWriter, Close, BufferedReader, BufferedWriter, read_all, read_text, prompt; stdin/stdout/stderr; Io, system, current, inherited, Loop.open, Simulation, Network, World; [Pollable, Interest, Readiness, Source](io/core/poll.lin); [Signal, SignalShare, SignalError](io/core/signal.lin) | Allocating reads require a byte limit. `Close` consumes a resource whose disposal can fail and reports that failure; its `Release` closes too but drops the result. Borrowed lines protect reader storage; owned lines retain their allocator. Output tracks accepted bytes; finish or abort settles buffered output explicitly. `io.Simulation.open(seed:)` is linear and `close` ends it; `&sim.run(body)` runs `body` once against a virtual clock and network, lending it to the run so a named body keeps what it captures and serves another run, where a deadline passes without waiting and every choice the network makes comes from the seed. Tasks started inside a run inherit its simulated Io and run as fibers, with scheduling chosen from the seed. A simulated connection used outside a run and a real socket used inside one trap. `io.Loop.open(carriers: n)` opens a process-lifetime loop with an explicit positive carrier count. `io.current()` captures the calling task's Io; `io.inherited` selects the current Io when a task is prepared and is the constant default for `on:` arguments. A `Pollable` value can be registered in a `task.WaitSet`: its `readiness(interest)` answers `.Now` when it already knows the next operation will not wait, as a `BufferedReader` holding bytes does, or `.Wait(source)` with the descriptor the set watches, of which the set watches a duplicate of its own while the value is registered; a `Source[T]` borrows the value it came from, so a copy of it kept anywhere keeps that value from being closed or moved, and a value answering another's readiness answers `inner.readiness(interest).within(self)`; `net.Listener`, `net.Connection` and a `BufferedReader` over one implement it. `Signal` names the signals a wait set can wait for: `Terminate`, `Interrupt`, `Hangup`, `User1` and `User2`. A `SignalShare` is one linear share of a signal's disposition, held by a wait set's registration and handed to the message it delivers: while a share lives the signal is counted for the sets waiting for it instead of taking its saved action, and `settle()` on the last share restores that action; a host that installs a handler of its own for the signal while a share lives takes its deliveries from the shares, and the process ends with a report when a share is next taken or settled; `delivered()` says whether the share's signal arrived while its registration was held, whether `next` delivers the share or `take` or `close` hands it back. A signal the process was started ignoring answers `SignalError.Ignored`. Inside a simulation `World.deliver(signal)` wakes the sets waiting for it and sends no signal. |
| [text](text/string.lin) | from_utf8_lossy, String.from_bytes, view, join, join_in, from_parts, from_parts_in, append_joined, truncate; AsStr, clear; Str.to_owned, normalized_lf, normalized_lf_in, slice, find, split, split_once, lines, trim; [Parse](text/parse.lin), Choice, Str.parse; [hex_encoded, hex_decode, hex_decode_in, hex_digit, hex_digit_byte, hex_digit_value, HexError, LetterCase](text/hex.lin) | String owns validated UTF-8; String.new and String.new_in create an empty value without allocating. `String.join(parts, separator)` builds one String from a `mem.Slice` of parts with `separator` between each neighbouring pair, and `String.from_parts(parts)` with nothing between them; both add up every length first and allocate once, answer `Oom` on refusal with no partial text, and take parts of any type implementing `AsStr` (`Str` and every `String[A]`), so an array of literals or a `Vec[String]` is lent with `as_slice()`. `join_in` and `from_parts_in` take the allocator. `append_joined(parts, separator:)` appends a joined sequence to existing text, preserving the prefix on allocation refusal. `truncate(length)` keeps capacity and answers `None` when the byte offset is beyond the end or inside a UTF-8 scalar. `clear` empties a String and keeps its storage for what is written next. Str and slices carry their backing owners; byte indexes and slices respect UTF-8 boundaries. `normalized_lf()` copies text replacing CRLF and lone CR with LF; `normalized_lf_in(allocator)` selects its allocator. Every integer type, Float64 and Float32 implement Parse, Choice, and `text.parse_float32` rounds a decimal once to Float32; `s.parse[UInt32]()` names the type to read, as does a result annotation such as `let year: UInt32 = s.parse()?`, and a program's own type can implement Parse the same way. A nominal type derives `text.Parse` when its base implements Parse; it preserves the base's grammar and error offsets and checks a refinement, returning `OutOfRange` if it refuses a parsed value. `text.hex_encoded(bytes, case:)` borrows bytes and displays each as two hexadecimal digits, lowercase unless `case: .Upper`, allocating nothing, so `"{text.hex_encoded(digest)}"` writes a digest; `text.hex_decode(digits)` and `hex_decode_in(allocator, digits)` read digits of either case back into a `Vec[UInt8]`, refusing a byte that is not a digit with `HexError.NotADigit(offset)`, an odd count with `OddLength`, and a refused allocation with `Allocation`. `hex_digit(value, case:)` spells one digit below 16, `hex_digit_byte(value, case:)` answers its ASCII byte directly and `hex_digit_value(byte)` reads one, the alphabet and table the format spec `x` and every library escape use. |
| [fs](fs/file.lin) | Path (from_bytes, from_str, from_arg, to_owned, to_owned_in), OwnedPath, File, read_file, read_text, write_file, remove_file, save_atomic, save_atomic_parts; [create_dir, remove_dir, create_symlink](fs/dir.lin); [Walk, Entry, EntryKind, WalkError, WalkCause](fs/walk.lin) | Paths preserve POSIX bytes and reject NUL. `Path.to_owned()` and `to_owned_in(allocator)` copy validated bytes into an opaque `OwnedPath[A]`; its `view()` lends a `Path` to existing operations. Reads preserve partial bytes on failure; explicit close reports errors. Writes require CreateNew or Replace policy. `remove_file` removes a file's name and reports a missing file as `NotFound`. Atomic save keeps an existing mode, and gives a new file 0666 less the umask, unless given `permissions: .Exact(bits)`, and reports publication and cleanup separately. `create_dir` makes one directory (0777 less the umask) and refuses an existing name, `remove_dir` removes an empty one, and `create_symlink(target, link)` makes a link that need not resolve; each has an `_in` form for its scratch paths. `Walk.open(root, max_depth:, follow_symlinks:, max_open:)` and `Walk.open_in(allocator, root, ...)` open a lazy, linear walk of everything below `root`, an `Iterator` of `Result[Entry[A], WalkError[A]]` walked with `for found in &walk` and settled with `close()` (which reports a failed close) or `release()`. Each step reads one entry and one `stat` of it; a directory is reported before what it holds and entered at the next step, in the file system's order, and the root is not reported. An `Entry` owns its path from the walk's allocator and answers `path()`, `name()`, `depth()`, `kind()`, `is_dir()`, `is_file()`, `is_symlink()`, `size()`, `permissions()` and `modified()` (an `Option[time.Timestamp]`). Links are reported as `Symlink` and not followed unless `follow_symlinks: true`, which enters a link to a directory and reports one leading back into the walk as `WalkCause.Loop`; the walk follows the directories it entered, not their names, and a directory it must find by name again that was replaced or removed is `WalkCause.Changed`, never followed. An entry or directory that cannot be read is one `Err(WalkError)` naming its path and `cause()`, and the walk goes on. `max_depth` bounds the levels reported; `skip_children()` after a directory leaves it out. At most `max_open` (16; 0 and 1 are taken as 2) directories stay open between steps: entering one at that bound reads the shallowest open directory below the root into memory and closes it, so every directory is opened by its own name inside its open parent, and coming back up the walk opens `..` of the directory it leaves and keeps it as the parent's when its device, inode and birth time are the ones recorded. The walk opens no path of more than one name below the root and none is too long to open, and costs one open per directory however deep the tree, except that a parent it cannot regain that way (moved out, another birth time, a file system that keeps none, or `..` refused, as by a full descriptor table) is reopened by name from the deepest open directory, one open per level. A walk inside `io.Simulation.run` reads the real file system. |
| [json](json/README.md) | parse, read_file, Value, write, render; decode, decode_file, from_value, encode; Encode/Decode derives, Presence, Defaulted, ObjectPolicy, UnknownFields; Lines, DecodedLines, write_line, encode_line for JSON Lines | Owned documents and decoded values retain their allocator, not input bytes. Queries borrow text; mutation returns refused/replaced owners; typed errors own field/index paths, and parse and decode errors display as the problem and where it is. Decode input of a known shape, as the [settings example](../examples/json_settings.lin) does; walk a Value to edit a document, as the [inventory](../examples/json_inventory.lin) does. `Lines.open(reader)` reads JSON Lines lazily, one document or, through `decoded[T]()`, one value per line; each line is bounded by `max_input_bytes`, and a line that fails is an item naming its line while reading continues, as the [uptime report](../examples/uptime_report.lin) shows. For an enum, explicitly select `@json.string_enum` for payloadless cases or `@json.tagged` for arrays containing the case name followed by the payload in declaration order. Decoding checks the name, arity and each payload type. |
| [fmt](fmt/traits.lin) | Display, Debug, CanonicalText, structural derives; [Debug for arrays](fmt/array.lin); render_owned; [decimal_digits](fmt/decimal.lin); [Spec, Align, write_display, write_debug, write_integer, write_float, write_float32](fmt/spec.lin) | Render through a Writer; render_owned produces allocated text from a formattable value. `CanonicalText.write_canonical` writes a data spelling, falling back to Display for ordinary types. Nominal types may derive CanonicalText to write their base spelling recursively; typed CLI defaults, aliases and ranges check that parsing this text recovers the same value. `decimal_digits(n)` counts the unsigned decimal digits of a UInt64 without allocating; zero has one digit. [A format spec](#lay-out-values-with-a-format-spec) such as `{total:>8.2}` lays an interpolated value out, and a Spec, from `Spec.default()` with struct update, lays a value out with fill, alignment and a width counted in Unicode scalars, and a number with a `+` sign, zero padding and a float precision that rounds the shortest digits half away from zero; `write_float32` writes a Float32. Library errors and failures implement Display by rendering their reason and borrow any resources they return; containers do not implement Display. |
| [html](html/html.lin) | escaped, escape, LocalPath | `html.escaped(text)` borrows text and displays it with `&`, `<`, `>`, `"` and `'` written as entities, so `"<p>{html.escaped(name)}</p>"` escapes inside an interpolation and allocates nothing; `html.escape(&writer, text)` writes the same escaping into any Writer, and `escaped` calls it. The five characters cover element content and a quoted attribute, in either quote, whose value is plain text (`title`, `alt`, `value`); they do not make safe an attribute that holds a URL (`href`, `src`, `action`), an event handler (`on…`) or a style (`style`), an unquoted attribute, or a `<script>` or `<style>` element. Text already holding an entity is escaped again. `html.LocalPath.parse(path)` checks a local path relative to a trusted document base origin; it rejects network-relative paths, backslashes and ASCII whitespace/control characters. Its Display writes the checked path into a quoted URL attribute through HTML escaping. |
| [env](env/env.lin) | args, Args.count, Args.at, Args.bytes_at; variable, variables, Variable; available_parallelism, host_execution_identity, executable_identity | Borrow process arguments as validated text or exact POSIX bytes; missing indices return Option.None. `fs.Path.from_arg(args, i)` takes an argument as a path from its exact bytes. `variable(name)` returns an environment variable's value, or None when it is unset or not UTF-8, and `variables()` walks every `Variable { name, value }` in the order the process received them. Both view the environment the runtime recorded when the process started, which Linea never changes, so they allocate nothing and the text lives until the process exits; each lookup walks the environment. `available_parallelism()` reads the process's available processors on every call, at least one: Linux affinity lowered by cgroup v2 CPU quota, or macOS active processors. |
| [process](process/command.lin) | Command, Command.new, new_in, arg, env, env_remove, env_clear, directory, stdin, stdout, stderr, spawn, status, output, output_in; Stdio; [Child, Child.id, take_stdin, take_stdout, take_stderr, kill, wait, wait_with_output, wait_with_output_in, Output](process/child.lin); [PipeReader, PipeWriter](process/pipe.lin); [ExitStatus, ProcessError](process/status.lin); [raise_open_file_limit](process/process.lin) | `Command.new(program)` (system allocator) or `new_in(allocator, program)` describes a child; `arg`, `env`, `env_remove`, `env_clear`, `directory` and `stdin`/`stdout`/`stderr` (each `Stdio.Inherit`, the default, `Null` or `Pipe`) take the command and answer it changed, and never fail: the first refused allocation or unusable text (a NUL byte, a variable name holding `=`) is answered by `spawn`, `status` or `output`, each of which takes the command and releases it. A name without `/` is looked up in `PATH`. The child gets only its three standard streams (every other descriptor is closed in it) and an empty signal mask. `spawn` answers a linear `Child`, settled only by `wait` or `wait_with_output`, which reap it, so no child is left a zombie; `wait` first closes any pipe the child still holds. `kill` sends `SIGKILL` and the child is then waited for. `take_stdin`/`take_stdout`/`take_stderr` move a piped end out as a linear `PipeWriter` (`Writer`, `io.ByteWriter`) or `PipeReader` (`io.Reader`), both `io.Close` and `io.Pollable`. `output(max_bytes:)` and `output_in(allocator, max_bytes:)` pipe standard output and error, read both at once through a `task.WaitSet` so a child filling one pipe never stalls, reap the child and answer `Output { status, stdout, stderr }`; a stream past `max_bytes` (`TooLong`), a failed read or a refused allocation kills and reaps the child. A stream ends only when every process holding its pipe has closed it, so a program the child leaves running in the background with those pipes keeps `output` waiting. `ExitStatus` is `Exited(code)` or `Signalled(number)`, with `success()`, `code()` and `signal()`. `ProcessError` is `Allocation`, `InvalidArgument`, `TooLong` or `Io(io.IoError)` of operation `Spawn`, `Wait`, `Kill`, `Read`, `Write` or `Close`, whose category says `NotFound` or `PermissionDenied`. A wait or a pipe transfer blocks a thread and parks a fiber; the runtime waits for each child by its process ID and installs no `SIGCHLD` handler, and while `SIGCHLD` is ignored (so the kernel reaps children itself) `spawn` and `kill` fail with errno `ECHILD`. Inside a simulation `spawn` fails with `Unsupported`. `raise_open_file_limit()` raises the number of files and sockets this process may hold open at once, its soft `RLIMIT_NOFILE`, to the hard limit (capped at `kern.maxfilesperproc` on macOS, where the hard limit is often unlimited, and elsewhere, when it is, at 2^20, a choice of the library rather than a kernel limit) and answers how many files the process may now open, a soft limit already above that answered as that, or an `io.IoError` of operation `Configure` when the system refuses to read or change it. A soft limit already at or above it is left alone. The limit is the whole process's, so a program raises it, never a library. A server that holds several files per serving task, such as a SQLite connection and its write-ahead log, calls it before serving and compares the answer with what it needs: a macOS shell starts a program with a soft limit of 256. |
| [profile](profile/profile.lin) | enabled, capture, link, restore, Origin, record_executable | Execution-local diagnostic invocation identities. Retain a captured origin with recorded work and restore the previous association when replay ends. Ordinary optimized builds elide origin tracking. Explicit executable recording binds a runtime GPU trace to the running image. See the [profiling guide](../docs/profiling.md). |
| [cli](cli/cli.lin) | Command, Matches, ArgCursor, CliError, Flag, OptionDef, PositionalDef, OptionMatch, PositionalMatch, SubcommandMatch, Completion, CompletionShell, Field, RepeatedField, FieldKey, Arguments, ArgumentField, ArgumentInfo, ArgumentDetails, ArgumentDefault, ArgumentSchema, ArgumentResult, ArgumentRefusal, RequiredOption, OptionalOption, DefaultOption, Invocation, RangeBound, Switch, RequiredPositional, OptionalPositional, RequiredTextOption, OptionalTextOption, DefaultTextOption, RequiredTextPositional, OptionalTextPositional, RepeatedOption, RepeatedChoiceOption, VariadicPositional, VariadicChoicePositional, RepeatedTextOption, VariadicTextPositional, RepeatedCardinality, RequiredValues, OptionalValues, ArgumentFailurePhase, NoArgumentInfo, Choice, RequiredChoiceOption, OptionalChoiceOption, DefaultChoiceOption, RequiredChoicePositional, OptionalChoicePositional, PairDetails, PairInfo, OptionalPositionalPair, Commands, CommandInfo, NoCommandInfo, Subcommands, OptionalSubcommands, read_arguments, read_commands, usage_status | Declarative command-schema builder and argument cursor. A schema declares flags, options, positionals and subcommands nested to any depth with `flag`, `option`, `positional` and `subcommand`, which return nothing: the first allocation they are refused is kept on the command, a subcommand's refusal passes to the command it joins, and `parse` reports it as `CliError.Allocation` while `usage` and `format_help` return it as `mem.Oom`. `command.parse(&cursor)` (or `parse_args(env.args())`) matches `--name value`, `--name=value` (an empty value too), `-n value`, `-nvalue`, `-n=value`, short-flag clusters (`-va`), `-` as a positional, and `--`, after which every argument is a positional and never a subcommand. An option's value is never a following word that starts with `--`, nor `-x` when `-x` is a declared short switch, so `--format --verbose` and the misspelled `--format --verbos` are both `MissingOptionValue`; `--format=--x` attaches a value that starts with `--`. A negative number, a dash and decimal digits with an optional fraction and exponent (`-2`, `-0.5`, `-1e3`), is a value wherever a word is, an option's or a positional's, unless a declared short switch is named by its first character after the dash (`-1` declared as a flag), which then names that switch; `-2x`, `-.5` and `-1.` are not numbers and are unknown options. A value on a flag (`--json=yes`, `-v=`) is `UnexpectedValue`. A command's positionals come before the name of its subcommand, as its usage line shows. Global flags and options are accepted after subcommands and recorded in the matches of the command that declared them. `--help` or `-h`, anywhere before `--`, asks for help for the deepest command the arguments reach, unless a switch in scope declares that spelling, which then names that switch; where a command registers a subcommand named `help`, `help name...` asks for help for the named subcommands and an unknown name is `UnknownCommand`. `usage()` and `format_help(borrow matches)` return `Result[String[A], mem.Oom]` with columns aligned by Unicode scalars, and a subcommand's help names its parents on the usage line and lists their global options. After a refused parse, `help_for_arguments(&cursor, error)` reads the same arguments again and returns the help of the command the parse stopped in, the one the error is about, so a misspelled option before a subcommand shows its parent's options and a missing requirement of a parent shows the parent; for an error a program raises from the matches, as `get` does, it is the command the named option or positional belongs to, the one given the refused value where two commands declare the name. Errors are structured `CliError`s naming the flag or argument: `MissingOption("--format")`, `InvalidOptionValue(flag, value)` from `get`, and `NotText(index)` for an argument that is not UTF-8, after `--` too, since a `Str` holds UTF-8 text. Typed declarations (`typed_option[T]`, `typed_option_default[T]`, `typed_positional[T]`, `typed_flag`) return opaque `Field[T]` handles tied to their declaring command, checked through `value`, `optional_value`, `enabled` and `supplied`. Repeated option and final variadic positional declarations return distinct `RepeatedField[T]` handles; `values` collects ordered values in the match allocator, every occurrence is type-validated, and `repeated_choices` adds finite canonical choices. Derived repeated fields own their vectors, and text descriptors own each supplied string. The `RepeatedCardinality` provider selects required or optional collection cardinality. Defaults are typed and checked for a display/parse round trip, omitted values are collected in the matches allocator, and defaults never count as explicit supply. `mutually_exclusive` and `together` express relationships between declared field keys. The existing parser validates typed values and constraints before returning matches. Legacy typed accessors (`get`, `get_optional`, `get_positional`, `get_optional_positional`, `optional_parsed`, `required_parsed`) parse values via `text.Parse` or a conversion function; `get_optional_positional` returns None only for an omitted value and reports malformed input; `options_all` and `positionals_all` return `Result[Vec[Str, A], mem.Oom]`. Three calls answer a `main` and return its exit status: `report(env.args(), error)` writes `error: ` and the `CliError` to standard error with the help of the command the error is about (the `help_for_arguments` help) and answers `usage_status`, 64, the BSD `EX_USAGE` status the `linea` command also uses; `usage_error(env.args(), message)` reports a mistake the parse accepted but the program refuses the same way, as `InvalidValue(message)`, and answers 64 too; `print_help(borrow matches)` writes the `format_help` help to standard output and answers 0. Each builds its help in the command's allocator and releases it before returning; a refused allocation, and for `print_help` a failed write, is written to standard error and answers 1. `report` suggests a unique active long option one edit or adjacent transposition from a misspelling. `complete(&cursor, prefix)` uses the same parser for already-entered arguments and returns active candidate spellings plus whether a free argument is accepted. `completion_action(env.args())` opts the entry point into `--generate-completions fish|bash|zsh [executable]` and the shell adapter’s NUL-delimited partial-argument query; ordinary arguments return None. `completion_script(shell, name:)` returns the script without printing it. Adapter and helper functions are namespaced by exact executable bytes, preserving independent registrations for different binaries. Value choices remain free-form until the schema declares them. A fixed record of field descriptors derives `cli.Arguments`; `ArgumentSchema[T]` registers its typed fields and parses into an owned record or help text, and `read_arguments[T](name, about:)` handles process help, errors and completion requests with the existing command entry points. `ArgumentInfo` supplies named metadata with safe defaults, field and enum case `///` documentation supplies the canonical help description unless explicitly overridden, `ArgumentDefault[T]` supplies a typed default, defaulted fields retain explicit-supply state, and owned text fields copy the validated argument fallibly. Construction checks the declaring command identity and complete descriptor count before publishing the record. Choices validate canonical parsed values and drive help and completion, including attached values. Derived command enums register empty cases or one argument record per case. `@cli.flatten` reuses a nested argument record’s leaf fields in the enclosing command schema. `@cli.subcommand` selects a plain command enum or optional enum in an arguments record; generated decoding settles a direct selected child before its ancestor fields. A subcommand nested in a flattened group uses the same deferred typed receipt but is decoded when construction reaches that group, keeping eager structural checks and enclosing field order. `ArgumentSchema.parse_detailed` and `parse_args_detailed` return `ArgumentRefusal` with the typed error and structural failure receipt. `error()` reads the reason, `map_reason` preserves the receipt across an application-specific mapping, `report_detailed` prints contextual help without reexecuting typed validators, and `ArgumentRefusal.after_decode` selects the reached command for a domain error. Optional subcommands and checked positional pairs preserve omission in their result types; named argument relationships resolve after field registration. `ArgumentDetails.positional_name` sets the parser spelling for a positional, used in decoding, diagnostics and help. Named relationships resolve the structural record field, independently of that display spelling; the checked schema stores resolved constraint slots. Inline `@cli` metadata on a derived struct declares scalar options, switches, optional fields, fixed aliases, two-name positional groups, typed defaults and relationships. Plain system-owned String fields use the original owned text decoding path, preserving allocation failures; their literal defaults are allocated only when selected. `Command.range` checks typed lower and upper bounds, and `requires` expresses a directional explicit-supply requirement. Raw option views borrow the match to keep owned alias text live. `cli.parse[T]()` returns `Invocation[T]`, with `Run(arguments)` and `Exit(status)` alternatives; `cli.run(handler)` invokes the handler only on Run and preserves its Result. Explicit `@cli.version("tool 1.0")` or `Command.new("tool", version: .Some("tool 1.0"))` enables `--version` and `-V` in that command unless a declared switch owns the spelling. `Matches.version()` reports the deepest explicit request and `Matches.print_version()` writes it with a newline, returning 0 on success or 1 on output failure. The derived parser returns an owned `Version(text)` action including the newline, and `cli.run` completes this action without calling the application. Help takes precedence over version. A process-boundary `report_error` callback may map original typed errors and schema/arguments phase to the established application exit status without duplicating parser, help or completion logic. `bytes_option` and `bytes_positional` declare single-valued native byte fields read through `bytes_value` or `optional_bytes`, with exact borrowed byte slices and an optional invalid-byte-offset validator; `ArgCursor.from_byte_slices` supplies exact bytes independently of text encoding. Native fields share declaration identity, relationships, parse and completion. Typed fields obtain integer refinement expectations from `text.refinement_expectation[T]()`; the help and contextual argument diagnostics show those compiler-folded bounds, including inherited nominal restrictions and both values in an optional positional pair. [cli.path](cli/path/path.lin) supplies required/optional path option and positional descriptors whose values own an `fs.OwnedPath`, and rejects NUL bytes with the argument name and byte offset. |
| [option](option/option.lin) | map, and_then, unwrap, expect, unwrap_or, unwrap_or_else | Consumes the option. unwrap and expect(message) panic on absence, reporting the line of their call; matching/defaults handle it explicitly. |
| [result](result/result.lin) | map, map_err, and_then, unwrap, expect, unwrap_or, unwrap_or_else, settled | Error values remain explicit. unwrap and expect(message) panic on an error, reporting the line of their call. `?` propagates the function's own error type unchanged and converts another through the function's `From` implementation; map_err changes it at one site. `settled()` releases what a failure hands back and keeps its reason. |
| [iter](iter/iter.lin) | `Sequence` provides map, filter, filter_map, copied, rev, peekable, scan, fold, reduce, sum, product, min, max, position, find, find_map, any, all, for_each, count, collect and collect_in, enumerate, zip, zip_exact, chain, unzip and unzip_in, take, skip; `Iterator` provides find_counted; `DoubleEnded` adds next_back; `ExactSize` reports remaining items; `zip_arrays` checks fixed extents; [extend, extend_owned](iter/collection.lin) | Every sequence offers `Sequence`'s operations and every iterator `Iterator`'s, so a pipeline is a chain: `values.as_slice().map(f).filter(p).fold(0, add)`. Every iterator is a sequence of itself. Adapters/terminals have ownership bounds; `filter` drops rejected items, so they must be Discardable, while `filter_map` accepts linear items. `map` and `filter_map` may change the item type. find_counted searches its iterator in place and reports the matching item and inspected count. count walks a sequence to its end and returns how many items it yielded as a UInt64; it drops each item and then the iterator, so both must be Discardable. extend preserves the accepted prefix on allocation refusal, and retains the iterator; extend_owned does the same for Owned items and retains nothing of the iterator, so a vector in an arena can be filled from a walk over a local; collect returns the vector and iterator on either outcome, with the rejected item on failure. Empty collection allocates nothing. Arrays and Vecs enter borrowed pipelines through as_slice(). A slice of fixed arrays can use `flatten()` to view all their elements in storage order without copying. The result keeps the original storage borrowed. `enumerate` pairs each item with its position from zero; `zip` pairs the items of two sequences and ends with the first, disposing of an item the first produced when the second ends before it; `zip_exact` checks two `ExactSize` iterators before drawing either, returning `ZipLengthMismatch` with both unchanged iterators and counts on mismatch. A successful checked zip yields only the verified number of pairs and allows linear items on both sides. `iter.zip_arrays(left, right)` requires the same fixed array length at compile time and borrows both arrays; `chain` yields one sequence's items and then another's, and `where S.Iter.Item == Self.Iter.Item` requires both to yield one type; `unzip` collects a sequence of pairs into a vector of left halves and a vector of right halves, settling both halves' types from the pairs, and returns them with the iterator as `Unzipped`, or on a refused half an `UnzipFailure` holding them, the refused pair and the reason, which `settled()` reduces to `mem.Oom`; `take(n)` yields at most n items and stops asking the source after that; `skip(n)` disposes of the first n items it passes and yields the rest. Every adapter is lazy and only a terminal allocates. `copied` turns the views a slice yields into the values, so a slice of numbers sums as `xs.as_slice().copied().sum()`; `sum` and `product` start from `zero()` and `one()` of [num](num/num.lin)'s `Additive` and `Multiplicative` and trap on integer overflow. `min` answers the first of equal least items and `max` the last of equal greatest, both dropping the others; `reduce` combines from the first item; `position` answers the index of the first item its predicate accepts. `rev` needs a `DoubleEnded` source: slices, ranges, `Slice.windows`, and `map`, `filter`, `filter_map`, `copied` and `rev` over one. `peekable` holds at most one item for `peek` and `next_if`; over linear items it is linear, walked lent and settled through `into_parts`. `scan(initial, step)` hands `step` a state to update in place and yields what it returns. [Slice.windows(n)](mem/slice.lin) yields each run of n neighbouring elements as a view of the slice's storage and traps for n of 0. |
| [location](location/location.lin) | Location: file, line, column | A parameter declared `at: Location = caller` receives the location of each call that leaves it out; pass it to `expect(message, at)` or `panic(message, at)` so a panic names the caller's line. Only the compiler builds a Location; it displays as `file:line:column`. |
| [range](range/range.lin) | `start..end`, `start..=end`, Range | Bounds supply the element type; generic ranges use Steppable. |
| [tuple](tuple/tuple.lin) | Tuple2 to Tuple8 | A tuple is a positional aggregate of two to eight components. Write `(1, "a")` to build one, `let (n, name) = pair` to take it apart, and `pair.0` or `pair.1` to select a component by position. It is copyable where every component is and linear where any is. It is Equatable, Equivalent, Comparable, Ordered, Hash, Default and Release wherever every component is: order compares the components by position, and Release settles them last first. Display writes `(1, a)` and Debug `(1, "a")`. |
| [safetensors](safetensors/reader.lin) | Archive.open, metadata, tensor_count, has_tensor, bytes, elements, Elements.length, Elements.at, Elements.iterate, values, matrix, Builder.new, reserve_payload, set_metadata, add_bytes, add, add_matrix, finish, finish_parts, Encoded, ArchiveError | Read and write named row-major tensors in [SafeTensors](https://github.com/safetensors/safetensors#format) format. Supports F32, F64, I32, I64, U8, U32, U64 and BOOL. The reader borrows the input and validates shapes and packed ranges. Use `archive.elements[Float32, 2](name, shape)` for a borrowed row-major view. Its `length()` counts elements and `at(index)` decodes one owned scalar or returns None outside the view. It supports unaligned payloads. Walk the validated view with a `for` loop or a sequence adapter to decode owned scalar values without allocation. The iterator borrows the original payload, so its byte owner must stay alive. Use `values` or `matrix` to own the whole decoded tensor. Headers follow std.json limits. When tensor sizes are known, call `&builder.reserve_payload(additional_bytes)` before adding them to avoid reallocating the packed payload. The reservation excludes headers and leaves offsets unchanged. `builder.finish_parts()` returns an owned `Encoded` archive. Its `length()` includes the padded header. Bind `let parts = encoded.parts()` and pass `parts.as_slice()` to `fs.save_atomic_parts` to avoid a second copy of the payload. Use `finish()` when you need contiguous bytes. Download device storage explicitly before saving. |
| [checkpoint](checkpoint/optimizer.lin) | write_moments, check_moments, read_moments | Save Float32 optimizer buffers in a SafeTensors builder. Assign two distinct names per parameter and keep unused names absent. SGD stores neither slot, momentum and Nesterov store the first, RMSProp stores the second and Adam and AdamW store both. Required tensors keep the parameter shape even for zero elements. Discard the builder on failure. Check borrowed elements for inference or read into fresh host state for resume. The enclosing format must separately record and validate the parameter group, schedule and completed update count. Slot shapes alone cannot distinguish rules with identical layouts. |
| [session](session/session.lin) | Protocol; End, Send, Recv, Choose, Offer; [Chan, Branch](session/chan.lin) | A protocol is a type naming what one end of a session does next, and its `Dual` names what the other end does at the same moment. A `Chan[P, H]` is one linear end of a session at state `P`: `send(value)`, `recv()`, `choose_left()`, `choose_right()`, `offer()` and `enter()` each take it and answer it at the next state, and `close()` ends it at `End`. A payload is `T: Owned`, so a session sends `String`, not `Str`. A session holds up to two values one end has sent and the other has not received: `send` leaves its value there and returns, waiting first only while two are already held, values are received in the order they were sent, and a choice is a send of its branch. A task's handle is the creator's end, and its `close()` returns once the body has returned and the task has been joined. |
| [tensor](tensor/tensor.lin) | fixed_matrix, fixed_transpose, fixed_matmul, fixed_matmul_backward, fixed_linear, fixed_linear_backward, fixed_gather_rows, fixed_scatter_add_rows, attend_prefix, AttentionCache, causal_attention, causal_attention_backward, layer_norm, layer_norm_backward, class_loss, mean_cross_entropy_with_gradient, sgd, LearningRate, Optimizer, OptimizerState, Tensor, Matrix, Vector, Scalar, Storage, BroadcastStorage, PermutationStorage, SliceStorage, RowGatherStorage, RowScatterStorage, AxisReductionStorage, SoftmaxStorage, softmax, ArgmaxStorage, AxisScanStorage, ConcatStorage, PadStorage, MaxPoolStorage, MeanPoolStorage, ConvolutionStorage, BatchedMatmulStorage, AllocationDomain, Cpu, matrix, matrix_in, from_slice, from_slice_in, from_slice_typed, from_slice_typed_in, map_to, zip_to, compile_pointwise, compile_pointwise_chain, compile_map_reduce, compile_matmul_map, elementwise, compile_zip_map, cast_exact, zip_promoted, zip_promoted_broadcast_to, to_float32, to_float64, uniform, dimensions, values, reshape, broadcast_to, permute_axes, slice, gather_rows, scatter_add_rows, concat, pad, max_pool, mean_pool, convolve, map, zip_with, zip_broadcast, reduce, reduce_axes, reduce_axes_keep_dims, argmax, argmax_keep_dims, sum, sum_keep_dims, mean, mean_keep_dims, max, max_keep_dims, scan_axis, cumulative_sum, cumulative_max, matmul, batched_matmul | Shared numerical operations over statically selected CPU or GPU storage. The default CPU constructors use Float32. Use `tensor.compile_pointwise[Input, Output](body)` for a CPU expression that runs in one traversal and uses the input allocator. Typed CPU constructors also accept Float64, Int32, UInt32, Int64, UInt64 and Bool, and explicit CPU conversions preserve dimensions and allocator ownership. Rank is type-level and dimensions are runtime values. Reshape moves storage between compatible shapes and returns the original tensor on failure. Explicit broadcasting expands singleton dimensions into an owned result in the input's storage domain. Axis permutation and rectangular slices also yield owned storage in that domain. Float32 pooling and convolution visit complete windows only. Convolution reverses the window along each axis. Axis reductions fold groups in source order and can keep singleton output dimensions for broadcasting. `zip_with` requires equal shapes. `zip_broadcast` aligns trailing axes, expands singleton dimensions as needed, and applies its ordinary binary function in left-to-right operand order. The result rank is the larger input rank and can be supplied in the expected type. Batched matmul contracts the last two axes independently for each common leading coordinate. Completed values and errors compose through ordinary tasks. Host allocators retain their dependencies, a Device selects independently owned GPU storage, and an ArenaHandle selects affine GPU storage borrowing its arena. Stable `sort_axis(axis, descending: false)` retains shape and bits, using total order for floats. CPU tensors also accept a custom `sort_axis_by(axis, less)` comparison. Float32 device sorts retain residency. `top_k(axis, count)` returns the greatest values and UInt64 source coordinates, breaking equal-key ties by source order. Float32 device results both remain resident. `Initializer` fills fixed matrices or CPU tensors from keyed samples. `RandomKey`, `random_uniform`, and `random_uniform_in` generate reproducible Float32 samples with the same bits on CPU and resident devices. CPU `fft` and `ifft` transform one dimension of matching real and imaginary Float32 or Float64 tensors, retaining the shape and the real input's allocation domain. For Float32, `relu` keeps positive values and maps zero, negative and unordered inputs to positive zero. Use `bias_relu` to add a bias before gating, `relu_backward(upstream, activation)` to gate derivatives with the saved output, and `relu_with_derivative` with `GradientTape.map_with_derivative`. For a single Float32 head, `causal_attention(queries, keys, values, scale)` computes each output from the current and earlier rows. Queries and keys share a width. Values can have another width. Pass the original matrices, saved weights, upstream output derivatives and scale to `causal_attention_backward` for query, key, value and scaled-score gradients. For fixed matrices, `fixed_gather_rows(table, ids)` and `fixed_scatter_add_rows(values, ids)` use the same UInt32 index checks as tensor row operations without heap allocation. An invalid index returns None even when rows are empty. The scatter result type supplies the row count. Duplicate destinations accumulate in source order. For a fixed Float32 row, `layer_norm(input, gain, bias, epsilon)` returns the affine output, normalized features and inverse deviation. Pass the latter two to `layer_norm_backward` with the original gain and upstream gradient to obtain input, gain and bias gradients. For runtime candidate counts, `sample_top_k_bounded[capacity](logits, draw, temperature, top_p, k)` reserves space for `capacity` candidates on the stack. It accepts `k` from one through the smaller of the capacity and the number of logits. For small fixed selections, `sample_top_k[k](logits, draw, temperature: 1.0, top_p: 1.0)` samples a Float32 logit slice without heap allocation. Supply a uniform draw in [0, 1). It applies positive temperature, keeps the shortest prefix covering `top_p` of the top k probability mass, and returns the original index. Invalid inputs, nonfinite logits, and k outside 1 through the input length return None. CPU Float32 and Float64 matrices provide partial-pivoted `lu()` and `solve(right)`. A factor can solve multiple right-hand sides and expose its lower and upper factors and row permutation. `cholesky()` computes a lower factor of a symmetric positive-definite matrix. Use `factor_cholesky()` to retain that factor and call `solve(right)` or `solve_vector(right)` for each right-hand side. `qr()` returns economy factors `q` and `r` for a rectangular CPU matrix. Use `tensor.compile_pointwise_chain[I, M, T](first, second).run(input)` to apply two CPU conversions in one traversal with one output allocation. Use `tensor.compile_matmul_map[I, T](body).run(left, right)` to map rounded CPU matrix-product elements directly into the final output. Use `tensor.compile_map_reduce[I, T](map, combine).run(input, seed)` to map and reduce a CPU input with one scalar allocation. Use `tensor.elementwise(body).run_zip(left, right)` to reuse a mixed-type CPU expression with equally shaped inputs and allocate its result in the left input's domain. `GradientTape[Float32, rank]` and `GradientTape[Float64, rank]` record CPU inputs and operations. Node numbers are local positions in the recording. `masked_softmax` snapshots a row-major Boolean slice with one entry per logit. True entries are excluded from the maximum and sum and have positive-zero probabilities and derivatives. Fully excluded lines return zeros. The tape snapshots inputs and uses the system allocator for the recording and its results. Use `input`, `binary` for equal-shape arithmetic, `binary_broadcast` for compatible shapes, `broadcast_to`, `reshape`, `permute_axes`, `gather_axis`, `scatter_add_axis`, `concat`, `pad`, `max_pool`, `mean_pool`, `convolve`, `sum`, `sum_axis_keep_dims`, `sum_axes_keep_dims`, `mean_axes_keep_dims`, `max_axes_keep_dims`, `cumulative_sum`, `exp`, `ln`, `sqrt`, `layer_norm`, `softmax`, `masked_softmax`, `log_softmax`, `cross_entropy`, `mean_cross_entropy`, rank-two `matmul`, `batched_matmul`, and rank-two `gather_rows` and `scatter_add_rows`. `backward(output)` seeds a one-element output and accumulates gradients for its dependencies. `backward_seeded(output, seed)` accepts an upstream gradient tensor with the exact output shape for a vector–Jacobian product. `backward_many` accepts a nonempty slice of `GradientSeed` records containing the output number, exact shape and row-major seed values. Repeated outputs add their seeds in caller order. `detach` shares the recorded value with a fresh leaf and stops the derivative at that leaf. `Gradients.value(node)` returns an owned tensor of the original shape. Broadcasting sums contributions into the source shape. CPU `gather_axis` copies selected coordinates along one axis, and its derivative adds all repeated selections. CPU `scatter_add_axis` accumulates updates into zero-filled storage and sends each update the adjoint of its destination. Max pooling sends the upstream value to the saved winner. Mean pooling divides each upstream value by its window size and adds contributions where windows overlap. Convolution accumulates gradients into both the source and the kernel using the same kernel reversal as eager convolution. A recorded ordinary `map` reports `UnsupportedDerivative` when reached by the backward pass. |
| [Function-level recorded differentiation](tensor/function_grad.lin) | value_and_grad, grad | Evaluate a scalar objective through a typed recording callback using the existing CPU Float32/Float64 gradient tape. Pass an array of borrowed input tensors and an explicit differentiation target index. `value_and_grad` returns the scalar and an independently owned gradient; `grad` returns the selected gradient alone. The objective must produce one scalar and may use the existing tape operations and custom derivative rules. Unsupported derivatives and invalid targets propagate their existing gradient errors. |
| [Ordinary scalar differentiation](tensor/scalar_grad.lin) | scalar_value_and_grad, scalar_grad | Accept a unary Float32 or Float64 function containing scalar locals, constants, negation, addition, subtraction, multiplication and division along an acyclic return chain, plus Float64 exponential, logarithm and square root. The compiler selects a checked forward recording; the existing rank-zero CPU gradient tape evaluates its value and derivative. No manual graph callback is needed. Unsupported functions return `GradientError.UnsupportedDerivative` without executing their source body. Logarithm and square root pullbacks require finite positive inputs. |
| [tensor.execution](tensor/execution/execution.lin) | Context.open, is_gpu, execution_identity, arithmetic, numerics, input, compile, matmul, Pointwise.run, Context.differentiate, Context.value_and_grad, Context.grad, Array.dimensions, Array.permute_axes, Array.softmax, Array.mean_keep_dims, Array.zip_broadcast, Array.snapshot | Select CPU or a resident GPU once with a device request. Compile a supported ordinary scalar function using `context.compile[Input, Output](body)`, prepare typed inputs explicitly, and rerun with the same or different inputs and ranks. The plan borrows its originating context. Device arrays retain their resident resources. Rejected device choices, unsupported provider functions and arrays from different device instances report errors. `snapshot()` is an explicit independently owned host readback. Permutations, stable Float32 softmax, axis means and broadcast binary operations reuse the existing selected storage implementation; binary inputs must share a domain and resident instance. Matrix products and recordings inherit the context's numerical policy, Accelerated by default or Strict on request. An explicit `arithmetic: .Some(policy)` overrides matrix products independently. Pointwise operations preserve the existing backend arithmetic contract and use the existing completed kernels. Use `context.differentiate` for a Float32 objective. It groups leading axes into rows and uses the last axis as columns, restoring the selected input shape on the gradient. Non-matrix inputs must have identical dimensions. Its callback receives graph-bound `ObjectiveValue` inputs and returns a `ScalarValue` from a reduction or cross-entropy. Use `value_and_grad` for direct tape access. Both reuse the CPU tape or resident matrix program, returning resident gradients and scalar values until explicitly observed. Resident objectives support contractions, ordered whole sums, dropout, indexed gathers and scatters, and mean cross-entropy. Supply UInt32 coordinates and class labels to the tape operations once. The resident replay binds the reachable sites in forward order, including repeated coordinates. Persistent function-level gradient plans, compiler-generated ordinary-function differentiation and general asynchronous composition remain further work. |
| [Numerical observations](tensor/observations.lin) | ActivationRms, AttentionLogitRms, CausalAttentionRow, AttentionDistribution, [PairedRows](num/statistics.lin) | `ActivationRms` pools compensated Float64 activation energy across slices with checked count and no observations retained. `num.PairedRows` observes equal nonempty Float32 rows, preserving element-weighted population variances, signed row-centered covariance, raw RMS ratio and cosine. Both refuse nonfinite inputs transactionally and return None for an empty population. `AttentionLogitRms` implements the existing scaled-visible-logit observer, reporting a sticky refusal rather than a partial RMS. `CausalAttentionRow.new(probabilities, query, mass_tolerance)` borrows the visible probability prefix, rejects invalid probabilities and total mass outside the explicit tolerance, and preserves original rounded probabilities. Query positions beyond the slice are rejected and future positions remain unread. Read weighted lag statistics, entropy and peak (first visible key on ties), or `lag_mass(first, last)` for inclusive lag intervals. `AttentionDistribution` pools validated rows, counting singleton peaks/distances but excluding singletons from normalized entropy. No observations allocate or transfer device storage. Use explicit host readback for resident diagnostic tensors. |
| [Borrowed tensor views](tensor/view.lin) | TensorView.from_slice, matrix_view, Tensor.view, dimensions, length, values, get, row, reshape | Observe existing contiguous host storage with checked logical dimensions. The rank is static and each extent may be dynamic. A nested array slice infers its width and row count. A view carries the original storage dependency through reshaping, indexing and row subspans. Invalid coordinates, mismatched element counts and overflowing shapes return None. Empty dimensions and scalar rank zero follow the owning tensor's shape rules. Operations allocate no storage; use the existing owning tensor operations when materialization is needed. |
| [Shape-aware matrices](tensor/execution/shaped.lin) | Context.matrix, Context.matrix_batch, Matrix.from_array, MatrixBatch.from_array, matmul, transpose, scale, add, sum, softmax, Pointwise.run_matrix, Pointwise.run_batch, Matrix.to_array | Nested arrays infer static row and column extents, while a slice of rows keeps its static width and runtime row count. Both wrappers own the existing execution array; checking a dynamic owner returns it unchanged on refusal. Multiplication requires compatible inner dimensions, transpose exchanges the static extents in the existing storage domain, and compiled pointwise runs preserve extents. Fixed readback uses the existing host conversion or resident download. |

| [Tiled outer execution](tensor/execution/outer.lin) | Context.outer_map, OuterCache.rebind, Context.prepare_outer_tiles, OuterFrame.map_into, map_simd_into, constant_into | Reuse tiled host coordinate vectors and lazily upload immutable axes once per successful rebind and selected device instance. A frame borrows its cache, so changing axes while a frame is usable is rejected. A failed rebind leaves the cache unavailable until a successful rebind. The same scalar kernel drives CPU and GPU traversal. The CPU writes a checked preallocated destination directly; GPU mapping explicitly transfers the completed result to that destination. Observed variants expose the compute completion boundary for diagnostics. |
| [gpu](gpu/gpu.lin) | Device.open, Device.execution_identity, Device.take_storage_observation, Device.upload, Device.matrix, Arena.open, Arena.handle, Arena.reset, ArenaHandle, Storage, ArenaStorage, download, download_into, download_matrix, map, cast, zip_with, outer_map, elementwise, prepare_zip, prepare_outer, prepare_pipeline, prepare_pipeline_in, prepare_map, prepare_map_in, zip_deferred, matmul_deferred, outer_deferred, Deferred.map, Deferred.then_zip, Deferred.then_outer_map, Deferred.then_matmul_map, Deferred.then_reduce_map, Deferred.submit, matmul_map, reduce_map, submit_map, submit_gather_rows, Pending.zip, Pending.concat, Pending.zip_uniform, Pending.zip_uniform_retained, Pending.zip_uniform_pair, Pending.zip_uniform_triple, Pending.zip_uniform_pair_retained, Pending.zip_uniform_triple_retained, PendingInput.zip_uniform_pair, PendingInput.zip_uniform_triple, Pending.zip_compiled, zip_deferred_compiled, Pending.matmul, Pending.matmul_map, Pending.batched_matmul, Pending.batched_matmul_right_transposed, Pending.matmul_compiled, matmul_deferred_compiled, Pending.map, Pending.then_map_uniform_pair, Pending.then_masked_softmax, Pending.then_softmax_backward, mean_cross_entropy_pending, PendingAdamW.step, adamw_retained, FiniteCheck.new, FiniteCheck.including, FiniteCheck.submit, PendingFiniteCheck.wait, FiniteCheck.wait, Pending.retain_output, PendingInput.map, PendingInput.map_uniform_pair, PendingInput.reduce_axes_keep_dims, PendingInput.permute_axes, PendingInput.scatter_add_rows, PendingInput.wait, Pending.reshape, Pending.reshape_or_release, Pending.then_zip_retained, Pending.then_broadcast_zip_retained, Pending.then_broadcast_zip_pending, Pending.then_matmul_retained, Pending.then_batched_matmul_retained, Pending.then_gather_rows, Pending.then_broadcast_to, Pending.then_permute_axes, Pending.then_reduce_axes_keep_dims, Pending.then_scatter_add_rows, Pending.then_zip, Pending.then_matmul_map, Pending.then_reduce_map, Pending.wait; GpuError | Explicit typed device storage for std.tensor. An outer map applies an ordinary function to every pair from two device vectors and returns rows in row-major order. Typed maps, zips and outer maps infer their result element type from the callable. A pending chain can change element type at each stage, and waiting publishes its result in the original input's allocation domain. A deferred plan describes its operations before submission. The runtime can batch maps, binary maps, Cartesian maps, products and ordered reductions, and reuse private intermediate storage within and across recordings. Storage supports Float32, Float64, Int32, UInt32, Int64, UInt64 and Bool. A comparison can produce a resident Boolean mask for use in another dispatch. Signed comparisons use signed order. Checked integer operations require a proof that every operand is safe. Executing an integer shader that uses Int64 or UInt64 requires the device’s Int64 capability. Float64 arithmetic requires a device profile that preserves strict semantics. Use `gpu.compile_pointwise[Input, Output](body)` to select an admitted scalar expression once and reuse it across device tensors of different shapes and ranks. The expression and its helper calls run in one dispatch for nonempty tensors and allocate only the output tensor. The plan also works with `prepare_map` and `submit_map`. Use `gpu.compile_pointwise_chain[Input, Middle, Output](first, second)` with the two function names to compile them as one plan. The first result is passed directly into the second map as a scalar. Both stages need device admission. Unsupported pairs return `UnsupportedFunction`. Use `PendingInput.map_split(body)` for an admitted narrow scalar function returning a two-element array of Float32, Int32 or UInt32 results. It produces two saved dependencies of the same shape and allocation domain through one dispatch for nonempty tensors. Each result owns its storage and can feed independent resident operations. Use `gpu.compile_zip_map[L, R, M, T](zip, map)` for a binary operation followed by a scalar map in the same dispatch. The plan preserves the bits of the intermediate scalar without allocating an intermediate tensor. Use `gpu.elementwise(body)` for a reusable binary callable, `gpu.compile_map_reduce(map, combine)` for a mapped reduction, and `gpu.compile_matmul_map(body)` for a matrix product with an epilogue. Execute them with `run_zip` or `run`, or append them to a pending or deferred chain with `then_zip_compiled`, `then_reduce_compiled`, or `then_matmul_compiled`. Explicitly masked softmax omits excluded weights from its ordered compensated sum, including the correction. Excluded positions remain positive zero on invalid visible lines, and fully excluded lines return positive zeros. Upload/download preserve bits; no implicit transfers or CPU fallback. GPU waits and arena reset park the calling fiber. Arena limits charge actual device-memory commitments; reset retains blocks for reuse and requires exclusive access. Ordinary supported numerical functions run through the Vulkan/SPIR-V backend. See the [tensor guide](../docs/learn/15-gpu-tensors.md) and [device contracts](../docs/linea-semantics.md#device-tensors). |
| [Tensor Fourier transforms](tensor/fft.lin) | fft_axes, ifft_axes, [rfft and irfft](tensor/real_fft.lin) | CPU complex transforms reuse two result buffers across distinct axes. Real transforms store only nonnegative frequencies. Supply the original axis length for a real inverse. |
| [task](task/task.lin) | start, start_in, prepare, prepare_in, Slot.start, Slot.cancel, Unstarted, default_stack_bytes, PrepareError; join, join_in, join3, join3_in, join4, join4_in, all, all_in, map, map_in, lazy_map, lazy_map_in, lazy_map_with, lazy_map_with_in, reduce_view, reduce_view_in, reduce_view_costed, reduce_view_costed_in, LazyMap, Order, Policy; [own, Owner, Client, Unowned](task/owner.lin); [WaitSet, Registered, Unregistered](task/wait_set.lin) | `task.start(body)` prepares and starts a task in one call and answers its handle, the creator's `Chan`, or the `PrepareError` with the body dropped, so the body must be `Discardable`; `start_in(allocator, body, stack:)` names the allocator and the stack size. A body that owns something linear is prepared: `task.prepare(body)` takes it, performs every step that can fail and answers a linear `Slot` holding it, or `Unstarted`, which hands the body back beside the reason and settles to the reason when the body is Discardable. `slot.start()` cannot fail; `slot.cancel()` releases the reserved execution and answers the body. The handle carries every dependency the body captured until `close()` joins the task. A body's captures must cross the task boundary ([O-Cross](../docs/linea-semantics.md)): what it reads must be `Shareable`, and a place it holds lent `inout` must be its own capture. A task started on `io.system()` runs on its own operating-system thread; one started with `on: loop` runs as a fiber on a carrier of that loop; eligible saved fibers may resume on another carrier, while unknown native calls retain their carrier. All starting and preparing forms, including `task.own`, accept `on:` and inherit the starting task's Io when omitted. `task.Policy` says how much independent work runs at once: `.Automatic` is the default and uses the processors available to the process, `.Sequential` runs every job on the caller and starts no task, and `.Threads(max)` runs at most `max` jobs at once on tasks started on the caller's Io (a join runs one of them on the caller), each task is an operating-system thread under `io.system()`, a fiber on one of the loop's carriers under a loop, so no more jobs run simultaneously than the loop has carriers, and a fiber scheduled from the seed inside a simulation. `.Threads(1)` runs the jobs on the caller and `.Threads(0)` stops the program. `join(f1, f2)`, `join3` and `join4` answer their jobs' results as a tuple, running the first `max - 1` on tasks and the rest on the caller. `all(jobs)` and `map(items, f)` answer a `Vec` of results in input order once every job has finished; at most `max` worker tasks map them, a chunk at a time: each worker starts holding its share less an eighth, and the eighths left go out an eighth of a share at a time to whichever worker finishes first, so a call starts at most `max` tasks however many items it maps. `lazy_map(items, f)` maps any sequence on demand and answers a linear `LazyMap` iterator over the results in input order, or, with `order: .Completion` (a `task.Order`, `.Input` by default), each as soon as its job finishes, the first to finish first; a result carries no position, so an `f` whose caller needs one returns it, and under `.Sequential` or `.Threads(1)` both orders are input order. Building it starts nothing, it pulls an item only when a worker may take it, it hands items to at most `max` workers one at a time and keeps at most `2 * max` pulled items, running or answered, ahead of its caller, and under `.Sequential` each `next` calls `f` on the caller. It holds nothing tied to one Io between calls, so it may move to a task on another. It is linear because it holds running tasks: walk it lent (`for result in &mapped`), then `release()` it, or write `defer var mapped = task.lazy_map(...)`; `release()` stops pulling, joins every started job and releases its result and the source, `stop()` stops pulling so a walk yields only what was started, and `finish()` answers the source once every pulled item has been yielded. A job that panics stops the program, and an `f` answering `Result` gives every item's result. Where `map`, `all` or `lazy_map` cannot prepare a task, that job runs on the caller instead; `join`, `join3` and `join4` stop the program. Each combinator accepts an optional `policy:` argument and has an `_in` form taking the allocator first (`map_in(allocator, items, f)`) for the started tasks' bytes, and for `map_in`, `all_in` and `lazy_map_in` the window's places and, collected, the results; the chunks a worker is handed and answers move in vectors from the system allocator; the system forms use `mem.system()`. `reduce_view` lends disjoint contiguous ranges of a mutable view, combines their results in range order, and joins every worker before returning. Its minimum range size and policy bound the work split. Automatic view traversal also takes the selected Io’s carrier count into account. `reduce_view_costed` balances contiguous ranges using one caller-supplied estimate per logical unit and keeps the ordinary split if that has a lower estimated peak. Multiplying all estimates by the same positive integer preserves the cuts as long as their sum fits in `UInt64`. Each task has a stack of `default_stack_bytes` (two mebibytes) or the `stack:` given, guard pages below it and an overflow reported as `linea: a stack overflowed`. `task.own(state)` starts an owning task that holds `state`, which must be `Owned` and `Isolated` (hold no session endpoint, task handle or owner), and answers its linear `Owner`, or `Unowned` with the state when the task or its call queue cannot be made; `owner.client()` answers a copyable `Client` that borrows the owner and is `Shareable` whatever the state is, since the state stays on the owning task, and `client.call(job)` runs an `Owned` and `Isolated` job against the state on the owning task, one call at a time, and answers what it answers; `owner.close()`, refused while a client is used, joins the task and answers the state. A `WaitSet[M]` waits for the first of several sources, each registered with a function that wraps its value into an `M`: `received(chan, wrap)` an endpoint whose next operation is `recv`, ready once a value its peer sent waits in the session; `offered(chan, wrap)` one whose next is `offer`; `returned(handle, wrap)` a task's handle at `End`, ready once the body has returned; `after(duration, message, wrap)` a timer; `readable(value, wrap)` and `writable(value, wrap)` an `io.Pollable` value, which answer the value back in an `Unregistered` when the system refuses to watch it; `signal(signal, wrap)` and `signal_with(share, wrap)` an operating-system signal. Each answers a copyable `Registered[T]` key. `next()` waits and delivers one ready source wrapped, the earliest signalled, or `.None` at once from an empty set; `take(key)` hands a registration back in its own type whether or not it is ready, and `take_if_registered(key)` only while it is not; a key whose registration was delivered, taken or closed, or that names another set, answers `.None`. `close()` answers a `Vec[M]` of what is still registered. Nothing registered is performed or lost: an endpoint taken back is at the state it was registered at with its peer's value still in the session, and a timer's message comes back unfired. A set is linear and is not `Owned`, `Shareable` or `Isolated`, so no session sends it and no owning task holds it: it stays with the task that opened it, or moves into the body of a task that task starts. Inside a simulation its timers run on the virtual clock and its session registrations wait for simulated tasks. |
| [index](index/index.lin) | Index, FromEnd, `collection[index]`, `collection[^1]` | Index projections identify places; a reader can inspect or mutate the same element. |
| [cmp](cmp/cmp.lin) | Equatable/Comparable; Equivalent/Ordered; [their implementations for arrays](cmp/array.lin) | Partial comparison and total-order promises differ. An array `[T; n]` compares element by element wherever `T` does. Algorithms needing total order should require Ordered, as `Vec.sort` does; Float64 and Float32 are only Comparable, so floats sort with `sort_by(Float64.total_less)`, IEEE 754's total order. |
| [convert](convert/try_from.lin) | TryFrom and TryInto, [From and Into](convert/into.lin), and numeric conversion syntax | TryFrom observes its source and returns Option, supplying TryInto automatically; From consumes its source and returns the destination directly, supplying Into automatically. All four are in the prelude and all are explicit. `Target(value)` performs a primitive numeric conversion; `Target?(value)` is reserved for newtype construction. Bool is not numeric. |
| [default](default/default.lin) | Default, derived Default | `Default.default()`, or `UInt8.default()` through the type, builds the value a type starts from: zero, false, empty text, None, and a struct whose fields all have defaults when derived. Owning collections do not implement it, because they need an allocator the caller chooses. `http.Limits` and `json.ParseLimits` default to their standard limits; `http.Limits { connections = .Some(1), ..http.Limits.default() }` changes one and keeps the rest. |
| [num](num/num.lin) | [Moments](num/statistics.lin), [floating comparisons](num/comparison.lin), [XorShift64](num/sampling.lin), Matrix, matrix, dot, hadamard; Mappable; Additive (zero, add), Multiplicative (one, multiply) | `WindowCover.new(size, width)` covers a sequence with full-width windows and rejects zero width or a shorter sequence. `cover.at(i)` returns the start and number of already covered prefix elements to skip, or `None` past `cover.length()`. `Moments.new()` starts a streaming Float64 accumulator. Feed finite observations with `&m.add(x)`. Count and mean start at zero. Welford updates preserve small differences at large offsets. `compare_f32` and `compare_f64` report exact bits, promoted absolute and relative errors, and finite ULP distance. `absolute_close_f32` uses native Float32 subtraction; `compare_f32_slices` compares equal-length samples promoted to Float64. `Difference.new(absolute_tolerance)` starts an allocation-free ordered comparison with squared reference/error sums, first worst index and explicit nonfinite/threshold-failure counts. `sample_variance()` uses n − 1 and returns None below two observations. `population_variance()` uses n, returns None for an empty population and zero for a single finite observation. `matrix(nested_rows)` constructs an inline fixed-size value with tuple-key element access and conditional element copying/settlement. Numeric matrices support matrix/vector products, scaling, addition, subtraction and negation; `dot` contracts arrays and `hadamard` multiplies corresponding matrix elements. Additive and Multiplicative are implemented for every integer type, Float32 and Float64; `Sequence.sum` and `product` use them. Integer addition and multiplication are checked, so they trap on overflow as `+` and `*` do. `use num.Mappable` adds `values.map(body)` to fixed arrays of Copyable elements: it visits elements in order and returns an independent array of the same shape, without heap allocation. Ordinary and SIMD-requested arrays share the same implementation and scalar body. Numeric fixed arrays support elementwise scalar operators and component swizzles without an import; see [Numerical values](../docs/learn/16-numerical-values.md). |
| [simd](simd/memory.lin) | load_partial, store_partial | Checked active-prefix memory helpers for ordinary arrays. Both declare `where requires(active <= lanes)`: a provably false count is a compiler error, while a dynamic count is checked at function entry. Span-length checks remain independent. `@simd [T; N]` requests vector lowering while retaining array construction, bounds, ownership and library signatures. |
| [scalar](scalar/float.lin) | Float64.sqrt, floor, ceil, trunc, round, pow, sin, cos, ln, exp; Float32.exp, ln; abs/is_nan/is_finite; integer bounds | Float64 math returns Float64, with defined NaN and infinity results. Float64.round uses ties to even. Float64 transcendental precision follows the platform math library. Float64 [Display and Debug](fmt/float.lin) print the shortest decimal that reads back as the same value: fixed notation from 1e-6 up to 1e16 and an exponent outside that range; Nonfinite values print as `inf`, `-inf` and `NaN`. Float32 provides portable natural exponential and logarithm operations and prints the shortest decimal that reads back as the same Float32. Both have `to_bits`/`from_bits`, which keep every bit, and `total_less`, IEEE 754's total order (-NaN, -inf, negatives, -0.0, 0.0, positives, inf, NaN); every NaN arithmetic produces is the positive quiet NaN, and negation flips its sign. |
| [mem](mem/allocator.lin) | [replace](mem/replace.lin), system, Allocator, Buffer; Arena; [Vec](mem/vec.lin), [Vec.sort and sort_by](mem/sort.lin); [Closure](mem/closure.lin); [Carried](mem/carried.lin); [TestAllocator](mem/test_allocator.lin); [SharedTestAllocator](mem/shared_test_allocator.lin); [filled](mem/filled.lin) | Allocator requires Copyable. `mem.replace(&slot, replacement)` installs the new owned value and returns the previous one for explicit settlement. Vec.new and Vec.new_in create an empty vector without allocating; growth is fallible. Ordinary vector reserve moves the live prefix at once, preserving element ownership and dependencies; allocation refusal keeps the original vector intact. System-backed buffers and vectors require explicit settlement; arena-backed containers may be discarded when their elements are discardable. Buffer release uses its stored allocator. `mem.filled(value)` builds a `[T; n]` of n copies of a Copyable value. Vec.filled repeats a Copyable value; Vec.from_fn constructs elements by index, including Linear elements. Both allocate exact capacity before initialization when the count is nonzero. Vec.append_slice copies Copyable, Owned elements out of a slice after reserving room for all of them, and keeps nothing of the slice. `v.split(at, body)` lends `body` the two sides of the vector as `inout` views, `left` holding the first `at` elements and `right` the rest; indexing a view (`left[0] = x`) reads or assigns an `Owned` element in place and traps past its length. Either view can split again with the same callback form. Joined tasks can take exclusive lends of separate views and must close before the callback returns. `v.first()` and `v.last()`, on a Vec or a Slice, borrow the first or last element, or answer None when there is none. Vec.push returns the rejected value on allocation failure; remove transfers an element and shifts the later ones; pop transfers the last element without shifting; drain consumes the vector and hands its elements over first to last; truncate and clear release trailing or all elements, last first, and keep the capacity; finish consumes the vector and succeeds only if it holds nothing. `sort` orders `Ordered` elements ascending and `sort_by(|left, right| ...)` by a comparison that answers whether `left` comes first; both are stable, reorder the vector in place, allocate nothing and cannot fail, and make O(n log n) comparisons and O(n log² n) swaps. A comparison that is not a strict weak order, such as `<` on floats with NaN among them, leaves the same elements in an unspecified order. A Slice is a read-only view and is not sorted; collect into a Vec. A fixed array has no `sort` either: copy its elements into a Vec, with `collect` or `Vec.from_fn`. `Arena.open(parent, size)` takes `size` bytes from the parent when they are at most 64 KiB or the parent is another arena's handle (whose `reclaims()` answers false: a buffer disposed into an arena comes back only at its rewind), and otherwise a 64 KiB first chunk and further chunks only as reservations need them, each at least the reservation and twice the chunk before it, or the rest of the arena when that is less; either way the arena hands out at most `size` less eight bytes, and a parent refusing a chunk refuses the reservation that needed it with `Oom.Exhausted`. A reservation lies within one chunk. Arena.rewind takes back everything an arena handed out, zeroing only the bytes that were used, and gives every chunk but the first back to the parent. Arena and TestAllocator are `@unshareable`: acquiring through a handle writes the arena's cursor, and acquiring through a test allocator's handle writes its counts, each under a `read`. A Handle borrows its arena and a `TestHandle` its log, so neither, nor anything holding one such as `Vec[T, mem.Handle]`, is `Shareable`. Closure.open moves a closure, function or function value into bytes from the system allocator, and Closure.open_in into bytes from an allocator the caller names, so callables with different captures share one `Closure[fn(...), A]` type; a closure requires a releasable callable, allocates nothing for a lambda that captures nothing, and must be released where its allocator's buffers must be; in an arena it may be dropped, so a callable kept there captures nothing that must be released. A `Carried[H]` field makes the value holding it carry every dependency an `H` may carry, the places a callback reads and the places it holds lent `inout`, without storing an `H`: it is zero-sized, Copyable and Discardable, so the holder's declaration decides whether the holder may be copied or dropped, and the holder's constructor gives it the dependencies with a contract such as `where carries(body)`. A `phantom` parameter carries nothing, so a type that keeps a callback's lends after the callback has run holds a Carried field. `TestAllocator.open(backing, fail_at: .None)` (reached as `testing.TestAllocator`) takes its counts and every allocation its `handle()` makes from the caller's backing allocator, which may be `mem.system()` or an arena handle; `fail_at: .Some(n)` refuses the `n`th acquisition, counting from one, and `fail_at(.Some(n))` or `fail_at(.None)` changes that later, so a test can walk each allocation-failure path. It counts any number of acquisitions, answers `attempts()`, `acquired()`, `disposed()`, `outstanding()` (acquired and not disposed), `live_bytes()` (the bytes of those), `peak_bytes()` and `all_disposed()`, and records rather than judges: the compiler holds each buffer to its backing's obligation, so a buffer from the system allocator is disposed and one from an arena may be dropped, and a test that wants every buffer given back asserts `outstanding()` is zero. Releasing it ends the counts; over a backing that reclaims each disposed buffer, a buffer still live then is a broken invariant of the compiler or the runtime, and stops the program saying so. `SharedTestAllocator.open(backing, fail_at:)` keeps the same counts in an owning task, so its `SharedTestHandle[H]` is `Shareable` whenever `H` is and may be handed to code that allocates from several tasks at once, such as `http.serve_in`; opening it starts that task and fails with `task.PrepareError` when it cannot. Besides `fail_at` it refuses every attempt from the `n`th on with `fail_from(.Some(n))`, and by size with `fail_size_at(size, n)`, the `n`th acquisition of exactly `size` bytes after the call, or `fail_size_from(size, n)`, every one from that on. |
| [hash](hash/hash.lin) | Hash, Hasher; structural Hash derivation; Hash for arrays; Sha256, sha256 | Keys require Equivalent equality and equal keys must hash alike. Integer, Bool, unit, Str and owned String keys are supported, and tuples of them. Hashing is noncryptographic; digests are not persistent identifiers. |
| [collections](collections/map.lin) | Map.new, Map.new_in, get, insert, update, merge, upsert, remove, entries, drain | Empty construction allocates nothing. Lookup/iteration borrow the map. Replacement returns the prior complete entry; insertion refusal returns both incoming fields. Upsert reserves before constructing a missing entry and updates existing values without allocating. Drain transfers owned entries; Release requires releasable keys and values. |
| [release](release/release.lin) | Release, Settle, discard | An optional explicit consuming capability. Deriving it does not schedule it. `Settle` reduces a failure that holds an owned value to its reason; import `std.release` to implement it. |
| [net](net/listener.lin) | listen, serve, Acceptor, Listener, Connection, connect; Address (loopback, any, v4, parse), AcceptSchedule, Backlog; [resolve](net/address.lin) | Listener and Connection are linear: close consumes and reports failure, Release makes one best-effort close, and a path that does neither is refused. A listener, connection or file closes with its own `close()`, which needs no import; generic code closes one through `io.Close`. Accept through `use net.Acceptor`, which refines `io.Close`. A connection is an io.Reader, ByteWriter and Writer, so the buffered reader and writer wrap it and return it through abandon and finish. `net.listen(address)` queues 128 connections; port 0 asks for any free port. `net.serve(listener, &handler, connections: .None)` accepts from any Acceptor and calls the handler once per connection with `sink connection` and the peer's address, one connection at a time, so a slow client holds up those queued behind it. The handler owns the connection and closes it, reports its own failures, and may be a closure that keeps state across connections: `var handler = inout [sink visitors = UInt64(0)] \|sink connection: net.Connection, peer: net.Address\| { ... }`, read back with `handler.into_captures()` once serve returns. A reset or exhausted accept is retried after a growing pause, any other accept failure ends serving with `ServeError.Accept`, `connections: .Some(n)` ends it with `Ok` after n connections, and the listener is closed on every exit. TCP and HTTP serving share `net.AcceptSchedule`, which owns the accepted count, connection limit and 5 ms to one second retry backoff. `schedule.attempt(&listener)` answers a connection, a retry with its pause, a terminal failure or `Done` at the limit. The caller retains listener ownership and settles each connection. `net.scripted(listener, script, close_failure)` makes a `ScriptedListener` for tests, an `Acceptor` that reports the failures its script names, one per accept, before accepting from the real listener. `connect(address, deadline:)` and `listener.accept_by(deadline)` fail as `TimedOut` once their `time.Deadline` passes; `time.never`, `connect`'s default, waits as long as it takes. `connection.set_deadline(deadline)` bounds every later read and write by one deadline, so a client hands the deadline it connected with to the whole exchange; `set_read_deadline(deadline)` bounds reads alone. `set_timeouts(read_ms:, write_ms:)` bounds each operation's own wait separately, zero for none, and an operation ends at whichever of its timeout and the deadline comes first. A read or write past its deadline answers `TimedOut` and leaves the connection usable. `net.resolve(host, port)` answers the first IPv4 address the system's resolver gives a host name; a dotted address answers itself and `localhost` comes from the hosts file, so neither needs the network. It blocks the task's thread while the resolver works, fails as an `io.IoError` of operation `Resolve` (`NotFound` for a name with no IPv4 address), and inside `io.Simulation.run` resolves only dotted addresses. |
| [tls](tls/stream.lin) | [ClientConfig, ServerConfig, Verify, ClientAuth, ConfigFileError, max_pem_bytes](tls/config.lin); Stream, Transport, OpenFailure, StreamWriter; [TlsError, Refusal, Reason](tls/error.lin) | TLS 1.2 and 1.3 through rustls. `tls.ClientConfig.open(verify:, roots:, certificate_chain:, private_key:, alpn:)` and `tls.ServerConfig.open(certificate_chain, private_key, client_auth:, client_roots:, alpn:)` build a linear configuration from PEM text, and `open_files` reads the same from paths, at most `max_pem_bytes` each. `verify: .System` (the default) checks a server against the operating system's roots, through the Security framework on macOS and the distribution's bundle on Linux, or, given `roots`, against those PEM roots alone, as for a private certificate authority; `.Insecure_AcceptAnyCertificate` accepts any certificate. A client presents `certificate_chain` and `private_key` for mutual TLS; a server asks for one with `client_auth: .Optional` or `.Required` and verifies it against `client_roots`. `alpn` is a comma-separated list in preference order. Each configuration keeps up to 256 sessions for resumption. `tls.Stream.connect(config, transport, server_name)` and `accept(config, transport)` run the handshake over a `Transport`, which `net.Connection` implements, and answer a linear `Stream` or an `OpenFailure` handing the transport back; `connect` and `accept` take `deadline:` (`time.never` by default), which fails a handshake still running as `TimedOut`; `accept_later` and `accept_later_in` leave the handshake to the first read, bounded by `set_handshake_deadline`. Bytes after the peer's close_notify are ignored. A stream is an `io.Reader`, `ByteWriter`, `Close` and `Pollable`; `close` sends close_notify and closes the transport, `finish` hands the transport back after close_notify, `abandon` without it. `alpn_protocol()` and `resumed()` report the handshake. Opening and `read_plain`/`write_plain` fail with `TlsError`, a `Refusal` naming the `Reason` (`Expired`, `UnknownIssuer`, `WrongName`, `PeerRefused`, `NoCertificate`, `NoProtocol`, `Truncated`, ...) and rustls's code; through `io.Reader` it is `TlsError.io_error()`, by category. A program that never builds a configuration links no rustls code. `http.serve(..., tls: .Some(borrow config))` serves HTTPS ([ADR 0300](../docs/adr/0300-tls-runs-over-rustls-linked-into-the-runtime.md)). |
| [time](time/time.lin) | now, sleep, Timestamp, Date, Weekday, is_leap_year, days_in_month, dates_in_year, Instant, Duration, Deadline, never, Backoff; Timestamp.http_date, Timestamp.date | `now` reads the wall clock as a UTC Timestamp that displays in RFC 3339; `Date.new(year, month, day)` checks a Gregorian date from year 0000 through 9999, with `weekday().name()`, `day_of_year()` and date display. `dates_in_year(year)` returns an allocation-free iterator over all dates in a supported Gregorian year, or `None` if the year is invalid. `Timestamp.date()` extracts its checked UTC date; `Instant.now` reads the monotonic clock, and `since`/`elapsed` measure a Duration. `Duration.checked_from_milliseconds(value)` and `checked_from_seconds(value)` answer `None` for a length beyond UInt64 nanoseconds; the direct constructors retain their trapping arithmetic. Network and HTTP time limits treat zero or an unrepresentable duration as no bound. Duration display selects ns, µs, ms, s or whole minutes with an exact remainder (`1min30.125s`); benchmark reports share this unit selection while preserving fractional per-iteration averages. `sleep` blocks for at least a Duration on the monotonic clock, sleeping again after an interruption for what remains. A clock the system cannot read panics. A `Deadline` is an absolute moment on the monotonic clock, or `time.never`: `Deadline.after(duration)` makes one from now, `remaining()` answers the time left (zero once passed, `None` for never), `expired()` whether it has passed, and `earlier(other)` the nearer of two. One deadline is made for a whole piece of work and passed explicitly to each wait in it (`net.connect(address, deadline:)`, `listener.accept_by(deadline)`, `connection.set_deadline(deadline)`), which fails as `TimedOut` once it passes, so every step shares one budget. `Backoff.new(first:, longest:)` spaces the attempts of a retry loop: `next_pause(deadline)` answers the first pause, then double the last up to the longest, and `None` once a pause would end past the deadline, so the loop stops while there is still time to report why; `reset()` starts again from the first. `stamp.http_date()` displays a Timestamp as an HTTP date, `Sun, 06 Nov 1994 08:49:37 GMT`, as `Expires` is written. |
| [uuid](uuid/uuid.lin) | Uuid.v4, v7, parse, nil, max, from_bytes, bytes, ascii, version, variant, timestamp; Variant, ParseError | RFC 9562 identifiers. `Uuid.v7()` puts the wall clock's milliseconds since 1970 in the first 48 bits and 74 random bits after the version, so identifiers made in different milliseconds sort by time; two made in the same millisecond are in either order. `Uuid.v4()` is 122 random bits. Both read the operating system's random source and allocate nothing, and both panic when it cannot be read, as `time.now()` does for a wall clock that cannot; `v7` also panics for a wall clock set before 1970. Display and Debug write the 36-byte lowercase form, which `ascii()` returns as a fixed array without allocating, and `Uuid.parse` reads it back in either case, refusing other text with a `ParseError` that names its length or the offset of the first byte that does not fit. `Uuid` is copyable, `Equatable`, `Hash` and `Comparable` in byte order, so it can key a `Map` and v7 identifiers sort by when they were made. `timestamp()` answers a v7 identifier's moment to the millisecond and `None` for any other version. |
| [log](log/log.lin) | Logger, to_stderr, Level, LogError, field, and; Sink, Fields, Visitor | A Logger writes leveled lines with key–value fields to a Sink the caller chooses, building each in a buffer from the caller's allocator and writing it whole. Logging reads the logger, so a logger to standard error copies freely; one that owns a file moves and is released. A line below the minimum level costs one comparison. `log` reports a line that could not be written; `debug`, `info`, `warn` and `error` drop it. A field borrows its value. |
| [ffi](ffi/bytes.lin) | bytes, bytes_of, Bytes; [CTextList](ffi/c_text_list.lin).get; [CString](ffi/c_string.lin).open, open_in, text; [CText](ffi/c_text.lin).to_owned, to_owned_in, copy_bytes, copy_bytes_in, length, is_null; [Errno](ffi/errno.lin).value, failed_at, failed_when | Only a module its root grants `extern` may import it, and that module publishes none of its types. `bytes_of` lends the native bytes of initialized UInt8 or UInt32 elements. `Bytes` and `CText` carry what they view, so a `borrows` or `carries` contract keeps the owner alive while C may read it. C's text is read only by copying: `to_owned` checks UTF-8 and reports a null pointer as `.Err(.Null)`; `copy_bytes` trusts the length C gave. `CString` refuses text holding a NUL. An `extern` answering `Errno[R]` returns `R` from C with the `errno` read right after the call, reachable only through `failed_at` or `failed_when`. |
| [openapi](openapi/document.lin) | Derive `http.Api` and `openapi.Describe` on a service trait. `openapi.generate` builds a typed document from the HTTP operations. Inspect its schemas, render it with `json()` or `yaml()` and optionally publish the bytes through `http.Docs`. Supports mixed path, query, header, cookie and body bindings, repeated queries, typed responses and domain failures. |
| [http](http/serve.lin) | serve, Router, Handler, MadeHandler, [Endpoint, JsonTransform, text_to_json, json_to_json, text_to_json_result, json_to_json_result](http/endpoint.lin), Observer, Event, Request, RequestBody, Response, Error, Shutdown; Extract, Path, Query, Json, Form, Params, ParamValue; text, html, redirect, json, bytes, status, stream, error; logged; with_request_ids, with_request_ids_in; [Client, ClientRequest, ClientResponse, ClientLimits, ClientError, ClientJsonError](http/client.lin); [LinkPages, next_link](http/pagination.lin); [Url, UrlError, resolve_url, resolve_url_in, ResolveError](http/url.lin); with_state; [TestExchange, TestRequest, expect_response, expect_handler_error, expect_request_error](http/test_exchange.lin); listen_and_serve, listen_and_serve_in, listen_and_serve_with, listen_and_serve_with_in, serve_in; serve_cgi, serve_cgi_in, CgiError; Cookie, SameSite, CookieError; [percent_encoded, percent_decode, percent_decode_in, PercentError](http/percent.lin) | `ClientRequest.with_path_segment`, `with_path_segments` and `with_query` append percent-encoded components; `with_scoped_bearer(origin, token, allow_plaintext:)` scopes the replaced credential; `Client.read_json` settles a bounded response and preserves read or decode errors; `LinkPages` follows bounded next links using a request factory, retains only the next URL, and retains a terminal failure so subsequent `next` calls repeat that failure instead of reporting exhaustion or retrying. A handler with extractors is a named function whose parameters are an optional `inout` state, up to six extractors and a read-only request last; a handler without extractors instead takes request metadata followed by an exclusive `inout RequestBody`, and returns `Result[Response, Error]`; `Router.route` reads each extractor (`http.Path`, `http.Query`, `http.Json`, `http.Form` or a type of its own that implements `Extract`) in parameter order, answers the first refusal with its status, and releases what it read, last first, and `route_raw` registers a closure or a function of the state, request metadata and an exclusive body that reads its own inputs with `request.extract[T]()`; `text_to_json(transform)` and `json_to_json(transform)` adapt stateless typed transformations into endpoints without an application-specific request wrapper; `with_state` owns the state and lends it down through every middleware to the route that answers, and releases it with the server. Requests are served from one arena carved from the caller's allocator: each request head is read into it, the handler builds its response in it with `request.allocator()`, and it is rewound once the response is written, so a handler releases nothing. A raw handler reads the body through its exclusive `RequestBody[P]`, bounded by `Limits.max_body_bytes` and the request deadline. A typed endpoint with extractors materializes the body once before extracting its inputs. `&incoming.read_all(request)` and `&incoming.text(request)` materialize and cache the remaining body, excluding bytes already consumed by incremental reads, reporting allocation, input and truncation failures; repeated calls read the cached data. `read_some` consumes the stream incrementally. The server drains unread body bytes before serving another request on the connection. A test sends a request to a handler without a socket through [`TestExchange`](http/test_exchange.lin): `http.TestExchange.open(limits:)` opens the arena `serve` gives one request, of `limits.request_arena_bytes` over the system allocator (`standard_limits` when none are given), and `TestExchange.open_in(allocator, limits:)` carves it from another allocator, as `serve_in` does; `exchange.request(method, target, body:, content_type:)` builds a `TestRequest` in that arena as a client sends it, held to the same limits (a body is sent with its `Content-Length` and one past `max_body_bytes` is refused with 413, as `serve` refuses it; a malformed method or target is refused with `RequestError`; a `Host` is sent only when the test adds one); `&sent.add_header(name, value)` adds a header under those limits; `sent.request()` is the `Request` a handler reads, whose body is read through the handler's `RequestBody`, as a served one is; and `&sent.send_to(&handler, &state)` calls the handler as `serve` does. The response lives in the exchange's arena and may view the request, so it is read before either is released; both are released with `defer`. `?` turns the library's errors into the status that answers them. `stream` writes a body through a BodyWriter after the head is sent, from a closure that may capture what its handler computed. `listen_and_serve(address, make_handler, limits:, policy:)` opens the listener, serves on as many tasks as `policy` allows (`.Threads(128)` by default), each building its own handler with `make_handler`, which returns a handler or, when building one can fail (a task that opens its own database connection), a `Result[H, E]` (`MadeHandler` names both), accepts nothing until every task has made its handler and ends with `ServeError.Handler(E)` when one could not, announces its bound address as `Event.Listening` to the handler of one serving task once every task has made its handler (`http.logged` logs it), calls `make_handler` once per serving task and for nothing else, joins every serving task, closes the listener and releases the handlers on every exit, and fails with `ListenAndServeError[E]` (`Listen(NetError)`, or `Serve(ServeError[E])` for what ended serving, where `E` is the factory's error and `Never` for a factory that cannot fail, the default `http.ServeError` written alone names); it announces the address once serving can begin, so a server that refuses its limits logs no `listening` line. `listen_and_serve_with(address, make_handler, state, ...)` keeps `state` in an owning task, passes `make_handler` a `task.Client` of it for each serving task, and returns the state once every task has been joined, which the caller releases. `policy: .Sequential` serves one connection at a time, on the caller's Io, with one handler `make_handler` builds. Every form takes `tls: .Some(borrow config)`, a `tls.ServerConfig` serving reads and the caller closes once it returns, and then serves HTTPS: each accepted connection's handshake runs on the serving task that answers it, at its first read, and a connection whose handshake fails is closed. Each exchange's memory comes from the system allocator, and each `_in` form (`listen_and_serve_in(parent, address, make_handler, ...)`) carves it from `parent`, which every serving task reads, so it must be `Shareable`. A program that opens its own listener calls `serve(listener, make_handler, limits:, policy:)`, or `serve_in(parent, listener, make_handler, ...)`. Each serving task takes a 4 KiB buffer from the parent before accepting, which each 503 discards the unread request into, and serve ends with `ServeError.Memory` when any task's buffer is refused. serve owns the listener and closes it on every exit; one failed connection never stops it, and it writes no log of its own: each exchange is reported through `Observer`, which every handler ignores unless it implements it, and `http.logged` logs them. `with_request_ids(handler)` gives each request an id: the first `X-Request-Id` the client sent when it is 1 to 128 bytes of visible ASCII, otherwise a new version 7 UUID that each serving task makes on its own. The handler reads the id as the request's `X-Request-Id` header (every other one the client sent is removed), the handler's response or refusal carries it, and, placed outside `logged`, the id appears in the logged line as `request_id=`, read from a field only this middleware sets; it keeps two buffers for the rebuilt request, from the system allocator or from the one `with_request_ids_in(allocator, handler)` takes, which keep the size of the largest head seen, and answers 500 without an id when they cannot grow. `request.cookie(name)` returns the first cookie of that name (case-sensitive) from the `Cookie` headers, percent-decoded into the request's arena, as `Result[Option[String[mem.Handle[P]]], mem.Oom]`; a value that is not percent-encoded UTF-8 reads as `None`, since `set_cookie` never writes one and refusing it would lock the visitor out until it expires. `request.cookies()` walks the `name=value` pairs in arrival order without allocating, each value as sent; whitespace is ignored, a malformed pair is skipped and quotes around a value are dropped. `&response.set_cookie(name, value, path:, domain:, max_age:, expires:, secure:, http_only:, same_site:)` adds a `Set-Cookie` header (attributes left out unless given, `max_age` in seconds, `expires` a `time.Timestamp` written as an HTTP date), writing the value, which may be any text, with `percent_encoded`, whose output is within the RFC 6265 cookie octets, and refuses with `CookieError` a name that is not a token, a path not starting with `/` or holding a space, `;`, a control byte or anything outside ASCII (percent-encode it), a domain that is not letters, digits, `-` and `.`, `SameSite=None` without `secure`, a name starting with `__Secure-` without `secure` or with `__Host-` without `secure`, with a domain or with a path other than `/` (the prefixes match in any case), and an `expires` before 1601, which browsers ignore; it renders the header once into the response's allocator, and running out of room is `CookieError.Allocation`. `clear_cookie(name, path:, domain:, secure:)` expires one; pass the path and domain it was set with, and `secure: true` for a prefixed name. A `CookieError` propagated with `?` answers 500. `serve_cgi(handler, state:, limits:)` answers the one request a web server started the program for as a CGI/1.1 program ([cgi.lin](http/cgi.lin)): the request is built from `REQUEST_METHOD`, `PATH_INFO` (encoded again into the target), `QUERY_STRING`, `CONTENT_TYPE`, `CONTENT_LENGTH`, and every other `HTTP_*` variable, read as bytes (the first of a repeated variable is read; a method, query or header that is not UTF-8 is refused with 400 and a path that is not is encoded byte by byte), and the body from `CONTENT_LENGTH` bytes of standard input alone, held to Limits and refused with the statuses a connection's request would be; `SERVER_PROTOCOL`, `HTTP_TRANSFER_ENCODING` and `HTTP_CONTENT_LENGTH` are not read, and a response's `Status` header is refused as a framing header is; the response goes to standard output headed by a `Status` header, and each exchange is reported through `Observer` as `serve` reports it. It returns the state, or `CgiError.NotCgi` without writing when `REQUEST_METHOD` is unset and `ArenaTooSmall` when the limits need a larger arena; `serve_cgi_in(allocator, handler, ...)` carves the arena from another allocator. `http.percent_encoded(text)` borrows text and displays it with every byte but the RFC 3986 unreserved ones (ASCII letters, digits, `-`, `.`, `_`, `~`) written as `%XX` in capitals, allocating nothing, so `"/notes/{http.percent_encoded(title)}"` is safe in a path segment, a query value and a cookie value. `http.percent_decode(text)` and `percent_decode_in(allocator, text)` read `%XX` in either case back into a `String`, keep `+` as `+` (a space only under form encoding, which the query and form decoder apply with the same routine), and refuse with `PercentError`: `Escape(offset)` for a `%` not followed by two hexadecimal digits, `Encoding` for decoded bytes that are not UTF-8, `Allocation` for a refused allocation; `?` in a handler answers 400 for the first two and 500 for the last. [`Status`](http/status.lin) names the common statuses, `SeeOther` (303) among them for answering a posted form with a `Location` the browser fetches with `GET`, and `Other(Code)` any other three-digit code; two statuses are equal when their codes are. |
| [testing](testing/testing.lin) | assert, assert_eq, assert_ok_eq, assert_err; allocated; Recorder; each_allocation_failure, refused, skip, oom_is_a_refusal; TestAllocator, TestHandle, SharedTestAllocator, SharedTestHandle | A test, `test "what it checks" { … }`, may omit its return type; `?` on an assertion fails the test. assert checks Bool; assert_eq compares complete Equatable + Debug values and reports both sides. Give assertions a useful message; `Recorder.of(bytes)` records formatted output into a buffer from the system allocator, and `Recorder.of_in(allocator, bytes)` from the caller's, so a test can inspect it without pretending to expose owned Str. `allocated(result, message)` takes the `Result[T, mem.Oom]` of an allocation the test needs and answers `Result[T, Failure]`: the value, or a refusal carrying `message` for `?` to hand on, so a refused allocation fails the test by name instead of stopping the program as `unwrap` does. It takes no other error type, so a failure that is not a refused allocation is never reported as one; a failure that hands a value back is settled first with `.settled()` where that is safe, and one that is not (a `BufferOpenFailure` over a borrowed descriptor) keeps a `let … else` of its own. `each_allocation_failure(backing, body, is_refusal)` runs an `inout fn(allocator) -> Result[(), E]` body, which may change a place it is lent `inout`, over logs opened from `backing` once to count its allocation attempts, then once per attempt with that allocation refused, and returns the attempts it walked; the unrefused run must succeed and attempt at least one allocation, and a refused run may complete when the refusal was optional or return an error `is_refusal` accepts, so any other error, such as a failed assertion, fails the walk. A body that asserts hands each allocation on with `testing.allocated(...)?`, or reports a refusal of another error type with `testing.refused(...)`, and passes `testing.Failure.is_refusal`. A body whose only error is `mem.Oom` passes `testing.oom_is_a_refusal`, which takes nothing but `Oom`, so an asserting body cannot pass it and have its assertions bind only the unrefused run. Which variants of a library error type are refusals is that library's own classification, so the per-type `is_refusal` methods are internal, and a caller outside the library names one of these two instead. TestAllocator, TestHandle, SharedTestAllocator and SharedTestHandle are mem's, re-exported here so a test finds them beside the assertions that use them; the shared pair is the one to hand to code that allocates from more than one task, such as a server under test. |

Float32 matrices support `sum_axis_blocked(axis, block)` for an explicitly grouped sum.
Each consecutive block and the partial sums use ordered Float32 addition.
Empty or unaligned extents fall back to the ordered fold. GPU pending matrices
offer `then_sum_axis_blocked`, and retained inputs offer `sum_axis_blocked`.
These forms keep intermediate sums resident and preserve dependency failure
propagation. The grouping can change the result bits relative to the generic
seeded fold. Ordinary and compensated sums retain their respective orders,
initial values and exceptional-value contracts on every backend.

A signature spells out a fact the programmer decides: which allocator a
container takes memory from, whether an argument is lent with `inout` or given
away with `sink`, and which parameter a result borrows from or carries.
Repetition that proves nothing is removed instead: a call infers what has one
possible answer, and a container's allocator parameter defaults to the system
allocator, so `Vec[Str]` is `Vec[Str, mem.SystemAllocator]`. A declaration that
declares an allocator parameter of its own writes the allocator of every type
that has one ([T-DefaultedAllocator]), and so does every public signature of
the library: a system form's result is written `String[mem.SystemAllocator]`
rather than `String`, and an `impl` whose members serve the system allocator
names it in its head, so a caller reads the restriction where it is made.
Ceremony that carries an ownership proof stays; incidental repetition goes.

The same rule names the system allocator by name rather than by argument. A
constructor or function that allocates has a system form and an `_in` form:
`Vec.new()`, `io.BufferedReader.open(capacity:, reader:)`, `"tea".to_owned()`,
`fmt.render_owned(value)` and `json.parse(text)` use the system allocator, and
`Vec.new_in`, `BufferedReader.open_in`, `to_owned_in`, `render_owned_in` and
`json.parse_in` take the allocator first. An allocator built over a backing,
such as `mem.Arena.open(backing, size)` or
`testing.each_allocation_failure(backing, ...)`, keeps its backing argument.

Parameter names are part of APIs: `text.slice(from: 0, to: 3)` explains the
two bounds, while `text.length()` needs no extra label. Callback implementations
choose their own parameter names: `|sink parcel|` can satisfy a signature whose
parameter is called `item`. Named calls through a callable use its contextual
interface labels; direct calls retain the function's declared labels. Types,
conventions, defaults and ownership effects still have to satisfy that interface.

Defaults must be constant expressions in the supported constant-expression model.
Literal-backed text, integers and booleans are supported; generic-value and
parameter-dependent defaults are not available. Do not
invent a default capacity, error policy or resource merely to make an argument
optional.

An arena handle borrows its arena. Buffers retain the allocator used to
create them, and their `release()` dispatches through that allocator. Keep an
Arena alive until its handles, buffers, vectors and text have had their last use.
Copied owned text can outlive the input it copied; a `Str` view still observes
its backing owner.

Line reads preserve raw pending bytes after allocation, input, encoding or limit
failure. Inspect or take those bytes, resume an incomplete record, discard under
a byte budget, or abandon the reader. Taking pending bytes disables resume;
discard still remembers whether the failed record's delimiter was consumed.
Prompts write and flush stderr before reading the supplied buffered stdin, also
under redirection. `prompt_with` accepts a supplied reader and writer.

The [log filter](../examples/log_filter.lin) demonstrates bounded borrowed lines
and explicit output settlement. The [config editor](../examples/config_editor.lin)
keeps parsed views in an input owner, renders owned output, and saves atomically.
Its batch stdin mode never prompts from the same consumed stream.

Set collections, HTTP clients and TLS are not provided. The HTTP server
keeps HTTP/1.1 connections alive through a dispatcher, on as many joined
serving tasks at once as its policy allows, each with a handler of its own.
Idle connections hold registrations instead of serving tasks.
`policy: .Sequential` serves ready connections on the caller's Io.
Only a module that its root's `linea.json` lists under `"extern"` may declare
`extern` functions. The standard library's manifest lists the seven modules
that call the runtime:
`{ "kind": "library", "name": "std", "extern": ["fmt", "fs", "io.core", "mem", "net", "scalar", "time"] }`.
That manifest is also what makes this directory the standard library, so
`linea check std` and `linea test path/to/std` compile it as itself from any
working directory.

HTTP serving functions accept `on:` for newly started workers and owning tasks.
The default inherits the caller's Io; `.Threads(128)` still bounds how many
serving tasks run at once, whether they are threads or fibers on a loop's
carriers. `.Sequential` serves inline on the caller's Io, so `on:` does not
move its dispatcher or handler to another loop. Fiber socket and session waits
let another fiber run; regular files and blocking foreign calls still hold the
carrier while they run.

## Derive structural traits

Put a shared structural implementation beside its type with an attribute:

```linea
@derive(Equatable, Equivalent, Comparable, Ordered)
struct Version { major: UInt8, minor: UInt8 }
```

The [release comparison](../examples/release_comparison.lin) uses this complete
request. Prerequisites stay explicit: Equivalent and Comparable both require
Equatable, while Ordered requires both. Comparison follows field-declaration
order, so major versions take priority over minor versions. Reordering fields
changes that comparison. Keep handwritten implementations when domain equality
or ordering differs from the representation; Float64 fields cannot promise total
order through Ordered.

`@derive` may join policies in a group, such as
`@(copyable, derive(Equatable, Debug))`. Imports and qualified trait names work
normally, and separate attributes retain their written order. Attributes attach
to structs, enums and newtypes. The closed set is `opaque`, `linear`, `copyable`
and `derive(...)`; these are not user-defined annotation functions. The
[copying, settling and sealing guide](../docs/learn/04-copying-settling-and-sealing.md)
explains when to choose each policy.

An attached derive on a generic type requires the trait of each field type
that names a parameter, and nothing more:

```linea
@derive(Equatable, Debug)
struct Labelled[T] { label: Str, value: T }
```

`Labelled[T]` compares and debugs where `T` does, so `Labelled[Token]` may
exist while `Token` has no equality; comparing one is refused at the
comparison, naming `Token`. A field such as `tag: Tag[T]` requires only
`Tag[T]: Equatable`, a phantom parameter requires nothing, and the type's own
declared bounds still apply. A recursive field, such as
`children: Vec[Tree[T], A]`, relies on the implementation being derived.

An array compares, orders, hashes and prints through its elements, so a field
such as `octets: [UInt8; 4]` derives `Equatable`, `Equivalent`, `Comparable`,
`Ordered`, `Hash` and `Debug`.

A derived `Release` settles fields in reverse declaration order: the last field
first. A field whose type implements `Release` is released. A field whose type
is discardable without implementing `Release` — an allocator, an array of
numbers, a copyable record — is discarded with `release.discard`, which runs
nothing. So `struct Pool[A: Allocator] { allocator: A, items: Vec[UInt64, A] }`
releases its vector and keeps nothing else to settle. Declare a field before
the fields that depend on it, so it is released after them.

Write `where` after the traits to state the implementation's environment
yourself, such as a stronger bound than its fields need:

```linea
@derive(Equatable where T: Equatable + Copyable)
struct Cell[T] { value: T }
```

A `where` clause states the whole environment, the type's own bounds and the
predicates written; the compiler adds no bound from the fields. Write `for`
after the traits to derive them for one application of a generic type,
`@derive(Debug for Mark[UInt8])`, and one attribute per application for
several. A derive is always an attribute on the type's declaration.
Derivation never adds unrequested prerequisite implementations. Deriving
Hash also uses the ordinary same-type Key default; borrowed queries can supply
a distinct Key implementation as described below.

## Convert a domain value

Implement `From[Source]` for the destination of a total, consuming conversion.
The library supplies `Into[Destination]` for Source from that implementation.
Both are in the prelude, so `let celsius: Celsius = fahrenheit.into()` needs no
import; the result type selects the
destination. `Into.into(fahrenheit)` and `From.from(fahrenheit)` accept the same
result context, and `Celsius.from(fahrenheit)` names the destination through
its type. Without a known destination, supply a type annotation. Ordinary
assignment does not invoke conversions, and neither trait supplies the reverse
conversion.

A local construction can name its type directly, such as
`let reading = Fahrenheit { value = 68.0 }`. Conversion remains explicit; a
struct literal does not invoke From, Into, TryFrom or TryInto.

From is the implementation point: a handwritten Into implementation overlaps
the library bridge under Linea's structural coherence rule. Predicates do not
make overlapping headers disjoint. Implementation ownership also remains
Linea's: From belongs in the trait or destination's module. Declaring only the
source locally does not permit implementing From for a foreign destination.
Because Into comes only from that bridge, neither trait converts an application
type into a library type such as `Float64` or `Str`. Give the application type
a method instead, such as `celsius.degrees()`.

The [temperature report](../examples/temperature_conversion.lin) uses From/Into
for Fahrenheit-to-Celsius conversion, then TryInto for a thermostat setting
restricted to 5–35°C. The report handles both acceptance and refusal and reads
the Celsius value again after the conversion. Float64 rounding and nonfinite values
follow ordinary arithmetic; a total conversion promises no value-level refusal,
not exact physical measurement.

From/Into transfers owned obligations and can preserve external dependencies
from its source. It cannot return a view into storage destroyed by consuming
that source. Implement the observing, destination-oriented
`TryFrom[T] -> Option[Self]` for conversions that can refuse a value; the
library supplies `TryInto` from it as it supplies `Into` from `From`. Use a
Result-returning API when the caller needs an error or allocation-failure
information. Implementing From does not make a fallible conversion infallible.

For integer conversion that reports an out-of-range value, write
`let narrowed: Option[UInt8] = source.try_into()`.
Primitive conversion such as `UInt8(source)` instead traps if the value does
not fit. `Percent?(source)` asks a newtype's refinement to accept or refuse its
construction; this syntax does not invoke TryFrom and is not numeric conversion.

## Wrap an error while propagating it

`?` converts an error of another type through the enclosing function's error
type's `From` implementation. Implement `From[ParseError] for ConfigError`
once, and every `parse(text)?` in a function returning
`Result[T, ConfigError]` wraps the parse error the same way. An error of the
function's own type passes through unchanged. Without an implementation, `?`
reports which `From` it needs; it never searches other enums for a matching
variant.

When the implementation only wraps the source in the variant that holds it,
derive it: `Parse(@from ParseError)` in `enum ConfigError` requests the same
`impl` as `@derive(From[ParseError])` on that enum. The marker or derive entry
explicitly names the source, and the conversion needs exactly one variant whose only field has that
type: a source no variant holds, or two variants holding the same type, is
refused at the entry. A conversion that chooses a status or
answers with a variant that carries nothing stays an `impl`.

Write `operation().map_err(.Allocation)?` when the wrapping belongs to one site
rather than to every error of that type. The enclosing Result's error enum
supplies the `Allocation` variant, which must carry exactly the operation's
error. A typed result such as
`let mapped: Result[UInt8, RenderError] = source.map_err(.Allocation)` also
supplies that enum. Without a result context, keep the qualified
`RenderError.Allocation` constructor.

The [config editor](../examples/config_editor.lin) derives `From` for its
path, input, file, parse, prompt, render and save errors and for the
allocation failures of rendering, and propagates each with plain `?`; reading
text releases the bytes of a failed read or decode itself, as described below.
Its callbacks whose variant names the step that failed rather than the error's type
remain explicit closures. A nullary variant or a variant carrying several
values also needs a closure; constructor callbacks consume one payload.

## Settle a failure that hands a value back

An operation that consumes a value and then fails hands the value back inside
its failure, so nothing is lost: `Vec.push` returns the element in
`PushFailure`, `Map.insert` the key and value in `InsertFailure`,
`json.Value.insert` the member in `MutationFailure`, `String.from_bytes` the
bytes in `Utf8Failure`, `fs.read_file` the bytes it read in
`ReadFileFailure`, and a buffered reader or writer that cannot allocate its
buffer the stream it was given in `BufferOpenFailure`. When the caller has no use for the
returned value, `settled()` releases it and keeps only the reason:

```linea
let previous = &document.insert("summary", summary).settled()?
```

A refused insertion releases `summary`, and `?` converts the
`json.MutationReason` through the function's `From` implementation, like any
other error. A successful insertion still returns the member it replaced.
`?` never gives up a value for you: no `From` conversion in the library
releases what a failure hands back, so `&items.push(item).settled()?` is how a
function returning `mem.Oom`, `http.Error` or any other error drops a refused
item. The written `settled()` is the one place a reader sees the drop, and a
failure that closes a stream, such as `BufferOpenFailure`, is dropped in the same
visible way.

`fs.read_text(path, max_bytes)` and `io.read_text(&reader, max_bytes)` read and
decode UTF-8 in one call, from the system allocator; `fs.read_text_in` and
`io.read_text_in` take the allocator first. They release the bytes
of a failed read or decode, so their errors, `fs.ReadTextError` and
`io.ReadTextError[E]`, own nothing. Use `read_file` or `read_all` and
`String.from_bytes` to keep the bytes a decode refuses.

`Release` and `Settle` answer different questions, and every failure that
holds an owned value implements both. `Release` consumes the whole failure and
returns nothing, so a match arm that drops the failure, reason included, calls
`failure.release()`. `Settle` consumes the owned part and returns the reason,
so `Result.settled()` is the idiom wherever the code goes on with the reason:
propagating it with `?`, printing it, or mapping it with `map_err`.

`Release` never returns a reason, so it may drop a failed close; `Settle` never
does. Settling a failure that holds a stream closes the stream through
`io.Close` and keeps a failed close beside the original reason:
`fs.ReadFileReason` holds the read error and the close error,
`io.BufferOpenReason` the buffer refusal and the close error, and
`io.FinishReason` the write failure and the close error. Each renders the
close failure after the reason it accompanies.

A program's own failure type implements `release.Settle` after `import
std.release`, naming its reason as `type Reason`. `settled()` needs no import,
but calling `settle` on a failure directly, as `failure.settle()`, needs the
trait in scope with `use release.Settle`. Match the failure instead of settling
it when the returned value is still wanted, for example to retry a push after
freeing room.

Use a written `defer output.release()` when several failure exits must dispose
partial output. Returning the output moves it to the caller and skips that
schedule on the successful path. The config editor's parser and renderer use
this pattern; an earlier explicit `release()` remains useful when storage must
be freed before the scope ends.

For complete test values, `testing.assert_eq(result, .Err(.Overflow(2)), message)?`
checks both the Result variant and payload and reports their Debug forms; the
expected value takes its type from the result. `testing.assert_ok_eq(result,
expected, message)?` compares only a success payload, and
`testing.assert_err(result, message)?` accepts any error. For another shape
check, use `testing.assert(match read result { ... }, message)?`.
Reading the pattern leaves the result owned by the caller. Schedule an eligible
release before the assertion, or settle its resources before propagating an
assertion failure.

## Pick the verb that ends a value

Values that own something end through one of a few verbs. They are not
interchangeable: each promises something different, and a type offers the ones
its contract allows.

| Verb | What it promises | Where |
| --- | --- | --- |
| `release()` | Disposal that cannot fail and answers nothing. `Release` is optional: a type that needs a choice, such as commit or roll back, leaves it out. A failure's `release()` drops the reason along with the owned part. | Every type that implements `Release`; `defer value.release()` schedules it. |
| `close()` | Disposal that can fail, answering `Result[(), CloseError]`. Its `Release` closes too and drops the result, so call `close()` when a failed close matters. | `io.Close`: `fs.File`, `net.Listener`, `net.Connection` |
| `reset()` | A close the peer sees as a reset, discarding what was never sent. The descriptor is closed even when the reset cannot be arranged, and that failure is the one reported. | `net.Connection` |
| `finish()` | Completes a protocol or a producer, and what it answers depends on the type. It is not a synonym for cleanup: where storage is freed, that is a consequence of completion. `Vec` and a map `Drain`: `Ok(())` only when the collection is empty (a collection with linear elements is finished once every element was handed over), otherwise the value comes back intact. `BufferedWriter`: the writer is flushed, every pending byte written, and the writer returned, or the whole buffered writer comes back with the failure. `Hasher`: the digest is complete, and the stream stays usable. A response body is complete when it is finished. | `Vec`, `Map` drains, `io.BufferedWriter`, `hash.Hasher` |
| `abort()`, `abandon()` | Gives up buffered data deliberately and returns the underlying resource: `abort` drops a writer's pending bytes, `abandon` drops a reader's buffered input. Neither can fail. | `io.BufferedWriter`, `io.BufferedReader` |
| `into_inner()`, `into_parts()`, `into_captures()` | Takes a wrapper apart and hands back what it held, without disposing of anything: an adapter's iterator, an adapter's iterator and callback, or what a closure captured. | iterator adapters, closures |
| `settle()`, `settled()` | Releases the owned value a failure handed back and keeps the reason, so `?` and `map_err` can go on with it. `settled()` applies it to a `Result`. | `release.Settle` |

`release()` and `close()` differ in what they let you ignore: `release()`
promises there is nothing to report, and `close()` reports what could go wrong.
`finish` completes something and `abandon` gives something up; neither is a
disposal verb, and `finish` is never a synonym for cleanup. To end a value that
only needs disposing, use `release()` or `close()`. Each of the two belongs to
the types above, and their entries in the module table say what the type owes
you.

A `defer` schedules one of these verbs where the value is made. It runs on
every way out where the value is still held, and a path that hands the value on
skips it, so it is wrong only when every path hands the value on
([`O-DeferDead`](../docs/learn/04-copying-settling-and-sealing.md#a-defer-and-a-move)).

## Errors by module

Every fallible operation answers its own error type, named in its signature. A
function that calls several of them wraps each in its own enum through
[`From`](#wrap-an-error-while-propagating-it); no shared error trait or context
type does that for you.

| Module | Error types | Raised by |
| --- | --- | --- |
| mem | `Oom`, `PushFailure[T]` | `Oom` for a refused allocation; `main` answers one with `refusal.report(what)`, which writes `error: not enough memory for` and `what` to standard error and answers exit status 1. `Vec.push` hands the value back inside `PushFailure[T]`. |
| text | `Utf8Error`, `Utf8Failure[A]`, `TextError`, `ParseError`, `SplitError` | `Str.from_bytes`; `String.from_bytes` (hands its bytes back); appends (`Encoding` or `Allocation`); `Str.parse`; `Str.split` with an empty separator. |
| io | `IoError`, `WriteFailure[E]`, `InputFailure[E]`, `LineError[E]`, `ExactError[E]`, `ReadAllError[E]`, `ReadAllFailure[A, E]`, `ReadTextError[E]`, `PromptError[I, O]`, `BufferError`, `BufferOpenFailure[R]`, `FinishFailure[W, A, E]` | Console and descriptor calls answer `IoError`; readers and writers carry their own error type `E`; buffered operations that consume a stream hand it back in a `...Failure`. |
| fs | `FsError`, `FsFailure`, `PathError`, `ReadFileError`, `ReadFileFailure[A]`, `ReadTextError` | `File` and `write_file`/`save_atomic` answer `FsFailure`; `Path` construction `PathError`; `read_file` hands the partial bytes back in `ReadFileFailure`; `read_text` answers a `ReadTextError` that owns nothing. |
| net | `NetError`, `ServeError` | `listen` and `connect` answer `NetError`; closing a socket answers `io.IoError`; `net.serve` ends with `ServeError`. |
| http | `Error[P]`, `RouteError`, `RequestError`, `BodyTextError`, `HeaderError`, `ParamError`, `ServeError`, `ListenAndServeError`, `CgiError` | A handler answers `Error[P]`, which carries the status; `Router.route` answers `RouteError`; `TestExchange.request`, `TestRequest.add_header` and header and parameter parsing answer the others, and `Response.text` answers `BodyTextError`; `serve` ends with `ServeError[E]`, and `listen_and_serve` with `ListenAndServeError[E]`: `Listen`, or `Serve` carrying the `ServeError`, whose `Handler(E)` carries why a fallible handler factory made no handler; `serve_cgi` ends with `CgiError`. |
| json | `ParseError`, `DecodeError[A]`, `ParseFileError`, `DecodeFileError[A]`, `EncodeError[E]`, `NumberError`, `NumberAccessError`, `KindError`, `MutationFailure[A]` | One per operation: parsing, decoding into a type, loading either from a file (reading or the document failed), encoding, reading numbers, asking a value for the wrong kind, and editing a document (which hands the member back). |
| collections | `InsertFailure[K, V]`, `UpsertFailure[K, V, E]` | `Map.insert` and `merge` return the key and value on refusal; `upsert` also carries its constructor's own error `E`. |
| log | `LogError[E]` | `Logger.log`; `debug`, `info`, `warn` and `error` drop it. |
| process | `ProcessError` | `spawn`, `status` and `output` (the command's first refusal, or `Io` of operation `Spawn`); `wait` (`Wait`), `kill` (`Kill`) and captured output (`TooLong` past `max_bytes`, `Allocation`, or a pipe's `Read`). |
| task | `PrepareError` | `task.start`, `start_in`, `prepare` and `prepare_in`: `Allocation` when the body's bytes are refused, `Thread` when the task's record, stack or thread cannot be made. A failed `prepare` hands it back inside `Unstarted`, beside the body. |

A `...Failure` that holds an owned value converts to its reason with
[`settled()`](#settle-a-failure-that-hands-a-value-back). A program with several
of these writes its own enum, one variant per error, and a derived `From` for
each, as the [config editor](../examples/config_editor.lin) does.

## Select an execution device

`gpu.DeviceRequest` is the typed application choice. Cpu returns an empty
optional device without initializing a backend. Gpu requires the device
selected by the existing runtime environment. Metal and Vulkan require the
named backend. Auto tries Metal, Vulkan and then CPU, advancing only after
an Unavailable result. Other errors propagate. Use `request.open()` once
at initialization and pass the borrowed optional device to a trainer or
select the corresponding allocation domain for a generic operation.

`gpu.Device.open_backend` opens an explicitly named `ExecutionBackend` and
overrides the environment's backend default for that instance. `Device.open`
keeps its existing behavior. Both report their actual backend through
`execution_identity`. Opening a device never migrates another device's
storage. The device owner remains responsible for deterministic release.
Use `gpu.Device.reopen(identity)` after releasing a failed device. It opens
the recorded backend independently of the default and requires the same
physical device, driver and execution configuration. A changed or unknown
identity returns `Unavailable`.
Native Metal automatically prefers MPS for admitted matrix products when
the framework is available. `LINEA_GPU_MATRIX_PROVIDER=generated` selects
the compiler-lowered matrix entry on Metal. Vulkan uses its own compiled
entry by default. `LINEA_GPU_MATRIX_PROVIDER=mps` requests MPS explicitly.
The `generated` override requires Metal and `vulkan` requires Vulkan.
Incompatible requests fail before device initialization. `execution_identity` reports
both the provider request and the resolved preference; operation traces
report actual classifier admissions and product execution.

`LINEA_GPU_NATIVE_FLOAT_MODE` controls Float32 image selection independently
of matrix policy. Both backends accept `auto`, `software` and `guarded`.
An explicit software request selects the software profile. A guarded
request requires the guarded capability and selects that profile even on
Vulkan devices supporting native subnormal preservation. Without guarded
support the device request reports unavailable. Only automatic Vulkan
selection can resolve to the native profile. The reported profile describes
the device choice. Individual operations may require a software entry.

### Choose tensor dimensions at the application boundary

Open one `std.tensor.execution.Context` and use it for the inputs and
operations that belong together. The shape determines which constructor
to use. Each works on CPU and GPU.

| Input | Constructor | Result |
|---|---|---|
| Fixed nested array | `context.matrix(rows)` | `Matrix[T, rows, columns]` |
| Slice of fixed-width rows | `context.matrix_batch(rows)` | `MatrixBatch[T, columns]` |
| Flat values with runtime extents | `context.input(values, shape)` | `Array[T, rank]` |

For a fixed matrix, `left.matmul(right, on: context)?` checks the
contracted dimension in the types. Use `context.matmul(left, right)?`
for rank-two arrays. The context checks runtime extents and rejects
operands from another device instance. A matrix's `as_array()` borrows
the same storage when an operation needs a runtime shape.

On a Float32 execution array or fixed matrix, `scale` and `add` preserve
the shape and device. Addition requires identical extents. `sum()` returns
a rank-zero array on the same device. Use `total.item()?` to read its value
on the host. For example, center rows with `mean_keep_dims([UInt64(1)])`
and `zip_broadcast` before taking a sum. Keep intermediate results in the
context and use `snapshot()` only when the host needs their values.

With `weights` of shape 2 × 1, this calculation projects three rows,
scales their contributions and reads a single total. All intermediates
stay in the selected context.

```linea
defer let rows = context.matrix([[Float32(1.0), 2.0], [3.0, 4.0], [5.0, 6.0]])?
defer let weights = context.matrix([[Float32(1.0)], [2.0]])?
defer let projected = rows.matmul(weights, on: context)?
defer let scaled = projected.scale(0.5)?
defer let combined = projected.add(scaled)?
defer let total = combined.sum()?
let result = total.item()?
```

The result is 49.5. When the row count varies, pass a slice of the same
two-column rows to `context.matrix_batch`. The product still has one
column. Use `plan.run_batch(product)` for a compiled pointwise function
and `product.snapshot()` to read a variable-length result.

## Overwrite a resident matrix range

Use `gpu.overwrite_rows(&destination, source, first)` to copy all rows from
a resident matrix into a consecutive row range of an existing resident
matrix. They have the same element type and width. The first destination
row and the source row count must fit its shape. Nonempty matrices must
belong to the same open device instance. An empty range makes no change.
The operation waits before returning, preserves the source and the
other destination rows, and requires neither host readback nor another
device data allocation. An execution failure may leave the affected
range incomplete; discard or restore it before further use.

## Attend to a live resident prefix

`gpu.matmul_prefix(left, right, visible, layout: .RowsTransposed)`
multiplies by the leading rows of a resident Float32 matrix without
copying them or reading the capacity suffix. Use `.Rows` for the usual
matrix layout; the right-hand transpose also needs no additional buffer.
The left dimensions must contract with the logical prefix dimensions.

`gpu.ResidentAttentionCache` owns a fixed-capacity key and value table.
Queue a projected query row and one or more new key/value rows. A queued
advance transfers the cache's owners into that advance, so the original
cache is invalid until a successfully settled replacement is published.
Its `wait` method returns the new cache and the attended resident
matrix. `split` yields the continuing output and an independent
publication token for a subsequent managed numerical stage. Publish
that token only after the complete step succeeds; release it on failure.
The synchronous `append` convenience settles both and updates the
cache in place. Invalid shape or device requests leave the cache
unchanged. Reset a valid cache to an empty logical prefix without
clearing its physical suffix; reconstruct an invalidated cache.

`nn.ResidentProjectedHead` supplies the scale and inherited arithmetic
policy for a projected head. An incremental transformer model must
additionally manage all its layers' cache publication together and
reconstruct the prefix when learned absolute positions change.

## Calculate with floating-point values

Float64 and Float32 are the two floating-point types, IEEE 754 binary64 and
binary32. A float literal takes the type its uses need and is a `Float64` when
nothing settles it; `Float64(x)` widens a `Float32` exactly, and `Float32(x)`
rounds a `Float64` to the nearest `Float32`. Both types provide `abs()`,
`is_nan()` and `is_finite()`. The last classifies the IEEE exponent bits
directly and accepts signed zeros, subnormals and finite extremes while
rejecting infinities and every NaN representation.

`Float32.exp(x)` approximates the natural exponential using binary32
arithmetic. It returns `1.0` for either zero, positive infinity for positive
infinity, positive zero for negative infinity, and the canonical positive
quiet NaN for any NaN. Finite inputs can produce subnormal results. The same
function can run in an admitted device kernel and preserves its result bits
across the qualified arithmetic profiles. The approximation does not promise
correct rounding of every finite result.

`Float32.ln(x)` approximates the natural logarithm using
binary32 operations on the host and in admitted resident GPU kernels. Either
zero maps to negative infinity and one maps to positive zero. Negative
inputs and NaNs map to the canonical positive quiet NaN. Positive infinity
is preserved and positive subnormals have finite results. Finite results
are approximations.

Float64 methods are available without an additional import. Use `sqrt()` for
distances, `sin()` and `cos()` for angles in radians, and `pow(exponent: ...)`,
`ln()` and `exp()` for powers, natural logarithms and exponentials:

```linea
let width = 3.0
let length = 4.0
let diagonal = (width * width + length * length).sqrt()
let balance = 1000.0 * Float64.pow(1.05, exponent: 10.0)
```

`floor()`, `ceil()`, `trunc()` and `round()` return integral **Float64** values.
They round toward negative infinity, positive infinity, zero and the nearest
integer, respectively. `round()` sends halfway values to the even integer:
`Float64.round(2.5)` is `2.0`, and `Float64.round(3.5)` is `4.0`. An integer
conversion remains a separate, explicit operation and traps when out of range.

These functions return values directly. `sqrt()` and `ln()` of negative nonzero
inputs produce NaN; `Float64.ln(0.0)` produces negative infinity. Applications that
reject these inputs should validate their domain. Square roots are correctly
rounded; finite powers, trigonometric functions, logarithms and exponentials
have platform-dependent precision. Do not rely on their last bits matching
across platforms. The doc comment at the top of
[scalar/float.lin](scalar/float.lin) states the special values the methods must
return for signed zero, infinities and NaN, such as `(0.0 / 0.0).pow(0.0) == 1.0`.

The [room diagonal](../examples/room_diagonal.lin) rounds a distance to
millimetres. The [periodic signal](../examples/periodic_signal.lin) samples sine
and cosine, and the [growth forecast](../examples/growth_forecast.lin) compares
annual and continuous growth and calculates the time to a target balance.

## Combine different ranks on a CPU gradient tape

Choose the largest rank the graph needs for `GradientTape[T, rank]`.
The tape numbers axes at that rank. `&tape.input_ranked(vector)` aligns a
lower-rank tensor with the trailing axes, filling leading axes with ones.
For example, a length-three vector on a rank-two tape has shape `[1, 3]`.
Use `binary_broadcast` to apply it across rows. Backward sums the row
contributions. Call `gradients.value_ranked[1](node)` to read the vector
adjoint or `gradients.value(node)` for the full recording shape.

`&tape.input_slice(values, shape)` copies a row-major slice directly into
the recording. Its length must equal the element count. An empty shape
denotes one scalar, while a zero extent denotes zero elements.
`&tape.reshape_ranked(node, shape)` changes the logical shape in row-major
order without copying forward values. For example, reshaping a
`[2, 3]` matrix to `[6]` gives a `[1, 6]` node on a rank-two tape.
`tape.value_ranked[1](node)` reads that node as a vector.

For a read without a temporary tensor, use `tape.value_slice(node, shape)`
or `gradients.value_slice(node, shape)`. Both return a borrowed row-major
slice and check every dimension after leading singleton padding. A
`[3, 2]` request for a `[2, 3]` node fails with `Shape`. Use `[]` for a
scalar. Finish reading before resetting the tape or reusing the gradient
result respectively. Use `value_ranked` for an independent snapshot.

`tape.backward_ranked(output, seed)` accepts a lower-rank seed only when
its padded dimensions exactly match the output. A length-six seed works
on the reshaped node above and fails on the original matrix. Ranked reads
can remove only leading singleton axes. All ranked operations reject
ranks above the recording rank. The original `input`, `reshape`, `value`
and `backward_seeded` methods keep their exact-rank signatures.

### Record a rectangular slice

`&tape.slice(input, origin, extent)` uses the same bounds and row-major
mapping as `Tensor.slice`. Give one starting coordinate and length per
recording axis. On a matrix with three rows and four columns, origin
`[0, 2]` and extent `[3, 2]` select the last two columns of each row.
The tape stores the selected values and the origin. Backward adds each
adjoint at its source coordinate, so overlapping slices accumulate.
An empty slice can start at the end of an axis. A window that extends
past the boundary fails with `Shape` before a node is recorded.

## Inspect a CPU gradient recording

Call `tape.storage()` to snapshot the logical payload in constant time
without allocating or running backward. The returned `GradientStorage`
reports the number of nodes, the bytes of saved forward values
(`forward_bytes`), local derivatives and normalization statistics
(`slope_bytes`), UInt32 indices (`index_bytes`), UInt64 winners
(`maximum_index_bytes`) and the count of Boolean mask entries
(`mask_entries`). `adjoint_bytes` is the numeric buffer one backward pass
requires for all nodes, including nodes outside the selected path.

Reshaping or detaching a node reuses its forward values and gives the
new node its own adjoint. For example, a two-element Float64 input and
its reshape use 16 forward bytes and require 32 adjoint bytes.
The counters exclude metadata, spare capacity, allocation overhead,
temporary buffers and copies returned by `value`. They describe logical
storage and cannot predict peak process memory.

Backward borrows the operation graph during traversal. Each returned
`Gradients` owns its adjoints and a table of shapes, offsets and lengths.
The caller can release the recording before reading the gradients.

### Reuse recording and reverse-pass buffers

For a training loop, create a `GradientTape[T, rank]` and a
`Gradients[T, rank]` with their respective `new()` methods outside
the loop. Use `defer var` for both. At each step, call `&tape.reset()`
and record the new inputs and operations. Reset retains vector capacity
but invalidates **all** old node numbers. Numbers start at zero again.
Use the new recording's numbers even if its shapes have stayed the same.
Reset leaves previously computed gradients intact.

Call `tape.backward_into(loss, &gradients)` for a single-element loss
or `tape.backward_many_into(seeds, &gradients)` for explicit seeds.
Each successful call replaces the previous result and starts all
adjoints at zero. Repeated seeds accumulate within that call.
Both methods reuse storage for adjoints, locations and traversal flags.
After any error, `gradients.value(node)` returns `UnknownNode` until
another pass succeeds. Owned tensors returned by earlier reads remain
valid. The original `backward`, `backward_seeded` and `backward_many`
return independent results and release traversal flags before returning.

Buffer reuse still records the forward operations and evaluates their
derivatives on every step. Larger graphs can grow the buffers. Release
the tape and result to return their retained storage.

### Differentiate several objectives on a fixed recording

To inspect how different output coordinates affect the same inputs,
call `tape.pullback(seeds)` with the same nonempty slice of
`GradientSeed` records accepted by `backward_many`. This computes the
first vector-Jacobian product. Keep the returned `GradientPullback`
in a `defer var` binding. Read its borrowed `plan.gradients()` before
calling `&plan.apply(next_seeds)`. For example, on a vector of three
losses use upstream vectors `[1, 0, 0]`, `[0, 1, 0]` and `[0, 0, 1]`
to read three rows of the Jacobian without recording the model again.

Each application replaces the adjoints. Keep output numbers, order,
repetitions and shapes fixed. The plan copies the output numbers and
reads seed values only during each call. It borrows the tape, so finish
using it before recording new inputs or changing weights on the tape.
To retain a derivative across calls, take an owned `value` snapshot.
An error invalidates all gradient reads. The next valid call rebuilds
the result with a full reverse pass.

The plan keeps a dense gradient result, traversal flags and one UInt64
per root and per reached node. `plan.node_count()` counts those reached
nodes once each, including inputs. After setup a successful replay
clears only their adjoints and visits them in reverse recording order.
The plan keeps saved activations, masks and derivatives fixed. Rebuild
it for a new forward pass. Prefer `backward_many_into` when the roots
or recording change each step.

### Queue a matrix recording with new inputs

On a `GradientTape[Float32, 2]`, `tape.matrix_program(output)` compiles
the forward dependencies of one output and a reverse pass seeded at
that output. Release the resulting `MatrixProgram` after use. It owns
instructions, shapes, slot numbers, reachable exclusion masks and
dropout rules with their initial random keys.
The eager CPU tape accepts operations outside this replay subset.
`Context.value_and_grad` differentiates `log_softmax` along either matrix
axis on CPU and GPU. An unsupported reachable operation returns
`Gradient(UnsupportedDerivative)` on the resident path. Device inputs
stay with the caller throughout recording and execution. Use `Context.differentiate`
for the smaller typed objective interface shared across both devices.
Reachable causal heads with the same square extent share one immutable
mask binding. User-supplied masks and stochastic dropout bindings retain
their individual slots.
Rank-two `sum_axis_keep_dims` and `sum_axes_keep_dims` compile into
matrix sums and broadcast pullbacks. Singleton extents remain in the
result. Two-axis sums flatten the logical row-major input before summing
to preserve the ordered addition sequence. Empty reduced lines sum to
positive zero. Axis means divide sums and incoming adjoints by the exact
Float32 group width before broadcasting the adjoint. Empty reduced groups
produce NaN; empty outputs and input adjoints remain empty.
The original tape may be released immediately. A new execution supplies
**all** leaf values, including constants, the resident masks and one
upstream matrix shaped like the output.
`matrix_program_for_inputs(output, requested)` uses the same forward graph and
binding order but generates pullbacks only along paths to the specified input
nodes. Other input values still contribute to forward computation and to the
requested adjoints. Unrequested and detached input adjoints are absent. The
selected form retains the seed binding contract even for an empty request.
`matrix_program_observed(output, requested: ...)` also transfers the compiler's
primal-slot mapping. `observations.slot(node)` returns the reachable forward
slot or None for an unrelated node. A diagnostic can retain these slots in
`gpu.MatrixSelection` to inspect intermediate values. Observing a temporary
can prevent an optimization that would otherwise omit it.

Selected GPU replay folds a recorded exclusive broadcast bias addition
and ReLU into one elementwise operation. The activation reuses that result's
storage. The local derivative can use the ReLU result because it preserves
the original positive-value predicate. A retained or otherwise observed
preactivation keeps the original value. An exclusive ReLU slope and its
upstream multiplication also form one operation, preserving signed zeros
and computed NaNs. Retaining the slope keeps the original two operations.

The recorded GELU pullback evaluates `gelu_backward(upstream, input)` as a
single pointwise operation. Selected GPU replay can share the Gaussian tail
and exponential between the forward activation and its pullback. When an
internal preactivation is consumed only by these two operations, a two-result
map produces the activation and slope together. The slope occupies the
preactivation's logical slot until the pullback multiplies it by the upstream
adjoint. Retained or otherwise shared preactivations use the original replay
path. Both paths preserve separately rounded Gaussian-CDF arithmetic and the
upstream multiplication. The completion of the original producer remains
observable even when its slot has been replaced.

Use `GradientTape[Float32, 2].plan_only()` when the recording is only needed
for `matrix_program`. It retains supplied leaf values, checked shapes,
operation dependencies, indices and explicit masks while omitting computed CPU
values and CPU derivative storage. A planned causal mask needs only its shape.
The matrix program builds one mask per reachable causal extent, so these masks
add no Boolean entries to the planned tape's `mask_entries` count.
The same matrix-program lowering consumes either recording. The input values
remain available for resident bindings; asking
for a computed primal returns `GradientError.UncomputedValue`. CPU pullbacks
and unsupported eager operations return `GradientError.UnsupportedDerivative`.
`reset()` preserves the chosen recording mode and matrix arithmetic.
Both `new()` and `plan_only()` default to Accelerated and accept an explicit
Strict matrix policy. The compiled matrix program retains this choice.
Resident plan compilation, selection and direct replay inherit it unless
the caller supplies an explicit `policy: .Some(...)` override. The ordinary
`new()` constructor continues to evaluate each operation eagerly.

The supported operations are addition and multiplication with singleton
broadcasting, explicit broadcasting, matrix products, axis permutation,
rectangular slices, concatenation, indexed gathers and additive scatters,
named ReLU and GELU activations, inverted dropout, row LayerNorm,
ordinary and masked softmax, mean cross entropy and detachment. This includes
`causal_attention` with dropout.
Implicit binary broadcasts keep compact operands in the recorded program.
GPU replay combines a dense input with a scalar, repeated row or repeated
column in one dispatch. Two compact operands or an irregular broadcast
may require expansion. Explicit broadcasts still create their requested
result, and adjoints reduce to the original input shapes.
Product pullbacks share one transposed result per primal. They reuse a
transpose already present in the forward pass. When a forward product
consumes a transposed operand, its pullback can also read the original
slot directly. Slot numbers belong to one lowered program, so use its
gradient lookup after lowering.

`program.storage_bytes()` reports the logical Float32 payload of the
entire slot vector. `program.last_consumers(retained)` gives the last
instruction that consumes each result, with the instruction count marking
requested outputs. An unused result can retire when produced. All input
bindings and the seed are present at entry. The plan describes declared
tensor slots, while the executor owns normalization and loss auxiliaries.
`program.logical_peak_bytes(retained)` estimates the
peak for sequential replay that drops each slot after its final consumer.
Pass the output and gradient slots you intend to keep. Inputs, masks and
the seed coexist at entry. The estimate excludes operator scratch,
separate normalization and loss state, and dependencies retained by
asynchronous device work.

For GPU replay that only needs specific outputs, pass an owned program and
its requested slots to `gpu.MatrixSelection.compile`. A nonzero explicit
`sum_block` selects the blocked algorithm for recorded matrix axis sums.
Reuse the selection
with `selection.queue` as bindings change. The executor
relinquishes each unrequested result after queuing its last reader. GPU
dependencies retain storage until the queued reads complete. Use
`replay.take(slot)` to obtain a requested pending output and
`replay.complete()` to observe errors from retired slots and untaken
outputs. Settle each taken output separately. The ordinary replay API
continues to return every slot for inspection.
Selected replay may omit a transpose of an intermediate when every reader
is a product using that transpose as its right operand. The original
producer stays live until the final product. Selected replay also reads an aligned
column window directly in its final row-group permutation when its slice
and reshape intermediates each have one reader and are unrequested.
The original buffer remains live through the direct strided read.
Selected replay can also join disjoint, zero-padded slice adjoints in
logical axis order when their slices cover the entire destination and
all eliminated additions and padding have one reader and are unrequested.
The inputs remain live through the join. The result performs the original
positive-zero addition, including its signed-zero and computed-NaN rules.
Overlapping or incomplete slices and observable intermediate results retain
the ordinary padding and addition operations.
A requested transpose or one with an incompatible reader remains
materialized. Exclusive leading-binding transposes use direct product
layouts, and selected preparation skips their omitted copies. The Float32 device
primitive `left.batched_matmul_right_transposed(right)` reads
the transpose of each right matrix directly from its original row-major
storage, with the same increasing-contraction order and separate rounding.
Selected replay publishes a transposed product result directly when that
transpose is its sole reader and the product is unretained. Both operand
layouts are resolved, and the provider performs the same logical
contraction in the requested output orientation at its original product
step. The pending result moves to the transpose slot without a submission
or another retained handle.
To reuse host allocations across replays, construct a
`gpu.MatrixReplayWorkspace` with `new_in(allocator)` and pass it to
`selection.queue_in`. A `gpu.MatrixExecutionPlan` additionally owns a bounded
pool of execution leases and reusable workspaces. Its `queue()` refuses
new work with `.Busy` if every slot is occupied. Complete a plan replay with
`recycle()` to observe every original command's errors and recover the empty
workspace, then return that workspace to its originating plan with
`plan.recycle(workspace)`. Calling `complete()` or releasing a replay also
settles the slot; the plan replaces a discarded host workspace as needed.
The plan rejects a workspace that belongs to another plan or has no lease.
Submission failure, completion failure and abandonment release accepted
work only after retirement is established.

`tape.node_shape(node)` reports a recorded node's shape, including in a
shape-only recording where its primal is not available.

### Neural-network operations

Use `nn.GraphScope` and `nn.Graph` for graph-associated differentiable
values. The scope supplies a borrowed identity independently of the mutable
tape, so layers may keep `nn.Value` handles while the graph records further
operations. A second recording cannot borrow the same scope while its old
values live; cross-scope values and values from a previous reset are rejected.
The same graph can record eagerly or in shape-only mode for resident replay.

```linea
import std.io
import std.nn
import std.tensor

fn main() -> UInt8 {
    var scope = nn.GraphScope.new()
    defer var graph = &scope.record()
    let group = tensor.ParameterGroup { rule = .AdamW(.{ moments = .{ beta1 = 0.9, beta2 = 0.99, epsilon = 1e-8 }, decay = 0.0 }), schedule = tensor.LearningRate.constant(0.001).unwrap() }
    defer var model = nn.Parameters.new()
    let weights = &model.register_rows("tokens", [[Float32(1.0), 2.0], [3.0, 4.0]], group).unwrap()
    let _ = &model.tie("output", "tokens").unwrap()
    defer let embedding = nn.Embedding.new(weights)
    defer let classifier = nn.Linear.new(model.parameter("output").unwrap())
    defer let bindings = model.bind(&graph).unwrap()
    let features = embedding.forward(&graph, bindings, [UInt32(0)].as_slice()).unwrap()
    let logits = classifier.forward(&graph, bindings, features).unwrap()
    let loss = &graph.cross_entropy(logits, [UInt32(1)].as_slice()).unwrap()
    defer let gradients = graph.backward(loss).unwrap()
    defer let table_key = model.parameter("tokens").unwrap()
    let table = bindings.resolve(table_key).unwrap()
    let derivative = gradients.value_slice(graph, table, [UInt64(2), 2]).unwrap()
    io.println("First shared parameter gradient: {derivative[0]}").unwrap()
    0
}
```

The embedding and classifier own persistent parameter handles, so their
layer definitions can be reused across graph resets. The tied names resolve
to one parameter node in each recording and accumulate in the same gradient. `nn.LayerNorm.new` accepts an epsilon and
optional owned gain and bias handles. `nn.LayerNorm.without_affine(epsilon)`
constructs the unparameterized layer. The owned option types require
settlement, which excludes constant parameter defaults. `graph.recording()` is a read-only bridge to the
lower-level tensor program and its existing resident binding APIs.

`nn.Parameters` owns persistent named model storage, logical parameter shapes
and optimizer groups. `parameters.register` inserts a unique parameter and
`parameters.tie(alias, canonical)` adds a second name for the same weight.
`register_parameter` returns an owned handle directly from a registration,
`register_slice` copies borrowed values after checking the supplied shape, and
`register_rows` infers a fixed matrix shape from its nested array. `register_owned_rows` consumes an already-owned canonical name into the returned handle, avoiding its intermediate copy; the registry owns a separate matching name. A refusal releases the supplied name and publishes no entry.
`Linear.from_rows` registers output-major weights and biases under a prefix
in one failure-atomic declaration. `Linear.seeded[inputs, outputs]` draws
weights from a `tensor.Initializer` and explicit `tensor.RandomKey`, with
zero biases. Use distinct random streams for independent layers.
`parameters.bind(&graph)` attaches every unique weight to a recording once
and returns `nn.ParameterBindings`. The bindings select one adjoint per
canonical parameter through `bindings.compile(graph, output)`, and
`gradient_slot` resolves the output in that compiled program. Advanced
callers may register existing input leaves directly with `ParameterBindings`.
`ParameterBindings.new_in(allocator)` supplies the storage for names, aliases
and staging values. `parameters.bind_into(&graph, &bindings)` publishes a
complete initial registry or a complete replacement generation only after
all bindings succeed. The previous collection remains usable for retry
after allocation or recording failure.
Compiled graphs and eager gradients validate recording identity, generation
and parameter order. `graph.gradients_workspace()` and `graph.backward_into`
reuse eager adjoint storage across graph resets. A failed evaluation by the
workspace's owning scope invalidates its prior result. A foreign scope is
refused without changing the owner's result. `into_program` and
`into_gradients` transfer the lower-level artifacts for advanced use.
Graph and tensor recordings inherit `tensor.Numerics.Accelerated` by default.
`nn.Numerics` is an alias of that same policy. Pass `numerics: .Strict` to
record ordered matrix, GELU and softmax algorithms. A supplied `matrix_arithmetic: .Some(policy)`
overrides the matrix selection independently. The graph's `gelu()` and
ordinary attention layers inherit the tape selection; their
explicit operation overrides retain the underlying tensor contracts.
The reference Transformer uses the persistent collection for training.
`parameters.state_dict()` writes a named SafeTensors dictionary with each
unique weight stored once and its tied aliases recorded as metadata.
`&parameters.load_state_dict(archive)` restores a complete matching model
by canonical name and shape, independent of registration order. It checks
finite values and alias identities and stages every weight before publication.
The encoded parts can be written directly with `fs.save_atomic_parts`.
`save_to_bytes()` returns a contiguous owned archive and `load_from_bytes`
validates and restores it. `save_file(path)` atomically publishes private
weights (mode 0600 by default); caller-selected create-new or replace policy
is preserved. `load_file(path, max_bytes: ...)` bounds the read and uses the
same transaction, including on malformed or oversized data.

`nn.ModelOptimizer.new(parameters)` creates one scheduled optimizer state
per canonical parameter using its registered group. Restore from
`NamedOptimizerState` entries that carry the corresponding canonical
parameter handle; `ModelOptimizer.restore` rejects a missing, swapped or
incompatible state before taking ownership. All unique parameters in this
synchronized optimizer must have the same completed-update clock. `states()` exposes read-only
checkpoint observations. `CpuTrainer.step_model`, `Trainer.from_model` and
`Trainer.download_model` use the checked model optimizer identity.

`nn.Trainer` owns the resident optimizer group and accumulates selected loss
and gradient outputs from repeated matrix-program replay. `collect` returns
reusable replay storage. Construction reserves scalar-loss slots for the
specified microbatch capacity, and each loss writes directly to its slot.
`step` reads the settled collection once, reduces losses in target-weighted
Float64 order, computes averaged gradients, applies configured global
clipping, advances the existing scheduled optimizer and publishes weights
only after finite checks and completion. Native Metal groups up to eight
independent gradient-mean maps into one command, preserving the existing
rounded scale and division and each output generation. The trainer reuses
the host group capacity across steps. Portable execution uses the same
preallocated destinations and individual maps. `gpu.FiniteCheck.including_pair`
checks two equally shaped retained outputs through the same resident
reductions used for individual inputs.
The resident trainer pairs the moments and, when clipping is disabled,
the original gradient with its prospective weight. `download` consumes the completed
trainer and restores its moments into a host checkpoint group. A failed
trainer refuses further updates and export.
`ResidentPlan.training` binds the supplied model's current weights and named
optimizer to reusable resident execution. It validates the original device
instance, logical parameter shapes, names and aliases. The plan rebinds
parameters once at construction, allowing compatible restored weights to
replace recorded values while preserving recorded constants. It allocates
sample buffers and one or two replay slots. Depths outside that range are
refused by the high-level trainer; the lower-level matrix execution plan
supports its own bounded capacity.
`ResidentTrainingPlan.step` accepts a sampler callback returning the batch
window offset and target count, plus a gradient observer. The plan schedules
replays, prepares eligible transposes, collects gradients, settles and
recycles every workspace, and publishes the update. `download` stages the
complete host weights before restoring the optimizer and publishing the
model. The reference Transformer uses this interface.
`nn.CpuTrainingPlan` owns a reusable graph, binding registry, gradient storage
and CPU trainer. Its `step` takes the model, named optimizer, target count
and a callable which records the loss, then publishes one complete update.
The CPU trainer stages every parameter's new weights and moments before
publishing any of them. It retains a candidate array per parameter with
three Float32 values per element, plus storage for the array handles.
These arrays are reused across updates and released with the trainer.
Gradient collection has separate storage. The first microbatch of each
update copies its gradients into the accumulation buffers.
`nn.SupervisedTrainer` owns a canonical model and its named optimizer together.
Construct it from parameters with `new`, or from a compatible saved pair
with `restore`. Its `fit` takes nested fixed-size input rows and a matching
array of class labels; dimensions are inferred from those arrays. It records
the forward callable once per nonempty segment, reuses the CPU or resident plan
across the requested updates, and returns the updated trainer on success.
Use the sampler for changing data and `CpuTrainingPlan.step` for eager CPU
recording. `graph.training()` distinguishes training from inference during
recording. Dropout preserves the input during inference. On each supervised
update its key advances by the completed optimizer clock times the batch
width in samples. Use separate stream IDs for independent dropout sites.
Pass an explicitly borrowed optional GPU device to select resident execution.
`into_parts` transfers the resulting parameters and complete optimizer state
for evaluation or checkpointing. A refused training segment settles the
owned session. `ResidentTrainingPlan.step_fixed` executes an already bound
batch without an application sampling callback. Fixed class targets remain
resident between updates. `SupervisedTrainer.fit_batches` instead takes a
sampler that fills nested feature rows and a matching label array through
exclusive loans. The sampler index is relative to the requested segment;
its first invocation precedes compilation. Later batches of the same shape
reuse the recorded graph and resident feature and class-target allocations.
A refused device overwrite invalidates the owned execution segment before
another update can execute. Use a sampler's own persisted state for exact
continuation across calls.
`SupervisedTrainer.fit_indexed` trains an indexed model with fixed index and
label counts and a shared graph-recording callable. The sampler fills the
reused host buffers, while the plan derives the target count and relative
random-stream offset from its fixed batch geometry. The recording receives
the one-based optimizer clock. The resident plan records once and supports
changing samples, targets and dropout addresses at replay. A progress
callable observes each successfully completed update on either device.
`fit_indexed_accumulated` uses the same sampling, progress and publication
contracts with several microbatches per completed optimizer update. Fixed
geometry, dropout addressing and clipping apply to the effective update.
The returned `IndexedFit.into_parts` transfers the trained parameters and,
when requested, synchronized optimizer state. `IndexedFit.into_trainer`
publishes the complete state as a `SupervisedTrainer` for another training
segment. `SupervisedTrainer.optimizer_state` lends the synchronized optimizer
for inspection. Weight-only publication
settles the optimizer and avoids device moment downloads. A refused segment
settles its owned model, optimizer and execution resources.

For decoder training, construct a checked batch with
`nn.BatchGeometry.new(physical, effective)` and pass it to
`SupervisedTrainer.fit_decoder_batch`. The same value identifies physical
work, effective accumulation and dropout addressing. The count-based
`fit_decoder` validates both counts and delegates to that path.

`tensor.Initializer.sample_values_in` creates a checked row-major owned
vector with the same random sequence as `samples_in`. For direct parameter
construction, `Parameters.register_owned_parameter` transfers an owned name
and value vector into canonical model storage.

For a feed-forward model, use `nn.Dense[input_width, output_width]` and the
`nn.Module` trait. `Dense.from_rows` infers both widths from the supplied
nested weight array and checks the bias width. `Dense.seeded` registers weights
and biases using a supplied deterministic random key and Xavier uniform
initialization by default. An explicit initializer can override that policy.
Compose layers with `first.relu().then(second)`. The module's associated input
and output feature shapes must agree at each connection, so an incompatible
width is a compile-time error. `fit_module` and `fit_batches_module` use the
same execution plans as the callable forms while inferring the expected input
width from the module. `evaluate_module` and `evaluate_module_batches` also
use its declared output width. The module holds parameter handles; the
trainer's parameter collection owns the actual weights. Keep the module alive
for as long as it is used for training or evaluation.

For an owned typed classifier, declare the architecture with
`nn.seeded_dense[inputs, outputs](name, initializer:)` or
`nn.dense_rows(name, weights:, bias:)`, then compose with `.relu().then(...)`.
The supplied rows determine both dimensions. Use an empty name to select
the enclosing field path, or `0` for a standalone layer. The seeded
constructor also accepts an omitted name.
A nonempty struct whose fields are `ModuleSpec` values can use
`@derive(Release, nn.ModuleSpec)` to compose those specifications in declaration
order. `DenseRows[inputs, outputs]`, `SeededDense[inputs, outputs]` and
`ReluSpec[Features[width]]` are typed layer specifications; the existing
constructors and `nn.relu_spec[width]()` initialize them. A record's `Built`
associated type describes the composed model and statically checks adjacent
features. Each module checks the number of samples as well as the feature
width. `Features[n]` uses one matrix row per sample, and `Scalar` is
`Features[1]`. `Sequence[steps, channels]` uses one row per time step.
`Image[channels, height, width]` stores each image in row-major pixel order
with contiguous channels. For example, `LastStep[24, 8]` selects the final
row of each 24-step sequence and produces `Features[8]` for a dense layer.
For a model with sequence input and one feature row per sample, use
`batch_predictor[batch]()` and pass `nn.sequences(inputs)?` to
`&predictor.forward(batch)`.
These layouts apply to module recording. The fixed-array supervised helpers
take one feature row per example.

Field order controls registration and random streams. Unnamed layers
take their canonical path from the enclosing field, with `0` and `1` for
binary sequence children and `0` for a lone root. Explicit names retain their
existing checkpoint identity. `nn.module_stack` composes a borrowed collection
of shape-preserving specifications in index order; its empty form is an
identity module. General routed or branching models can implement `ModuleSpec`
directly. Start construction with `build_module` or `build_module_at` on
the registry. The callback receives an `nn.ParameterScope` with registration,
tying and nested `build` and `build_at` operations. A failed build restores
appended registrations and initialization streams. Scope construction reuses a private
UTF-8 path buffer whose capacity follows the longest attempted path and is
released with the registry. Canonical handles and registry entries retain
independent names. The non-Owned scope keeps the registry private during
construction. `ParameterBuilder.scoped` similarly lends a non-Owned
`ParameterBuilderScope[S]` until its callback returns, then restores the
builder and the previous path. A refused callback rolls back all new leaves
and aliases.
Use `Parameters.tie_parameter(name, existing)` to register another name for
an already resolved canonical handle and `Parameters.values_for(handle)` to
observe its authoritative storage. Both validate its canonical slot, name,
shape and optimizer group. Layer accessors expose read-only handles for the
parameters that a layer actually owns, including optional bias and affine
parameters. A handle from an equivalent restored schema remains compatible.

A `ModuleSpec` carries only the architecture and initialization; `train_model`
registers its canonical named parameters in a fresh registry under the supplied
optimizer policy. Its seed assigns one bounded independent Philox stream per
dense layer in declaration order. Neighboring feature shapes are checked at
compile time. `nn.train_model(specification, optimizer, seed:, device:, numerics:, workers:, clipping:)`
returns a `ModuleTrainer` that owns the built module, canonical parameters,
optimizer and selected execution device. `device:` is a `gpu.DeviceRequest`;
explicit unavailable GPU requests fail, and only Auto allows CPU fallback.
For command-line programs, flatten an `gpu.DeviceOptions` field into your
arguments with `@cli.flatten`. Call `options.device.request()` to resolve
`--cpu`, `--gpu` or `--device` to one request. The default is CPU and
conflicting selections return a CLI error before training starts.
Choose the training call by how the data reaches the trainer. Each call
uses the same model and optimizer. For a built-in loss, class labels select
cross-entropy and continuous targets select mean squared error.

| Data | Built-in loss | Custom continuous loss |
|---|---|---|
| Fixed arrays of sample rows | `fit` | Use `nn.features` and `fit_objective_batch` |
| One checked logical batch | `fit_batch` | `fit_objective_batch` |
| Callback fills row arrays | `fit_batches` | Return logical batches with `fit_stream` |
| Callback lends logical batches | `fit_source` | `fit_stream` |
| Epoch sampler selects rows | `fit_sampled` | `fit_sampled_with` |

Use a scoped training session when the application controls each step.
The ordinary fixed and streamed calls consume the trainer and return the
updated trainer. Sampled training additionally reports recovery outcomes.

`evaluate` returns the typed classification report and `evaluate_batches` returns
aggregate metrics using the existing inference paths. The report's row count
and class count are inferred from its inputs and the module's output shape.
For a fixed batch of continuous targets, use
`trainer.fit(inputs, targets, updates: n)`. Targets have the same
row count as the inputs and the module's output width. The loss is the mean
of squared residuals across all rows and output columns. Use
`first.combine(last)` on two regression reports to weight each by its
scalar target count and calculate RMSE from the combined MSE. For a custom loss,
`trainer.fit_objective_batch(nn.features(inputs)?, nn.features(targets)?, &loss, updates: n)` records the
callback once with the graph, prediction and target. Return a scalar graph
value, for example by reducing the elementwise loss with `&graph.mean(values)`.
Both methods use the same prepared execution and optimizer as classification.
For tabular inputs or continuous targets, `nn.features` borrows a matrix
in sample, feature order. Its array dimensions determine the batch size
and feature count. For sequences, `nn.sequences` borrows a batch in sample, step, channel
order. `nn.images` uses sample, height, width, channel order. Each returns
a checked `Batch` whose type records the input geometry and sample count.
For example, compose `nn.LastStepSpec[2, 1] {}` with a dense specification,
train with `trainer.fit_batch(batch, nn.class_labels(labels), updates: n)` and score with
`trainer.evaluate_batch[2, 2](batch, labels)` for two samples and two classes.
Use `&predictor.forward(batch)` for the corresponding scores.
The optimizer counts samples, even when the input uses several physical
rows per sample. For mean squared error, pass a target batch with the model output shape.
A custom loss passed to `fit_objective_batch` can use a different target shape.
For a sequence of three two-channel readings, `nn.ChangePoolSpec[3, 2, 4] {}`
projects adjacent differences with shared weights and sums the rectified
responses into four features per example. It requires at least two steps.

Use `nn.stepwise[2, 1, 1, nn.DenseRows[1, 1]](layer)` to apply the same
feature module at both time steps. For such a model, `predictor.output_shape()`
gives the physical row and channel counts. `&predictor.forward(batch)`
returns an owned prediction whose `batch()` borrows the model's output shape.
For feature outputs, `prediction.rows()` returns a fixed matrix with the
width inferred from the model. Use `into_values()` to take the flat values
in sample order.
For GPU classification, `&predictor.predict_resident(inputs)` keeps the
class indices on the device. Use `classes.indices()?` to borrow them for
another device operation or `classes.download_checked()?` to copy them to
the host. For repeated readback, pass a reusable `mem.Vec[UInt32]` to
`classes.download_checked_into(&scratch)?`. This returns the same fixed
array and clears the scratch vector on failure. All three accessors return
`.Nonfinite` if any score in the batch is nonfinite.

For inputs already on the GPU, use `&predictor.predict_device(matrix)?`.
The matrix must have the predictor's row and feature counts and belong to
the same device instance. Use `trainer.execution_device()` to borrow that
device when allocating inputs. It returns `.None` for CPU trainers.
The predictor checks input finiteness on the device and reads back one
Float32 before replay. It borrows the matrix for this call, leaves its
contents intact and returns the same resident class representation.
Later host predictions can reuse the original upload buffer.
For repeated predictions on the same immutable batch, use
`defer let features = predictor.prepare_device_input(matrix)?` once, then
`features.predict(&predictor)?`. The feature loan prevents writes and
release of the matrix until the loan ends. This moves the finite check
and its scalar readback to preparation. Each replay still checks the
device and the result accessors still validate the scores.

`trainer.evaluate_regression_batch`
compares every position with the corresponding target. For repeated scoring,
prepare `trainer.batch_predictor[rows]()` once and call
`&predictor.evaluate_regression_batch(inputs, targets)`. The predictor
retains both logical shapes, including sequence and image dimensions. Combine reports with `metrics.combine(next)` to weight
uneven batches by the number of scalar targets.
For a stream of logical batches, use `trainer.fit_source(&source, updates: n)`.
The callback returns the input batch and its targets for each index. Use
`nn.class_labels(labels)` for cross-entropy with one label per sample, or a
batch matching the model output for mean squared error. A sequence model
can therefore train on labels after a last-step layer or on a complete
target sequence when it predicts every step. The source retains ownership
of the storage behind its views. For a custom continuous objective, pass
the same source to `trainer.fit_stream(&source, &loss, updates: n, identity: name)`.
For shuffled batches, use
`trainer.fit_sampled(&sampler, &sample, updates: n)` as in
`examples/mnist/main.lin`. The callback fills the input and target arrays
for the proposed indices. Use one feature vector, sequence or image per
sample. A `UInt32` label selects cross-entropy for feature outputs. A
continuous target matching the output shape selects mean squared error.
For a named custom loss, use
`trainer.fit_sampled_with(&sampler, &sample, &loss, updates: n, identity: name, target: nn.Features[2] {})`
as in `examples/sensor_regression.lin`. The result contains a
`TrainingOutcome`. `Complete(model)` returns the trained model.
`Interrupted(model, error)` returns the committed model and the rejected
batch error. Retry with that model and the same sampler. Only a successful
update advances the permutation, cursor and random state. If state recovery
fails, `Unavailable(error, progress)` reports the last committed update and
sample counts. Restore a model and its sampler together from a checkpoint.
After a failed resident step, recovery reads the committed weights and
optimizer state, releases the failed plan and opens a fresh device with
the same execution identity. A failed readback, failed open or changed
identity returns `Unavailable` with the committed clock.
Preparation failures use the outer `TrainingError`. Applications that stop
on any failure can call `.into_model()`. For custom loops, wrap
materialization and the prepared step in `&sampler.with_next(&consume)`.
Arbitrary callback side effects remain the caller's responsibility.
For changing logical inputs, open one plan with `trainer.with_training_batch`
or `trainer.with_regression_batch`. The callback can call `&session.step()`
on the most recently bound batch or `&session.step_classification(batch, labels)` and
`&session.step_regression(batch, targets)` to rebind the next batch.
For a custom scalar loss on sequence or image batches, use
`trainer.with_objective_batch(inputs, targets, &loss, &body, identity: name)`.
In the body, `&session.step_continuous(inputs, targets)` binds a new batch with
the same logical shapes. The prepared session carries the target type, so an
image cannot replace a sequence even when both occupy the same matrix shape.
The trainer records the loss once for the whole scope.
For changing arrays, use `trainer.fit_batches(&sample, updates: n)`.
The callback receives the update index and mutable input and target arrays.
Fill both arrays on every call. The trainer records the objective once,
validates each target batch and refreshes both bindings before the update.
The batch geometry stays fixed for the duration of the call.
An exact checkpoint binds the objective that produced its optimizer moments.
Classification is the default when restoring. For regression, pass
`objective: .MeanSquaredError` to `restore_model` or `restore_model_file`.
For a custom loss, pass a stable `identity:` to `fit_objective_batch` that includes
the loss version and all gradient-affecting settings. Restore with
`objective: nn.TrainingObjective.custom(identity).unwrap()`. Anonymous
objectives can train a single segment and export weights. To deliberately
reuse moments with a different objective, supply the original objective
and `objective_continuation: .Some(new_objective)`. Loading weights starts
a fresh optimizer and allows a new objective.
Use `trainer.evaluate_regression(inputs, targets)` to compute mean absolute
error, mean squared error and root mean squared error, exposed as `mae`,
`mse` and `rmse`. The model runs on the selected device. The metrics use
Float64 residuals over all target entries and reject nonfinite values.
Use `model.forward(batch)` for the finite outputs before classification.
For repeated batches of the same shape, prepare `model.batch_predictor[rows]()`
once and call `&predictor.forward(batch)`. Both operations return independent
predictions whose logical shape comes from the model.
The one-shot `model.predict(input)` prepares a new plan for that input.
For repeated classification, prepare `model.predictor()` once and call
`&predictor.predict(input)` with a new feature row. Use
`model.batch_predictor[rows]()` and `&predictor.predict_batch(inputs)` for
a fixed-size batch. Both plans retain a snapshot of the model and borrow
the trainer until released. Recreate the predictor after changing weights.
Both classification methods upload each new host input on a GPU.
The prepared plan reuses its pending input storage and replay workspace.
Host classification downloads logits into reusable storage.
For subsequent device operations, use `predict_resident` to keep the
class indices on the device. Each result owns its indices independently
of the next replay.
A failed replay invalidates the plan.
`all_correct()` tests whether the report classified its entire batch.
`predict(input, ties:)` executes a new single input without inventing a
target class or computing a cross-entropy loss.
`save_weights()` exports the canonical weights and tied aliases as an
owned byte vector. `load_weights(bytes)` validates the complete archive
before replacing the current weights and optimizer with fresh moments.
A failed weight import leaves both unchanged; full checkpoint restoration
retains the saved optimizer and clock. Training segments reuse their resident execution plan and CPU workspaces through the
existing supervised trainer. A separate fit constructs a new segment.
`fit_batches_recoverable(&sample, updates: n)` invokes an external callback
with indices starting at zero for each segment. A callback error returns
the committed trainer in `Interrupted` if recovery succeeds. On the first
sample this is the original trainer. A successful callback can still supply
invalid data or encounter an execution or publication failure. Such failures
after preparation can return `Unavailable` with the last committed clock.
Preparation errors use the outer result. The caller owns all side effects
of the callback, including any cursor advance, even on a rejected update.
Use `fit_sampled` for transactional epoch sampler progress.
For an epoch sampler, use `&sampler.with_next(&consume)` inside a scoped
training loop. The consumer receives the proposed indices, fills the
batch and calls the prepared step. A failure preserves the order, cursor
and random stream even across a shuffle. To recover the last published
trainer after a refused update, return the error as the callback's success
payload and start a new training segment. A failed execution plan cannot
advance again. If the device cannot supply the committed state, finishing
the segment reports that failure.
`nn.UpdateInterval.new(500)` schedules actions on the optimizer clock.
Use `interval.due(update)` after a completed step and
`interval.next(completed, last)` to inspect the next boundary in a segment,
including its final update. A zero interval disables the event. Keep an
`nn.BestLoss.new()` per validation population and call
`&best.observe(loss)` to decide when to retain a checkpoint. Only a
strictly lower finite loss wins, so ties retain the first model.
`with_training(inputs, labels, inout body)` exposes a scoped
`ModuleTrainingSession`: call `&training.step()` for the bound batch or
`&training.step_batch(inputs, labels)` to refresh features and labels.
The callback result must be owned. The model, optimizer and device are
published together only after the prepared segment finishes. For indexed
models, `TrainingScope` and `SupervisedTrainer.prepare_indexed` expose a
single prepared `IndexedTrainingSession` with `step` and `finish`.
The underlying forward recording and geometry must stay invariant. The
callable is invoked once during preparation on either backend and is not
supplied to subsequent steps. Sample-derived computations must be represented
by graph operations with the recorded index and label order.
Use `prepare_indexed_accumulated` when one optimizer update spans several
physical batches of the same shape. Specify the number of independent
samples and labels in each physical batch and the number of contributing
batches. The sampler and forward callable also receive the zero-based
physical batch index. The forward callable receives the one-based global
optimizer update, including the restored clock. Recording begins with
the first update and batch; both plans advance recorded random addresses
by the relative sample offset on each replay. CPU and GPU both accumulate
target-weighted gradients before applying one mean, clipping operation
and optimizer update. `step_accumulated` accepts a `GradientObservation`.
Use `NoGradientObservation` for ordinary execution. An error invalidates
the prepared segment, preventing reuse or export of a partial update.
A resident session supports replay depth one or two and lends its plan
through `resident_plan()` for read-only diagnostics and explicit warmup.
`checkpoint` stores the numerical and gradient clipping policies. `restore_model` rebuilds
the architecture, verifies the complete checkpoint contract and restores
weights, optimizer and sampler before selecting the device.
Omit `clipping` to resume with the archived policy. An explicit override
such as `clipping: .Some(.Disabled)` requires `numerical_continuation: true`
when it changes that policy. Supervised checkpoint version 4 stores the objective contract,
clipping record and cumulative logical row count. Version 3 lacks the
objective identity and cannot establish an exact training continuation. Dropout advances from this
count when a later segment uses a different batch size. Versions before 3 lack the row count. Manual save and restore accept the same `architecture:`
identifier and require an exact match.
The typed trainer checks a versioned architecture digest at restore. It
covers composition, ordered parameter bindings, bias and activations.
Custom modules with runtime choices must implement `write_architecture`
to include their version, constants and stochastic settings. The default
identifies the concrete module type. Raw callbacks require a caller-owned
forward contract.
`save_checkpoint(path, sampler, data_identity, batch_size: ...)` writes the
multipart encoding atomically without a second payload allocation;
`restore_model_file` bounds file input and uses the same restore contract.
Both report typed read/write failures and keep the archive APIs available.
`parameters`
lends canonical storage; `into_parts` transfers the module, supervised
session and device to advanced callers.

`nn.IndexedForwardPlan.prepare` records a forward-only indexed model on a
selected GPU using its current authoritative weight snapshot. Supply the
packed indices and labels used by the recorded operations. Each replay
validates changing input bounds and class geometry, updates only required
bindings, returns a resident selected result and settles its workspace.
Reprepare after changing the source model or geometry. The plan refuses
stochastic dropout and invalidates after a backend failure. This low-level
resident inference facility uses the same graph operations and matrix
execution selection as training.

`nn.CpuIndexedForwardPlan` uses the same recorded forward graph and
immutable parameter snapshot on CPU. It keeps the logical execution plan,
retiring temporary tensors after their last consumer and clearing remaining
intermediates on error. No backward tape or per-sample parameter copy is
required. `nn.IndexedInference.prepare` accepts an optional GPU device and
runs either backend through one host-result API. The GPU path downloads
only the selected output, while the CPU path returns its owned output
directly. Use the same device selection for each call. Reprepare for new
model weights or geometry. `IndexedInference.class_losses` scores the
selected root as logits. Scoring targets are separate from recorded label
bindings. CPU and Strict GPU evaluation use the scalar Float64 class-loss
expression. Accelerated GPU evaluation chains stable per-row losses directly
to the resident logits and reads two Float32 words per row, preserving
finite extreme gaps on Float64 reconstruction. A nonfinite logit marks its
row with NaN. Predictable invalid target geometry is refused before replay.
An admitted resident scoring failure settles its replay and leaves the
plan terminal, as for a failed selected forward operation.
`nn.IndexedWindowScorer` batches independent fixed-span windows, uses checked
scoring geometry and excludes padded and leading context rows while summing
the scored Float64 losses in sample order. `mean_loss_ranges` receives
borrowed index and target slices and a fallible callback describing each
window; both ranges are checked before copying into reused scoring buffers.
For next-token evaluation, build `nn.EvaluationWindows.new(tokens, span)`
once and reuse it across model snapshots. Set `samples` and `seed` to retain
a deterministic sample of starts with replacement. The full cover scores
each target once, skipping the repeated prefix of the final window.
`CausalDecoder.evaluate` prepares the scorer and `IndexedWindowScorer.evaluate`
reuses an existing plan. Both accept an optional `TrainingProbeInput` with
a separate token region and nonzero seed. The probe draws new starts while
preserving the validation query positions and target count. To reuse the
same token identities across snapshots, prepare `nn.EvaluationRegions.new`
with the validation slice and optional training slice. Both scorers offer
`evaluate_regions` with a `training_seed` when scoring a probe. The prepared
regions borrow the token storage for their entire lifetime. The result
records the context, window count, target count, sampling seed and token
identity in an `EvaluationSpec`. Compare these specifications before comparing
scores. Mean loss, perplexity, bits per token and the optional validation-minus-training
gap use token units. For byte rates pass the actual scored byte counts to
`bits_per_byte` or `gap_bits_per_byte`.
A `nn.PreNormTransformerBlock[heads]` owns the attention projections,
two normalization layers, feed-forward layers and a semantic activation.
It checks exact residual shapes and accepts explicit probability,
attention and feed-forward dropout keys. Use its complete forward method
or the same projection, attention and finish segments when maintaining a
decoder cache. Runtime-selected geometry uses the dynamic attention and
Transformer construction APIs, which check the head count and head width
against the supplied projections and keep the same forward and adjoint rules.
The supplied layer handles retain their canonical parameter
names. The `shapes_only: true` option binds checked
parameter geometry without copying the authoritative weights into the
recording; a callback using this option must not inspect captured primal
parameter values. `nn.CachedDecoder.prepare` accepts a
`DecoderRecording` definition and prepares its selected full-prefix graph
and single-row segments using those same indexed forward plans. Prefill once,
then append one token at a time while the fixed-capacity prefix has room.
For a custom decoder, use `SupervisedTrainer.fit_indexed` with a recording
callback. The independent two-head fixture in `nn/cached_decoder.lin` calls
`record_prefill` and applies cross-entropy to the last row with one target
per prefix. It checks the resulting parameters and both optimizer moments
on CPU and GPU. The `prepare_decoder` shortcut uses the built-in causal
decoder and supplies its window and dropout schedule.
Inspect `CachedDecoder.storage()` to count live recordings, parameter
snapshots and their Float32 payload, and reserved and visible K/V storage.
The prefill recording is released after use. These counts exclude temporary
execution storage, device allocator overhead and driver memory.
The CPU and resident GPU use the same model specification, with only final
vocabulary scores read back. Explicit Strict and Accelerated configurations
use their specified arithmetic. A failed admitted step invalidates the
prepared decoder; a full-prefix refusal preserves it. The definition declares its maximum learned context. `nn.generate_tokens`
uses bounded candidate sampling with an explicit random key and checked
context. It uses the cache while the prefix fits and replays a fixed-span
full-context forward plan after eviction, when learned position indices shift.
`nn.generate_token` consumes an owned parameter collection to predict one
token with the same sampling, context and device rules. CPU inference adopts
the parameter buffers after checking the bindings. The reusable generation
operations keep the caller's model available for further predictions.
`nn.generate_tokens_into` uses the same sampling and context rules, passing
each token to an `nn.GenerationSink` without retaining the continuation.
Returning false from `accept` stops generation and reports the number of
accepted tokens. A later prediction failure leaves earlier deliveries visible.
`nn.generate_tokens_timed` returns the same continuation and an interval
with the number of measured tokens and elapsed nanoseconds. For a cached
prefix it includes the first prediction and subsequent draws. For rolling
generation it starts after the first shifted prediction prepares the
full-context plan. It requires at least two draws and refuses a continuation
that ends at the first eviction. `tensor.CpuMatrixForwardPlan` remains available
for advanced callers with a forward-only `MatrixProgram` and owned bindings.
`new_selected` retains requested forward slots and explicitly identifies
which input slots may change. `refresh_input` checks the existing extent and
updates that input without reallocating its storage; all other bindings are
immutable snapshots. `run_selected` validates indices and class labels
before execution and `output_at` borrows a selected result until refresh or
another run. A failed run exposes no stale outputs and can be retried.
Current CPU execution still uses the existing allocating tensor operations;
no steady-state allocation or timing claim follows from plan reuse alone.

Use `nn.adamw(learning_rate: 0.05, beta2: 0.99, weight_decay: 0.0)` to
set the second-moment decay and weight decay directly. Both the constant
and scheduled forms accept `beta1` and `epsilon` with the same defaults.
These settings take `Float64` values so validation
can reject invalid inputs before narrowing to `Float32`. When migrating a
call that supplied a typed `Float32` setting, use an explicit conversion.
For example, pass `beta2: Float64(beta)` when `beta` is a `Float32`. Floating
literals such as `beta2: 0.99` take their type from the parameter. The
`learning_rate` parameter of `nn.adamw` still takes `Float32`.

Use `tensor.ParameterGroup.adamw(learning_rate: 0.001)` for a checked AdamW
configuration with beta1 0.9, beta2 0.999, epsilon 1e-8 and weight decay 0.01.
Override individual settings with names such as `weight_decay: 0.0`.
These settings take `Float32` values. `scheduled_adamw` accepts an existing
checked learning-rate schedule.

In calls that used the former optional Float32 arguments, pass the value
directly in place of `.Some(value)` and omit the argument in place of
`.None`. For a run-time `Option[Float32]`, choose between supplying the
contained value and calling with the argument omitted. Use the same rule
for the scheduled form. A supplied zero weight decay still disables decay.
The model-level `nn` helpers take Float64 settings and validate them before
narrowing. A typed Float32 value can be passed to an `nn` helper with
`Float64(value)`. Use `Float32(tensor.adamw_beta2)` when passing that
published Float64 constant explicitly to the lower-level constructor.

`nn.evaluate_classifier` uses the same forward callable on an explicitly
selected CPU or resident device. It retains logits and mean loss while
omitting the reverse program on GPU. The returned fixed-shape report owns
scores, predictions, correct count and loss. Choose first or last maximum
on ties; nonfinite scores or loss are refused. `evaluate_classifier_batches`
accepts changing fixed-geometry samples, compiles one forward plan on GPU,
refreshes resident features and labels in place, and downloads only losses
and checked class coordinates for aggregate classification metrics.
CPU and GPU evaluation record a replay-compatible forward graph once.
Use `prepared: false` for an eager CPU callback that changes the graph
per batch. GPU evaluation rejects this request before invoking either
callback. With the default prepared evaluation,
parameters are copied once, only features and labels change, the callback
runs once, and the plan reuses its selected score and loss outputs.
Unsupported forward recording operations and missing feature bindings are
reported rather than retried with eager execution. This option is also
available through `evaluate_module_batches` and `ModuleTrainer.evaluate_batches`.
Every path rejects nonfinite scores, including a masked competitor with
finite loss. The default tie policy is `.First`. Pass `ties: .Last` to select
the last maximum.
`SupervisedTrainer.checkpoint` saves canonical weights, named optimizer
moments, exact rule and schedule words, synchronized update clock, shuffled
permutation and random cursor in one SafeTensors archive. Supply the data
SHA-256 identity and batch size. `restore_checkpoint` validates the declared
model, data, geometry and numerical policy before returning an owned trainer
and sampler; cross-device continuation uses the matching arithmetic contract.
For indexed training, `indexed_checkpoint` accepts an explicit
`IndexedCheckpointContract` and typed application state with a validation
callback. The `3-indexed` format records `BatchGeometry` for both physical and effective
batches, corpus identity, clipping, numerical and matrix policies, execution
identity and the completed optimizer clock. `inspect_indexed_progress`
checks the version and all eight progress words before returning the
recorded clock, geometry, matrix policy and clipping. Older formats are
rejected. `inspect_indexed_checkpoint` decodes the owned application
state and declared contract before constructing a model. A successful
inspection does not establish compatibility: `restore_indexed_checkpoint`
checks the canonical weights, aliases, shapes, groups and moments against
the constructed model before publishing the trainer and state. For inference
from an indexed training archive, `Parameters.load_indexed_checkpoint_weights`
checks the typed application state, clock, canonical weights, aliases and
complete record names before replacing the weights. It does not decode or
restore optimizer payloads and cannot qualify a training continuation.
File helpers use atomic replacement. For weights-only archives, `state_dict_with_metadata`
and its corresponding load and inspection operations carry a typed application
schema without optimizer or sampling state.
`ResidentTrainingPlan.download_weights` extracts model weights for inference
or weight-only export without downloading optimizer moments.
Both plans expose the last successfully published clipping multiplier.
`nn.CpuTrainer.collect` gathers a recording's unique parameter adjoints and
target-weighted loss into reusable host accumulation storage.
`step_model` checks the named model schema and scheduled optimizer groups,
then publishes the complete update atomically and returns the mean loss.
The trainer keeps one gradient buffer per distinct parameter between model
updates. The next collection overwrites each matching buffer before applying
the new target count. Releasing the trainer releases these buffers.
The lower-level `step` accepts externally accumulated gradients.
`prepare_decoder` returns a live indexed session for repeated updates.
Use `&active.snapshot()?` at a completed update to borrow a synchronized
trainer for validation or an indexed checkpoint. The next step reuses the
plan. On a resident device this operation reads both weights and optimizer
moments, so request it only at observation boundaries.
Both trainers notify the gradient observer once per published update. Pass an
`nn.GradientProfile.new(updates)` observer to `fit_decoder_observed` to
collect the global norm before clipping and count multipliers below one.
Use `skip: n` to ignore the first n observations and reserve space only
for the measured interval.
`nn.GradientProfile.window(updates, skip: n)` keeps the completed interval
through subsequent updates and stops requesting norm reductions after it.
`new` checks the full interval and rejects extra observations.
`summary()` returns nearest-rank percentiles for a complete interval only.
Use a zero-length profile to disable measurement. Device profiling adds
reductions and scalar readbacks. Ordinary training skips these measurements.
An unsuccessful candidate publication leaves model weights, moments and
optimizer clocks unchanged. A failed trainer cannot be reused.

Import `std.nn` to record common neural-network operations on an existing
`tensor.GradientTape[Float32, 2]`. `nn.linear_layer` consumes output-major weight
nodes with optional bias. `nn.layer_norm` accepts an epsilon and optional
learned gain and bias. `nn.repeat_position_rows` broadcasts an entire position
block into packed windows, accumulating its adjoints in the existing ordered
broadcast reduction. `nn.scaled_dot_product_attention` accepts independent
causal attention planes and an optional dropout rule and key.
`nn.causal_self_attention[heads]` accepts token-major packed QKV projections.
`nn.causal_projected_attention[heads]` accepts three separate token-major
projections and shares the same head arrangement and differentiable
attention implementation. `CausalSelfAttention.separate` owns three
independent output-major linear layers, avoiding a joined QKV materialization.
Both forms return token-major rows with identical random addresses.
For cached decoding, `AttentionProjectionValues.split(&graph)` resolves the
three token-major projections in the current recording. A packed QKV
projection keeps its single matrix product and selects its three column
ranges. The decoder can retain K/V as selected roots and pass the same
Q/K/V to attention without repeating those selections. Foreign recording
values and incompatible projection shapes are refused. These functions receive the graph explicitly
and produce ordinary graph nodes suitable for eager differentiation or
resident matrix replay. The reusable
`nn.CausalDecoder` composes these operations for a complete pre-normalized
decoder. It checks the embedding, position and projection geometry at
construction, and its `logits`, `loss` and cached generation share the same
layer handles. `nn.DecoderDropout.new` assigns logical windows to independent
embedding and per-block streams. The loss checks the plan's geometry and
physical batch before recording. `SupervisedTrainer.fit_decoder` uses the
optimizer clock to derive those addresses and returns the trained session.
`CausalDecoder.scorer` prepares a reusable loss scorer at the requested
context using the same layers and numerical policy.

`DecoderArchitecture.build` constructs the packed pre-norm model and its
parameter registry together. Supply `DecoderNames` for external checkpoint
paths and separate optimizer groups for matrix weights and gains. The
model can tie the output projection to its token table without consuming
another initializer stream. `DecoderDimensions.physical_window_limit`
bounds the packed projections and attention scores by the portable shader
byte limit before constructing the model.

`CausalDecoder.profile` accepts the same token geometry and numerical
policy as the decoder scorer. It returns an observation for each layer
in model order. Each observation reports RMS, within-row variance and
covariance for the residual and update at both additions, and the RMS,
element count and zero count after activation. Profiling selects
intermediates of the original packed forward computation. The plan retains
the selected outputs. On a GPU, activation RMS uses the scaled gradient
norm reduction and zero counts use exact sums of bounded row segments.
For each residual pair, the GPU reduces products and shifted sums within
each row. The host pools the resulting eight scalars per row in Float64
and computes nearest-rank percentiles of row variance. A pair with
overflow, underflow or severe cancellation within or across rows uses the
Float64 host calculation for that pair.
`profile_details` reads six statistics per attention query, with a host
check of the visible prefix when rounding could change mass validation.
Use bounded batches when observing deep or wide models. To compare attention over
specific positions, pass one half-open `AttentionQueryRange` per window
to `profile_details` through `attention_queries`. Each range selects
queries while retaining their original positions and available keys.
Omit the option to observe every query. Residual and activation statistics
always cover every row.
Use `windows.profile_inputs(tokens, count)` to pack the first `count`
windows from an evaluation. Set `distributed: true` to select one midpoint
per consecutive group instead. The returned `ProfileInputs` includes the
window offsets, packed token IDs and query count per head. With
`scored_attention: true`, pass `inputs.attention_queries()` to
`profile_details` to exclude repeated prefixes from attention statistics.

`nn.FeedForward[width, expanded]` stores the two affine projections using
output-major weights. Resident feed-forward uses the same logical layout
and consumes the right-transposed operand directly. Weight adjoints and
optimizer moments use that layout.
`nn.feed_forward_rows` and `nn.feed_forward_backward` provide the existing
fixed-array CPU implementation, with ReLU or exact GELU. For resident tensors,
`nn.queue_feed_forward` returns the pending output and an owned backward tape.
`nn.queue_feed_backward` consumes that tape and the upstream derivative,
returning input, weight and bias gradients with the same arithmetic policy.
MiniGPT uses the shared decoder graph for CPU and resident execution.

`nn.AttentionParameters[width]` owns the four projection matrices.
`nn.projected_attention` and `nn.projected_attention_backward` provide the
fixed-array CPU layer and pullback. `nn.queue_projected_attention` and
`nn.queue_projected_attention_backward` perform the corresponding resident
operations, carrying the selected matrix and softmax policies through their saved tape.
The example uses these same library layers for both its training backends.

`tape.stacked_matmul(left, right, planes)` treats a rank-two slot as
consecutive equal-sized matrix planes. Inputs shaped
`[planes * rows, inner]` and `[planes * inner, columns]` yield
`[planes * rows, columns]`. `tape.stacked_transpose(input, planes)`
transposes within each plane. Both operations reject a zero plane count
and incomplete planes. The forward and reverse programs preserve plane
boundaries. GPU replay uses the existing batched tensor kernel and can
read both operands from the same pending producer.

`tape.swap_row_groups(input, outer, inner)` swaps the middle row axes
of a matrix interpreted as `[group, outer, inner, column]`. Replay supports
it and the tape's existing rank-two reshape. Use
`tape.stacked_causal_softmax(input)` to restart causal masking for each
square plane of a matrix shaped `[planes * time, time]`.

Softmax backward uses the probabilities computed on that execution.
Fully masked lines have zero probabilities and zero score derivatives.
Log-softmax subtracts the log of the compensated weight sum from each
centered logit. This preserves finite log probabilities when a weight
underflows. Its pullback subtracts the exponentiated log probability
times the compensated sum of incoming gradients on that line. Backward sums along
each expanded axis before accumulating into a shared source. Both the
forward and reverse programs retain rank two. Detachment aliases the
forward slot and cuts the reverse edge. Repeated operands accumulate
both contributions. A reachable unsupported operation returns
`UnsupportedDerivative` during compilation. An out-of-range output
returns `UnknownNode`. Unrelated nodes are omitted.

`layer_norm` records its positive epsilon. Replay recomputes population
variance across the last dimension from the bound inputs. To train an
affine normalization, follow it with `binary_broadcast` multiplication by
a one-row gain and addition of a one-row bias. Their derivatives sum
over rows. The device keeps the normalized values and one inverse
deviation per row until the corresponding backward step. Multiple
consumers share that state and their incoming gradients accumulate
before the step. A detached-only normalization releases the state
immediately after forward.

1. Read the first `program.input_count()` entries of `program.steps()`.
   Each `Input(node)` names the original leaf and each step gives its
   exact shape. Inputs appear in original node order.
2. Build a vector of pending Float32 matrices in that order. For each
   slot from `program.input_count()` up to but excluding
   `program.binding_count()`, append one pending matrix in slot order.
   Use the shape at that slot. The executor checks shapes and relies
   on the caller for contents.

   - When `program.mask(slot)` returns a slice, upload it once and
     append a ready chain. Zero includes an entry and one excludes it.
     Changing the mask changes the exclusions in both passes, including
     causality if it allows future keys. The program stores one Float32
     per score in a masked softmax. Ordinary softmax needs no binding.
   - Otherwise `program.dropout(slot).unwrap()` gives `(rule, key)`.
     Append the pending multipliers from
     `device.dropout_mask_pending(rule, key, shape)` after handling its
     result. Use the original key for repeatable replay or supply a fresh
     key for this update and site. Both passes read the same multipliers.
     Attention backward uses the original probabilities before dropout.
     Disabled dropout is an alias with no binding or dispatch.

   Pass the vector and a separate pending upstream matrix to
   `gpu.queue_matrix_program(program, inputs, seed)`. It consumes both
   arguments even on failure. It checks all dimensions before queuing
   new work. The pending chains must use a compatible device.

   For a recording with class losses, use
   `gpu.queue_matrix_program_with_targets(program, inputs, seed, labels.as_slice())`.
   Build `labels` in reachable loss-node order. For each index below
   `program.target_count()`, call `device.class_targets(shape, ids)` or
   `handle.class_targets(shape, ids)` with `program.target_shape(index).unwrap()`.
   The shape is always [lines, classes], even for class axis zero.
   Supply one zero-based UInt32 class per line. The constructor checks
   the range before upload. The program stores no example IDs. The queue
   borrows the resident labels and rejects missing, extra or mismatched
   bindings before submission. Release the labels after use.

   A mean loss has shape [1, 1]. Its pullback multiplies the mean-scaled
   logit gradient by the incoming scalar and restores the original axes.
   Supply finite logits. As in `mean_cross_entropy_pending`, nonfinite
   logits become NaNs on device, including negative infinity used for
   masking in some CPU objectives. Per-line losses are unsupported.

   To replay `gather_axis` and `scatter_add_axis`, including row lookups
   in embedding tables, call
   `gpu.queue_indexed_matrix_program(program, inputs, seed, targets, indices)`.
   Pass `.None` for no class losses or `.Some(labels.as_slice())` otherwise.
   Pack exactly `program.index_count()` UInt32 coordinates into one host
   slice. Concatenate one list per reachable indexing operation in tape
   order. A gather takes one ID per output coordinate on the selected axis.
   A scatter takes one per input coordinate. For example, gathering rows
   [1, 0, 1] and then adding them into rows [3, 2, 3] takes [1, 0, 1, 3, 2, 3].
   The queue validates every range before submission. The reverse pass
   reuses those IDs. Gather gradients add in source order at repeated IDs,
   and each scatter update receives the gradient of its destination.
   Column indexing transposes around the row operation. The recording
   keeps no example coordinates. The row operations stage the supplied
   indices at submission, so the host slice can be reused after queuing.
   A row lookup reads the saved table directly, avoiding a full-table
   identity map. Outside a program, use `pending.retain_output()?.gather_rows(ids)`
   to start a separate lookup while keeping the producer available for
   another operation. Use `pending.then_gather_rows(ids)` to advance the
   producer itself. Both accept repeated and empty selections and return
   `GpuError.Shape` for out-of-bounds IDs.

   For selected replay, `selection.prepare_input_transposes(weights)` prepares
   only materialized leading-binding transposes. For unselected replay of
   several windows with the same leading bindings, use
   `gpu.prepare_matrix_input_transposes(program, weights)` with the
   resident matrix slice in binding order. Pass its slice to
   `gpu.queue_indexed_matrix_program_with_transposes`. Weight shapes are
   checked before preparing transposes. The prepared entries pin their
   source buffers. Replay uses an entry only when the actual input is
   that buffer with the same dimensions. A changed input uses the usual
   transpose. Release the entries after collecting the dependent work
   and prepare again after an optimizer update.

   To expand a saved tensor on a separate chain, call
   `pending.retain_output()?.broadcast_to(shape)`. It uses the same
   trailing-axis checks as `pending.then_broadcast_to(shape)`. New leading
   axes and singleton dimensions may expand. Empty results still depend
   on the producer. Matrix replay reads the saved input directly into the
   expanded output without first making an input-sized copy.
3. In the returned vector, `program.output()` indexes the forward result
   and `program.gradient(node)` gives an optional adjoint slot. A node
   outside the reverse path or outside the recording has no slot.
   Multiple observations can share a slot. Use `retain_output()` to
   queue readers before consuming any chain.
4. Settle the chains before downloading results. For example, pop and
   wait in reverse order, using the original slot numbers to identify
   the outputs. Release unused jobs and resident tensors.

To split a projection into heads, use `slice` with the time and feature
offsets, then `concat` the results along the feature axis. Slice backward
fills the surrounding positions with zeros. Concatenation backward splits
the incoming matrix at the original left extent. Contributions from
overlapping regions or repeated operands add at their shared source.
Neither operation needs an extra input binding.

This initial executor keeps all intermediate jobs until the caller
settles them. Binary steps start an independent left chain with an
identity map and retain the right operand. There is no intermediate
host readback. Memory use grows with the program and these copies.
Full-size decoder memory and replay performance remain unqualified.

`gpu.warm_matrix_products(device, program, repetitions)` optionally runs
isolated Float32 products before unselected replay. It uses the recording's
arithmetic. `selection.warm(device, repetitions)`
uses the selected execution policy and actual retained product layouts,
including direct left and right transposes and batched planes. Both return the number
of distinct nonempty launch geometries across forward and reverse steps.
Zero repetitions returns zero without scanning the program. Each geometry
uses temporary inputs filled with 0.25 and waits for every result.
The runtime may retain a measured choice for later submissions on that
device. It still checks the actual inputs before using a classified product.
Include warmup in end-to-end timings, especially for short segments.

`program.storage_bytes()` scans the instructions without allocating.
It returns `None` on UInt64 overflow. Otherwise `total` sums four bytes
per matrix element across the slots returned by the queue. The parts
are `inputs` (including constants), `masks` (exclusions and dropout),
`seed`, `forward` and `reverse`. A slot serving several consumers counts
once. Separate bindings count separately even if the caller aliases
their storage. These are logical sizes. They exclude the program itself,
class and indexing data, retained state internal to operations, temporary
copies, driver allocations and alignment. Measure peak memory separately.

From the repository root inside `nix develop`, run
`zig build test-gpu-matrix-pullback` to check shared weights, exact
GELU, affine normalization, broadcast bias
gradients, indexed embeddings, mean class loss and split causal heads
on hardware. Use `zig build test-gpu-decoder-tape` for accumulated
adjoints and dropout replay. Run `zig build test-gpu-dropout` to check
mask reuse, bypass shape checks
and attention gradients. These commands require every named case to
pass and fail if the device is unavailable.

## Apply GELU and differentiate it

Use `&tape.activate(node, .Gelu)` or `&tape.activate(node, .Relu)` on
a Float32 tape to record an activation by name. Eager backward uses
the saved local slope. A matrix program evaluates the activation and
its slope at the newly supplied preactivation. `tensor.gelu_slope` is
the derivative of Gaussian-CDF GELU. `tensor.relu_slope` returns one
for positive inputs and zero otherwise, including at zero. The named
rules use the same slope multiplication as `map_with_derivative`.
Both `.Gelu` and `.GeluAccelerated` use the Linea Gaussian-CDF value
and slope. The graph preserves the requested policy. A split map can
produce both components in one pass.
An arbitrary callback passed to `map_with_derivative` works for eager
backward and fixed-recording pullbacks. Matrix compilation rejects it
because recorded numeric slopes cannot determine a new input's slope.

Use `input.map(tensor.gelu)` on Float32 preactivations. GELU computes
`x Φ(x)` using the standard normal CDF, as in the exact GELU mode of
nanoGPT. The implementation evaluates the Gaussian tail with a polynomial
for the scaled complementary probability. This preserves small negative
outputs and avoids the cancellation in subtracting a rounded CDF from one.
Float32 results can differ by rounding from an implementation using erf.

Keep the **input** for `upstream.zip_with(input, tensor.gelu_backward)`.
Different negative inputs can produce the same output with different
slopes. For automatic differentiation, pass `tensor.gelu_with_derivative`
to `GradientTape.map_with_derivative`. The combined rule evaluates the
Gaussian tail polynomial and exponential once per input and reuses them
for the value and slope. The slope is `Φ(x) + x φ(x)`,
where φ is the standard normal density. It is one half at either signed
zero and approaches zero and one at the negative and positive limits.
The forward operation preserves signed zero, maps negative infinity to
negative zero and preserves positive infinity. NaNs propagate.

For a fixed Float32 row with bias, `tensor.biased_gelu_with_derivative(row, bias)`
returns the activated row and its local slopes. It adds the bias before
evaluating the same Gaussian tail. Fixed feed-forward layers reuse each
projected row for its activation and the corresponding bias row for its
local slopes.

## Multiply fixed matrices

Use `tensor.fixed_matmul(left, right)` for nested arrays with dimensions
known at compile time. Multiplying an M by K matrix by a K by N matrix
returns an M by N array. Each dot product starts at zero and accumulates in
index order, as in strict CPU tensor multiplication. The operation borrows both
inputs and needs no allocator. Allow space for the result on the stack.

`left.matmul(right, policy: .Strict)` requests the ordered, separately rounded
product. `matmul` and `batched_matmul` default to `.Accelerated`, which permits
qualified full-precision Float32 matrix algorithms with a bounded intermediate
underflow allowance under the error contract in [ADR 0364](../docs/adr/0364-matrix-products-select-a-numerical-contract.md).
The strict implementation is a valid portable fallback. Unsupported hardware
and operands outside the admitted numerical range use that fallback on the
same storage. Native Metal can use bounded zero padding and crop unaligned
accelerated matrix products while preserving their logical shape. Explicit
arena budgets use the original product layout. Integer and other element
types retain their existing contracts.

Both CPU policies use the same ordered Linea contraction. The CPU implementation
interleaves independent output columns and preserves the order of each dot
product. There is no external matrix provider on this path.

For a plain heap-backed CPU product, `left.batched_matmul_with_policy(right,
policy: .Threads(4))` uses disjoint output-row views for the portable
contraction. The host worker policy controls row partitioning. Both
numerical policies use the same ordered contraction on this path. Both operands may share their storage. All workers are joined
before returning the result, which uses the left operand's allocator.
Heap-backed Float32 tensors and resident pending Float32 tensors also offer
`left.seeded_batched_matmul(right, initial)`. Its checked output-shaped seed
is read before the first term of each Strict contraction. A zero-length
contraction preserves every initial word, including signed zero. The pending
form consumes all three pending operands and carries their dependencies.
The resident implementation packs the left operand and seed on the device
and uses the ordered kernel. See [ADR 0452](../docs/adr/0452-strict-recorded-contractions-preserve-live-adjoint-seeds.md).
`.Automatic` bounds portable workers according to the available execution
context and work per row. For the ordered implementation, `.Sequential` and
`.Threads(1)` select the ordinary serial product, as do checked integer
products and empty contractions.
Compiled epilogues remain sequential.

The eager CPU tape uses ordered products and adjoints under both policies.
For sufficiently large products it blocks the pullback of distinct operands.
Each contraction starts at its existing adjoint and visits the same
terms in the original order. It transposes the
right operand per batch and product node, and snapshots the incoming
derivative into a second reusable scratch buffer. The other gradient reads
the left operand by stride. `GradientTape.new_with_policy(.Threads(8), numerics: .Strict)`
allows eager ordered products and these distinct-operand pullbacks to use
independent output-row workers. Each worker receives only its disjoint destination
view and reads immutable source spans. `new()` defaults to accelerated arithmetic with sequential portable workers.
`reset()` retains its worker, inherited numerical and matrix override policies. Small products and
scratch allocation refusal select the scalar traversal. Shared operands
retain the original interleaved contributions. Plan-only GPU recording
retains its existing execution path.

For Float32 and Float64 arrays, `tensor.fixed_matmul_backward(left, right, upstream)`
returns both input gradients. Pass an M by N array of output derivatives.
The operation computes `upstream × rightᵀ` and `leftᵀ × upstream` without
materializing either transpose.

When the weights hold one row per output feature, use
`tensor.fixed_linear(input, weights)`. For a batch of M inputs with K
features and N weight rows of length K, this returns M rows of N scores.
It computes `input × weightsᵀ` without adding a bias or activation.
`tensor.fixed_linear_backward(input, weights, upstream)` returns the input
and weight gradients in their original shapes, summing contributions
across the batch. Both operations use the same ordered products as
`fixed_matmul`.

## Keep a bounded array window

`mem.append_window(&values, live, limit, next)` appends a copyable,
owned value to the active prefix of a fixed array. A full prefix
discards its oldest value and keeps the survivors in order. The
operation returns the new prefix length and leaves slots beyond the
limit untouched. A zero limit, a limit beyond the array, or a live
length beyond the limit returns `None` without changing the array.

## Numerical assertions

`testing.assert_close(actual, expected, .Absolute(1e-6), "model values")?`
compares Float32 or Float64 scalars, same-sized fixed arrays, slices and
host tensors without allocating on success. Float32 values are promoted
for `.Absolute`; use `.NativeF32(limit)` for a native Float32 subtraction
and threshold. `.RelativeL2(limit)` uses the ordered Float64 squared sums
of `num.Difference`; `.Both(absolute, relative_l2)` requires both criteria.
Nonfinite observations or invalid thresholds refuse, and host tensor
dimensions must match before comparing values. On failure the assertion
reports the worst index, values, raw bits, ULP distance and aggregate errors.
Use explicit checked readback to compare GPU results.

## Draw reproducible samples

For sequential sampling in a CPU simulation, start with
`var rng = num.XorShift64.new(42).unwrap()`. Seed zero returns `None`.
`(&rng.index(n)).unwrap()` draws from 0 through n − 1. A zero bound
returns `None` without advancing the state. The generator applies XOR
shifts left 13, right 7 and left 17 to a UInt64, subtracts one from the
output and rejects the incomplete upper interval before taking the
remainder. This removes modulo bias over the full nonzero state cycle.
Use this generator only for non-cryptographic applications.

`(&rng.window_starts[6](length, width)).unwrap()` draws six independent
start indices with replacement from 0 through `length - width` inclusive.
Pass the full extent including any future targets. A width of zero or
greater than the input length returns `None` without drawing. A valid
zero-count batch draws nothing. Even the only possible start consumes
one draw per item. Save `rng.state_word()` and pass it to
`num.XorShift64.new` to resume at the next draw.
`num.next_window(source, start, &inputs, &targets)` fills existing adjacent
input and next-element target buffers. `rng.next_windows` fills a packed
batch sampled with replacement and returns the proposed random cursor;
publish it after the consumer accepts the batch. Refusal leaves the buffers
and cursor unchanged.

`&rng.shuffle(&values)` permutes a `mem.Vec` of owned, copyable values
in place with constant scratch space. Fisher–Yates draws once per
remaining prefix, from length n down to 2, including self-swaps. Empty
and singleton vectors leave the state untouched. Copying the generator
replays the same draws given the same bounds.

`num.EpochSampler.new(count, seed)` owns a shuffled permutation. Draw a
fixed batch with `&sampler.next[rows]()` without an allocation per batch.
Each index is visited once per epoch, and a batch can cross into the next
epoch. Save its `permutation()`, `position()` and `random_state()` together;
`EpochSampler.restore` rejects duplicate or out-of-range indices, invalid
random state and an out-of-range cursor before resuming.

`tensor.RandomKey.from_seed(seed).with_stream(stream)` selects a Philox
stream. Use `tensor.random_uniform(key, shape)` to allocate a Float32
tensor or `key.uniform_block(n)` for four values starting at offset
`4 * n` in the same sequence. Each value lies in [0, 1). Reading a
block leaves the key unchanged.

CPU and GPU draws use the same Linea Philox rounds. `device.generate_words`
queues a checked function of a row-major UInt32 index and seven constant
words. It returns a pending UInt32 tensor. Unsupported device functions
return `UnsupportedFunction`. The compiler lowers the function for the
selected device, including the exact two-word products used by Philox.
For an existing pending or retained UInt32 tensor, `input.map_indexed_words(body, words)`
also passes the element's value immediately after its index. A retained
input starts an independent chain. A pending input advances its chain.

Use `key.with_offset(i)` to start at sample `i` without generating or
allocating the preceding samples. The offset counts individual values.
It replaces any previous offset and survives a change of stream.
For example, `key.with_offset(3).uniform_block(0)` returns samples 3
through 6. Normal initializers also preserve the original Box-Muller
pairs when the first requested sample has an odd index.

Use `key.advanced(n)` for a relative offset within an existing stream.
It returns `None` if the new sample index would overflow UInt64.
For example, `key.with_offset(27).advanced(9).unwrap()` starts at
sample 36. The original key still starts at its original offset.

### Reuse an inverted dropout mask

`tensor.Dropout.new(p)` accepts finite Float32 probabilities from zero
up to but excluding one. For training, `rule.mask(key, shape)` returns
an optional Float32 mask. The `mask_in` form takes the allocator first
and reuses the draw buffer. With `training: false` or zero probability
the rule returns `None` without allocating or drawing. Pass the input
and gradient through unchanged in this case.

Each row-major Philox draw below `p` gives zero. All other lanes use
`1 / (1 - p)`. Use `input.zip_with(mask, tensor.apply_dropout)` and
`upstream.zip_with(mask, tensor.apply_dropout)` with the same mask.
These are ordinary floating-point products, so multiplying a dropped
nonfinite value by zero can produce NaN. On a CPU recording,
`&tape.dropout(node, rule, key)` stores the multipliers as local
derivatives. Float64 recordings widen the same Float32 multipliers.
Disabled rules return the original node after checking its index.

For embedding or residual dropout on a pending Float32 device tensor,
`gpu.dropout_pending(device, input, rule, key)` consumes the chain and
returns an output and a linear `DropoutState`. Call
`state.backward(upstream)` once with the same shape, or release the state
if no gradient is needed. A shape mismatch returns `GpuError.Shape`.
With dropout disabled, both calls pass through the incoming chain and
queue no work. Enabled dropout saves seven words describing the draw.
Both passes use the same row-major index and draw parameters to apply
each multiplier directly to its element. The state borrows the device
until backward or release. Selected training replays likewise compute
the multiplier at each use, including the logical microbatch offset.

For attention use
`gpu.masked_softmax_dropout_pending(device, scores, exclusion, axis, rule, key)`.
The scores already include the attention scale. Nonzero exclusion
entries hide logits before softmax. Use the returned weights for mixing
values and computing their gradient. The returned `SoftmaxDropoutState`
retains the forward arithmetic (Accelerated by default, or explicit Strict)
and takes the gradient of those mixing weights in `state.backward(upstream)`.
It applies the same indexed dropout draws before differentiating softmax with
the original probabilities. Multiply the resulting score gradient by
the attention scale when differentiating the unscaled dot product.
Disabling dropout leaves the masked softmax and its derivative in place.
Neither helper waits for completion or downloads the mask.

For queued GPU work, `device.dropout_mask_pending(rule, key, shape)`
returns an optional pending mask. When present, call
`mask.retain_output()` before passing the mask to `Pending.zip`.
Use the saved dependency with `then_zip_retained` in backward. Both
operations take `tensor.apply_dropout`. No mask bytes cross the host
boundary. Enabled rules generate the mask directly in one Philox dispatch,
with the same binary32 multipliers as the CPU rule. Disabled rules submit
no work.

When both operands must stay available, call `retain_output()` once for
each operand. The saved inputs support `left.zip(right, body)` for equal
shapes and `left.matmul(right, epilogue)` for compatible matrices.
`left.concat(right, axis)` joins blocks in operand order.
`left.broadcast_zip(right, body)` broadcasts the left input to the
right shape before applying the function. Repeating a scalar across
each trailing run uses a compact input. Other broadcast patterns
may materialize an expanded tensor. Each operation starts a new
chain in the left input's allocation domain. The two inputs
can even be separate references to the same result. Neither producer
advances, and neither needs an identity copy. Wait for all consumers
before downloading shared storage.

Saved Float32 results can also start `softmax(axis)` and
`softmax_backward(probabilities, axis)`. For matrices,
`layer_norm(epsilon)` returns a pending matrix and a linear state.
Pass that state to `layer_norm_backward(state)` on a saved upstream
gradient or release it. Each operation consumes the saved references.
The original producers remain available to queue further work. The
first reduction or product starts an independent chain, then uses
the same arithmetic and shape checks as the corresponding `then_`
method.

Choose a different key or stream for each independent mask. Reusing
a key replays the same flat sequence even when the rank changes.
Splitting one draw into smaller calls with the same key repeats the
prefix. For sample-major masks, make one plan per layer and operation
with a unique stream ID. For example, use
`let plan = tensor.RandomBatch.new(71, 9, 7, 5).unwrap()` for seed 71,
stream 9, seven items per effective update and five draws per item.
`plan.key(update, first, count)` returns a key starting at sample
`(update * items + first) * width` with zero-based indices. It reserves
no storage. Consume exactly `count * width` values. The key itself
does not enforce that limit. Empty or out-of-range slices, empty plans
and overflow of the full update reservation return `None`.

At update 3, splitting seven items into groups of one, two, three and
one uses offsets 105, 110, 120 and 135. Reconstructing the same plan
from saved settings and the number of completed updates reproduces
the next mask. Repartitioning preserves draws when the effective batch
size, item order and element order stay fixed. For a different layout,
assign offsets by logical coordinates before permuting the mask.

### Initialize weights

For weights, choose a zero-centered Float32 initializer. Use
`tensor.Initializer.uniform(bound)` for a symmetric interval or
`tensor.Initializer.normal(deviation)` for a standard deviation.
Both return `None` for negative or nonfinite scales. Zero fills with
positive zero. The normal initializer also rejects scales that could
overflow at the largest Box–Muller radius. It converts each pair of
Philox words to a radius and angle in Float64. Normal samples can vary
in their last bits across math libraries.

Use the layer's input and output widths as the fan counts, regardless
of the physical weight layout. `Initializer.xavier(fan_in, fan_out, .Uniform)`
targets variance `2 / (fan_in + fan_out)`. For ReLU,
`Initializer.kaiming(fan_in, .Normal)` targets `2 / fan_in`. Both support
`.Uniform` and `.Normal` and require positive fan counts.

```linea
let key = tensor.RandomKey.from_seed(42).with_stream(3)
let init = tensor.Initializer.kaiming(128, .Uniform).unwrap()
let weights = init.matrix[512, 128](key)
```

`matrix` fills fixed storage directly. Use
`init.samples_in(mem.system(), key, [UInt64(512), 128])` for an owned
CPU tensor. The two forms share a row-major prefix across shapes, even
when rows end in the middle of a four-sample block. Give each parameter
its own stream and upload CPU weights explicitly for device execution.

## Score a class or attend to a prefix

Use `tensor.class_loss(logits, target)` to score one observed class from a
slice of Float32 logits. It returns the negative log probability in nats as
Float64 and skips gradient calculation. Empty rows, invalid class indices
and nonfinite logits return `None`.

For fixed batches, `tensor.mean_cross_entropy_with_gradient(logits, targets)`
returns the mean loss and one derivative per logit. The CPU computes losses
in Float64 before rounding the mean to Float32. The fixed batch, gradient
tape and resident operation normalize gradients in the input precision.
They sum exponential weights in class order with compensation, then sum
the competing probabilities separately. The negative of this second sum
preserves the target gradient even when the target probability rounds to
one. Floating-point rounding can still differ when accumulating gradients
across multiple windows. The tape treats negative infinity as a masked
class. A NaN or positive infinity invalidates only the affected class
line. The fixed batch requires finite logits.

Use `&tape.cross_entropy(input, axis, targets)` for one loss per class
line or `&tape.mean_cross_entropy(input, axis, targets)` for a single
loss with every dimension set to one. Supply one UInt32 target per line
in row-major order over the other axes. The mean rejects empty batches.
It accumulates in Float64 with compensation and rounds once to the input
type. Near the Float64 limit it scales the sum and any overflowing finite
logit difference before averaging. A masked target gives infinite loss
on an otherwise valid line. An invalid line makes the mean NaN.

The resident mean normally stores half losses to keep differences of
opposite finite extremes in range. When competing probability is below
1/1024, it keeps the full loss until after dividing by the largest stored
magnitude (at least the smallest normal Float32). It then halves those
scaled entries, sums with compensation and divides by half the row count
before restoring the scale. This avoids rounding the smallest positive
loss to zero before scaling. Devices that flush subnormals can still
round tiny exponential weights to zero.

Use `tensor.attend_prefix(query, keys, values, visible, scale)` for scaled
dot-product attention over fixed Float32 arrays. Keys and values share a
row count and can have different widths. The query has the key width.
The result holds the weighted output and one weight per row. Hidden rows
are never read and have zero weight. Zero visible rows give a zero output.
A prefix longer than the table returns `None`.

For a full causal head, use `tensor.causal_attention(q, k, v, scale)`.
During training with probability dropout enabled, generate one mask per
head with `rule.mask(key, [time, time])`. Pass its flat Float32 values
to `tensor.causal_attention_dropout(q, k, v, scale, mask.values())`.
Both dropout operations return `None` on a length mismatch. The caller
supplies inverted dropout multipliers in row-major order. Entries above
the diagonal are ignored. A retained probability is scaled by the
multiplier without renormalizing the row. The returned `weights` hold
the original softmax probabilities, even if a whole row drops out.

For forward diagnostics, implement `tensor.AttentionLogitObserver` on an
accumulator and pass it by `inout` to
`tensor.causal_attention_observed(q, k, v, scale, mask, &accumulator)`.
The observer receives each visible scaled Float32 logit once, in row-major
order, before softmax and dropout. The result is the same as ordinary
attention with `None`, or dropout attention with `Some(mask)`. A mask length
mismatch returns `None` before observing any logits.

Call `tensor.causal_attention_dropout_backward(q, k, v, pass.weights, dy, scale, mask.values())`
using the same multipliers, either saved or regenerated. The value
gradient uses the scaled probabilities. The softmax backward pass uses
the original probabilities and scales the incoming probability gradients
by the mask. A dropped entry can still have a nonzero score derivative
because the score affected the softmax denominator. When dropout is
disabled, use `causal_attention` and `causal_attention_backward` directly.

When training needs only query, key and value adjoints, use
`tensor.causal_attention_inputs_backward(q, k, v, pass.weights, dy, scale, mask)`.
It retains one row of intermediate weight gradients and returns the same input
adjoints as the corresponding score-producing pullback. Use `None` for
ordinary attention or `Some(flat_mask)` for dropout. An incorrect mask length
returns `None`.


On a CPU `GradientTape[T, 2]` with `Float32` or `Float64`, call
`&tape.causal_attention(q, k, v, scale)` with four node numbers. Queries
and keys have shape `[time, key_width]`, values have shape
`[time, value_width]` and the scale has shape `[1, 1]`. All extents must
be positive. The tape checks the shapes and reserves storage before
recording the head. The resulting `tensor.AttentionNodes` exposes the
scaled `scores`, causal `probabilities` and mixed `output` node numbers.
Seed the output with a gradient of shape `[time, value_width]`. The tape
accumulates gradients for shared inputs and the scale. Future positions
have zero probability and receive zero score gradient from the mix.

Pass `dropout: .Some((rule, key))` to apply inverted dropout to the
probabilities before mixing values. The draws follow the entire square
score matrix in row-major order, including masked positions. The
`probabilities` node still gives the original softmax. Omitting dropout
or passing a zero rate records no dropout node.

For incremental causal attention, create one
`tensor.AttentionCache[capacity, key_width, value_width]` per head with
`tensor.AttentionCache.new()`. Call `&cache.append(query, key, value, scale)`
once per position. It stores the new key and value, then attends the query
to every stored row, including the new one. The returned `AttentionRow`
has the same output and probabilities as `attend_prefix` on those rows.
`cache.length()` counts stored rows. A full cache returns `None` unchanged.
The cache owns fixed arrays and performs no allocation. Call `&cache.reset()`
to start a new sequence or when earlier positions or projections change.
Reset makes old rows invisible and retains their storage.

### Recorded softmax arithmetic

`stacked_causal_softmax(input)` and `masked_softmax(input, axis, excluded)`
inherit the tape's Accelerated policy by default. Both policies use the
ordered Linea calculation. CPU replay can fold an exclusive scalar product
into the masked calculation under Accelerated. A retained score matrix
remains observable. Worker selection partitions complete rows independently
of the normalization algorithm. The GPU composes mask, maximum, exponential,
compensated sum and normalization operations. The adjoint uses the saved
probabilities, evaluates the weighted products independently and sums
them in column order. The direct pending backward and masked forward APIs use this same ordered implementation.

## Record layer normalization

Use `&tape.layer_norm(input, epsilon)` on a Float32 or Float64 recording.
The last axis holds the features. Each row uses its own population mean
and variance. Scalar inputs, zero feature width, and nonpositive or
nonfinite epsilon return `GradientError.Shape`. Empty batches are valid.

The node saves one inverse deviation per row. Backward uses this value
and the normalized output to differentiate the input. For unusually large
incoming gradients, the CPU computes both backward reductions in Float64
with Neumaier compensation and power-of-two scaling when needed.
Ordinary rows retain their original accumulation order and precision. Epsilon is a
constant. To learn an affine transformation, follow the node with
`binary_broadcast` using `.Multiply` for gain and `.Add` for bias.
For a [batch, time, width] input, give each parameter shape [1, 1, width]
so its gradient sums across batch and time.

## Update a Float32 parameter tensor

For fixed-width Float32 gradients, `tensor.combine_rows(&total, a, row, b)`
writes `a * total[i] + b * row[i]` at each index without allocating. To
average four equal-sized microbatches, start with the first gradient,
combine the second with both coefficients set to 0.25, then use 1 and
0.25 for each remaining gradient. Apply the optimizer once to the mean.

For unequal microbatches, use one `tensor.GradientBatch` on CPU or
`gpu.GradientBatch` on device per distinct parameter. Supply gradients
of **mean** losses and the exact UInt64 number of supervised targets in
each mean. Exclude padding and ignored labels. Start with
`GradientBatch.start(first, n)`, which consumes the first tensor.
On CPU, `&batch.add(next, m)` borrows the next gradient tensor.
`&batch.add_slice(values, shape, m)` accepts borrowed contiguous row-major
values, such as a gradient from `Gradients.value_slice`, without allocating
another tensor. Both the shape and slice length must match the batch. On device,
`batch.add(next, m)` consumes both pending inputs and returns the next
batch. Use `targets()` to check that every parameter saw the same count.

The batch computes a Float32 sum of target count times gradient. Counts
convert to Float32 for arithmetic, so counts above 2²⁴ can round.
`batch.mean()` consumes the batch and divides once by the total, returning
a tensor on CPU or a result containing a pending tensor on device. The
resident batch defers weighting its first contribution until another
arrives or the mean is requested. A single contribution with more than
one target uses one elementwise command for the same rounded multiply
and divide, including intermediate overflow.
Zero counts, UInt64 overflow and shape mismatches are errors. CPU
additions check all lanes before writing. For GPU execution include the
result in the update's finite check before publishing. A weighted sum
can overflow even when the mathematical mean would fit.

Combine the resulting means into one global norm, clip once if configured,
then advance each distinct parameter and its schedule once. Clipping each
microbatch independently would change the update.

Create one `tensor.OptimizerState.new_in(allocator, shape, rule)` per CPU
parameter tensor. Pass the mutable weights, a same-shaped gradient and the
learning rate to `&state.step`. Rank and dimensions must agree. A negative
or nonfinite rate, a shape mismatch or a full update counter leaves both
the weights and the state untouched. A zero rate advances the moments and
the counter. CPU steps preflight each tensor before writing it and
recompute the update without a scratch allocation. A nonfinite gradient
returns `NonFiniteGradient`. A nonfinite resulting weight or moment returns
`InvalidState`, including when the squared gradient overflows but the
weight would stay finite. Both errors leave this tensor, its moments and
its counter unchanged. Earlier calls for other parameters remain committed.
Restoring a nonfinite moment or a negative second moment also returns
`InvalidState` before either buffer or the counter changes.

For repeated CPU updates, retain a `tensor.OptimizerWorkspace.new()` and
use `&state.step_with_workspace(&weights, gradient, rate, &workspace, policy)`
or `&state.step_scheduled_with_workspace(&weights, gradient, &workspace, policy)`.
The workspace retains the largest candidate array (three Float32 values per
parameter element) and can be reused across shapes and optimizer rules.
`.Sequential` computes candidates on the caller; `.Automatic` and `.Threads(N)`
permit independent contiguous ranges. Adam and AdamW compute corrected
square roots in fixed SIMD blocks, preserving the scalar Float32 bias
correction and the Float64 overflow path. Partial blocks use the scalar
equation. The workers only write workspace storage and join before any
state is published. If more than one range fails,
the earliest element in storage order determines the error. An allocation
refusal uses the ordinary allocation-free update. The workspace is not part
of persisted optimizer state; release it when the sequence of updates ends.

For a fixed Float32 matrix, use `&state.step_fixed(&weights, gradient, rate)`
or `&state.step_fixed_scheduled(&weights, gradient)` with a parameter group.
Both update the matrix in place without allocating tensors. By default
the state has the matrix shape. Pass `transposed_state: true` when existing
moments have the axes reversed. For an M by N weight matrix, the state
must then have shape [N, M], and weight [i, j] uses moment [j, i].
Choose this explicitly even for square matrices. The gradient always
has the weight shape. Neither matrix is transposed or copied into the
optimizer. An empty matrix still advances the counter once.

For global L2 clipping on CPU, start each update with
`var norm = tensor.GradientNorm.new()`. After averaging microbatches,
call `&norm.include(gradient.values())?` once per parameter, across all
ranks. A nonfinite element returns `OptimizerError.NonFiniteGradient`
without adding any part of that slice. Stop the update on error.
`norm.value()` reports the pre-clipping length. Squares and compensated
summation use Float64 in input order across slice boundaries.

Compute `let clip = norm.clip(limit)?` once, then call
`clip.apply_to(&gradient)` on each writable CPU tensor before updating
weights or moments. For fixed matrices, pass `clip: .Some(clip)` to
`step_fixed` or `step_fixed_scheduled` to scale gradients as they are read,
leaving the input intact. Omit the argument for already scaled gradients.
Use `clip.apply(element)` for individual values. Each path multiplies in
Float64 and rounds once to Float32. Record `clip.multiplier()` once per
update to measure the frequency and strength of clipping.
A finite nonnegative limit scales the whole vector down only when its
length exceeds the limit. An empty or all-zero vector stays unchanged,
even at limit zero. Negative or nonfinite limits return
`OptimizerError.Configuration`. CPU clipping allocates no storage.

For pending Float32 gradients on one GPU, call
`gpu.wait_gradient_norm(gradients.as_slice())?` before advancing any
parameter. Supply a slice of pending results with the same rank and
buffer type. Their dimensions may differ. Include each gradient once.
This borrows the chains and returns the same `tensor.GradientNorm` as
the CPU interface. Compute `let clip = norm.clip(limit)?` once and
consume each chain with `gradient.then_clip(clip)?` before passing the
result to the optimizer. A multiplier of one returns the original chain.

The wait reads back at most two Float32 scalars for the whole group.
The first is the largest absolute value. A nonfinite input returns
`gpu.UpdateError.NonFiniteGradient` before any parameter is changed.
Empty or all-zero groups have length zero. Otherwise the device divides
by that maximum before squaring and sums with compensation within each
tensor. For at least 16,384 elements and a multiple of 256, the device
views the flattened tensor as rows of 256 elements. It reduces down
each column and then across the 256 results, for both the maximum and
the scaled sum of squares. Both sum passes use compensation. Other
sizes use a single fold. On qualified native Metal devices, large maximum
reductions may use the exact integer grouping described by ADR 0375. It
preserves the original magnitude and first-NaN selection, including
subnormal bits. The compensated sum retains its existing grouping. This
grouping can change Float32 rounding
relative to a single serial sum. The device combines tensor results
in a balanced tree. Each node assigns
half its tensors (rounded down) to the left branch and the rest to the
right. Empty tensors contribute nothing. The second scalar
is that sum. The host reconstructs the squared norm in Float64. The
gradient tensors stay resident. Scaling uses Float32 on the device,
with two multiplications when a single factor would be subnormal or
round to zero. Results can differ from CPU rounding.

To submit the optimizer before observing the loss, use
`defer let plan = gpu.queue_gradient_clip(gradients.as_slice(), limit)?`.
The plan borrows the same group for both reductions. Consume each original
chain with `plan.apply(gradient)?` and submit its optimizer operations.
Call `plan.wait()?` once at the observation boundary to read the shared
multiplier as a Float64. The plan queues a private scalar for host
readback so `wait()` may run while other device work still consumes the
factor. For a gradient profile, pass `observe_norm: true` and use
`plan.wait_with_norm()?` to obtain the multiplier and optional pre-clip
norm. The plan retains the peak and scaled sum of squares for two scalar
readbacks, with no second pass over the gradients. The norm is absent for
an empty group or a plan without observation. Empty and all-zero groups return one. A zero
limit zeros nonzero finite gradients. Use `PendingGradientClip.identity()`
to bypass clipping entirely. A negative or nonfinite limit fails at
submission. Nonfinite gradients produce NaNs in the scaled outputs and
`NonFiniteGradient` at observation. Discard speculative updates on failure.
The queued path computes the factor in device Float32 and can round
differently from the host path. Two multiplications protect tiny ratios,
but devices that flush subnormals can still lose subnormal inputs or outputs.

Use `tensor.LearningRate.cosine(peak, 0.0001, 900, warmup: 100)`
to increase the rate linearly over 100 updates and then reduce it along
a cosine curve over the next 900. The first update gets one hundredth
of the peak. Update 100 reaches the peak and update 1,000 reaches the
minimum, which holds thereafter. With no warmup the first update gets
the peak. Use `tensor.LearningRate.constant(peak, warmup: 100)` to hold
the peak after warmup or omit warmup for a fixed rate. Rates must be finite
and nonnegative. A minimum above the peak or zero cosine duration
returns `OptimizerError.Configuration`.

Evaluate `schedule.at(state.steps())` before calling `step`. The argument
counts completed updates, including updates before a restart. Use the
same schedule with CPU and resident GPU optimizers. Reading their counters
does not download device tensors. Save the schedule settings alongside
the optimizer state, and advance only once per accumulated batch.

Use `tensor.fixed_transpose(matrix)` to exchange the two axes of a fixed
array without allocating a tensor. The output has independent storage
and preserves element bits, including signed zeros and NaN payloads.

Use `gpu.download_matrix[rows, columns, Float32, mem.GpuBuffer](value, &scratch)` to read a resident
Float32 matrix into a fixed array. Supply a system-allocated `mem.Vec[Float32]`
as scratch space. Both dimensions must match before the transfer starts.
The scratch vector holds the most recent snapshot and reuses its capacity
on subsequent reads. The returned array stays valid after reusing or
releasing the vector. For other element types or arena storage, supply the
element type and buffer type after the dimensions.

Derive `tensor.ParameterSlots` on a struct of UInt64 fields to address a
flat collection of weights, gradients or optimizer states by field name.
Bring the operations into scope with `use tensor.ParameterSlots`. For a
record named `Layer`, `Layer.parameter_slots(first)` numbers its fields
from `first` in declaration order. It returns None if the last index
would overflow. For the resulting record, `slots.parameter_count()` gives
the number of fields and `slots.parameter_name(index)` returns the field
name at that absolute index or None outside this group. Use distinct
offsets for repeated layers. Store names with persistent state so field
order alone does not determine how a checkpoint is restored.

Use `tensor.ParameterGroup` to pair an optimizer rule with a schedule.
Call `group.state_in(allocator, shape)` once per parameter so even
equal-shaped weights have independent moments and step counters.
Use `step_scheduled` on CPU or `step_scheduled_retained` on uploaded
Adam moments to choose the rate from the number of completed updates.
Restoring device state to a host group requires a matching schedule.
Before writing a checkpoint, call `state.matches_group(group)` to check
the rule, its hyperparameters and the entire rate schedule. A state
created without a schedule returns false. Check the shape and completed
updates separately.

The update subtracts the learning rate times a direction from each
weight. The rule chooses the direction and persistent buffers.

- SGD uses the gradient directly. The scalar `tensor.sgd` also works
  inside a GPU zip callback.
- Momentum updates velocity to `mu * velocity + gradient`. Nesterov uses
  `gradient + mu * new_velocity` as the direction.
- RMSProp tracks an exponential average of squared gradients with decay
  `alpha` and divides by its square root plus epsilon.
- Adam tracks averages of gradients and squared gradients with decays
  `beta1` and `beta2`. At update t, divide each average by
  `1 - beta^t` before dividing the corrected first moment by the square
  root of the corrected second moment plus epsilon. AdamW first multiplies
  weights by `1 - rate * decay`. Decay never enters the moment buffers.

Moment buffers start at zero. Decay factors for averages lie in [0, 1),
epsilon must be positive and weight decay nonnegative. All settings must
be finite. On CPU the bias correction factors and square roots are evaluated in
Float64 and rounded to Float32. Updates otherwise use Float32 arithmetic.
The CPU workspace and allocation-free updates compute the same scalar
candidate. The workspace retains candidates until all parameters pass
validation. CPU and GPU share the moment, direction and decay equations.
The GPU computes the denominator with device Float32 operations and
reports an invalid stored variance through a nonfinite result.

Save the rule and shape alongside `steps()`, `first_moment()` and
`second_moment()`. These borrowed slices are empty for unused buffers.
Use `restore` with the same rule and shape to resume or `reset` to
clear both moments and the counter without reallocating.

### Combining a broadcast with a saved GPU input

Use `gpu.ready(input)` to start a chain from a resident tensor that has
already completed. Each call keeps a reference to the same immutable
buffer and gives you a separate chain to advance. It can fail to allocate
the host handle. It never copies the tensor or submits a kernel. An arena
must remain live until its last observation, including the new chain,
has settled. For an unfinished producer use `retain_output()` instead.

When a queued result will not be read again, `pending.into_completion()`
releases the caller's reference to the buffer without waiting. Results
already retained by other consumers stay live. The returned linear
`Completion` keeps arena dependencies live until it settles. Call
`completion.wait()` to receive a device error, or release it to settle
without reading the status.


Each saved output supports `saved.slice(origin, extent)` and
`saved.pad(low, high, value)`. Both consume the saved reference and
start an independent pending chain. Origins are zero-based. Each
argument describing a region or a border has one UInt64 per axis.
Padding adds the specified number of elements before and after each
dimension. The original producer remains available.

Call `left.concat(right, axis)` to join two independent
pending chains of the same element type and rank. Dimensions outside
the selected axis must match. The result uses the left allocation
domain. The join consumes both arguments even on failure. These
operations check shapes with the same plans as eager tensors and
queue work without downloading intermediate values.

Call `left.then_broadcast_zip_retained(saved, body)` to broadcast the
pending left input to the shape of a saved right input of the same rank.
Use `left.then_broadcast_zip_pending(right, body)` when both results are
pending and the join is the last use of each. This consumes the two
chains directly. Use the retained form to keep the right producer
available for another operation.
The operation applies `body(left_value, right_value)` in that order.
It consumes both arguments and returns a pending result in the left
allocation domain. Incompatible dimensions return `Shape`.

For example, a reduction with dimensions `[batch, rows, 1]` can center
saved values shaped `[batch, rows, columns]` by subtracting each row mean
from its corresponding values. The GPU reads the mean directly in the
zip. Equal shapes use an ordinary zip. Other layouts, including a row
vector repeated over the first dimension, use a device broadcast followed
by the zip.

### Pending maps and zips with shared scalars

Use `pending.then_map_uniform_pair(body, first, second)` for a Float32
function such as `fn affine(x: Float32, scale: Float32, offset: Float32) -> Float32`.
Each element receives the two scalars in that order in one dispatch for a
nonempty input. Both scalars travel with the dispatch without upload buffers.
Use `saved.map_uniform_pair(body, first, second)` to start a separate chain
from a retained input while leaving its producer free to advance.

Use `left.zip_uniform(right, body, scalar)` to apply a function
such as `fn blend(a: Float32, b: Float32, t: Float32) -> Float32` to two
equal-shaped pending Float32 tensors. Each output element is
`body(left[i], right[i], scalar)`. The scalar needs no upload buffer or
broadcast. The result uses the left allocation domain. The operation
consumes both jobs even on failure. A shape mismatch returns `Shape` and
a function with no admitted image returns `UnsupportedFunction`.

Use `left.zip_uniform_retained(saved, body, scalar)` when the second
input is a read-only dependency from `retain_output()`. Only the left
chain advances. A saved value can also come from an earlier stage of that
same chain. A failed join consumes the saved reference and left job while
leaving an independent producer available for further work.

`zip_uniform_pair(right, body, first, second)` and
`zip_uniform_triple(right, body, first, second, third)` apply a Float32
function to two equal-shaped tensors with two or three shared scalars, in
one dispatch. The function receives the left element, right element and
then the scalars in declaration order. Their exact Float32 words travel in
the dispatch's bounded push constants. The `_retained` forms advance only
the left pending chain. Calling `zip_uniform_pair` or
`zip_uniform_triple` on two `PendingInput` values starts a separate chain,
including when the two inputs alias a single saved producer. All forms
preserve the left allocation domain and checked dependency settlement.

### Resident layer normalization

The device normalization operations use one ordered recurrence for both
numerical policies. Call `pending.then_layer_norm(epsilon)` on a Float32 matrix to center each
row and divide by the square root of its population variance plus epsilon.
The fixed CPU and resident GPU forward operations use the same Float32
arithmetic. Rows spanning zero keep their original summation when
magnitudes are at most 1e12. Other rows subtract a feature of greatest
magnitude before averaging. This makes constant rows exactly zero.
For large magnitudes each backend also rescales the differences
before squaring and adjusts epsilon in the same units. The backward pass
uses the inverse deviation in the original units, including
`1 / sqrt(epsilon)` for a constant row.

For large Float32 upstream gradients (magnitude above 1e12), fixed CPU
and tape backward operations compute both row means and the input
derivative in Float64 before rounding the result. The GPU stays in
Float32. It scales a row only when its largest gradient exceeds
2^124 divided by the next power of two at least as large as the width.
It combines the scale with the inverse deviation before applying the
row factor. Components that become subnormal during scaling can still
lose precision or flush to zero on the device.

Layer normalization uses the ordered calculation directly. Both the
default Accelerated policy and explicit Strict policy use the ordered
row calculation. The saved state supplies the actual forward statistics
to backward.

The GPU returns a pending matrix and a linear `gpu.LayerNormState` that retains
the normalized features and one pending inverse deviation per row.
The backward product reads each row factor directly without allocating
an expanded matrix. Release the state if no backward pass
is needed. Zero features or a nonpositive or nonfinite epsilon give `Shape`.

For gradients of the normalized output, call
`upstream.then_layer_norm_backward(state)` with the original matrix shape.
Both inputs are consumed even on failure. For an affine transform after
normalization, multiply the incoming gradient by the original gain first.
The bias gradient is the sum of incoming gradients across rows. The gain
gradient sums their products with the corresponding normalized features.

For Float64 tape gradients the mean and projection use a power-of-two
divisor only when the largest finite magnitude exceeds 2^1020 divided
by the row width. This leaves room for the sums while preserving small
components when large terms cancel. If both reductions are zero, the
derivative uses the original gradient directly.
For the fixed affine operation, if the product
of gain and upstream exceeds Float32, the input derivative is evaluated in
Float64 before narrowing. A separate affine operation on a tape or device
must itself produce representable incoming gradients.

### Checking pending results

Start with `gpu.FiniteCheck.new()` and use `check.including(pending)?` to
obtain the next check. Each call borrows a pending Float32 tensor in
`mem.GpuBuffer` storage and leaves its advancing chain available. Use one
device per check. The device folds exponent-field predicates into Boolean
failure summaries, with more parallel columns for aligned large tensors.
Smaller portable summaries can be broadcast across larger ones because
repeating a finiteness failure preserves the result.
`including_pair` checks two same-shaped retained results. Each contributes
a summary to the same reduction as `including`. Both retain their
dependencies until the check settles.
`let status = check.submit()?` queues any remaining final reduction. This lets the
caller submit independent work before observing the result. Calling
`status.wait()?` reads one scalar and returns false for either infinity or
a NaN anywhere in the collection. `check.wait()?` combines submission and
observation. Empty tensors contribute nothing and
an empty collection returns true without a transfer. A submission error
consumes the check and leaves the original tensors with their owners.

### Queued optimizer state

`gpu.OptimizerState.upload_from(device, state)` borrows a CPU
`tensor.OptimizerState` and copies its rule, optional group schedule,
shape, completed update count and active Float32 buffers. SGD has no
buffers. Momentum and Nesterov keep one velocity, RMSProp keeps one
square average, and Adam and AdamW keep both moments.

`queued.step(weights, gradient, rate)` consumes the state and two pending
Float32 tensors of the same shape. It returns a pending weight and the
next state. Use `step_scheduled(weights, gradient)` to read the group
schedule at the completed count before advancing it. Supply the final
averaged gradient after any global clipping. Advance each distinct
parameter once per effective update.

For gradient `g`, momentum updates `v = mu*v + g`. Its descent direction
is the updated `v`, or `g + mu*v` for Nesterov. RMSProp updates
`s = alpha*s + (1-alpha)*g*g` and divides `g` by `sqrt(s) + epsilon`.
SGD uses `g` directly. All four subtract the rate times the direction.
Adam and AdamW use the resident AdamW equations below with zero decay
for Adam. A zero rate still advances the clock and moments.

If the forward pass advances the weight chain, save its pre-update
value with `retain_output()` first. Use `step_retained(saved, gradient, rate)`
or `step_scheduled_retained(saved, gradient)` with that read-only dependency.
SGD, Nesterov and RMSProp advance the direction chain in this case.
Plain momentum starts a fresh weight chain because the new velocity
must also remain available for the next update. Adam and AdamW use the
same saved-weight decay and moment kernels as `gpu.AdamMoments`.

Queue success alone does not certify finite values. Use
`queued.check_moments(check)` to borrow active buffers into the same
`gpu.FiniteCheck` as the loss, gradients and new weights. Submit one
check per effective update. If observation fails, report the update,
discard that state and its successors, and resume from the last verified
checkpoint. Publish only after successful observation.

`queued.download_into(&state)` consumes the queued state. The destination
must match the rule, schedule and shape. Downloads and restore checks
precede any mutation of CPU moments or clock. To reset, upload a reset
CPU state. Run `zig build test-gpu-optimizer` to check all six rules,
including continuation from exported state, on a physical device.

For an entire system-allocated parameter group, call
`gpu.download_optimizer_group(&states, slots, completed)`. Pass a vector
of CPU states and a matching vector of optional queued states. Every
slot must be present at the specified completed count. The call consumes
the queued vector on every path. It stages one group's worth of downloaded
moments and adopts those buffers only after the last slot validates.
Failure leaves every host state intact. Download the corresponding
weights first and publish the model and sampler only on success.

### Resident AdamW

To resume an existing CPU optimizer, call
`gpu.AdamMoments.upload_from(device, state)`. The upload uses
`state.dimensions()`, both moments, the completed step count and
`state.adam_settings()`. Plain Adam has zero decay. Other optimizer
families have no Adam settings and the upload returns `Configuration`.

Save the weight with `retain_output()` before the forward pass consumes
it. Then `moments.step_retained(saved, gradient, rate)` returns the new
pending weight and moment state. The state advances its own counter.
Call `moments.download_into(&state)` when exporting a checkpoint. It
requires matching dimensions and Adam settings and replaces the CPU
buffers and counter only after both downloads succeed and both buffers
pass the same restore checks. Invalid moments return `UpdateError.InvalidState`
at download. Queuing an update alone does not check finiteness. Both operations
consume their pending inputs even on failure.

To start from pending tensors, construct `gpu.PendingAdamW` from three pending Float32 tensors of the same
shape (`weights`, `first`, `second`) and a UInt64 count of previous `steps`.
Start both moments at zero. Call `state.step(gradient, rule, rate)` with a
pending gradient and a `tensor.AdamW` rule. Zero weight decay gives Adam.
Each call consumes the state and gradient, including on error. On success
the returned state can feed the next update immediately. Wait on each
of its three fields before downloading a checkpoint. Each field keeps
the allocation domain of its original chain. Native Metal may encode both
independent moment updates in a single command using their ordinary
scalar kernels. The moment buffers retain distinct write generations and
all input producers are checked before the shared command settles. The
portable path uses the same two kernels and output allocation domains.
Native Metal also queues the corrected direction and weight update in a
single command with a private rounded intermediate. The intermediate is
never independently published; the final weight retains its allocation
domain and all three input producers.

If the forward pass consumes the weight chain, first save a reference
with `retain_output()`. Call `gpu.adamw_retained(saved, first, second,
steps, gradient, rule, rate)` to update from that reference. The decay
operation reads the saved weight directly.

Both backends compute the second moment contribution as
`((1 - beta2) * gradient) * gradient`. Scaling first can keep the
contribution finite even when squaring the gradient would overflow.
If the stored moment is finite but bias correction overflows Float32,
the CPU takes the square root of a Float64 quotient and the GPU divides
the two square roots. Both add epsilon after taking the corrected root.
A negative or nonfinite stored second moment produces a NaN weight in
that lane, even at zero rate. A nonfinite first moment also produces a
nonfinite weight. Include the updated weights in a `gpu.FiniteCheck` to
detect these failures before publishing an update or saving a checkpoint.
The device computes each new moment in one zip with its own beta.
The second moment reads a saved gradient, leaving the original available
for the first moment. A single three-uniform zip reads both retained new
moments, computes the corrected denominator and the descent direction.
A two-uniform zip then applies weight decay and the same `tensor.sgd`
function as the CPU, in their original arithmetic order. Each update
uses four elementwise dispatches. Native Metal encodes them in one
bounded command, retaining separate rounded moment and weight results.
The portable path uses the same scalar callbacks and preallocated
destinations. Neither path materializes the corrected
denominator or the decayed weight. The saved-weight form retains the
original weight allocation domain and both updated moment chains.

Bias correction uses the same host calculation as on CPU. The device
estimates the square root with Float32 log and exp followed by one
Newton refinement. Zero has an exact zero root. Compare updates with a
numerical tolerance. No intermediate moments or gradients cross to the
host. Configuration errors and counter overflow are reported before
submitting any update operations. A device error can surface at submission
or when a pending result settles.

## Lay out values with a format spec

A colon inside an interpolation lays its value out. The spec is written
`[[fill]align][+][0][width][.precision][x|X|?]`, every part optional and in
that order:

| Interpolation | Value | Writes |
| --- | --- | --- |
| `{name:<10}` | `"tea"` | `tea       ` |
| `{count:>4}` | `42` | `  42` |
| `{title:=^11}` | `" menu "` | `== menu ===` |
| `{day:02}` | `7` | `07` |
| `{change:+}` | `3` | `+3` |
| `{loss:04}` | `-5` | `-005` |
| `{price:.2}` | `3.5` | `3.50` |
| `{weight:>8.3}` | `1.25` | `   1.250` |
| `{name:*^9?}` | `"tea"` | `**"tea"**` |
| `{color:06x}` | `16737945` | `ff6699` |
| `{byte:02X}` | `10` | `0A` |

`<`, `>` and `^` put the value on the left, the right or in the middle of the
width, and a character written before the alignment is the fill. Without an
alignment a number sits on the right and anything else on the left. The width
counts Unicode scalars, so `café` takes four columns, and a wider value is
written whole. `+` signs a number that is not negative, `0` pads a number
with zeros after its sign in place of a fill and an alignment, and
`.precision` gives a float that many digits after its point, rounding the
shortest digits that print it half away from zero, so `2.675` with `.2` is
`2.68`. `x` and `X` write an integer's digits in base 16, lowercase or
capital, laid out by the other parts as decimal digits are; a negative integer
is its sign and magnitude, `-ff`, whatever its type. `?` renders through
`Debug` and combines with every part but `x` and `X`. The compiler refuses a
part the value's type does not take, such as a sign or a precision on text,
or `x` on a `Float64`.

`Display` and `Debug` for `Float64` print the shortest decimal that reads back
as the same finite value, so `0.1` prints as `0.1` and `0.1 + 0.2` as
`0.30000000000000004`. A `Float32` prints the shortest decimal that reads back
as the same `Float32`, so `Float32(1.0) / 3.0` prints as `0.33333334`. Magnitudes from `1e-6` inclusive to `1e16` exclusive use
fixed notation, and other nonzero magnitudes use scientific notation, as in
`1e16`, `1e21` and `5e-324`. A fixed integral value keeps its `.0`; positive and
negative zero print as `0.0` and `-0.0`, infinities as `inf` and `-inf`, and
every NaN as `NaN`. With a precision, a negative value keeps its minus sign
after rounding, so `-0.001` with `.2` is `-0.00`, and infinity and NaN ignore the
precision, are padded with the fill rather than zeros, and NaN takes no sign.
Formatting propagates the writer's first error. Library error and failure types
implement `Display` by rendering their reason, and a failure that owns resources
such as partial bytes or a returned writer is borrowed while it renders, so its
owner still settles it. `Range` renders as `lo..hi` or `lo..=hi` and `FromEnd`
as `^k`; containers do not implement `Display`.

A layout chosen at run time is a `fmt.Spec`. `fmt.Spec.default()` is the
layout of an interpolation without a colon, and struct update changes only what
differs from it:

```linea
// Pad every name to the longest one, so the columns after it line up.
let name_column = fmt.Spec { width = widest, ..fmt.Spec.default() }
fmt.write_display(purchase.name, name_column, &w)?
io.line(" {purchase.amount:>9.3} {purchase.unit:<3} {dollars:>6}.{cents:02}", &w)?
```

`fmt.write_display`, `write_debug`, `write_integer`, `write_float` and
`write_float32` apply a spec to a value and a writer; `hex = .Some(.Lower)` or `.Some(.Upper)` (a
`text.LetterCase`) asks `write_integer` for hexadecimal digits. An
interpolation calls one of them with the parts it wrote, chosen by the value's
type once that is concrete, so a generic
`{value:5}` puts an integer on the right of its width and text on the left. The [grocery receipt](../examples/grocery_receipt.lin)
prints a receipt this way, and the
[frequency report](../examples/frequency_report.lin) right-aligns its counts.

## Count and look up keyed values

```linea
import std.collections
import std.io

fn main() -> Result[UInt8, io.IoError] {
    var counts: collections.Map[Str, UInt64] = collections.Map.new()
    defer counts.release()
    &counts.insert("tea", value: 1).unwrap().release()
    let _ = &counts.update("tea", |sink count| count + 1)
    let total = *counts.get("tea").unwrap()
    io.println("tea: {total}")?
    .Ok(0)
}
```

`get` returns an observation of the stored value. Its last use must precede a
mutation or release of the map. `insert` returns `Ok(None)` for a new key and
`Ok(Some(entry))` for a replacement; the old entry includes both its key and
value. `Err(failure)` owns the rejected key/value and its allocation error.
The `.release()` above explicitly disposes a possible replaced entry.
`remove` likewise returns ownership of the removed entry.

`update` invokes a consuming value transform exactly once when the key exists,
keeps its key, and allocates nothing. `entries()` yields borrowed key/value
pairs in unspecified order. For values without Release, consume the map with
`drain()`, walk it lent with `for entry in &drain { … }`, settle each entry,
and finish with `drain.finish()`. Early release of a
map or drain is available only when both key and value implement Release.

`&map.upsert(query, make_entry, transform)` combines lookup and the choice
between insertion and update. It is lent both callbacks, which may change a
place they are lent `inout`, and returns
`Result[(), UpsertFailure[K, V, E]]`, which `settled()` reduces to an
`UpsertReason[E]`. For an existing key, only the
`transform` runs; it settles the old value and returns its replacement. For a
missing key, the map reserves storage and then calls `make_entry(query, allocator)`
once. The factory returns a complete Entry or its own error. It can copy owned
text from the query without making the map retain that temporary query.
`&map.upsert(query, &make_entry, &transform)` lends both callbacks, so one
factory can serve many calls and what it owns can be recovered afterwards.

Use `upsert` when a missing key needs owned storage built from a borrowed query,
so a hit allocates nothing. Its factory may carry only the map's allocator and
its own captures, never the query.

When the key is cheap to build, `&map.merge(key, value, combine)` is the
one-call form. A hit calls `combine(current, incoming)` once, keeps the
resident key, discards the incoming one and allocates nothing; a miss inserts
the key and value. Allocation refusal returns both in `InsertFailure` and
leaves the map unchanged. The key type must be discardable, because a hit
drops it. The [warehouse stock](../examples/warehouse_stock.lin) example adds
deliveries this way.

`Allocation(reason)` reports reservation refusal before either callback runs.
`Factory(error)` returns the factory's error, and `KeyMismatch(entry)` returns
an entry whose key does not match the query or its hash. Factory failure and
mismatch preserve logical contents, but reservation may already have grown or
rehashed storage. Both callbacks are lent with `inout`, so the caller keeps
both on every path, including any captures requiring explicit settlement.
Release of the failure is available only when its key, value and factory error
support Release.

The [frequency report](../examples/frequency_report.lin) uses owned String keys,
so counts outlive the file contents they came from. It trims Unicode whitespace,
skips blank lines and preserves case. Run its sample or supply a UTF-8 file:

```sh
nix develop -c zig build run -- run examples/frequency_report.lin
nix develop -c zig build run -- run examples/frequency_report.lin -- names.txt
```

Insertion requires `hash.Hash`, whose `Equivalent` supertrait defines reflexive,
symmetric and transitive equality. Key equality and hash results must remain
stable while stored. Derive Equatable, Equivalent and Hash together for structural
keys; a custom equality policy needs a compatible explicit Hash implementation.
Lookup, removal, update and upsert require `hash.Key`, with an associated `Query` type
and `matches(self, query)` operation. Scalar and Str keys query by their own type;
String keys query by Str, so `counts.get("tea")` needs no temporary owned string.
Hashable concrete keys receive a default Key implementation with `type Query = Self`
and an equality comparison. Explicit Key implementations override this default,
as String's Str query does. Generic lookup helpers require a Key bound and accept
`K.Query`; they cannot assume that every key queries by its own type.
Matching queries and stored keys must have equal hashes,
and a query must match at most one key equality class. Equivalent stored keys match the same queries.

The [warehouse stock example](../examples/warehouse_stock.lin) derives equality
and Hash for a `{ product, warehouse }` struct and totals
deliveries separately for each product and warehouse. Fresh struct values query
the totals without allocating text or requiring an explicit Key implementation.

`let tea = "tea"` already creates a Str without allocation. Use
`tea.to_owned()?`, or `tea.to_owned_in(allocator)?`, when independent owned storage is needed; the returned
String retains its allocator but not the source text. The frequency report
copies only newly inserted keys. String hashes contents, not allocation addresses. Different keys may collide;
probe chains still compare equality. Hash values and map order can change with
the implementation. This deterministic hash does not provide adversarial
collision resistance for untrusted network input.

## Borrow a collection for a pipeline

Arrays and Vecs expose `as_slice()`. An array also reports its count with
`length()` without building a view, and on a constant array that count is a
constant. A Slice's `iterate()` yields `borrow T`,
keeping each element in its original owner. Subspans use the same iterator.
A Slice also declares a traversal over its positions, so `for read x in view`
lends each element it views as a place, as it does for an array or a `Vec`.
The view is read-only, so `for inout` over a slice is refused.
`Sequence` provides the pipeline operations: lazy adapters (`map`, `filter`,
`filter_map`, `enumerate`, `zip`, `chain`, `take`, `skip`, `copied`, `rev`, `peekable`,
`scan`) which take their callback `sink` and call nothing until walked;
terminal operations (`fold`, `find`, `find_map`, `any`, `all`, `for_each`,
`count`, `collect`, `unzip`, `sum`, `product`, `min`, `max`, `reduce`, `position`) which
walk at once and are lent their callbacks; and `Iterator` provides
`find_counted`; every iterator is also a sequence, so it offers both, and
`Sequence.map(values, f)` is the same operation as `values.map(f)`. A closure
written in the call is kept until the end of the statement; a named callback is
lent with `&` and stays with its caller. The comment after `Sequence` in
[iter/iter.lin](iter/iter.lin) states the rest of the convention.
`view.windows(n)` yields each run of `n` neighbouring elements as a slice of
the same storage, so `readings.as_slice().windows(2)` walks every pair of
neighbours without copying one.
Slices compare, order, hash and print by their elements, so
`testing.assert_eq(values.as_slice(), expected.as_slice(), message)` checks a
vector against an array in one assertion.
Reading a scalar with `*parcel` produces an independent value; moving an owned
record out of an observation is rejected. Keep the owner alive until the last
use of the iterator or any yielded observations. Later mutation is allowed once
those observations are no longer used.

The [parcel manifest](../examples/parcel_manifest.lin) filters a borrowed array
prefix using a configurable limit, transforms borrowed weights through a named
callback, collects independent shipping weights, and walks the resulting Vec.
It also recovers the inspection callback's counter and handles insertion failure.

```sh
linea run examples/parcel_manifest.lin
linea test examples/parcel_manifest.lin
```

`iterate` allocates nothing and discarding its view does not release source
values. `collect` retains its existing explicit failure/remaining-iterator
contract. Consuming array/Vec adapters, flatten, generic array
lengths and mutable stored views are separate capabilities and are not supplied
by borrowed iteration.

`enumerate` pairs each item with its position, counting from zero, and `zip`
pairs the items of two sequences. A tuple pattern in the `for` takes each pair
apart. This program prints each parcel's name beside its weight:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let names = ["crate", "drum", "pallet"]
    let weights: [UInt64; 3] = [12, 40, 95]
    for (name, weight) in names.as_slice().zip(weights.as_slice()) {
        io.println("{name}: {*weight} kg")?
    }
    .Ok(0)
}
```

Each item of a slice is still borrowed from its owner, so `*weight` reads the
number, and the owner stays unchanged while the walk runs. `zip` stops when
either sequence ends. It draws from the first sequence first, so when the
second ends first, `zip` disposes of the one item it already drew from the
first. Only the first sequence's items must therefore be Discardable; the
second sequence's items are never disposed of that way. A linear first item is
refused at the call:

```text
error[T-Bound]: `Self.Iter.Item` requires `Discardable`, and `Job` does not have that capability
   --> tests/iter/a_zip_over_a_linear_first_item_is_refused.lin:34:26
    |
34  |     for (job, n) in jobs.zip(UInt8(1)..3) {
    |                          ^^^ `zip` may dispose of a `Job`, so it requires the type to be Discardable; give the value to an operation that keeps it, or settle it before. `zip` draws an item from the first sequence before asking the second, and if the second sequence ends first it disposes of that first item, so the first sequence's items must be Discardable; zip in the other order, with the sequence whose items are Discardable first, or walk both sequences by hand
   ::: std/iter/iter.lin
100 |         Self.Iter.Item: Discardable
    |         -------------- required by this `where` clause
```

Putting the sequence of linear values second, as in `(UInt8(1)..3).zip(jobs)`,
is accepted.

`chain` yields every item of one sequence and then every item of a second.
Its `where` clause says `S.Iter.Item == Self.Iter.Item`, so both must yield one
type; chaining a sequence of `UInt64` with one of `UInt8` is refused at the
call, and `map` converts one first. `unzip` is the reverse of `zip`: it
collects a sequence of pairs into two vectors, `where Self.Iter.Item == (L, R)`
settling `L` and `R` from the pairs. It allocates both vectors, from the system
allocator or, with `unzip_in`, from one you pass, and returns them with the
iterator, as `collect` does; when either refuses a half, the failure holds both
vectors, the iterator and the pair the half came from.

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let crates = [UInt64(12), 40]
    let drums = [UInt64(95)]
    var total = 0
    for weight in crates.as_slice().chain(drums.as_slice()) {
        total += *weight
    }
    io.println("{total} kg in all")?
    .Ok(0)
}
```

Use `&iterator.find_counted(predicate)` when a search also needs its
inspection count. The returned `FindReport` contains `found: Option[Item]` and
`inspected: UInt64`. The count includes a matching item; an unsuccessful search
reports every yielded item. The search stops before reading the next item and
leaves the iterator with the caller. A callback lent with `&` keeps its state
for the caller.

Counted search requires discardable items because unmatched items are
discarded. A predicate written in the call must be Discardable; a predicate
owning something that must be released is bound with `var` and lent with `&`.
They allocate nothing and invoke no Release. A found observation retains its
backing-owner dependencies. The [parcel inspection](../examples/parcel_inspection.lin)
uses this report without extracting a closure's captures; a plain loop and local
counter remain suitable when the application needs different state.

`values.finish()` consumes a Vec or Map and succeeds only if it holds
nothing: `Ok(())` proves every element was handed over, and the storage is
disposed. It is how a container of elements without Release ends. A nonempty
container returns as `Err(still_owned)` with its elements intact; keep
processing that returned owner. A Vec's or Map's `Drain.finish` follows the
same rule, so an early exit can recover the drain and resume it.
`values.finish()?` works where the enclosing error can carry the returned
container. `BufferedWriter.finish` is a different operation: it flushes
pending output and returns the writer.

`values.drain()` consumes a Vec and hands its elements over first to last,
each once, without shifting the rest. `for item in values.drain()` takes the
drain and walks it when abandoning it is allowed: its elements need no
settling and its storage came from an arena. Any other drain is walked lent,
`for item in &pending { … }`, which keeps it with its owner. The loop may leave
early with `break`, `return` or `?`, and the owner settles the drain after the
loop: `pending.finish()` succeeds once every element was handed over and
returns a drain that still holds elements as `Err`, and `pending.release()`,
or `defer pending.release()` written before the loop, releases what is left
when the elements implement Release. `&values.pop()` takes the last element
without moving any other. The [payment batch](../examples/payment_batch.lin)
drains its transactions in order and commits or rolls back each one before
finishing the drain.

For owned text, `line.to_owned()?` copies a Str, while
`fmt.render_owned("name={name}\n")?` builds formatted text; `to_owned_in` and
`render_owned_in` take the allocator first. Both expose
allocation refusal and release partial construction through their written
cleanup. A successful String retains its allocator, so keep that allocator's
backing owner alive until the String is settled. Use an existing writer directly
when the caller does not need an owned intermediate string.

## Read and rewrite a file

The configuration editor is a working file-I/O example. In the development
shell, with `linea` on PATH, create a disposable configuration and change a key:

```sh
printf 'name=Ada\ncount=3\n' > /tmp/linea-config.txt
linea run examples/config_editor.lin -- /tmp/linea-config.txt name Grace
cat /tmp/linea-config.txt
```

The resulting file contains `name=Grace` and `count=3`. Omit the final value to
enter it interactively. The example uses `fs.read_text` and `fs.save_atomic`,
with a read-size limit, UTF-8 validation, owned output and explicit errors. Saving
normalizes key/value lines and removes comments and blank lines.

## Run another program

`std.process` starts a child, connects its standard streams and reports how
it ended. `output` captures both streams at once and waits:

```linea
import std.io
import std.process

fn main() -> Result[UInt8, process.ProcessError] {
    defer let output = process.Command.new("/bin/sh").arg("-c").arg("echo built; exit 2").output(max_bytes: 65536)?
    io.println("{output.status}, printed {output.stdout.length()} bytes")?
    .Ok(0)
}
```

A started `process.Child` is linear: it is settled only by `wait` or
`wait_with_output`, which reap it, so every path that starts a child waits for
it. The [build steps example](../examples/build_steps.lin) runs a list of
shell commands, stops at the first failure and shows its error output.

## Serve HTTP

A handler is a function whose parameters name what it reads, and returns the
response. A router picks the handler by method and path, and
`http.listen_and_serve_with` opens a listener and answers many requests at
once, one request on each connection, keeping the state the routes share in an
owning task that each serving task reaches through a `task.Client`:

```linea
import std.http
import std.io
import std.net
import std.task

// `Greeter` is the state every handler shares. The server answers many
// requests at once, so it lives in an owning task.
@derive(Release)
struct Greeter {
    greeted: UInt64,
}

// `http.Path[Str]` reads the route's one path value, `{name}`, before the
// router calls `hello`. One call counts the visitor and answers the new count.
fn hello(inout greeter: task.Client[Greeter], name: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    let visitor = greeter.call(
        |inout g: Greeter| {
            g.greeted += 1
            g.greeted
        },
    )
    http.text(request, "hello, {name.value}, visitor {visitor}\n")
}

// Register the route on a router whose routes take a client of the owning task.
fn routes(inout router: http.Router[task.Client[Greeter]]) -> Result[(), http.RouteError] {
    &router.route(r"GET /hello/{name}", hello)
}

// A router holding the route, or the reason the route was refused. A router
// that could not be finished is released before the reason is returned.
fn routed() -> Result[http.Router[task.Client[Greeter]], http.RouteError] {
    var router: http.Router[task.Client[Greeter]] = http.Router.new()
    match routes(&router) {
        Ok(_) => .Ok(router),
        Err(error) => {
            router.release()
            .Err(error)
        },
    }
}

fn main() -> UInt8 {
    // Each serving task builds its own router, lent its client of the owning
    // task by `http.with_state`. Registering the route can be refused, so the
    // closure returns the `Result` of `routed`, and a task whose router is
    // refused ends serving before a connection is accepted.
    let serving = |greeter: task.Client[Greeter]| -> where carries(greeter) {
        routed().map(
            [sink greeter = copy(greeter)] |sink router: http.Router[task.Client[Greeter]]| {
                http.with_state(copy(greeter), router)
            },
        )
    }
    // `listen_and_serve_with` opens the listener, keeps the `Greeter` in an
    // owning task while it answers many requests at once, joins every serving
    // task, closes the listener on every path, and returns the `Greeter` when
    // serving ends. `let … else |error|` reports why listening or serving
    // failed and leaves `main`.
    let greeter = http.listen_and_serve_with(net.Address.loopback(8080), serving, Greeter { greeted = 0 }) else |error| {
        io.eprintln("{error}")
        return 1
    }
    greeter.release()
    0
}
```

`curl http://127.0.0.1:8080/hello/ada` answers `hello, ada, visitor 1`, and
the next request counts 2. The most specific
pattern matching the method and path answers: at the first segment where two
patterns differ, a literal wins over `{name}`, which wins over `{name...}`. A
pattern matches its own path alone, so `/` answers only the root and
`/static/` only `/static/`; `/static/{file...}` answers every path beneath it,
`/static/` included. A path matched only under other methods is answered 405
with `Allow`, and no match 404.

Requests are served from one arena of `limits.request_arena_bytes` (48 MiB by
default) for each serving task, carved from the system allocator, or from the
`parent` that `serve_in` and `listen_and_serve_in` take first, which every task
reads, so it is `Shareable`, which an arena's handle is not. A request's text and body
live there, and so does everything the handler builds through
`request.allocator()`: `http.text` renders any `Display` value, `http.html`
renders any `Display` value as `text/html; charset=utf-8`, `http.redirect`
answers with a redirect status and `Location` header, `http.json`
encodes any `json.Encode` value, `http.bytes` answers with bytes already built
there, and `http.status` answers with an empty body. `set_header` and `add_header`
accept any `Display` value. The arena's size is a limit: it takes a 64 KiB
first chunk from the parent when it opens and more only as a request needs it.
The arena is rewound once the response is written, zeroing only what the
request used and giving every chunk but the first back to the parent, so an
idle serving task holds 64 KiB and a handler releases nothing, and a response kept past it does not compile. A handler refuses a
request with `http.error(request, status, message)`, and `?` converts the
library's own errors into the status that answers them: a body that is not
JSON is 400, a full arena 500. A refused push, insertion or document change
hands its value back, and `?` does not drop it: write `&items.push(item).settled()?`
and the reason answers with its status.

`http.stream(request, write)` answers with a body that `write` produces after
the head is sent, through an `http.BodyWriter`, which is a `Writer`. A
body larger than the arena, such as a generated report, goes out as it is
written, and `body.request()` gives `write` the request it answers. `write` is
any closure or function taking the writer, so it captures what the handler
computed: `http.stream(request, [sink year] |inout body| write_days(year, &body))?`
keeps the checked year in the request's arena until the body runs. When
`write` fails partway, the connection is reset so the client does not take a
short body for a whole one. A test reads a held body with `response.text()`, which
answers `BodyTextError.Streamed` for a streamed one, and a streamed body with
`response.recorded_body()`, which runs it into the arena. The closure lives in
the arena with the rest of the response and is dropped with it, so it may
capture nothing that must be released, such as a vector from `mem.system()`.

What `write` produces is buffered and sent 4 KiB at a time. A body that paces
itself, a line now and the next later, calls `body.flush()` (with
`use io.ByteWriter`) to send each line before it waits:

```linea
fn count_down[P: Allocator](seconds: UInt64, inout body: http.BodyWriter[P]) -> Result[(), http.Error[P]] {
    var left = seconds
    while left > 0 {
        "T-{left}\n".fmt(&body)?
        let _ = &body.flush()?
        time.sleep(time.Duration.from_seconds(1))
        left -= 1
    }
    &body.write_str("liftoff\n")?
    .Ok(())
}
```

`curl -N` prints each line as it arrives. The
[countdown server](../examples/countdown-server/main.lin) serves it.

The listener is linear, so a path that returns between `net.listen` and
`http.serve` must close it (`listener.close()`) or the
program does not compile. `limits.connections` stops serving after that many
connections, which transcripts use:
`http.Limits { connections = .Some(1), ..http.Limits.default() }` serves one
connection under the standard limits.

`serve` takes its limits from `http.Limits.default()` unless the caller passes
its own. A production server keeps the defaults or raises one it needs; a test
lowers the limit it exercises, so a small request reaches the refusal at once
and a silent client times out in a tenth of a second:

| Limit | Production default | Past it | The library's tests set |
| --- | --- | --- | --- |
| `max_line_bytes` | 8192 | 414 for the request line, 431 for a header line | 32 to 1024 |
| `max_headers` | 100 | 431 | 2 to 8 |
| `max_query_pairs` | 100 | 414 | the default |
| `max_form_pairs` | 100 | 413 | the default |
| `max_body_bytes` | 1048576 (1 MiB) | 413 | 4 to 16384 |
| `request_arena_bytes` | 50331648 (48 MiB) | `serve` refuses to start below what the other limits need; a request that fills it is 500 | 98304, or the least the other limits need |
| `read_timeout_ms` | 5000 | 408 once the whole request, head and body, has taken this long from observed reader readiness, including time queued for a serving task; the handler reads the same moment as `request.deadline()` | 100 |
| `idle_timeout_ms` | 15000 | closes a connection idle between requests | a short timeout |
| `open_connections` | 1024 | evicts the longest-idle connection for a newcomer; pauses accepting when every connection is busy or ready | a small bound |
| `first_byte_timeout_ms` | 500 | bounds a new connection's first wait for reader readiness; the dispatcher closes it silently if its timer fires while the reader is still registered | 100 |
| `write_timeout_ms` | 5000 | one write waits no longer; a stalled write fails and the exchange ends | the default |
| `connections` | `.None`: serve until stopped | `serve` returns | `.Some(n)` for the n connections a test sends |

```linea
// A test of the body limit: a 17-byte body is refused with 413.
let limits = http.Limits { max_body_bytes = 16, connections = .Some(1), ..http.Limits.default() }
```

A JSON document is bounded the same way by `json.ParseLimits`, which `parse`,
`parse_bytes` and `decode` take from `json.ParseLimits.default()`:

| Limit | Production default | The library's tests set |
| --- | --- | --- |
| `max_input_bytes` | 8388608 (8 MiB) | 0 to 4 |
| `max_depth` | 128 | 0 to 1 |
| `max_nodes` | 100000 | 0 to 2 |
| `max_string_bytes` | 1048576 (1 MiB) | the default |
| `max_number_bytes` | 1024 | the default |
| `max_object_members` | 4096 | the default |

Everything the routes share and change lives in one state, like axum's
`State`: `http.with_state(state, handler)` owns it, lends it as `inout state`
through every middleware to the route that answers, and releases it with the
server, so the state may hold a database connection or a vector from
`mem.system()`. Each serving task holds its own handler, so a state it lends
is that task's alone; state every task shares lives in an owning task, which
`listen_and_serve_with` starts, and a route reaches it through a
`task.Client`'s `call`. `server.state()` reads a lent state back from a
server a program holds, such as one a test calls directly. A `Router[S, P]` takes a state of type `S`, named by an annotation on
`Router.new()` or `Router.new_in(allocator)`. A program with nothing to share
leaves the annotation out and serves a `Router[()]`. A handler takes the state
`inout`, even one that only reads it, because the state is one convention; a
handler that does not use it leaves it out and is registered on a router of
any state.

TCP servers stop gracefully on `SIGTERM` and `SIGINT` by default
(`shutdown: .OnSignals`). The dispatcher stops accepting, closes idle
connections, finishes requests already in flight or ready with
`Connection: close`, joins its serving tasks, and returns `.Ok(())`. It restores
the saved signal actions when the drain begins, so a second signal takes that
saved action. `shutdown: .Manual` leaves both signals to the application;
inherited ignored signals stay ignored under `.OnSignals` too. A program's
own wait-set signal registration wakes beside the server's registration.
Under `.Sequential`, the current request finishes before the dispatcher handles
the signal. Its already-framed response may advertise keep-alive, and its
connection closes after the response. Request read and write deadlines still apply
while draining.

`route` registers a named function whose parameters are an optional leading
`inout state`, up to six extractors and the request last. Without extractors,
the request is followed by `inout incoming: http.RequestBody[P]`. The router reads
each extractor in parameter order, answers the first refusal with its status,
and releases what it read, last first. `route_raw` registers a closure or a
function taking `inout state`, request metadata and an `inout` body, such as
`[limit] |inout app, request, inout _| search(app, request, limit)`. A closure
is called for reading, so its captures are fixed configuration for that one
route, and they may hold nothing that must be released. A count that changes
between requests belongs in the state.

A handler names each input it needs as a parameter, like axum's extractors.
The router answers the request with the refusal when an input cannot be read.
`http.Path[T]` reads the path values the router matched, `http.Query[T]` the
query, `http.Json[T]` a JSON body, and `http.Form[T]` a body sent as
`application/x-www-form-urlencoded`, each wrapping the `T` it read in `.value`.
A type that implements `http.Extract` is read straight into its parameter, and
every extractor implements `Release`. A handler that reads an input itself calls
`request.extract[T]()`, which returns the `T`, and is registered with
`route_raw`. Metadata extractors read the request directly; for body inputs,
first obtain `let ready = &incoming.materialize(request)?` and extract from
`ready`. The returned request views a cache owned by the body, so keep the body
alive until the response is written:

```linea
@derive(http.Params, Release)
struct Listing {
    page: UInt32,
    limit: Option[UInt32],
}

@derive(Release, json.Decode[mem.Handle])
struct Message {
    text: String[mem.Handle],
}

// A `Message` reads itself from the JSON body.
impl http.Extract[mem.SystemAllocator] for Message {
    fn extract(request: http.Request) -> Result[Message, http.Error] {
        request.extract[http.Json[Message]]()
    }
}

// GET /boards/{board}?page=2
fn list(board: http.Path[UInt64], listing: http.Query[Listing], request: http.Request) -> Result[http.Response, http.Error] {
    let shown = copy(listing.value.limit).unwrap_or(20)
    http.text(request, "board {board.value}: page {listing.value.page} of {shown}")
}

// POST /echo
fn echo(inout app: App, caller: Caller, message: Message, request: http.Request) -> Result[http.Response, http.Error] {
    app.echoed += 1
    http.json(request, Echo { to = copy(caller.name), echo = message.text.view() })
}
```

For a concrete integer refinement, \`text.refinement[T]()\` returns the
effective inclusive bounds and type witnesses. Each bound has a
\`negative\` flag and a \`UInt64\` magnitude. The \`nominal_is[U]()\` and
\`base_is[U]()\` queries distinguish a named wrapper from its underlying
integer type. The textual expectation remains available for diagnostics.

[Storage planning](../examples/storage_plan.lin) derives `http.Contract`,
`http.Api` and `openapi.Describe` on a trait. `StorageContract` exposes
one client operation per method. `StorageDescribe` generates the document
from those operations. Both work without a server implementation.
`StorageApi[Disk]` binds a concrete implementation to the same routes.
Either `http.Api` or `openapi.Describe` also requests the shared contract
automatically. A zero-argument `@http.get` uses a literal path and a unit
client input. Its OpenAPI operation has no parameters or request body. Use
`http.serve_api` with a `http.Docs` value to publish a rendered document.
The optional `openapi.scalar` helper serves a caller-supplied local browser
bundle at the default documentation paths. Applications can also supply
custom HTML and JavaScript through `http.UiAssets`. A query parameter
whose `http.ParamValue.missing()` supplies a value is optional. Use
`http.ParamSchema` for a custom textual spelling. The corresponding JSON
body continues to use `json.Schema`. Inspect the borrowed
`document.operations()` view or add a service with `document.add[Description]()`.
Composition rejects duplicate operation names and paths differing only in
capture names. A failed addition leaves the document intact. Component
names default to the compiler's qualified type spelling. Implement
`openapi.SchemaIdentity` to pin a public model name independently of that
spelling. The input, output and failure components use distinct suffixes.

The generated methods retain their input and output types through
registration. Pass the method itself to `register_stateful_parameter` or
`register_path_body`. Its borrowed `descriptor()` provides inspection. A
handler whose parameter or return type differs from the method fails type
checking.

A wide method owns its validated binding table. Release a projected
companion with `Contract.release_contract`, `Api.release_contract` or
`StatefulApi.release_contract`. Use `defer let` for an individually
constructed method. Router registration and OpenAPI composition keep
their own metadata, so both can outlive a released companion.
Literal route patterns use ASCII path characters. Put percent-encoded data
in captured values. The router rejects backslashes, control characters and
dot segments.
Use `@openapi.details(summary: "List stock", tags: ["inventory"], deprecated: true)`
to describe an operation. `Document.annotate` changes the same documentation
by operation ID, leaving its route and schemas intact.
Use `@openapi.bearer` to document a bearer token required by an operation.
The document declares `bearerAuth` once, even when multiple services use it.
The service or its middleware must enforce the requirement.
JSON and YAML exports put named object, array and alternative schemas in
`components.schemas`. A component name uses the qualified type, its type
arguments and the direction (`Input`, `Output` or `Failure`). A documentation
edit or an unrelated operation leaves this identity stable. Anonymous
schemas use a fingerprint and structural equality for deduplication.
Changing the order of object keys preserves equality. Array order matters.
The operations view exposes the full schemas for inspection. A client method's
`descriptor()?.parameters()` enumerates path, query, header and cookie
bindings in signature order. Each binding supplies the wire name, location
and required flag. A JSON request body is described separately.

Import `std.openapi.exporter` for a standalone command. A main function
can return `exporter.run[StorageDescribe]()` with `Result[UInt8, exporter.Error]`.
Supply `--title` and `--version`, optionally `--yaml` and `--output`. File
publication uses atomic create-new semantics.

For a mutable context use `http.StatefulApi[State]` with a leading
`inout state: State` in each method. Build a router with
`http.stateful_router[Counter, MeterStatefulApi[Counting]]()`
and attach state with `http.with_state`.
The shared client and OpenAPI companions exclude the state. HTTP Boolean
parameters use `true` and `false`, including inside `Option[Bool]`.
For POST, PUT and PATCH a method can take a captured path value followed
by a JSON body. For example, `@http.put(path: r"/stock/{sku}")` binds
`fn store(sku: Str, body: Stock) -> UInt64`. The client accepts the tuple
`(sku, body)` and the OpenAPI description uses the transport schema for
`sku` and the JSON input schema for `Stock`.

Input schemas include a field's `default` when its initializer folds to
a constant and the field has an encoder. Runtime initializers are never
called to generate a schema. Fields with custom codecs use the codec's
wire schema. A field default allows omission. Otherwise the input schema
consults `json.MemberPresence` on the field type, or on the wire type for
a custom codec. The same policy applies to aliased fields. For example,
a newtype over `Option[UInt64]` can derive `json.MemberPresence` alongside
`json.Schema` to inherit the underlying omission policy. A custom decoder
that accepts missing members can implement the trait directly. Schema
generation checks this policy without calling the decoder.
Output schemas describe the emitted value.
For `omit_empty: true`, an emitted string or vector has at least one
character or item. An emitted option describes its inner value, so
`Some("")` can still produce an empty string. The input schema retains
the decoder's ordinary nullability and length rules.

A JSON field codec describes its wire type by default. Use a refined wire
type for a restricted range. For a legacy conversion that performs its own
checks, `json.codec_with_schema[T, W, S]` keeps the conversion on `W` and
uses `S: json.Schema` for both the canonical name and any input aliases.
The codec remains responsible for enforcing the published constraints.
Use `json.codec_with_schemas[T, W, Input, Output]` when the decoder
accepts a wider representation than the encoder emits. A legacy switch
can accept every `UInt8` and publish only the refined range zero through
one on output. A codec over a wire type
with a missing value can set `required: true` to require a member in both
decoding and the input schema. A field default still applies when the
member is absent. Explicit null and present values follow the codec and its
wire schema.

For mixed signatures, mark each query, header, cookie or body parameter
with `@http.query_param(name: ...)`, `@http.header(name: ...)`,
`@http.cookie(name: ...)` or `@http.body`. Unannotated path arguments
match the captured names in order. A stateful method's state stays
separate. The client takes unit for zero inputs, a single value for one
and a tuple for two through eight. For wider signatures the pack groups
consecutive inputs into nested tuples. For example, nine values pack as
`((a, b), (c, d), (e, f), (g, h), i)`. See the
[ten-argument service](../tests/construction_derive/http_binding_arity.lin).
`@http.repeated(name: ...)` binds a query collection to a
`Vec[T, mem.SystemAllocator]`. The client writes the values in order and
the server returns an empty vector for an omitted collection. A single
scalar rejects a repeated name. See the [mixed service](../tests/construction_derive/http_bindings.lin).

Inspect a client operation with `method.descriptor()?`. Its
`binding(index)` follows argument order, including the request body.
`parameters()` walks just the URL and HTTP field bindings.
`body_index()` identifies the entity when present.

When building a method directly with `bind_parameters`, supply a
`BindingProjection` and the number of inputs. Construction reads each
binding once in ordinal order. The descriptor stores up to eight bindings
inline and owns an indexed table for wider signatures. Later reads use
that snapshot. A custom `ResponseStatus`
implementation returns true from `has_domain_failure()` when its response
already maps a domain error to an HTTP failure. This prevents a second
`Result` layer from introducing ambiguous failure statuses. The
`success_status(declared, protected)` check receives whether the operation
requires a bearer token. A domain mapping to 401 requires that protection
so the server and document both supply the challenge. The compiler checks
declared variant codes on derived operations. Construction checks dynamic
mappings as well.

For a two-argument `@http.get`, the path may capture both names in
signature order. With only the first name in the path, the second argument
defaults to a query value. The generated client accepts a tuple in signature
order. The router uses the ordinary parameter decoders and OpenAPI
describes each parameter independently.

On `@http.get`, `header: "X-Edition"` or `cookie: "theme"` binds the
last argument to that field. With two arguments, the first names the
path capture. Missing optional fields are omitted by the client. Cookie
values use percent encoding. These fields stay out of reverse URLs.

Use `@http.put` and `@http.patch` for a JSON body. A DELETE can use a
literal path with no arguments or bind path values in signature order.
The client, server and OpenAPI document use the same verb.
Use `openapi.docs[StorageDescribe](title: "Storage", version: "1")` to
prepare owned documentation bytes. Pass its `view()` to `http.serve_api`.

For a protected method, `@http.bearer` requires a verifier at router
construction. Supply `authorize: .Some(check)` with a token predicate.
The generated client takes an origin-scoped credential on `request`
and `send`. The rendered URL must have the declared origin. The transport
descriptor supplies the OpenAPI security requirement. Use `@openapi.bearer` for documentation alone when a
separate middleware layer enforces the policy.

Use `http.PlainText` for an owned UTF-8 request or response body. The
client and server send the string directly as `text/plain`, and the
document shows the string schema under that media type. Other body types
default to JSON. Implement `http.EntityMedia` to select `application/json`
or a media type ending in `+json` for the default codecs. The default JSON
adapters refuse other media types.

For a custom representation, implement `http.EntityFormat[T]` on the
format type and use `http.WireEntity[T, Format]` in the service signature.
The format supplies the media type, predictable request refusals and one
pair of byte codecs used by clients and servers. The encoder receives the
allocator for the outgoing body. The decoder returns an owned value.
Implement `json.Schema` on the format to describe its wire representation
in OpenAPI. The raw count example in
`tests/construction_derive/http_registration_guards.lin` encodes an integer
as `count=7` and publishes its string schema and 422 refusal.

For a request-only codec, implement `http.EntityEncoder` and
`http.EntityDecoder` directly. The encoder can call
`&request.put_body(media, bytes)` to replace the entity and its Content-Type
together. `http.EntityRefusals` adds decoder-specific statuses to OpenAPI.
A generated operation returns 500 if a decoder reports a status outside
the contract. A decoder that declares 401 requires a bearer-protected
operation. Its 401 response includes `WWW-Authenticate: Bearer`.
Typed JSON and plain text accept an absent charset or a single explicit
UTF-8 charset. Other media leave charset interpretation to the codec and
still reject duplicate charset parameters. JSON-only manual registration
helpers require an application/json binding. Use the generated API for
custom media.

Wrap a success value in `http.WithHeader[T, H, Name]` to send a required
response header. For example, `http.WithHeader[UInt64, String[mem.SystemAllocator], http.Location]`
returns a JSON number and a `Location` field. The client checks that the
header occurs once and decodes it before releasing the response. OpenAPI
publishes the field under the success status.

For a custom header, derive `http.HeaderName` on a marker struct with
`@http.response_header(name: "X-Edition")`. The compiler checks the
declared spelling, rejects transport-managed headers and checks for repeated
names across nested response headers on the same method. Names compare
case-insensitively. Construction also checks the actual names, including
those returned by handwritten implementations.

A trait operation may return `Result[T, E]`. The compiler rejects
nested failure layers on a derived operation. Implement
`http.DomainFailure` for a single status. For an error enum, derive
`http.FailureMapping` with `@json.tagged` and annotate the variants with
`@http.failure_code(409)`, for example. Several variants can share one
status. Existing `http.FailureStatuses` implementations can still
supply statuses by declaration ordinal for unannotated variants.

The server writes the domain error as
`application/vnd.linea.domain-error+json`. The client checks the media
type, the declared status and the decoded error's mapping. A router
refusal with the same status yields `OperationError.Status`. OpenAPI
groups variants sharing a status with `oneOf` and includes the plain-text
response when the transport can use the same status. A request body adds
413 and 415, and the default JSON decoder adds 422 for an invalid shape.
Protected operations also describe the 401 challenge.

An entity success defaults to 200. Specify `status: 201` for creation.
The typed client checks for one Content-Type matching the declared
format before decoding. A mismatch produces
`OperationError.Transport(.MalformedResponse)`.

Return `http.NoContent` or `Result[http.NoContent, E]` for a 204 response.
The generated client finishes without decoding a body, and OpenAPI
omits the success content. A derived `NoContent` contract uses 204 and
an entity output uses 200–203. When constructing a method directly,
omit the status to use the output type's default or supply
`status: .Some(http.SuccessCode(201))`.

A service can derive `http.Api` on a record of typed operations. Implement
`http.Procedure` with input, output and failure types, a domain operation
and its error-to-status mapping. Declare a `http.Get[Action]` field with
`@http.get(path: ...)` for a single captured path value, or a
`http.Post[Action]` field with `@http.post(path: ...)` for a JSON body.
The derive requires one complete named segment in the GET path and a
literal POST path. It checks the decoded text, including constant names.
`Service.contract()` builds the operation descriptors. The same record
provides `router()`, reverse GET targets and requests for the existing
client. Each operation's `send` takes a response byte limit and returns a
typed result. The string form of `request` validates the origin before
appending a target. Use `request_at` with an already parsed `http.Origin`.
A GET input implements `ParamValue` and `fmt.CanonicalText`. Its canonical
path spelling must parse as the same domain value. This allows refined
identifiers to use their checked parsers independently of their display
format. See the [contract fixture](../tests/construction_derive/http_contract.lin).

A stateless route group can derive `http.Routes` on a struct of copyable
endpoints. Annotate each field with its pattern, for example
`@http.route("GET /health")`. Calling `group.router()` builds the ordinary
router and returns a `RouteError` on failed registration. The derive catches
repeated patterns, including captures with different names. Derived groups
also check the method and absolute path prefix against `http.route_prefixes`
and reject empty segments and misplaced remainder captures. Registration
checks the complete pattern with the router's existing rules. For a group
that shares state or uses a caller-supplied allocator, derive
`http.RoutesIn[S, P]` and call `group.router_in(allocator)`. Both forms
copy the reusable endpoints into the router. A `json_to_json` adapter
can be a field when its transform is copyable. [Hello HTTP](../examples/hello_http.lin)
uses a stateless group, and [HTTP JSON Echo](../examples/http-json-echo/main.lin)
uses a shared application state. The [Word Count Server](../examples/word_count_server.lin)
shows direct registration of one endpoint.

`derive(http.Params)` fills a struct field by field from the values of the
same names. Use `@http.param(name: "page-size")` to select a different
spelling for a field. The derive rejects duplicate parameter names.
A field is any `text.Parse` type, such as a number, read by
parsing its value; `Str`, the value as sent; or an `Option` of one, `None`
when the request does not name it. `Path` also reads a single value, such as
`Path[UInt64]` for a route with one `{board}`, from the only value there is.
For a refined scalar, derive `text.Parse` and `http.FromPath` on the same
type. The extractor applies the scalar's parser and refinement to that
one value. Every query value has a name, so `Query` reads only a struct. The router has
percent-decoded path values, and a query is decoded as an HTML form encodes
it, `+` for a space. A value that cannot be read is answered 400, naming it:
`cannot read path value "board" from "next": invalid decimal syntax at byte 0`.
So is a query that names a field twice, since which value was meant is
ambiguous. A query of more than `limits.max_query_pairs` pairs, 100 by
default, is refused with 414 when the request is read. A field the route has
no value for is the program's mistake and answers 500.

`http.Form[T]` reads a struct the same way from a body sent as
`Content-Type: application/x-www-form-urlencoded`, such as `name=Ada&age=30`;
a body sent as anything else is answered 415, and one of more than
`limits.max_form_pairs` pairs, 100 by default, is refused with 413 when the
request is read, whether or not a route reads it. `request.form_params()`
returns the same `ParamValues` a program's own extractor reads with `field`,
as `request.query_params()` does for the query.

`http.Json[T]` decodes the body into the request's arena with `json.decode`.
A body not sent as `Content-Type: application/json` is answered 415, one that
is not UTF-8 or not JSON 400, and one that does not decode into `T` 422,
naming the problem and where it is: `{}` is answered `missing field at
$["text"]`. An arena too small for the message is the server's shortage and
is answered 500. `Message` owns its text, so it must be released, whichever
allocator it came from: with `mem.system()` the release frees the text, and in
a request's arena it costs nothing.

Any type becomes an extractor by implementing `http.Extract` for every
allocator `P`: `extract` reads the request and returns the value, or the
`http.Error` that answers it instead. `Caller` reads who is calling from an
`Authorization: Bearer <name>` header, and a 401 names the scheme to use in
`WWW-Authenticate`:

```linea
struct Caller {
    name: Str,
}

impl[P: Allocator] http.Extract[P] for Caller {
    fn extract(request: http.Request[P]) -> Result[Caller, http.Error[P]] {
        let name = bearer_name(request.header("Authorization")) else {
            var refused = http.error(request, .Unauthorized, "name the caller with `Authorization: Bearer <name>`")
            &refused.set_header(request, "WWW-Authenticate", "Bearer")?
            return .Err(refused)
        }
        .Ok(.{ name })
    }
}
```

`Caller` borrows its name from the request, so it lives as long as the request
does. `App` is the state every request shares, the count of messages echoed,
kept in an owning task; `Ctx` is what each serving task lends its handlers, a
client of that task and a logger, given once to `with_state`, so no route needs
a closure to carry it. `request.path_value(name)`,
`request.query()` and `request.header(name)` still read the raw text when a
handler wants it.
`request.deadline()` is the `time.Deadline` the server reads the request by,
`read_timeout_ms` after it began to arrive: a handler that waits on another
service for the request passes it on, or the earlier of it and a deadline of
its own, so the whole exchange shares one budget.

The by-name reading is open to a program's own extractors.
`request.path_params()` and `request.query_params()` return the decoded
`http.ParamValues` that `Path` and `Query` read, and `values.field[T](name)`
reads one of them as `Params` does, so an extractor can fill a struct by
hand. A check across fields refuses a value with
`http.ParamProblem.Refused(reason)`, which `Path` and `Query` answer with
400:

```linea
impl http.Params for Paging {
    fn from_params(values: http.ParamValues) -> Result[Paging, http.ParamError] where carries(values) {
        let page: UInt32 = values.field("page")?
        let limit: Option[UInt32] = values.field("limit")?
        .Ok(.{ page, per_page = limit.unwrap_or(10) })
    }
}
```

The [JSON echo server](../examples/http-json-echo/main.lin) reads its caller
through its own extractor, decodes a JSON message, greets a path value,
counts the messages it echoes in its state,
logs from its handlers, and tests its handlers
by sending them requests built in an `http.TestExchange`; the
[word count server](../examples/word_count_server.lin) tests its handler under
the limits it serves with; the
[calendar export](../examples/calendar-export/main.lin) streams a year of
dates as CSV. The [TCP echo example](../examples/tcp_echo.lin) accepts and echoes
clients one at a time, the [bounded echo](../examples/bounded_echo.lin) serves
each connection with `net.serve`, bounds its time and size, and logs it, and the
[visitor counter](../examples/visitor_counter.lin) counts visitors across
connections in a closure's captured state.

## Call an HTTP service

`http.Client` sends requests and reads their responses over HTTP/1.1, to
`http` origins over TCP and `https` origins over TLS, keeping connections
open between requests to the same origin. A program
makes one client and sends every request through it:

- `http.Client.new(limits)` or `Client.new_in(allocator, limits)` makes a
  client; nothing is opened until the first request. Its first `https`
  request builds a `tls.ClientConfig` with `verify: .System`, checking servers
  against the operating system's roots; `Client.with_tls(config, limits)` and
  `with_tls_in` give it a configuration of the program's, such as one naming
  a private authority's `roots:`. The client owns the configuration and
  closes it with itself. `ClientLimits` states every bound: response line and
  header limits, connect, read and write timeouts, the pool (16 idle connections, 4 per origin, each reused within 4 seconds),
  `max_outstanding` unsettled responses (16), `max_redirects` (10),
  `drain_bytes` and the read-ahead size.
- `http.ClientRequest.new(method, url)` builds a request; the URL is any
  `Display` value, so `"http://127.0.0.1:{port}/notes"` names one. Each
  `with_header(name, value)`, `with_body(content_type, bytes)` and
  `with_json(value)` answers the request with one more part and releases it
  when it fails, so a chain ends in one `?`. `Host`, `Content-Length`,
  `Transfer-Encoding` and `Connection` are written by the client and refused
  as headers.
- `client.send(request)` answers a `ClientResponse` once its head has
  arrived, following `301`, `302`, `303`, `307` and `308` redirects (`303`,
  and `301` and `302` after a `POST`, become a `GET` without a body; a
  redirect to another origin drops `Authorization`, `Cookie` and
  `Proxy-Authorization`; one between `http` and `https` is to another
  origin). `client.get(url)` sends a `GET`.
  `client.send_from(request, &reader, length:)` streams the body from any
  `io.Reader`, by its length or in chunks, and follows no redirect. Each
  takes `deadline: time.Deadline` (`time.never` by default), one budget for
  connecting, the TLS handshake, every redirect and the response's body,
  which fail as `TimedOut` once it passes; resolving the host name is bounded
  by the system's resolver alone, and a deadline already passed sends
  nothing.
- A response answers `status()`, `header(name)`, `headers()` and `url()`, the
  URL that answered. Its body is an `io.Reader` that decodes chunks and stops
  at `Content-Length`. The response holds its connection and is linear, and
  only its client settles it: `client.read_text(response, max_bytes)` and
  `client.read_bytes(…)` read the rest, `client.finish(response)` drains a
  short remainder, and `client.discard(response)` closes the connection. A
  body read to its end, with nothing read past it, puts its connection back
  in the pool. A response settled through a client that did not send it has
  its connection closed and stays counted by its sender.
- A non-`2xx` status is an answer; `ClientError` is a failure to get one,
  by category (`Url`, `Tls`, `Resolve`, `UnsupportedAddress` for an IPv6 host, `Connect`, `Io`, `Closed`,
  `MalformedResponse`, `HeadTooLarge`, `BodyTooLarge`, `TooManyRedirects`,
  `Saturated`, `InvalidRequest`, `Body`, `Allocation`), and `is_timeout()`
  says whether a wait ran out of time. A pooled connection the server closed
  while it was idle is replaced once for an idempotent request.
- A client is used by one task; a program fetching on several tasks
  gives each its own, as the [link checker](../examples/link-checker/main.lin)
  does under `task.lazy_map_with`. Each worker retains its own client and
  settles responses with `finish` to enable bounded connection reuse.

`http.Url.parse(text)` reads an `http` or `https` URL into its origin, path
and query, borrowing the text, and `http.resolve_url(base, reference)` turns
a `Location` or a link into the absolute URL it names. The
[GitHub issues example](../examples/github-issues/main.lin) pages through an
API by its `Link` header and reads its rate-limit headers, tested against a
local server answering recorded responses. The environment token is only
sent to the GitHub HTTPS origin or a custom HTTPS origin explicitly trusted
with `--trust-api`. An authenticated HTTP endpoint is refused.
Link pagination retains a terminal preparation, request or next-link error;
construct a new paginator to retry. `with_path_segments` constructs the
encoded path in one pass when several segments are known. After the first builder
operation canonicalizes the target, successive `with_query` calls append
encoded pairs into its owned storage using the known query presence. A
redirect starts from its new target, and a failed consumed builder releases
its partial request. The original spelling is observed by `url()` until a
builder operation changes it.

## Log what a program does

A `log.Logger` writes one line per event to the sink you give it, at a
minimum level:

```linea
import std.log

fn main() -> UInt8 {
    let logger = log.to_stderr(minimum: .Info)
    logger.info("listening", log.field("port", 8080))
    logger.debug("not written", ())
    0
}
```

writes `2026-09-25T09:31:02Z INFO listening port=8080` to standard error.
`debug`, `info`, `warn` and `error` write at their level, and
`log(level, message, fields)` at one chosen at run time. `()` is a line with
no fields. A field borrows its value, which is any `Display` type, so the
program keeps using what it logs. A literal or a computed value lives until
the end of the statement that logs it; a field kept for a later statement
borrows a variable instead. The value is written through Display and
quoted when it is empty or holds a space, `=`, `"` or a control character.
Building fields formats nothing, so a line below the minimum costs one
comparison. Ask `logger.enabled(level)` before computing a field that is
costly in itself.

Logging reads the logger and never changes it, so `logger.info(...)` needs no
`&`. `log.to_stderr(minimum)` makes a logger over standard error, building lines in the system allocator (`log.to_stderr_in(allocator, minimum)` takes one),
which it does not own: it copies freely, and a program hands `copy(logger)` to
whatever else logs, such as a closure that keeps its copy with
`[sink logger = copy(logger)]`, or a router's state, from which every
[HTTP handler](#serve-http) logs. `log.Logger.open(file, minimum)`, or `log.Logger.open_in(allocator, file, minimum)`, makes one that
owns a file: it moves, and releasing it closes the file. Anything that
implements `log.Sink` can take the lines.

Each line is built whole in a buffer from the logger's allocator before any of
it is written, and handed to the sink in one call. A descriptor or file sink
writes it with as few writes as the system takes, so lines logged at once
through one pipe do not interleave when each fits in one write of at most
`PIPE_BUF` bytes (512 or more on every POSIX system); a longer line may. A
line the allocator cannot hold is not written, and a line the sink fails on
may have been written in part: `log` returns a `log.LogError` saying which, and the level methods drop it, since a program
whose log has failed has nowhere better to say so. A type of your own
implements `log.Fields` to be logged as the fields it chooses.

## Time a request and log it: middleware

A middleware is a handler that holds another handler. It passes each request
on, with the state it was lent, and may change what comes back or the state.
`http.logged` is one: wrap a whole router in it, and it logs one line per
request once the response has been written or streamed:

```linea
let logger = log.to_stderr(minimum: .Info)
// Each serving task builds its own logged router with this closure.
let serving = [logger] || http.logged(copy(logger), routes())
match http.serve(listener, serving) {
    Ok(_) => 0,
    Err(error) => {
        logger.error("serving stopped", log.field("error", error))
        1
    },
}
```

```text
2026-09-25T09:31:02Z INFO request method=GET path=/health status=200 bytes=2 duration=41µs
2026-09-25T09:31:03Z WARN refused a message reason="missing field at $[\"text\"]"
2026-09-25T09:31:03Z WARN request method=POST path=/echo status=400 bytes=27 duration=87µs error="the handler refused the request: missing field at $[\"text\"]"
```

The second line is the echo handler's own, written while it answered; the
request line follows once the answer has been sent. A 2xx or 3xx is logged
at `Info`, a 4xx at `Warn`, and a 5xx or an answer
that could not be written at `Error`. The duration runs from before the
handler to the end of the response; a request refused before any handler ran
is logged without one. `serve` writes no log of its own: it reports each
exchange, each failed accept it retries, and the address `listen_and_serve` bound, to its handler through
`http.Observer`. Every type ignores those events unless it implements
`Observer` itself, so a plain handler writes nothing for them, and an
unlogged server is silent.

`http.with_request_ids` is a middleware that gives every request an id, so an
application needs no `Observer` to add request IDs. The id is the
`X-Request-Id` the client or a proxy sent, when that is 1 to 128 bytes of
visible ASCII, and otherwise a new version 7 UUID from `std.uuid`, which each
serving task makes on its own. Wrap it around `logged` to put the id in each
logged line:

```linea
var server = http.with_request_ids(http.logged(copy(logger), router))
```

```text
2026-09-25T09:31:02Z INFO request method=GET path=/health request_id=01a0d7e7-698c-7b21-a8f3-62c94e1d07b5 status=200 bytes=2 duration=41µs
```

The handler reads the id with `request.header("X-Request-Id")`, and the
response carries the same header.

Write your own middleware the same way. It implements `http.Handler` to pass
requests and the state on, and `http.Observer` to pass events on; without the
second, the handler it holds, and anything logging inside it, would never see
an event. This one counts responses, works over any state `S`, and keeps its
count in a field of its own:

```linea
use http.Handler
use http.Observer

struct Counted[H] {
    next: H,
    served: UInt64,
}

impl[P: Allocator, S, H: http.Handler[S, P]] http.Handler[S, P] for Counted[H] {
    fn serve_http(inout self: Self, inout state: S, request: http.Request[P], inout body: http.RequestBody[P]) -> Result[http.Response[P], http.Error[P]] {
        self.served += 1
        var response = &self.next.serve_http(&state, request, &body)?
        var count = String.new_in(request.allocator())
        self.served.fmt(&count)?
        &response.set_header("X-Served", count.view())?
        .Ok(response)
    }
}

impl[H: Observer] Observer for Counted[H] {
    fn observe[P: Allocator](inout self: Self, event: http.Event[P]) {
        &self.next.observe(event)
    }
}
```

A middleware that works with the application's own state implements
`http.Handler[App, P]` instead, and reads or changes `state` before passing it
on. The [JSON echo server](../examples/http-json-echo/main.lin) wraps its router in `http.with_state`, then in
`http.logged`, then in `http.with_request_ids`. A middleware placed inside
`http.logged` is timed with the handler it holds.
