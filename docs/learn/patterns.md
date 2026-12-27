# Patterns the standard library repeats

The same few shapes turn up across the standard library, and once you know
them a new module reads like an old one. Each shape below is a line or two of
code, and a link to the section that teaches it with a program you can run.

## Settling what an operation hands back

An operation that can fail either hands back what you gave it, or owns
something you must settle. Four endings cover almost every case. Turn a
refused insert or push into its reason, dropping what it handed back:

<!-- guide: excerpt docs/learn/03-errors.md -->
```linea
let _ = &bookings.insert(room, nights).settled()?
```

Gather a chain into a new `Vec`; `else` handles the refusal and `iterator: _`
drops the finished chain:

<!-- guide: excerpt docs/learn/05-iterating.md -->
```linea
let { values: names, iterator: _ } = order.as_slice().map(|sink line| copy(line.item)).collect().settled() else |_| {
    return .Ok(1)
}
```

Schedule the ending of a value that must be released, beside the value:

<!-- guide: excerpt docs/learn/06-borrowing.md -->
```linea
defer station.release()
```

Empty a vector or a drain, then free it; a nonempty one comes back as `Err`:

<!-- guide: excerpt docs/learn/05-iterating.md -->
```linea
match pending.finish() {
    Ok(_) => {},
    Err(_) => panic("a payment was left in the queue"),
}
```

