# Errors

Linea has no exceptions. A function that can fail says so in its result type,
and the caller decides what to do about it. This chapter works mostly around
one small program — reading alarm times such as `07:30` — and uses it to show
the tools:
`Option` and `Result`, `match`, `?`, converting one error into another with
`From` and `map_err`, `let … else`, conversions that can fail, newtypes that
carry a range check, and failures that hand a value back.

## `Option`: a value that may be missing

`Option[T]` is either `.Some(value)` or `.None`. Searching text is a typical
source of one: `split_once` cuts text at the first occurrence of a separator
and answers the part before it and the part after it, or `.None` when the
separator does not occur.

```linea
import std.io

// `split_once` answers `.Some` of the text before and after the first colon,
// or `.None` when there is none.
fn hours_of(time: Str) -> Option[Str] {
    match time.split_once(":") {
        Some((hours, _)) => .Some(hours),
        None => .None,
    }
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon"]
    for time in times {
        match hours_of(time) {
            Some(hours) => io.println("{time}: hour {hours}")?,
            None => io.println("{time}: no colon")?,
        }
    }
    .Ok(0)
}
```

```
07:30: hour 07
noon: no colon
```

The two parts are a pair, a tuple
([Linea in an hour](01-linea-in-an-hour.md#tuples)), and both are views into
`time`. The `Some` arm's pattern takes the pair apart where it matches: a
pattern can stand inside another, so the tuple pattern `(hours, _)` sits inside
`Some`'s parentheses, keeps the hours and drops the rest
([Patterns inside patterns](01-linea-in-an-hour.md#patterns-inside-patterns)).

You cannot use an `Option[Str]` as a `Str`. The type makes you say what
happens when the value is missing, and `match` makes you cover both cases.
There is no null in Linea.

If you know Rust, you already know most of this chapter: `Option`, `Result`,
`?` and `From` work the way they do there, and `let … else` is Rust's
`let … else` with a binder for the error.

## `?`: pass the failure up

When a failure reaches a Result-returning `main` or an ordinary test, the
generated reporting code renders it with `Display`. If the error owns a
linear resource, it must implement `Release`, and the reporting code releases
it after rendering. An ordinary caller receiving an error still owns it.

Most of the time, when a step fails, the function should fail too. `?` says
exactly that. After an `Option`, it returns `.None` from the function if the
value is missing, and otherwise hands you what was inside:

```linea
import std.io

fn hours_of(time: Str) -> Option[Str] {
    // `?` returns `.None` from `hours_of` when `split_once` finds no colon.
    let (hours, _) = time.split_once(":")?
    .Some(hours)
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon"]
    for time in times {
        match hours_of(time) {
            Some(hours) => io.println("{time}: hour {hours}")?,
            None => io.println("{time}: no colon")?,
        }
    }
    .Ok(0)
}
```

```
07:30: hour 07
noon: no colon
```

The output is the same. You have been using `?` since the first chapter:
`io.println(…)?` passes a failed write up out of `main`.

## `Result`: a failure that says why

`Option` can only say *missing*. When the caller needs to know what went
wrong, return `Result[T, E]`: `.Ok(value)` on success, `.Err(error)` on
failure. The error is usually an enum of your own:

```linea
import std.io
import std.text

@(copyable, derive(Debug))
enum TimeError {
    NoColon,
    Number(text.ParseError),
    OutOfRange,
}

fn minutes(time: Str) -> Result[UInt64, TimeError] {
    let (hours_text, mins_text) = match time.split_once(":") {
        Some(parts) => parts,
        None => return .Err(.NoColon),
    }
    // `parse[UInt64]()` reads the text as a `UInt64`, or fails with a `text.ParseError`.
    let hours = match hours_text.parse[UInt64]() {
        Ok(hours) => hours,
        Err(error) => return .Err(.Number(error)),
    }
    let mins = match mins_text.parse[UInt64]() {
        Ok(mins) => mins,
        Err(error) => return .Err(.Number(error)),
    }
    if hours > 23 || mins > 59 {
        return .Err(.OutOfRange)
    }
    .Ok(hours * 60 + mins)
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon", "25:00", "07:3x"]
    for time in times {
        match minutes(time) {
            Ok(count) => io.println("{time} is {count} minutes after midnight")?,
            Err(error) => io.println("{time}: {error:?}")?,
        }
    }
    .Ok(0)
}
```

```
07:30 is 450 minutes after midnight
noon: NoColon
25:00: OutOfRange
07:3x: Number(Syntax(1))
```

`parse[UInt64]()` reads text as a number. The `[UInt64]` names the type
to read ([Calling things](02-calling-things.md#naming-a-type-argument)); every
number type can be read this way. It fails with a `text.ParseError`, which
says where the digits went wrong: `Syntax(1)` means the byte at offset 1 of
`"3x"`. `@(copyable, derive(Debug))` writes two attributes in one group, and
means the same as `@copyable` on one line and `@derive(Debug)` on the next.
`derive(Debug)` lets `{error:?}` print the error with its payload, and
[Copying, settling and sealing](04-copying-settling-and-sealing.md) explains
the `copyable`.

`unwrap()` takes the value out of an `Option` or `Result` and stops the
program if there is none. `expect(message)` does the same and stops with your
message, which says what you relied on. Both are right only where failure is
impossible, such as reading the literal `"8080"` as a number. Anywhere else,
use `?`, a `match`, or `unwrap_or`, which supplies a fallback:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let port = "8080".parse[UInt16]().unwrap()
    let fallback = "eighty".parse[UInt16]().unwrap_or(80)
    io.println("port {port}, fallback {fallback}")?
    let broken = "eighty".parse[UInt16]().expect("the port is a number")
    io.println("never printed: {broken}")?
    .Ok(0)
}
```

```
port 8080, fallback 80
linea: panic: the port is a number at ports.lin:7:43
```

The location is your call: line 7 of `ports.lin`, column 43, where `expect`
is written. `unwrap()` reports the same place, with the message
`called Result.unwrap on Err` in place of yours.

### Reporting the caller's line

`unwrap` and `expect` name your line, not a line inside the standard library,
because each takes the location of its call as a parameter,
`at: Location = caller`. `caller` is a default the compiler fills in at every
call that leaves the argument out. A function of your own that stops the
program on a bad argument can take the same parameter and pass it on, so the
message names the line that passed the bad argument:

```linea
// `seat_number` hands its own caller's location to `expect`, so a panic
// names the line in `main` that passed text that is not a number.
fn seat_number(text: Str, at: Location = caller) -> UInt8 {
    text.parse[UInt8]().expect("a seat is a number", at)
}

fn main() -> UInt8 {
    let first = seat_number("12")
    let second = seat_number("twelve")
    first + second
}
```

```
linea: panic: a seat is a number at seat_numbers.lin:9:18
```

Without `at`, the message would name line 4, inside `seat_number`, which is
the same for every caller. `panic(message, at)` reports a location the same
way, for a function that stops the program without an `Option` or a `Result`
to unwrap. In Rust the function would be marked `#[track_caller]`; in Linea
the location is an ordinary parameter, so it shows in the signature and is
passed on by name.

A `Location` is a value like any other, so a function can read it as well
as pass it on. It prints as `file:line:column`, and `file()`, `line()` and
`column()` read its parts. Here a log line says where each step was taken:

```linea
import std.io

// `at` is the place of the call to `step`, so each line names the line of
// `main` that logged it.
fn step(message: Str, at: Location = caller) -> Result[(), io.IoError] {
    io.println("{at}: {message}")?
    io.println("  (line {at.line()}, column {at.column()})")
}

fn main() -> Result[UInt8, io.IoError] {
    step("oven heated")?
    step("bread in")?
    .Ok(0)
}
```

```
bakery.lin:11:5: oven heated
  (line 11, column 5)
bakery.lin:12:5: bread in
  (line 12, column 5)
```

Only the compiler builds a `Location`, so one always names a real place in
the program.

Back to `minutes`: its three `match`es each do the same thing — return early
on failure — and they bury the three lines that matter. The next sections
remove them.

## `?` converts errors with `From`

`?` after a `Result` returns the error if there is one. When the error's type
is not the function's own error type, `?` converts it, through an
implementation of the `From` trait:

```linea
import std.io
import std.text

@(copyable, derive(Debug))
enum TimeError {
    NoColon,
    Number(text.ParseError),
    OutOfRange,
}

// With this, `?` turns a `text.ParseError` into a `TimeError` on its way out.
impl From[text.ParseError] for TimeError {
    fn from(sink source: text.ParseError) -> TimeError {
        .Number(source)
    }
}

fn minutes(time: Str) -> Result[UInt64, TimeError] {
    let (hours_text, mins_text) = match time.split_once(":") {
        Some(parts) => parts,
        None => return .Err(.NoColon),
    }
    let hours = hours_text.parse[UInt64]()?
    let mins = mins_text.parse[UInt64]()?
    if hours > 23 || mins > 59 {
        return .Err(.OutOfRange)
    }
    .Ok(hours * 60 + mins)
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon", "25:00", "07:3x"]
    for time in times {
        match minutes(time) {
            Ok(count) => io.println("{time} is {count} minutes after midnight")?,
            Err(error) => io.println("{time}: {error:?}")?,
        }
    }
    .Ok(0)
}
```

```
07:30 is 450 minutes after midnight
noon: NoColon
25:00: OutOfRange
07:3x: Number(Syntax(1))
```

The output is unchanged. Each `?` on a `parse` now returns
`.Err(.Number(error))` by calling `From.from`. `From` is in the prelude, so it
needs no import. Remove the `impl` and the compiler tells you which conversion
is missing:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-TryAnswer]: this `?` may fail with `text.ParseError`, and no `From[text.ParseError] for TimeError` implementation converts it to the function's error type
  --> from_missing.lin:16:17
   |
16 |     let hours = hours_text.parse[UInt64]()?
   |                 ^^^^^^^^^^^^^^^^^^^^^^^^^^^ `?` converts a different error through `From`: implement `From[text.ParseError]` for `TimeError`, or convert it before `?` with `.map_err(…)`
error[T-TryAnswer]: this `?` may fail with `text.ParseError`, and no `From[text.ParseError] for TimeError` implementation converts it to the function's error type
  --> from_missing.lin:17:16
   |
17 |     let mins = mins_text.parse[UInt64]()?
   |                ^^^^^^^^^^^^^^^^^^^^^^^^^^ `?` converts a different error through `From`: implement `From[text.ParseError]` for `TimeError`, or convert it before `?` with `.map_err(…)`
```

This is Rust's `?` and `From` exactly. The conversion is written once, beside
the error type, and every `?` in the program uses it. The
[electricity bill example](../../examples/electricity_bill.lin) wraps the
errors of `std.json` and `std.text` into its own `BillError` this way. The
implementation's parameter has to be called `source`, as it is in the `From`
trait; a different name is refused with `[T-Impl]` and a note to use the
trait's.

Implementing `From` also gives you `Into` for free, in the other direction:
with the implementation above, `let wrapped: TimeError = error.into()` turns a
`text.ParseError` into a `TimeError`, and the annotation says which type to
convert into. `TimeError.from(error)` does the same with the destination
named. As in Rust, you implement `From` and never `Into`.

### A conversion that only wraps: `@derive(From[...])`

The `impl` above does nothing but put the source in the variant that holds
it. Ask for exactly that with a derive entry that names the source:

```linea
import std.io
import std.text

// `From[text.ParseError]` writes `impl From[text.ParseError] for TimeError`,
// wrapping the source in `Number`: the one variant whose only field is a
// `text.ParseError`.
@(copyable, derive(Debug, From[text.ParseError]))
enum TimeError {
    NoColon,
    Number(text.ParseError),
    OutOfRange,
}

fn minutes(time: Str) -> Result[UInt64, TimeError] {
    let (hours_text, mins_text) = match time.split_once(":") {
        Some(parts) => parts,
        None => return .Err(.NoColon),
    }
    let hours = hours_text.parse[UInt64]()?
    let mins = mins_text.parse[UInt64]()?
    if hours > 23 || mins > 59 {
        return .Err(.OutOfRange)
    }
    .Ok(hours * 60 + mins)
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon", "25:00", "07:3x"]
    for time in times {
        match minutes(time) {
            Ok(count) => io.println("{time} is {count} minutes after midnight")?,
            Err(error) => io.println("{time}: {error:?}")?,
        }
    }
    .Ok(0)
}
```

```
07:30 is 450 minutes after midnight
noon: NoColon
25:00: OutOfRange
07:3x: Number(Syntax(1))
```

The output is the same as with the written `impl`, because the derive writes
that `impl` for you. Write one entry per source:
`@derive(From[text.ParseError], From[io.IoError])` converts both. Each entry is
an explicit request. Converting every variant that holds one field would give
`TimeError` a `From[Str]` the moment it gained a `Key(Str)` variant, and then a
`?` on any `Str` error anywhere would convert into it without a word.

You can put that request beside the field instead. `Number(@from
text.ParseError)` requests the same conversion as `@derive(From[text.ParseError])`.
The error type still declares which failures it permits.

```linea
import std.io
import std.text

@(copyable, derive(Debug))
enum ConfigError {
    Number(@from text.ParseError),
    Missing(Str),
}

fn port(value: Str) -> Result[UInt16, ConfigError] {
    .Ok(value.parse[UInt16]()?)
}

fn main() -> Result[UInt8, io.IoError] {
    match port("8080") {
        Ok(value) => io.println("Port: {value}")?,
        Err(error) => io.println("{error:?}")?,
    }
    .Ok(0)
}
```

```
Port: 8080
```

The unmarked `Missing(Str)` can still be constructed explicitly. A new call
returning a `Str` error cannot use `?` in `port` unless the programmer adds a
conversion. Two variants holding the same source type still make a wrapping
conversion ambiguous; use a written implementation when the choice requires
context. A variant with multiple fields cannot be marked `@from`.

A source that is an array is matched by what its length counts, not by how it
is written. Here the entry names the length with a constant and the variant
writes it out:

```linea
import std.io

let header_length: UInt64 = 2

// The source's length is written with a constant's name and the variant's
// with a literal. Both count two, so the derive wraps the source in `Header`.
@derive(From[[UInt8; header_length]])
enum Packet {
    Header([UInt8; 2]),
    Empty,
}

fn main() -> Result[UInt8, io.IoError] {
    let bytes: [UInt8; 2] = [7, 9]
    let packet: Packet = bytes.into()
    match packet {
        Header(header) => {
            let version = header[0]
            let kind = header[1]
            io.println("version {version}, kind {kind}")?
        },
        Empty => io.println("nothing to read")?,
    }
    .Ok(0)
}
```

```
version 7, kind 9
```

`header_length` and `2` are one length, so `[UInt8; header_length]` and
`[UInt8; 2]` are one type and `bytes.into()` builds a `Header`. The same holds
for a length written as arithmetic, such as `1 + 1`.

The derive refuses a source it cannot place. A source that two variants hold
has no single variant to wrap it in. Reading the hours and the minutes both
fail with a `text.ParseError`, so `From[text.ParseError]` cannot tell `Hours`
from `Minutes`:

```linea
import std.text

@(copyable, derive(Debug, From[text.ParseError]))
enum TimeError {
    NoColon,
    Hours(text.ParseError),
    Minutes(text.ParseError),
}

fn main() -> UInt8 {
    0
}
```

```
error[T-Derive]: `TimeError` has two variants wrapping `text.ParseError`
 --> two_parts.lin:3:27
  |
3 | @(copyable, derive(Debug, From[text.ParseError]))
  |                           ^^^^^^^^^^^^^^^^^^^^^ the conversion would wrap the source in either variant
6 |     Hours(text.ParseError),
  |     ----- this variant holds the source's type
7 |     Minutes(text.ParseError),
  |     ------- this variant holds the source's type
  |
  = help: write the conversion by hand, or give each variant its own type
```

[Converting at one call with `map_err`](#converting-at-one-call-with-map_err-and-reporting-from-main)
is the way to wrap those two. A source no variant holds is refused too, and
the error lists the variants and their fields. Replace `text.ParseError` in
the derive entry above with `io.IoError` and the enum `TimeError` above:

<!-- guide: unchecked the error an edit of the first program above produces -->
```
error[T-Derive]: no variant of `TimeError` wraps exactly `io.IoError`
 --> no_variant.lin:4:27
  |
4 | @(copyable, derive(Debug, From[io.IoError]))
  |                           ^^^^^^^^^^^^^^^^ no variant wraps this source
  |
  = help: a variant wraps a source when its only field has the source's type; `TimeError` has `NoColon`, `Number(text.ParseError)`
```

A derive only wraps. A conversion that does more stays an `impl`: choosing what
to keep of the source (the [electricity bill
example](../../examples/electricity_bill.lin) releases a decode error's path
and keeps its reason) or answering with a variant that carries nothing.

`?` does not turn an `Option` into a `Result`. A missing value carries no
error to convert, so the compiler refuses it and you say what the error is:

```linea
enum TimeError {
    NoColon,
}

fn hours_of(time: Str) -> Result[Str, TimeError] {
    let (hours, _) = time.split_once(":")?
    .Ok(hours)
}

fn main() -> UInt8 {
    match hours_of("07:30") {
        Ok(hours) => UInt8(hours.length()),
        Err(_) => 1,
    }
}
```

```
error[T-TryAnswer]: this `?` may return `Option[(Str, Str)]`, and the function answers with `Result[Str, TimeError]`
 --> option_in_result.lin:6:22
  |
6 |     let (hours, _) = time.split_once(":")?
  |                      ^^^^^^^^^^^^^^^^^^^^^ `?` returns from the function it is written in
```

That is what the remaining `match` in `minutes` does, and `let … else` says it
in fewer words.

## `let … else`: bind the value, or handle the failure right there

`let pattern = value else { … }` binds what an `Option` or `Result` holds on
success. On failure it runs the block:

```linea
import std.io
import std.text

@(copyable, derive(Debug, From[text.ParseError]))
enum TimeError {
    NoColon,
    Number(text.ParseError),
    OutOfRange,
}

fn minutes(time: Str) -> Result[UInt64, TimeError] {
    // `else` runs when `split_once` answers `.None`, and must leave the function.
    let (hours_text, mins_text) = time.split_once(":") else {
        return .Err(.NoColon)
    }
    let hours = hours_text.parse[UInt64]()?
    let mins = mins_text.parse[UInt64]()?
    if hours > 23 || mins > 59 {
        return .Err(.OutOfRange)
    }
    .Ok(hours * 60 + mins)
}

// A time that does not parse counts as midnight: the block's value is bound instead.
fn minutes_or_midnight(time: Str) -> UInt64 {
    let count = minutes(time) else |_| {
        0
    }
    count
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon", "25:00", "07:3x"]
    for time in times {
        let count = minutes(time) else |error| {
            io.println("{time}: {error:?}")?
            continue
        }
        io.println("{time} is {count} minutes after midnight")?
    }
    io.println("An alarm set for noon rings {minutes_or_midnight("noon")} minutes after midnight.")?
    .Ok(0)
}
```

```
07:30 is 450 minutes after midnight
noon: NoColon
25:00: OutOfRange
07:3x: Number(Syntax(1))
An alarm set for noon rings 0 minutes after midnight.
```

`minutes` now reads top to bottom: each line either produces the next value or
leaves. The `else` block has two choices:

- **Leave**: `return`, `break` or `continue`, as `minutes` and the loop in
  `main` do. The binding is never made.
- **Supply the value** instead, as `minutes_or_midnight` does with `0`. The
  block's value is bound in place of the missing one.

A failed `Result` carries its error into the block: `else |error|` names it,
and `else |_|` says you do not need it. A failed `Option` carries nothing, so
its `else` takes no binder. The compiler holds you to both:

```linea
fn hours(time: Str) -> UInt64 {
    let count = time.parse[UInt64]() else {
        return 0
    }
    count
}

fn main() -> UInt8 {
    UInt8(hours("7"))
}
```

```
error[T-LetElse]: a failed `Result[UInt64, text.ParseError]` carries an error, and this `else` binds none
 --> letelse_bad2.lin:2:38
  |
2 |     let count = time.parse[UInt64]() else {
  |                                      ^^^^ name it with `else |error|`, or discard it with `else |_|`
```

And a block that neither leaves nor yields the right type is refused:

```linea
fn hour_width(time: Str) -> UInt64 {
    let (hours, _) = time.split_once(":") else {
        "none"
    }
    hours.length()
}

fn main() -> UInt8 {
    UInt8(hour_width("07:30"))
}
```

```
error[T-Mismatch]: expected a block that leaves or yields `(Str, Str)`, found `Str`
 --> letelse_bad3.lin:3:9
  |
2 |     let (hours, _) = time.split_once(":") else {
  |                                           ---- an `else` block leaves, or yields what a success carries
3 |         "none"
  |         ^^^^^^ expected a block that leaves or yields `(Str, Str)`, found `Str`
```

The pattern takes the success apart as deep as it needs, as any `let`
pattern does ([Patterns inside patterns](01-linea-in-an-hour.md#patterns-inside-patterns)),
but it must match every value of the success: `else` runs when the `Option` or
`Result` failed, never because some part of the pattern did not fit. A pattern
that could miss is refused, and the compiler names a value it misses:

```linea
// A server's name and the port it listens on, where it has one.
fn lookup(name: Str) -> Option[(Str, Option[UInt16])] {
    if name == "web" {
        return .Some(("web", .Some(8080)))
    }
    .None
}

fn port(name: Str) -> UInt16 {
    let (_, Some(number)) = lookup(name) else {
        return 0
    }
    number
}

fn main() -> UInt8 {
    UInt8(port("web"))
}
```

```
error[T-Refutable]: this pattern does not match every `(Str, Option[UInt16])`
  --> letelse_part.lin:10:13
   |
10 |     let (_, Some(number)) = lookup(name) else {
   |             ^^^^^^^^^^^^ `(_, None)` is not matched
   |
   = help: take it apart with `match`, which has an arm for every case
```

Rust's `let … else` must always leave; Linea's may also supply a value, as
Zig's `catch |e| value` does. And where Rust would need
`let Ok(x) = f() else { … }` plus a separate `match` to see the error, the
binder hands it to you directly.

### Handling a failure and keeping nothing

Some steps only check something: on success they answer `()`, which has
nothing to carry. Write `let _` to keep nothing, and `else |error|` to handle
the failure, so the result is never silently dropped:

```linea
import std.io

// A check that answers `()` on success, so there is nothing to bind.
fn check_alarm(time: Str) -> Result[(), Str] {
    let (hours_text, _) = time.split_once(":") else {
        return .Err("write the time as HH:MM")
    }
    let hours = hours_text.parse[UInt64]() else |_| {
        return .Err("the hours are not a number")
    }
    if hours > 23 {
        return .Err("the hours run from 0 to 23")
    }
    .Ok(())
}

fn main() -> Result[UInt8, io.IoError] {
    let alarms = ["07:30", "noon", "25:00"]
    for alarm in alarms {
        // `let _` keeps nothing from a success that carries no value, and
        // `else |error|` handles the failure.
        let _ = check_alarm(alarm) else |error| {
            io.println("{alarm}: {error}")?
            continue
        }
        io.println("{alarm} is a valid alarm")?
    }
    .Ok(0)
}
```

```
07:30 is a valid alarm
noon: write the time as HH:MM
25:00: the hours run from 0 to 23
```

`continue` leaves the `else` block, so the loop moves on to the next alarm.
Call `check_alarm(alarm)` on a line of its own instead, and the compiler
refuses to let the result vanish:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-Discard]: this expression produces a `Result[(), Str]` that is discarded
  --> check_discarded.lin:22:9
   |
22 |         check_alarm(alarm)
   |         ^^^^^^^^^^^^^^^^^^ match it, or handle the failure with `let _ = … else |_| { … }`
```

`main` answers with an `io.IoError`, and a `Str` failure does not convert to
one, so `?` is not offered: the help names the `let _ = … else` the loop above
already uses.

## Giving a derived error a message

`Display` ordinarily prints an enum variant's name and payload. A variant may
supply its own message with `@display`. Each placeholder names a payload
position, starting at zero, and accepts the same format spec as an ordinary
interpolation. A variant without an annotation keeps its structural display.

```linea
import std.io

@(copyable, derive(Display, Debug))
enum ReadError {
    @display("the file is missing")
    Missing,
    @display("invalid byte at offset {0}")
    Invalid(UInt64),
    Interrupted,
}

fn main() -> Result[UInt8, io.IoError] {
    io.println(ReadError.Missing)?
    io.println(ReadError.Invalid(42))?
    io.println(ReadError.Interrupted)?
    .Ok(0)
}
```

```text
the file is missing
invalid byte at offset 42
Interrupted
```

Each payload type still implements `Display`, and the compiler checks the
placeholder positions as part of derivation. `Debug` keeps its structural
meaning. A handwritten `Display` implementation remains available for messages
that require computation or conditional formatting.

## Converting at one call with `map_err`, and reporting from `main`

`From` converts every error of one type the same way. Sometimes two calls fail
with the same type and need different wrapping. Reading the hours and reading
the minutes both fail with a `text.ParseError`, but the user deserves to know
which part was wrong. `map_err` converts the error of one call, before its
`?`.

This version is also a real command: it reads the time from its arguments, and
its `main` reports a failure the way command-line programs usually do, with a
message on standard error, written with `io.eprintln`, and a nonzero exit
status:

<!-- guide: check the program needs command-line arguments and the output is three runs -->
```linea
import std.env
import std.io
import std.text

@(copyable, derive(Debug))
enum TimeError {
    NoColon,
    Hours(text.ParseError),
    Minutes(text.ParseError),
    OutOfRange,
}

// `Display` is what `{error}` writes. Each arm writes one message into `w`.
impl Display for TimeError {
    fn fmt[W: Writer](self: Self, inout w: W) -> Result[(), W.Error] {
        match read self {
            NoColon => &w.write_str("write the time as HH:MM"),
            Hours(_) => &w.write_str("the hours are not a number"),
            Minutes(_) => &w.write_str("the minutes are not a number"),
            OutOfRange => &w.write_str("there is no such time of day"),
        }
    }
}

fn minutes(time: Str) -> Result[UInt64, TimeError] {
    let (hours_text, mins_text) = time.split_once(":") else {
        return .Err(.NoColon)
    }
    // Both parts fail with a `text.ParseError`, so one `From` could not tell
    // them apart. `map_err` wraps each error in the variant for its own part.
    let hours = hours_text.parse[UInt64]().map_err(.Hours)?
    let mins = mins_text.parse[UInt64]().map_err(.Minutes)?
    if hours > 23 || mins > 59 {
        return .Err(.OutOfRange)
    }
    .Ok(hours * 60 + mins)
}

fn main() -> UInt8 {
    let time = env.args().at(1) else {
        io.eprintln("usage: alarm HH:MM")
        return 64
    }
    let count = minutes(time) else |error| {
        io.eprintln("alarm: {time}: {error}")
        return 1
    }
    if io.println("The alarm rings {count} minutes after midnight.").is_err() {
        return 1
    }
    0
}
```

```
$ linea run alarm.lin -- 07:30
The alarm rings 450 minutes after midnight.
$ linea run alarm.lin -- 07:3x
alarm: 07:3x: the minutes are not a number
$ linea run alarm.lin -- noon
alarm: noon: write the time as HH:MM
```

A few things to notice:

- `.map_err(.Hours)` passes the error to the variant `.Hours`, which carries
  exactly a `text.ParseError`. The enum comes from the function's error type,
  so `.Hours` needs no `TimeError` in front. A variant is a function, which is
  why `map_err` takes it: `map_err` is one of the operations that hand a value
  to a function, like the `map`, `and_then` and `unwrap_or_else` of [Calling
  things](02-calling-things.md#handing-a-function-to-option-and-result).
- `impl Display for TimeError` is what `{error}` in the message writes. A
  `Display` implementation writes into any writer `w`; `&w.write_str(…)` writes
  text and returns whether the writer accepted it. `W.Error` is the error type
  of whichever writer is passed: a writer to a socket fails differently from
  one into a `String`. [Text](08-text.md) says more about writers.
- `main` returns a plain `UInt8`. Each failure is handled where it happens:
  `let … else |error|` prints what went wrong and returns an exit status —
  here 64, the conventional status for a usage mistake, and 1 for a time that
  does not read.
- `env.args().at(1)` is the first argument after the program's name, or
  `.None` when there is none. When a tool accepts flags, named options, or
  subcommands, `std.cli` builds a command schema over `env.args()`, generates
  aligned `--help` text, and validates required arguments (see [Declaring
  command-line options and commands](patterns.md#declaring-command-line-options-and-commands)
  and the [notes example](../../examples/notes/)).

### Which `main` to write

Choose between the two shapes of `main` by who decides the exit status, and
handle each failure in the style that shape suits:

- A `main` that answers `Result[UInt8, io.IoError]` suits a short program
  whose only failures are printing ones. Write `?` there, as in any helper
  function: it passes the failure up, and the program prints the error and
  exits with a failure status.
- A `main` that answers `UInt8` suits a command that chooses its exit
  statuses, as `alarm` does. Handle each setup failure — a missing argument, a
  file that will not open, a port already taken — with `let … else |error|`,
  printing the error and returning a status. `alarm` handles a time it
  cannot read this way:

  <!-- guide: excerpt docs/learn/03-errors.md -->
  ```linea
  let count = minutes(time) else |error| {
      io.eprintln("alarm: {time}: {error}")
      return 1
  }
  ```

  The message and the status sit beside the step that failed, and the rest of
  `main` reads straight down.
- Write `match` only where both outcomes carry on, as the next section shows.

## When to keep `match`

`?` and `let … else` are for the common shape: success carries on, failure
leaves or falls back. Keep `match` when both outcomes carry on and do
different work, or when different errors need different handling:

```linea
import std.io
import std.text

@(copyable, derive(Debug, From[text.ParseError]))
enum TimeError {
    NoColon,
    Number(text.ParseError),
    OutOfRange,
}

fn minutes(time: Str) -> Result[UInt64, TimeError] {
    let (hours_text, mins_text) = time.split_once(":") else {
        return .Err(.NoColon)
    }
    let hours = hours_text.parse[UInt64]()?
    let mins = mins_text.parse[UInt64]()?
    if hours > 23 || mins > 59 {
        return .Err(.OutOfRange)
    }
    .Ok(hours * 60 + mins)
}

fn main() -> Result[UInt8, io.IoError] {
    let times = ["07:30", "noon", "25:00", "07:3x"]
    var alarms: UInt64 = 0
    for time in times {
        match minutes(time) {
            Ok(count) => {
                alarms += 1
                io.println("Alarm {alarms} rings at minute {count}.")?
            },
            Err(NoColon) => io.println("{time}: write the time as HH:MM.")?,
            Err(Number(_)) => io.println("{time}: the hours and minutes must be numbers.")?,
            Err(OutOfRange) => io.println("{time}: there is no such time of day.")?,
        }
    }
    io.println("Alarms set: {alarms}.")?
    .Ok(0)
}
```

```
Alarm 1 rings at minute 450.
noon: write the time as HH:MM.
25:00: there is no such time of day.
07:3x: the hours and minutes must be numbers.
Alarms set: 1.
```

Each failure gets its own arm: `Err(NoColon)` is a pattern inside a pattern,
matching an `Err` that carries `NoColon`. The arms must still cover every
`TimeError` variant, so adding a variant later makes this program stop
compiling until the new case has a message. Leave out the `OutOfRange` arm and
the compiler names the value no arm takes:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-Cover]: this `match` does not cover `Err(OutOfRange)`
  --> alarms.lin:26:9
   |
26 |         match minutes(time) {
   |         ^^^^^^^^^^^^^^^^^^^^^ add the missing arms, or a `_`
```

## Conversions that can fail

`From` is for conversions that always work. When a value may not fit, implement
`TryFrom` instead. It answers an `Option`: the converted value, or `.None`,
where Rust's `TryFrom` answers a `Result` with an error type of its own. As
`From` gives you `Into`, `TryFrom` gives you `TryInto`:

```linea
import std.io

// An `Hour` is a number from 0 to 23.
@(copyable, derive(Debug))
struct Hour {
    value: UInt8,
}

// `TryFrom` converts when the value fits, and answers `.None` when it does not.
impl TryFrom[UInt64] for Hour {
    fn try_from(x: UInt64) -> Option[Hour] {
        if x > 23 { .None } else { .Some(.{ value = UInt8(x) }) }
    }
}

fn main() -> Result[UInt8, io.IoError] {
    let readings: [UInt64; _] = [7, 42]
    for reading in readings {
        // `try_into` comes free with `TryFrom`; the annotation picks `Hour`.
        let hour: Option[Hour] = reading.try_into()
        io.println("{reading}: {hour:?}")?
    }
    // Numbers convert the same way: 300 does not fit in a `UInt8`.
    let small: Option[UInt8] = UInt64(300).try_into()
    io.println("300 as a UInt8: {small:?}")?
    .Ok(0)
}
```

```
7: Some(Hour { value: 7 })
42: None
300 as a UInt8: None
```

Compare the conversion written as a function call, `UInt8(300)`: it stops the
program, because it promises the value fits. `try_into` is the one that asks.
When the caller needs to know *why* a value was refused, return a `Result`
with an error of your own instead, as `minutes` does.

## Newtypes: a check the type carries

`TryFrom` checks a value each time it converts one. A newtype can carry the
check in its type instead, so a value that exists has already passed it.

### A new type, not a nickname

A distance and a duration are both numbers. Mixing them up is still a bug.
`type Meters = UInt64` creates a **new type** with a `UInt64` inside — not
another name for `UInt64`:

```linea
import std.io

@copyable
type Meters = UInt64

@copyable
type Seconds = UInt64

fn pace(distance: Meters, time: Seconds) -> UInt64 {
    let read Meters(m) = distance
    let read Seconds(s) = time
    s * 1000 / m
}

fn main() -> Result[UInt8, io.IoError] {
    let run = Meters(5000)
    let took = Seconds(1500)
    io.println("{pace(run, took)} seconds per kilometre")?
    .Ok(0)
}
```

```
300 seconds per kilometre
```

You build one explicitly, `Meters(5000)`, and take the number back out with a
pattern. `pace` only looks at `distance` — it has no `sink` — so the pattern
is written `let read Meters(m) = distance`. `read` looks inside without taking
the value apart. Leave `read` out and the pattern tries to take a value the
function was only lent:

<!-- guide: edit 10 let read Meters(m) = distance -->
```linea
    let Meters(m) = distance
```

```
error[O-Move]: `distance` is lent, and this takes it
  --> pace_lent.lin:10:21
   |
10 |     let Meters(m) = distance
   |                     ^^^^^^^^ `copy` it, or declare the parameter `sink` to take it
```

`read` is the fix here: the function wants the number, not the `Meters`.

Pass the arguments the wrong way round and the compiler catches that too:

<!-- guide: edit 18 io.println("{pace(run, took)} seconds per kilometre")? -->
```linea
    io.println("{pace(took, run)} seconds per kilometre")?
```

<!-- guide: first 1 diagnostic -->
```
error[T-Mismatch]: expected `Meters`, found `Seconds`
  --> pace_mixed.lin:18:23
   |
9  | fn pace(distance: Meters, time: Seconds) -> UInt64 {
   |         -------- expected because of this parameter
18 |     io.println("{pace(took, run)} seconds per kilometre")?
   |                       ^^^^ expected `Meters`, found `Seconds`
```

A second, matching error follows for `run`.

`[T-Mismatch]` is the general "wrong type here" error. A plain `UInt64` is
refused the same way. Go's `type Meters uint64` and Rust's
`struct Meters(u64)` work like this too.

A nickname is what `alias` makes ([Calling
things](02-calling-things.md#a-name-for-a-long-type-alias)): another name for
the same type. It documents what a number means and nothing more, so the same
mix-up compiles and prints a wrong answer:

```linea
import std.io

// An alias is only a second name: `Meters` and `Seconds` are both `UInt64`.
alias Meters = UInt64
alias Seconds = UInt64

fn pace(distance: Meters, time: Seconds) -> UInt64 {
    time * 1000 / distance
}

fn main() -> Result[UInt8, io.IoError] {
    let run: Meters = 5000
    let took: Seconds = 1500
    // The arguments are the wrong way round, and nothing stops them.
    io.println("{pace(took, run)} seconds per kilometre")?
    .Ok(0)
}
```

```
3333 seconds per kilometre
```

Use `alias` to shorten a long type, and `type` when two values must not mix.

`@copyable` lets a newtype be copied like the plain data it is; [Copying,
settling and sealing](04-copying-settling-and-sealing.md) explains when a type
should say so.

### Limiting the values

A percentage is a number from 0 to 100. Say so, and the type rejects anything
else:

```linea
import std.io

@copyable
type Percent = UInt8 where it in 0..=100

fn discounted(price_cents: UInt64, discount: Percent) -> UInt64 {
    let read Percent(rate) = discount
    price_cents - (price_cents / 100) * UInt64(rate) - (price_cents % 100) * UInt64(rate) / 100
}

fn main() -> Result[UInt8, io.IoError] {
    let price = 5000
    io.println("Members pay {discounted(price, Percent(15))} cents.")?

    // Offers typed in by a user arrive at run time, so they are checked then.
    let offers: [UInt8; _] = [30, 130]
    for offered in offers {
        match Percent?(offered) {
            Some(discount) => io.println("{offered}% off: {discounted(price, discount)} cents.")?,
            None => io.println("{offered}% is not a percentage.")?,
        }
    }
    .Ok(0)
}
```

```
Members pay 4250 cents.
30% off: 3500 cents.
130% is not a percentage.
```

`it` stands for the value being checked. When you write a number directly,
the check happens before the program ever runs:

<!-- guide: edit 13 io.println("Members pay {discounted(price,… -->
```linea
    io.println("Members pay {discounted(price, Percent(150))} cents.")?
```

```
error[T-Refine]: 150 is not in 0..=100 for Percent
  --> percent_150.lin:13:48
   |
13 |     io.println("Members pay {discounted(price, Percent(150))} cents.")?
   |                                                ^^^^^^^^^^^^ this value is outside the type's range
```

When the number arrives while the program runs — from a user, a file, a
request — the compiler cannot know it is in range. Write `Percent(offered)`
inside the loop instead of `Percent?(offered)`, and it says so:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-Refine]: `offered` is not known to be in 0..=100
  --> discounts_unchecked.lin:18:15
   |
18 |         match Percent(offered) {
   |               ^^^^^^^^^^^^^^^^ make it fallible: `Percent?(offered)`
```

`Percent?(offered)` is the answer: it returns `Some(percent)` when the number
fits and `None` when it does not, and `match` makes you handle both.
`[T-Refine]` is the error for a value that may not fit its type's range.

Once you hold a `Percent`, every function that takes one knows it is between 0
and 100. You checked once, at the edge of your program, and the type carries
the proof everywhere else. Rust would need a constructor function to enforce
the same range.

### A checked value as a default argument

Because `Percent(10)` is checked before the program runs, a copyable ranged
type can be a parameter default:

```linea
import std.io

@copyable
type Percent = UInt8 where it in 0..=100

fn price_after(price_cents: UInt64, discount: Percent = Percent(10)) -> UInt64 {
    let read Percent(rate) = discount
    price_cents - (price_cents / 100) * UInt64(rate) - (price_cents % 100) * UInt64(rate) / 100
}

fn main() -> Result[UInt8, io.IoError] {
    io.println("Usual price: {price_after(5000)} cents.")?
    io.println("Sale price: {price_after(5000, discount: Percent(25))} cents.")?
    io.println("Full discount on the largest price: {price_after(UInt64.max, discount: Percent(100))} cents.")?
    .Ok(0)
}
```

```
Usual price: 4500 cents.
Sale price: 3750 cents.
Full discount on the largest price: 0 cents.
```

A default built from a type's parts — `Percent(10)`, or a struct literal such
as `.{ grams = 3 }` — needs that type to be copyable. The default is written
once, but every call that leaves the argument out gets its own value built
from those parts, so the parts have to be something that can be handed out
again and again. Drop `@copyable` from `Percent` and the default is refused,
with the fix in the help line:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-Default]: a default is built again at every call that omits it, so `Percent` must be copyable
 --> sale_price_affine.lin:5:57
  |
5 | fn price_after(price_cents: UInt64, discount: Percent = Percent(10)) -> UInt64 {
  |                                                         ^^^^^^^^^^^ built from the parts of `Percent`, which is not copyable
  |
  = help: mark `Percent` `@copyable`
```

An enum variant that carries nothing is different: it has no parts to build,
so it can be a default even when the enum is not copyable:

```linea
import std.io

enum Size {
    Small,
    Large,
}

fn postage_cents(size: Size = .Small) -> UInt64 {
    match read size {
        Small => 85,
        Large => 190,
    }
}

fn main() -> Result[UInt8, io.IoError] {
    io.println("A letter costs {postage_cents()} cents; a parcel costs {postage_cents(.Large)}.")?
    .Ok(0)
}
```

```
A letter costs 85 cents; a parcel costs 190.
```

## Failures that hand a value back

Some operations take a value and can still fail. Inserting into a map takes
the key and the value; pushing onto a `Vec` takes the item. When memory runs
out, what they took is not lost: the failure hands it back, beside the reason.
Here a small hotel keeps its bookings in a map from a room number to the
nights booked:

```linea
import std.collections
import std.io
import std.mem

// Book a room for some nights. A refused `insert` hands the room and the
// nights back inside a `collections.InsertFailure`; `settled()` drops them and
// keeps the reason, a `mem.Oom`, which `?` returns.
fn book(
    inout bookings: collections.Map[UInt64, UInt64],
    room: UInt64,
    nights: UInt64,
) -> Result[(), mem.Oom] {
    // Booking a room again replaces its entry and hands back the earlier one,
    // which `book` drops.
    let _ = &bookings.insert(room, nights).settled()?
    .Ok(())
}

fn main() -> Result[UInt8, io.IoError] {
    var bookings: collections.Map[UInt64, UInt64] = collections.Map.new()
    defer bookings.release()
    if book(&bookings, 101, 2).is_err() || book(&bookings, 102, 5).is_err() || book(&bookings, 101, 3).is_err() {
        return .Ok(1)
    }
    io.println("{bookings.length()} rooms booked; room 101 for {*bookings.get(101).unwrap()} nights.")?
    .Ok(0)
}
```

```
2 rooms booked; room 101 for 3 nights.
```

`insert` answers `.Ok` with the entry the key held before, if it held one:
booking room 101 a second time hands back its first booking, which `book`
drops. When memory runs out, `insert` answers a `collections.InsertFailure`
holding the room and the nights it could not keep, and the reason, a
`mem.Oom`. `book` promises only a `mem.Oom`, so it cannot return the failure
whole. `settled()` drops the room and the nights and keeps the reason.
`Vec.push` and `collect` work the same way.

`?` never gives up a value for you. Without `settled()`, the failure holds an
owned value and `mem.Oom` has no conversion from it, so the program is refused:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-TryAnswer]: this `?` may fail with `collections.InsertFailure[UInt64, UInt64]`, and no `From[collections.InsertFailure[UInt64, UInt64]] for mem.Oom` implementation converts it to the function's error type
  --> bookings_unsettled.lin:15:13
   |
15 |     let _ = &bookings.insert(room, nights)?
   |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `?` converts what an error says through `From`, and this failure also holds a value it would give up
   |
   = help: call `.settled()` before `?`: it releases what `collections.InsertFailure[UInt64, UInt64]` hands back and keeps its reason, `mem.Oom`
```

`?` converts what an error says, its reason. What a failure holds is not for
`?` to throw away: a value can own memory, or a file, and its `release` may
write to disk or close a connection. Writing `settled()` is how the source says
that this value is being dropped here, and the line shows it. When the caller
might want the value back, for example to retry an insertion after freeing some
room, `match` the failure and take it apart instead.

### Settling by hand

`settled()` also works when the function answers an error of its own. The hotel
now also refuses rooms below 100, so it answers its own error, which wraps a
`mem.Oom` for the memory case:

```linea
import std.collections
import std.io
import std.mem

// A booking fails when memory runs out or when the room does not exist.
@derive(Debug, From[mem.Oom])
enum BookingError {
    Memory(mem.Oom),
    NoSuchRoom,
}

// Rooms are numbered from 100. `settled()` drops the room and the nights of a
// refused `insert` and keeps the `mem.Oom`, which the derived `From` wraps in
// `BookingError.Memory`.
fn book(
    inout bookings: collections.Map[UInt64, UInt64],
    room: UInt64,
    nights: UInt64,
) -> Result[(), BookingError] {
    if room < 100 {
        return .Err(.NoSuchRoom)
    }
    let _ = &bookings.insert(room, nights).settled()?
    .Ok(())
}

fn main() -> Result[UInt8, io.IoError] {
    var bookings: collections.Map[UInt64, UInt64] = collections.Map.new()
    defer bookings.release()
    match book(&bookings, 7, 2) {
        Ok(_) => io.println("room 7 booked")?,
        Err(error) => io.println("could not book room 7: {error:?}")?,
    }
    match book(&bookings, 101, 2) {
        Ok(_) => io.println("room 101 booked for 2 nights")?,
        Err(error) => io.println("could not book room 101: {error:?}")?,
    }
    .Ok(0)
}
```

```
could not book room 7: NoSuchRoom
room 101 booked for 2 nights
```

Without `settled()`, `?` has no conversion from the whole failure to
`BookingError`:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-TryAnswer]: this `?` may fail with `collections.InsertFailure[UInt64, UInt64]`, and no `From[collections.InsertFailure[UInt64, UInt64]] for BookingError` implementation converts it to the function's error type
  --> bookings_unsettled.lin:23:13
   |
23 |     let _ = &bookings.insert(room, nights)?
   |             ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ `?` converts what an error says through `From`, and this failure also holds a value it would give up
   |
   = help: call `.settled()` before `?`: it releases what `collections.InsertFailure[UInt64, UInt64]` hands back and keeps its reason, `mem.Oom`
```

The same line is refused for the same reason, and the help names the fix.
Writing `settled()` says that you have decided to drop what the failure holds.
Every failure that holds an owned value implements two traits, and they answer
different questions:

- **`Release`** consumes the whole failure and returns nothing. Use it when you
  are done with the failure, reason included: `Err(failure) =>
  failure.release()` in a `match` arm.
- **`Settle`** consumes the owned part and returns the reason. `result.settled()`
  does that inside a `Result`, turning a `Result[T, collections.InsertFailure[K, V]]`
  into a `Result[T, mem.Oom]`, so the code can go on with the reason: pass it
  up with `?`, print it, or convert it with `map_err`.

Settling can also do more than free memory. A buffered reader takes a
connection when it opens, and a failed open hands the connection back.
Settling that failure closes the connection, which is I/O the program should
see in its own text, which is why `?` never does it for you. The
[visitor counter](../../examples/visitor_counter.lin) writes `settled()`
there and says what it closes.

### A buffer handed back

A room number and a count of nights need no releasing, so settling them
gives up nothing. A buffer from the heap does. Here each sensor's readings arrive in a
`Vec` of their own, and the program keeps the buffers in another `Vec`:

```linea
import std.io
import std.mem

// Keep a buffer of readings in `buffers`. A refused `push` hands the buffer
// back inside a `mem.PushFailure`; `settled()` releases it and keeps the
// reason, a `mem.Oom`.
fn keep(
    inout buffers: Vec[Vec[Int64]],
    sink buffer: Vec[Int64],
) -> Result[(), mem.Oom] {
    &buffers.push(buffer).settled()
}

fn main() -> Result[UInt8, io.IoError] {
    var buffers: Vec[Vec[Int64]] = Vec.new()
    // Releasing the outer vector releases every buffer still in it.
    defer buffers.release()
    // Each sensor sent this many readings of 21 degrees.
    let sent: [UInt64; _] = [2, 3, 1]
    for count in sent {
        // `Vec.filled` makes a buffer holding `count` copies of one reading.
        let buffer = Vec.filled(count, value: 21) else |_| {
            return .Ok(1)
        }
        if keep(&buffers, buffer).is_err() {
            return .Ok(1)
        }
    }
    let readings = buffers.as_slice().map(|sink buffer| buffer.length()).sum()
    io.println("{buffers.length()} buffers, {readings} readings")?
    .Ok(0)
}
```

```
3 buffers, 6 readings
```

When the outer vector cannot grow, `push` hands the buffer back inside a
`mem.PushFailure`, and the buffer still owns memory from the heap. `keep`
returns the result of `push` as it is, with no `?` to convert it, so
`settled()` releases the buffer and keeps the `mem.Oom`. No path leaves a
buffer unreleased.

### Reading a file as text

Reading a file and turning its bytes into text are two operations that can each
fail, and each failure hands back the bytes. `fs.read_text` does both and owns
the bytes in between. It answers the text, or a `fs.ReadTextError` that says
whether reading or decoding failed and holds nothing that needs releasing:

```linea
import std.fs
import std.io

fn main() -> Result[UInt8, io.IoError] {
    // `/dev/null` is an empty file, which is valid UTF-8 of no bytes.
    let empty = fs.Path.from_str("/dev/null").unwrap()
    defer let text = fs.read_text(empty, max_bytes: 1024) else |error| {
        io.println("could not read the empty file: {error}")?
        return .Ok(1)
    }
    io.println("read {text.length()} bytes")?
    // `read_text` answers a `fs.ReadTextError` that owns no bytes, so the
    // failure needs no settling.
    let missing = fs.Path.from_str("/no/such/file.txt").unwrap()
    defer let other = fs.read_text(missing, max_bytes: 1024) else |error| {
        io.println("could not read the missing file: {error}")?
        return .Ok(0)
    }
    .Ok(2)
}
```

```
read 0 bytes
could not read the missing file: file read failed: file operation failed after 0 bytes: Open failed (NotFound) after 0 bytes; errno 2
```

`read_text` uses the system allocator; `fs.read_text_in(allocator, path,
max_bytes)` takes one, as `new_in` does.

`fs.read_file` and `String.from_bytes` remain for a program that wants the
bytes, or that wants them back when decoding fails. `io.read_text` and
`io.read_text_in` do the same for any reader, such as standard input.

### A path from the command line

A file named on the command line arrives as an argument.
`fs.Path.from_arg(args, i)` makes a path from argument `i`, or answers `.None`
when there is no argument `i`, so one `let ... else` handles a missing name:

```linea
import std.env
import std.fs
import std.io

fn main() -> Result[UInt8, io.IoError] {
    // `from_arg` answers `.None` when the program was given no argument 1.
    let path = fs.Path.from_arg(env.args(), 1) else {
        io.println("usage: show FILE")?
        return .Ok(2)
    }
    defer let text = fs.read_text(path, max_bytes: 4096) else |error| {
        io.println("{error}")?
        return .Ok(1)
    }
    io.print(text.view())?
    .Ok(0)
}
```

Run without an argument, it prints its usage:

```
usage: show FILE
```

`from_arg` keeps the argument's exact bytes, so a file name that is not valid
UTF-8 still opens the file; `args.at(i)` would answer `.None` for it, as if
the argument were missing. An argument ends at its first NUL byte, the one
byte a path cannot hold, so every argument is a path.

When a path must outlive the storage from which it was read, `path.to_owned()`
copies its validated bytes into an `fs.OwnedPath`. Use `path.to_owned_in(allocator)`
to select another allocator. Neither operation depends on UTF-8. Release the
owner when finished, and use its borrowed `view()` with the same filesystem
operations that accept an `fs.Path`. A view cannot outlive its owner.

For a command with a structured argument schema, the `std.cli.path` module
supplies required and optional path options and positionals. Its descriptors
own the validated native bytes. The command generates help and reports
invalid arguments before the application opens a file.

<!-- guide: check requires a file argument -->
```linea
import std.cli
import std.cli.path
import std.fs
import std.io

@derive(Release, cli.Arguments)
struct Options {
    file: path.RequiredPositional,
}

fn main() -> UInt8 {
    defer let options = cli.read_arguments[Options]("show", "Print a text file.") else |status| {
        return status
    }
    defer let text = fs.read_text(options.file.value.view(), max_bytes: 4096) else |error| {
        io.eprintln("{error}")
        return 1
    }
    let _ = io.print(text.view()) else |_| {
        return 1
    }
    0
}
```

The path's bytes are preserved, whether or not the name is UTF-8. Supply a
file name that begins with a dash after `--`. See the
[arguments guide](patterns.md#derived-argument-records) for other typed
fields and their generated help.

### Loading JSON from a file

`json.read_file(path)` reads a file, parses it into a `json.Value` document and
releases the bytes in one call. `json.decode_file(path)` does the same and
decodes the document into a type that derives `json.Decode`. Both cap the
read at the most the parser accepts, and their errors say whether reading the
file or the document failed; bytes that are not UTF-8 are a failed document:

```linea
import std.fs
import std.io
import std.json
import std.mem

// `json.Decode[A]` lets `decode_file` build a `Station` from a document.
@derive(Release, json.Decode[A])
struct Station[A: Allocator = mem.SystemAllocator] {
    name: String[A],
    port: UInt16,
}

fn main() -> Result[UInt8, io.IoError] {
    let path = fs.Path.from_str("station.json").unwrap()
    // `.CreateNew` refuses to replace a `station.json` that is already there.
    let _ = fs.write_file(path, r#"{"name":"harbour","port":8080}"#.as_bytes(), policy: .CreateNew) else |error| {
        io.println("could not write the file: {error}")?
        return .Ok(1)
    }
    // `decode_file` reads the file, decodes a `Station` from it and releases
    // the text. The annotation names the type to build.
    let loaded: Result[Station, json.DecodeFileError] = json.decode_file(path)
    defer let station = loaded else |error| {
        defer error.release()
        io.println("{error}")?
        return .Ok(1)
    }
    io.println("{station.name.view()} listens on port {station.port}")?
    // `remove_file` deletes the file the program wrote.
    let _ = fs.remove_file(path) else |error| {
        io.println("could not remove the file: {error}")?
        return .Ok(1)
    }
    // `read_file` parses a file into a `json.Value` document. Its error says
    // whether reading the file or parsing it failed.
    let missing = fs.Path.from_str("missing.json").unwrap()
    match json.read_file(missing) {
        Ok(document) => document.release(),
        Err(error) => io.println("{error}")?,
    }
    .Ok(0)
}
```

```
harbour listens on port 8080
file read failed: file operation failed after 0 bytes: Open failed (NotFound) after 0 bytes; errno 2
```

A `json.DecodeFileError` can hold the path of the field that failed to
decode, which the decoder allocated, so the `else` releases it with
`defer error.release()`. A `json.ParseFileError` owns nothing. Each has an
`_in` form, `json.read_file_in(allocator, path)` and
`json.decode_file_in(allocator, path)`, for a document built in another
allocator. `fs.remove_file(path)` removes the file the program wrote, and
reports a file that is not there as `NotFound`.

### JSON record presence and defaults

A derived decoder checks the names and types of fields. `json.Presence`
records whether a member exists, including an explicit JSON `null`.
`json.Defaulted[T]` uses `T.default()` for an absent member and decodes a
present member through `T`. A record may explicitly implement
`json.ObjectPolicy` to accept extra fields from an external API:

```linea
import std.io
import std.json
import std.mem

@derive(Release, json.Decode[A])
struct Event[A: Allocator = mem.SystemAllocator] {
    label: String[A],
    attempts: json.Defaulted[UInt8],
    attachment: json.Presence,
}

impl[A: Allocator] json.ObjectPolicy for Event[A] {
    fn unknown_fields() -> json.UnknownFields {
        .Ignore
    }
}

fn main() -> Result[UInt8, io.IoError] {
    let input = r#"{"label":"ready","attachment":null,"extra":true}"#
    defer let event: Event = json.decode(input).unwrap()
    io.println("{event.label.view()}: {event.attempts.value} attempts")?
    io.println("attachment present: {event.attachment.is_present()}")?
    .Ok(0)
}
```

```
ready: 0 attempts
attachment present: true
```

Every decoded member still follows its own type's policy. `json.Defaulted`
passes a supplied `null` through to its inner decoder, which may reject it.
Records whose policy is `.Reject` refuse additional members. A nominal or
refined newtype can derive its JSON codecs when its base provides those codecs.
The newtype uses the base representation and decoding errors. A decoded value
outside a refinement returns `OutOfRange`.

```linea
import std.io
import std.json

@(copyable, derive(Release, json.Encode))
@derive[A: Allocator](json.Decode[A])
type Percent = UInt8 where it in 0..=100

fn main() -> Result[UInt8, io.IoError] {
    let value: Percent = json.decode("73").unwrap()
    defer var output = String.new()
    json.encode(&output, value).unwrap()
    io.println(output.view())?
    defer let refused: Result[Percent, json.DecodeError] = json.decode("101")
    io.println("Out of range input refused: {refused.is_err()}")?
    .Ok(0)
}
```

```
73
Out of range input refused: true
```

## What you have seen

| You want | Write |
| --- | --- |
| a value that may be missing | `Option[T]`: `.Some(value)` or `.None` |
| a failure that says why | `Result[T, E]`: `.Ok(value)` or `.Err(error)` |
| to pass a failure up | `value?` |
| `?` to wrap another module's error in yours | `Variant(@from TheirError)`, `@derive(From[TheirError])` on your enum, or `impl From[TheirError] for YourError` |
| to wrap the error of one call | `call().map_err(.Variant)?` |
| to convert with a known destination | `let x: Target = value.into()` |
| a conversion that may not fit | `impl TryFrom[Source] for Target`, then `value.try_into()` |
| a number with a unit | `type Meters = UInt64`, then `Meters(5)` |
| another name for the same type | `alias Pricing = fn(cents: UInt64) -> UInt64` |
| a number with limits | `type Percent = UInt8 where it in 0..=100` |
| to check input against those limits | `Percent?(value)`, which answers an `Option` |
| a checked value as a parameter default | a `@copyable` type: `discount: Percent = Percent(10)` |
| to bind a value, or leave on failure | `let x = value else { return … }` |
| to bind a value, or fall back | `else { fallback }` for an `Option`, `else \|_\| { fallback }` for a `Result` |
| to see the error in the `else` | `else \|error\| { … }` |
| a `main` whose only failures are printing ones | `-> Result[UInt8, io.IoError]`, with `?` |
| a `main` that chooses its exit statuses | `-> UInt8`, with `let x = f() else \|error\| { … }` printing with `io.eprintln` and returning a status |
| to drop what a failure hands back and keep its reason | `result.settled()`, then `?` or `match` |
| a file's text | `fs.read_text(path, max_bytes)`, or `fs.read_text_in(allocator, path, max_bytes)` |
| a path from a command-line argument | `fs.Path.from_arg(env.args(), 1)`: `.None` when it is missing |
| to remove a file | `fs.remove_file(path)` |
| a JSON document or a typed value from a file | `json.read_file(path)`, or `let value: T = json.decode_file(path)?` |
| both outcomes to carry on | `match` |
| a value you know is there | `.unwrap()`, which stops the program if it is not |

The [server settings example](../../examples/server_settings.lin) loads a
configuration file with `let … else` at every step.

Next: [Copying, settling and sealing](04-copying-settling-and-sealing.md) —
what your types promise about copies, cleanup and privacy.