`settled()` is taught in [Errors](03-errors.md#failures-that-hand-a-value-back),
`defer` and `release()` in [Copying, settling and
sealing](04-copying-settling-and-sealing.md#release-the-ending-you-do-not-have-to-think-about),
and `finish()` in [Iterating](05-iterating.md#emptying-a-vec-pop-and-finish)
and [Why `finish()` ends a lent walk](05-iterating.md#why-finish-ends-a-lent-walk).

## Draining a linear collection

A drain hands out items that must each be consumed. Bind it, walk it lent with
`for x in &pending`, and settle it with `finish()`. The walk may stop early,
and the items it did not reach stay in `pending` for a second walk:

<!-- guide: excerpt docs/learn/05-iterating.md -->
```linea
var pending = queue.drain()
for payment in &pending {
    // The first payment that would take the till past its limit is
    // refunded, and the walk stops there.
    if takings + payment.cents > till_limit {
        refunded += payment.refund()
        break
    }
    payment.commit(&takings)
}
// Refund the payments the first walk did not reach.
for payment in &pending {
    refunded += payment.refund()
}
// Every payment has been handed over, so `finish` completes the drain.
match pending.finish() {
    Ok(_) => {},
    Err(_) => panic("a payment was left in the queue"),
}
```

`for payment in queue.drain()` is refused when the items are linear
(`[O-LinearWalk]`), because the walk would abandon a drain that may still hold
items. [Draining, and walks that
lend](05-iterating.md#draining-and-walks-that-lend) teaches the idiom with a
program you can run.

## Walking two things at once

`enumerate` pairs each item with its position and `zip` pairs the items of two
sequences. A `for` takes each pair apart with a tuple pattern:

<!-- guide: excerpt docs/learn/05-iterating.md -->
```linea
for (i, item) in order.as_slice().enumerate() {
    io.println("{i + 1}. {*item}")?
}
// `zip` pairs the items of two sequences and stops when either ends.
for (item, price) in order.as_slice().zip(cents.as_slice()) {
    io.println("{*item} costs {*price} cents")?
}
```

[Iterating](05-iterating.md#pairs-from-enumerate-and-zip) shows both.

## Grouping values by position

A tuple groups two to eight values without naming a struct, and a pattern
takes it apart:

<!-- guide: excerpt docs/learn/01-linea-in-an-hour.md -->
```linea
let (lo, hi) = bounds(prices)
```

[Linea in an hour](01-linea-in-an-hour.md#tuples) introduces tuples; use a
struct when the parts deserve names.

## Serving each connection

`net.serve` is the accept loop. You write what happens to one connection, and
`serve` calls it for each one, closing the listener on every way out:

<!-- guide: excerpt docs/learn/09-networking.md -->
```linea
let ended = net.serve(listener, &handler, connections: .Some(2))
```

A handler that is a closure can keep state across connections, and
`into_captures()` hands it back ([Serving each connection with
`net.serve`](09-networking.md#serving-each-connection-with-netserve)).

## Reading one input from a request

The [JSON echo server](../../examples/http-json-echo/main.lin) declares
the path and its input together in the service trait. The router reads
the name before calling the implementation and answers the request with
the refusal if extraction fails.

<!-- guide: excerpt examples/http-json-echo/main.lin -->
```linea
    // `http.Path[Str]` reads the route's only path value, `{name}`, which the
    // router has percent-decoded, and `.value` is the text.
    @http.route(r"GET /greet/{name}")
    fn greet(inout ctx: Ctx, name: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] where carries(request)
```

The implementation receives the decoded name and returns the greeting.

<!-- guide: excerpt examples/http-json-echo/main.lin -->
```linea
    fn greet(inout ctx: Ctx, name: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] where carries(request) {
        ctx.logger.info("greeting", log.field("name", name.value))
        // `http.json` encodes the greeting, escaping any quote in the name.
        http.json(request, Greeting { hello = copy(name.value) })
    }
```

`http.Path`, `http.Query`, `http.Json` and `http.Form` are the extractors the
library offers, and a type of your own can implement `http.Extract`
([Networking](09-networking.md#extractors)).

## Laying out a value in text

A colon after an interpolated value lays it out: a width and an alignment, zero
padding, or decimal places.

<!-- guide: excerpt docs/learn/08-text.md -->
```linea
io.println("{line.item:<10}{line.quantity:>4}{line.price:>8.2}")?
```

[Text](08-text.md#format-specs-laying-a-value-out) lists the specs and the
errors for a spec the value cannot take.

## Keeping state and logging around a router

`http.logged` wraps a handler so every request leaves one log line, and
`http.listen_and_serve_with` keeps the state your routes share in an owning
task while many requests are answered at once. Each serving task builds its
own handler around a client of that task, and a route reaches the state
through the client's `call`. The [JSON echo
server](../../examples/http-json-echo/main.lin) does both, and gives every
request an id with `http.with_request_ids`: the one its client sent, or a new
time-ordered UUID, which each serving task makes on its own. `routed` builds
the task's router and returns a `Result`, since a route can be refused, and
`map` wraps a finished router in the handler:

<!-- guide: excerpt examples/http-json-echo/main.lin -->
```linea
let serving = [sink logger = copy(logger)] |app: task.Client[App]| -> where carries(app) {
    routed().map(
        [sink logger = copy(logger), sink app = copy(app)] |sink router: http.Router[Ctx]| {
            let ctx = Ctx { app = copy(app), logger = copy(logger) }
            http.with_request_ids(http.logged(copy(logger), http.with_state(ctx, router)))
        },
    )
}
```

<!-- guide: excerpt examples/http-json-echo/main.lin -->
```linea
let finished = http.listen_and_serve_with(net.Address.loopback(options.port), serving, App { echoed = 0 }, limits: limits, on: execution) else |error| {
    logger.error("serving stopped", log.field("error", error))
    return .Ok(1)
}
```

The application opens `execution` as an `io.Loop` before serving. HTTP workers
and the task owning `App` share its carriers; socket waits let other fibers run.

[Networking](09-networking.md#shared-state) teaches the state and
[Logging](09-networking.md#logging) the middleware.

## Building a value from another

`..` fills in every field you do not write from another value of the same
type, so a change to one field reads as one line:

<!-- guide: excerpt docs/learn/01-linea-in-an-hour.md -->
```linea
let oat = Order { oat_milk = true, ..flat_white }
```

[Linea in an hour](01-linea-in-an-hour.md#defaults-and-struct-update) shows the
update with `Default`.

## The caller chooses the memory

Anything that allocates takes an allocator as an argument, and a container
names it in its type:

<!-- guide: excerpt docs/learn/01-linea-in-an-hour.md -->
```linea
var basket: Vec[Str] = Vec.new()
```

[Memory](07-memory.md#an-allocator-is-an-argument) says why the caller always
chooses.

## Declaring command-line options and commands

`std.cli` turns process arguments into a typed matches view from a command
schema, generating aligned `--help` text and usage errors. Declaring a flag,
option, positional or subcommand returns nothing: an allocation refused
while the schema is built is kept on the command, and `parse` reports it as
`CliError.Allocation`. A program parses its own arguments with
`cmd.parse_args(env.args())`; this test parses a fixed list through
`ArgCursor.from_slice`:

```linea
import std.cli
import std.testing

test "a schema reads options in every spelling" {
    defer var cmd = cli.Command.new("notes", "Manage personal notes")
    &cmd.flag("loud", "--loud", "shout the summary", short: .Some("-l"))
    &cmd.flag("quiet", "--quiet", "print nothing", short: .Some("-q"))
    &cmd.option("format", "--format", "table or json", default: .Some("table"))
    &cmd.positional("title", "note title", required: true)

    // `-lq` is `-l -q`, and `--format=json` attaches the value with `=`.
    let args = ["-lq", "--format=json", "Buy milk"]
    var cursor = cli.ArgCursor.from_slice(args.as_slice())
    defer let matches = cmd.parse(&cursor).unwrap()
    testing.assert(matches.flag("loud") && matches.flag("quiet"), "a clustered flag was lost")?
    testing.assert_eq(matches.option("format"), Option.Some("json"), "the attached value was lost")?
    testing.assert_eq(matches.required_positional("title"), .Ok("Buy milk"), "the title was lost")?

    // A word starting with `--` is never taken as an option's value.
    let swallowed = ["--format", "--loud", "Buy milk"]
    var refused = cli.ArgCursor.from_slice(swallowed.as_slice())
    let error = match cmd.parse(&refused) {
        Ok(m) => {
            m.release()
            "accepted"
        },
        Err(e) => match e {
            MissingOptionValue(flag) => flag,
            _ => "another error",
        },
    }
    testing.assert_eq(error, "--format", "the option took the flag as its value")?
}
```

```
ok    a schema reads options in every spelling

1 passed, 0 failed
```

`--` ends options and subcommands, so `notes -- --loud` takes `--loud` as the
title, and `--format=--x` attaches a value that starts with `--`. `--help` or
`-h` asks for help, and `cmd.format_help(borrow matches)` writes it for the
deepest subcommand the arguments reached. After a refused parse,
`cmd.help_for_arguments(&cursor, error)` reads the same arguments again and
writes the help of the command the error is about: the one the parse stopped
in, so `notes --frmat json add` shows the options of `notes`, not of `add`.

### Typed declarations

For options whose value is known to have a particular type, declare the type
once and keep the field handle. A typed default is checked by the declaration,
and a supplied value is parsed and validated before matches are returned.

```linea
import std.cli
import std.io

fn main() -> Result[UInt8, io.IoError] {
    defer var cmd = cli.Command.new("render")
    let steps = &cmd.typed_option_default[UInt64]("steps", "--steps", default: 150, about: "number of steps").unwrap()
    let verbose = &cmd.typed_flag("verbose", "--verbose").unwrap()

    let arguments = ["--verbose"]
    var cursor = cli.ArgCursor.from_slice(arguments.as_slice())
    defer let matches = cmd.parse(&cursor).unwrap()
    io.println("Steps: {matches.value(steps).unwrap()}")?
    io.println("Explicit steps: {matches.supplied(steps).unwrap()}")?
    io.println("Verbose: {matches.enabled(verbose).unwrap()}")?
    .Ok(0)
}
```

```
Steps: 150
Explicit steps: false
Verbose: true
```

A `Field[UInt64]` always reads a `UInt64`, and another command's matches
refuse the handle even when that command declares the same spelling.
`typed_option[T]` declares a field with no default, and
`typed_positional[T]` declares one positional argument. The same command
parser handles tokens and subcommands for dynamic and typed declarations.
Typed fields use their handles to retrieve typed defaults; their generated
help comes from the same declaration. Use `mutually_exclusive(first.key(),
second.key())` to allow at most one field, and `together` to require both
explicitly or neither. A default supplies the value without marking a field
explicitly present. Custom types, including refined types, may implement
`text.Parse` to apply their validation in typed declarations. A nominal type
that derives `text.Parse` can also derive `fmt.CanonicalText` to use its base
spelling for defaults, aliases and range bounds while keeping its derived
`Display` for human output. A custom type may implement `CanonicalText`
explicitly. The command checks that parsing the rendered text recovers the
same typed value.

### Derived argument records

For a fixed arguments record, derive `cli.Arguments`. Inline field metadata
declares ordinary typed scalar options and positionals. A typed default
supplies an omitted option, while `Option[T]` keeps absence distinct from a
provided value. A Boolean option is a switch. An owned String field copies
its argument into the record using the existing fallible text path. A
String's written literal default supplies the text that will be copied
if no explicit value was provided.

<!-- guide: check requires command-line arguments -->
```linea
import std.cli
import std.io

@derive(Release, cli.Arguments)
@cli.about("Print a greeting.")
struct Options {
    /// number of greetings
    @cli.option(short: "-n", long: "--count", min: 1)
    count: UInt64 = 1,
}

fn greet(sink options: Options) -> Result[UInt8, io.IoError] {
    defer let args = options
    for _ in UInt64(0)..args.count {
        io.println("Hello!")?
    }
    .Ok(0)
}

fn main() -> Result[UInt8, io.IoError] {
    cli.run[Options, io.IoError](greet)
}
```

`cli.parse[Options]()` returns an invocation. Its Run alternative carries
the owned arguments and its Exit alternative carries the process status,
including zero for help or completion. `cli.run` handles that distinction
and calls the application only with successfully parsed arguments.

For advanced argument types and explicit-supply state, the same derive
accepts field descriptors. The derive registers the declared fields and decodes them
through the same typed command parser. Names used in registration and
decoding come from the record, so the application does not repeat them.
The process-boundary helper handles errors, help and shell completion
requests and returns the status to use when the program should stop.

<!-- guide: check requires command-line arguments -->
```linea
import std.cli
import std.io

struct CountInfo {}

impl cli.ArgumentInfo for CountInfo {
    fn details() -> cli.ArgumentDetails where carries() {
        cli.ArgumentDetails.new(
            short: .Some("-n"),
        )
    }
}

@derive(Release, cli.Arguments)
struct Options {
    /// number of greetings
    count: cli.RequiredOption[UInt64, CountInfo],
    name: cli.RequiredTextPositional[cli.NoArgumentInfo],
}

fn main() -> UInt8 {
    defer let options = cli.read_arguments[Options](
        "greet", "Print a greeting.",
    ) else |status| {
        return status
    }
    for _ in UInt64(0)..options.count.value {
        let _ = io.println("Hello, {options.name.value.view()}!") else |_| {
            return 1
        }
    }
    0
}
```

A field’s consecutive `///` documentation comments supply its description
unless the metadata provider sets a nonempty description explicitly. The
same convention describes a subcommand declared by an enum case.

The record owns text fields, and its derived `Release` settles them.
`RequiredOption[T]` validates a value through `text.Parse`;
`OptionalOption[T]` distinguishes omission from an invalid value.
`DefaultOption[T, D]` takes a type implementing
`cli.ArgumentDefault[T]` and preserves whether the option was supplied.
The required, optional and defaulted text option descriptors own a
`String`; a failed copy reports allocation refusal. When argument values
are native byte strings, `bytes_option` and `bytes_positional` declare a
`Field[mem.Slice[UInt8]]`, read with `bytes_value` or `optional_bytes`.
`ArgCursor.from_byte_slices` retains native bytes from a supplied slice as
process arguments do. The optional `invalid_byte` validator reports the
first invalid byte's offset. The `std.cli.path` module's required and
optional path descriptors use that schema and own an `fs.OwnedPath`.
A path prefix can be completed through the command even when its bytes are
not UTF-8. A field's
`ArgumentInfo` can supply help, short and long spellings and global scope.
A positional metadata provider can also set `positional_name` to preserve
a public spelling such as `PORT` while its record field is named `port`.
Named relationships refer to the record field (`port` here); help and
argument diagnostics retain `PORT`.
Use `NoArgumentInfo` for the generated spelling and ordinary defaults.
A derived schema reserves `--complete` and `--generate-completions` for
its automatic completion entry points.

To parse a supplied argument slice without printing or exiting, open
`cli.ArgumentSchema[Options]` and call `parse(&cursor)`; it returns
`.Parsed(options)`, `.Help(text)` or `.Version(text)` inside the result. The imperative
typed command remains available for dynamic schemas and field relationships.
A version is opt-in: `@cli.command(version: "tool 1.2.3")` or
`@cli.version("tool 1.2.3")` on a derived record supplies the exact
single-line version text. Dynamic commands can pass
`version: .Some("tool 1.2.3")` when constructed. The available
`--version` and `-V` spellings appear in help and completions, and
`cli.run` exits successfully without invoking the application. An
unconfigured command declares no version switch. A declared switch
takes precedence over the automatic spelling, just as with help. In a
nested command the deepest explicitly requested version wins, while
help takes precedence if both actions are requested. Version text
returned by the non-terminating parser is owned and ends in a newline.

### Repeated arguments

A typed schema can declare `typed_repeated_option[T]` or
`typed_variadic_positional[T]`. A `RepeatedField[T]` handle retrieves its
values in order with `matches.values(field)`; the scalar `Field[T]` API
cannot read a repeated handle. The parser validates every occurrence.

In a derived record, `RepeatedOption[T]` and `RepeatedChoiceOption[T]`
own an optional collection of parsed values. `VariadicPositional[T]` and
`VariadicChoicePositional[T]` require at least one final value.
`RepeatedTextOption` and `VariadicTextPositional` own UTF-8 strings. Use the
`RequiredValues` or `OptionalValues` cardinality provider to choose the other
minimum. Values are never borrowed from the temporary argument matches.

An application with established diagnostics may pass `report_error` to
`read_arguments` or `ArgumentSchema.parse_process`. The function receives
the original `CliError` and `ArgumentFailurePhase` (`.Schema` or
`.Arguments`) and returns the application's exit status. Help and completion
still use the same standard entry points, and `parse` remains non-terminating.

### Choices and nested commands

A payload-free enum can derive `text.Parse` to read its canonical variant
names and `text.Choice` (also exported as `cli.Choice`) to enumerate them.
A choice option or positional lists its canonical spellings in help and
completions. A custom parser may accept additional spellings that map to one
of the offered values.

<!-- guide: excerpt tests/construction_derive/choices_derived_schema.lin -->
```linea
@derive(Release, Equatable, Display, text.Parse, cli.Choice)
enum Device {
    Cpu,
    Metal,
    Vulkan,
}
```

For an optional pair of binary inputs, the refinement and the pair
descriptor express the complete contract. Neither a missing partner nor a
value outside the refinement produces an argument record.

<!-- guide: excerpt tests/construction_derive/commands_derived_schema.lin -->
```linea
@derive(Release, cli.Arguments)
struct Query {
    bits: cli.OptionalPositionalPair[Bit, Bit, Pair],
}
```

The `Pair` metadata type implements `cli.PairInfo` and gives both
positionals their names and descriptions. A field's `ArgumentDetails` can
also name another field through `exclusive_with` or `together_with`; the
schema checks that the names refer to its own fields before parsing.

An enum deriving `cli.Commands` describes the supported child commands.
Each case is empty or carries one arguments record, and these records may
themselves contain a command group. The compiler rejects a case named
`Help` because the library generates that subcommand automatically.

<!-- guide: excerpt tests/construction_derive/commands_derived_schema.lin -->
```linea
@derive(Release, cli.Commands)
enum Action {
    Query(Query),
    Manage(Manage),
    Version,
}
```

Use `@cli.subcommand` on a field of type `Action` to select a required child,
or on `Option[Action]` when omission is valid. The existing
`cli.Subcommands[Action]` and `cli.OptionalSubcommands[Action]` descriptors
also support a `CommandInfo` metadata type for custom command descriptions.
`cli.read_commands[Action]` is the process-boundary helper for an application
whose root is itself a command enum. Automatic help, validation and completion
use the same parser at every depth.

The generated help lists integer refinement ranges for typed fields.
Contextual argument errors include those same ranges in the command help.
For example, a refined `Bit` in an optional positional pair describes each
component's admissible values independently. The ranges come from the
concrete type, including refinements inherited through nominal wrappers.

Use `@cli.flatten` on a nested argument record to reuse its fields in the
same command. Its option and positional spellings, defaults and relationships
apply in the enclosing command's scope. Duplicate literal spellings, field identities, incompatible positional ordering and multiple subcommand groups are rejected across known derived groups. The command schema also checks dynamically registered arguments. Parsing constructs the nested record
in the application value. The group field is required, with optionality and
defaults expressed on its own leaf fields. The enclosing record supplies the
command name, description and version. A command nested inside a flattened
group is decoded when construction reaches that group. Its own direct child
takes precedence within the group, but earlier enclosing fields may refuse
first. Generated typed values in those groups are decoded once when their
registered decoders prove the typed schema. Handwritten implementations of
`Arguments` supply group registration and decoding if they support use as
a flattened group.

For non-terminating parsing with later diagnostics, use
`ArgumentSchema.parse_detailed(&cursor)` or `parse_args_detailed(env.args())`.
The `ArgumentRefusal` retains the original typed error and its matched
command depth. `error()` reads the reason, `map_reason` changes it while
preserving the depth, and `report_detailed` prints the contextual help without
reparsing typed values. `ArgumentRefusal.after_decode(error)` reports an
application error against the deepest command reached.

### Reporting a mistake and answering `--help`

A command-line program's `main` answers three things the same way every time:
a mistake in its arguments, a request for help, and a mistake the parse
accepted but the program refuses. A `Command` answers each with one call, and
each call returns the exit status for `main` to return:

- `cmd.report(env.args(), error)` writes `error: ` and the `CliError` to
  standard error, followed by the help of the command the error is about, and
  answers 64, the conventional exit status for a program called wrongly
  (`cli.usage_status`).
- `cmd.print_help(borrow matches)` writes the help of the command the
  arguments reached to standard output and answers 0. The help is built from
  the schema the parse used, so it lists exactly what the program accepts.
- `cmd.usage_error(env.args(), message)` reports a message of the program's
  own the way `report` reports a `CliError`, and answers 64 too.

Each builds the help in the command's allocator and releases it before it
returns; when memory runs out it says so and answers 1. This program splits a
bill. Run without arguments, it is missing the bill:

`split.lin`:

```linea
import std.cli
import std.env
import std.io

fn main() -> UInt8 {
    defer var cmd = cli.Command.new("split", "Split a bill between friends")
    &cmd.positional("cents", "the bill in cents")
    &cmd.option("people", "--people", "how many share the bill", default: .Some("2"))
    defer let matches = cmd.parse_args(env.args()) else |error| {
        return cmd.report(env.args(), error)
    }
    if matches.is_help() {
        return cmd.print_help(borrow matches)
    }
    // `get` refuses a value that does not read as the type asked for, and
    // `report` shows that error the same way.
    let cents: UInt64 = matches.get_positional("cents") else |error| {
        return cmd.report(env.args(), error)
    }
    let people: UInt64 = matches.get("people") else |error| {
        return cmd.report(env.args(), error)
    }
    // Zero people parses as a number, so the program refuses it itself.
    if people == 0 {
        return cmd.usage_error(env.args(), "a bill is split between at least one person")
    }
    if io.println("each of {people} pays {cents / people} cents").is_err() {
        return 1
    }
    0
}
```

```
error: missing required argument 'cents'
usage: split <cents> [options]

Split a bill between friends

arguments:
  <cents>            the bill in cents

options:
  --people <value>    how many share the bill (default: 2)
```

With arguments, each path answers in its own way:

<!-- guide: unchecked a session at a terminal -->
```
$ linea run split.lin -- 9000 --people 3
each of 3 pays 3000 cents
$ linea run split.lin -- 9000 --people 0
error: a bill is split between at least one person
usage: split <cents> [options]

Split a bill between friends

arguments:
  <cents>            the bill in cents

options:
  --people <value>    how many share the bill (default: 2)
$ linea run split.lin -- ninety
error: invalid value 'ninety' for argument 'cents'
usage: split <cents> [options]

Split a bill between friends

arguments:
  <cents>            the bill in cents

options:
  --people <value>    how many share the bill (default: 2)
$ linea run split.lin -- --help
usage: split <cents> [options]

Split a bill between friends

arguments:
  <cents>            the bill in cents

options:
  --people <value>    how many share the bill (default: 2)
```

Every run but the first and the last exits with status 64; `--help` exits
with 0, and its help goes to standard output, where a reader can page it.

The [unit converter](../../examples/unit_converter.lin) uses the three calls
with subcommands: `length`, `weight` and `temperature` each convert a value
between two units, `--help` after a command shows only that command's help,
and `usage_error` refuses a negative length or a unit of the wrong kind, which
the parse accepts as a number and as text.

Flags, options with defaults, optional and variadic positionals, and
subcommands keep their definitions in one place. The [notes example](../../examples/notes/)
builds a multi-command CLI with table rendering, JSON export, and config
defaults. Its positive `NoteId` refinement is parsed by the generated CLI,
checked when loading JSON, and carried through storage operations; valid IDs
retain their decimal spelling and numeric JSON representation. The store has
always generated IDs starting at one. A manually edited archive containing
a zero ID is now refused on opening, without rewriting the file.
[`bounded_echo`](../../examples/bounded_echo.lin) and
[`tcp_echo`](../../examples/tcp_echo.lin) demonstrate servers and clients with
subcommands, options, and variadic trailing arguments.

## Complete a command from its schema

`Command.complete` reads completed arguments and offers literal candidates for
the next argument. It uses the same subcommand and option scope as `parse`,
including global switches, aliases and repeated arguments. A supplied
nonrepeatable option is omitted. A free argument is a value or positional
whose choices the schema does not enumerate.

```linea
import std.cli
import std.io

fn main() -> Result[UInt8, io.IoError] {
    defer var command = cli.Command.new("tool")
    &command.option("device", "--device", short: .Some("-d"))
    &command.flag("trace", "--trace")
    let entered = ["--device=cpu"]
    var cursor = cli.ArgCursor.from_slice(entered.as_slice())
    defer let completion = command.complete(&cursor, "--").unwrap()
    for candidate in completion.candidates.as_slice() {
        io.println("{*candidate}")?
    }
    .Ok(0)
}
```

```
--trace
--help
```

The unit converter also calls `completion_action(env.args())` before parsing
ordinary arguments. An application using this action can generate a Fish,
Bash or Zsh adapter with `--generate-completions fish`, `bash` or `zsh` respectively.
An optional executable name registers a binary whose name differs from the
command schema's. Each executable's generated helper functions use their
own namespace, so you may source scripts for several binaries in one shell.
The shell invokes that binary with a partial-argument query,
and the same parser supplies candidate data. Literal quoting and escaped
arguments retain their boundaries, and attached option values identify the
part to complete. The adapters do not evaluate command substitutions. No
application work runs for a completion action. Existing help and invalid-argument status handling stay the
same. For an unknown long option, `report` can additionally suggest a unique
nearby spelling in the command the parse reached.
