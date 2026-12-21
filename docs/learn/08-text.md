# Text

Linea has two kinds of text, and knowing which one you hold answers most
questions about it:

| Type | What it is | Where it comes from |
| --- | --- | --- |
| `Str` | a view of UTF-8 text that something else owns | string literals, slices of other text, `String.view()` |
| `String[A]` | UTF-8 text that owns its bytes, allocated from `A` | text you build or read at run time |

This is Rust's `&str` and `String`. A `Str` is cheap to pass around and copy;
a `String` owns memory, so it is released like any other owner
([Memory](07-memory.md)). Both always hold valid UTF-8, and both are in the
prelude.

This chapter covers both kinds, then the ways to write text in source:
interpolation, format specs, raw literals, multi-line literals and text kept in
a file the program embeds.

## Views and owned text

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let greeting = "Olá, mundo"
    // `scalars()` walks the text one Unicode scalar at a time, and `count()`
    // walks it to the end and says how many scalars it found.
    let letters = greeting.scalars().count()
    io.println("{greeting.length()} bytes, {letters} scalars")?
    let comma = greeting.find(",").unwrap()
    let first = greeting.slice(0, comma).unwrap()
    io.println("first word: {first}")?

    defer var owned = String.new()
    if &owned.append(first).is_err() || &owned.append("!").is_err() {
        return .Ok(1)
    }
    io.println(owned.view())?
    .Ok(0)
}
```

```
11 bytes, 10 scalars
first word: Olá
Olá!
```

`length()` counts bytes, not characters: `á` takes two. `find` and `slice`
work in byte positions too, and `slice` answers `.None` if a position falls
inside a character, so a `Str` can never hold half of one. `first` is a view
into the literal; `owned` is a `String` that copies bytes into memory from
`mem.system()`, and `owned.view()` lends them back out as a `Str`.

`scalars()` walks the text one Unicode scalar — one code point — at a time,
and `count()`, which every sequence offers, walks it to the end and answers how
many there were, so `greeting.scalars().count()` counts them. A scalar is not always what a reader sees as one
character: an emoji with a skin tone, or a letter followed by a combining
accent, is several scalars. Walking text by user-perceived characters, called
grapheme clusters, is not available.

## Interpolation

Braces in a string literal insert a value:

```linea
import std.io

@(copyable, derive(Debug))
enum Weather {
    Sunny,
    Rain(UInt64),
}

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon"
    let high = 27
    let today = Weather.Rain(4)
    io.println("{city}: high of {high}, then {high - 5} tonight")?
    io.println("forecast: {today:?}, city as Debug: {city:?}")?
    io.println("braces are doubled: {{city}}")?
    io.println("tab\tquote\" backslash\\ and \u{2600}")?
    .Ok(0)
}
```

```
Lisbon: high of 27, then 22 tonight
forecast: Rain(4), city as Debug: "Lisbon"
braces are doubled: {city}
tab	quote" backslash\ and ☀
```

Any expression can go inside the braces, `{high - 5}` included. Without a
spec a value is written through its `Display` implementation, which numbers,
`Bool` and text have. `{today:?}` writes it through `Debug` instead, which a
type gets from `@derive(Debug)`, and which shows text in quotes. `{{` and `}}`
write a brace. The escapes are `\n`, `\t`, `\r`, `\0`, `\\`, `\"` and
`\u{…}` for any Unicode scalar by number.

### An interpolation is a value, not a `Str`

`"weather in {city}"` does not build a string in memory. It makes a small value
holding the text around the braces and the values inside them, and that value
knows how to write itself out. `io.println` accepts it directly. A function
that wants a `Str` does not:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon"
    var line = String.new()
    defer line.release()
    if &line.append("weather in {city}").is_err() {
        return .Ok(1)
    }
    io.println(line.view())?
    .Ok(0)
}
```

```
error[T-Mismatch]: expected `Str`, found `{interpolation Str}`
   --> notstr.lin:7:21
    |
7   |     if &line.append("weather in {city}").is_err() {
    |                     ^^^^^^^^^^^^^^^^^^^ expected `Str`, found `{interpolation Str}`
   ::: std/text/string.lin
532 |     pub fn append(inout self: Self, text: Str) -> Result[(), Oom] where carries() {
    |                                     ---- expected because of this parameter
```

Building text would need memory, and in Linea nothing allocates unless you
say where from. So you write the interpolation into something that holds text.
A `String` is a writer, and `Display.fmt(value, &writer)` writes any
displayable value into one:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon"
    defer var line = String.new()
    // An interpolation writes itself into any writer, and a String is one.
    if Display.fmt("weather in {city}", &line).is_err() {
        return .Ok(1)
    }
    io.println(line.view())?
    .Ok(0)
}
```

```
weather in Lisbon
```

When you just want an owned `String` of the result, `fmt.render_owned` does
both steps:

```linea
import std.fmt
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon"
    let high = 27
    defer let summary = fmt.render_owned("{city} reaches {high} degrees") else |_| {
        return .Ok(1)
    }
    io.println("{summary.length()} bytes: {summary.view()}")?
    .Ok(0)
}
```

```
25 bytes: Lisbon reaches 27 degrees
```

Because an interpolation implements `Display`, a function of your own can
take one. Ask for `D: Display`, and the caller may pass a number, text, or
a whole interpolation:

```linea
import std.io

// `D: Display` accepts anything `{…}` can write: a number, text, or a whole
// interpolation.
fn announce[D: Display](message: D) -> Result[(), io.IoError] {
    io.println("*** {message} ***")
}

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon"
    announce(27)?
    announce(city)?
    announce("sunny in {city}")?
    .Ok(0)
}
```

```
*** 27 ***
*** Lisbon ***
*** sunny in Lisbon ***
```

`io.println` is written the same way, which is why it accepts both `"text"`
and `"{value}"`.

### An interpolation looks at what it writes

An interpolation looks at a variable where it is, as a view does
([Borrowing](06-borrowing.md)); it does not take or copy it. So any value that
implements `Display` or `Debug` can be written, including one that must be
settled:

```linea
import std.io

// `Forecast` owns its city's name, so it must be released and cannot be copied.
@derive(Debug, Release)
struct Forecast {
    city: String,
    high: Int64,
}

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon".to_owned() else |_| {
        return .Ok(1)
    }
    defer let forecast = Forecast { city, high = 27 }
    // The interpolation looks at `forecast` where it is; nothing is copied.
    io.println("today: {forecast:?}")?
    io.println("{forecast.city.view()} reaches {forecast.high} degrees")?
    .Ok(0)
}
```

```
today: Forecast { city: "Lisbon", high: 27 }
Lisbon reaches 27 degrees
```

`forecast` owns memory and cannot be copied, and the interpolation still
writes it: it only looks. Like any view, the interpolation must be used before
`forecast` is released or changed; here that is guaranteed, because it is
written straight to `io.println`.

A value computed inside the braces, such as `{warmer(high)}`, has no variable
to look at, so the interpolation keeps the computed value itself. That is fine
for a number or a `Str`. It is not for a value that must be settled, because an
interpolation cannot release anything. Write a function's owned `String`
straight into an interpolation:

```linea
import std.fmt
import std.io

// `title` builds owned text, which its caller must release.
fn title(city: Str) -> String {
    fmt.render_owned("Weather in {city}").unwrap()
}

fn main() -> Result[UInt8, io.IoError] {
    io.println("== {title("Lisbon")} ==")?
    .Ok(0)
}
```

```
error[O-Leak]: this linear `String[mem.SystemAllocator]` is never settled
  --> interp_owned_bad.lin:10:21
   |
10 |     io.println("== {title("Lisbon")} ==")?
   |                     ^^^^^^^^^^^^^^^ nothing can take what this yields
   |
   = help: bind it with `let`, or give it to something that takes it
```

The help says what to do: bind the value with `let`, release it when you are
done, and let the interpolation look at the variable:

```linea
import std.fmt
import std.io
import std.mem

// `title` builds owned text, which its caller must release.
fn title(city: Str) -> Result[String, mem.Oom] {
    fmt.render_owned("Weather in {city}")
}

fn main() -> Result[UInt8, io.IoError] {
    defer let heading = title("Lisbon") else |_| {
        return .Ok(1)
    }
    io.println("== {heading.view()} ==")?
    .Ok(0)
}
```

```
== Weather in Lisbon ==
```

### A temporary lasts until the end of its statement

Some operations look at their arguments rather than taking them, and keep
looking afterwards. A log field is one. `std.log` writes log lines:
`log.to_stderr(minimum: .Info)` makes a logger to standard
error, `logger.info(message, fields)` writes a line, and `log.field("port",
port)` builds a field for it ([Networking](09-networking.md#logging) covers
logging). The field holds a view of `port` until the line is logged. When the
argument is a computed value rather than a variable, such as `port + 1`, there
is nothing for the view to point at once the statement is over. Linea keeps such a **temporary** until
the end of the statement it is written in, and no longer:

```linea
import std.log

fn main() -> UInt8 {
    let logger = log.to_stderr(minimum: .Info)
    let port: UInt16 = 8080
    // A field borrows its value; `port + 1` lives only until this statement ends.
    let fields = log.field("port", port + 1)
    logger.info("listening", fields)
    0
}
```

```
error[O-Temporary]: a value borrowing a temporary is used after the temporary's statement
 --> log_temp.lin:7:36
  |
7 |     let fields = log.field("port", port + 1)
  |                                    ^^^^^^^^ this temporary ends with its statement
8 |     logger.info("listening", fields)
  |                              ------ and a value borrowing it is used here
  |
  = help: bind the value with `let` first, and borrow the binding
```

Write it in one statement, `logger.info("listening", log.field("port", port + 1))`,
and the temporary lives exactly as long as it is needed. To keep the fields for
later, bind the value first, `let next = port + 1`, and pass `next`: the field
then looks at a variable, which lives as long as the block. This is the same
rule Rust uses for temporaries in a statement.

## Format specs: laying a value out

A colon after the value lays it out: a width, an alignment, a fill, zero
padding, a sign, or a number of decimal places:

```linea
import std.io

@copyable
struct Line {
    item: Str,
    quantity: UInt64,
    price: Float64,
}

fn main() -> Result[UInt8, io.IoError] {
    let lines: [Line; 3] = [
        .{ item = "coffee", quantity = 2, price = 2.5 },
        .{ item = "croissant", quantity = 1, price = 1.75 },
        .{ item = "jam", quantity = 12, price = 0.4 },
    ]
    io.println("{"item":<10}{"qty":>4}{"price":>8}")?
    for line in lines {
        io.println("{line.item:<10}{line.quantity:>4}{line.price:>8.2}")?
    }
    io.println("{"":-^22}")?
    let day = 7
    let month = 3
    let change = 3
    io.println("date {day:02}/{month:02}, stock change {change:+}, {"thanks":*^12}")?
    .Ok(0)
}
```

```
item       qty   price
coffee       2    2.50
croissant    1    1.75
jam         12    0.40
----------------------
date 07/03, stock change +3, ***thanks***
```

A spec is written `[[fill]align][+][0][width][.precision][x|X|?]`, every
part optional:

| Spec | Meaning | Example |
| --- | --- | --- |
| `:10` | at least 10 columns; numbers go right, everything else left | `{count:4}` |
| `:<10`, `:>10`, `:^10` | left, right or centre in 10 columns | `{item:<10}` |
| `:*^12` | centre, padding with `*` | `{"thanks":*^12}` |
| `:02` | pad a number with zeros to 2 digits | `{day:02}` → `07` |
| `:+` | write `+` before a number that is not negative | `{change:+}` → `+3` |
| `:.2` | two digits after a float's point | `{price:.2}` → `2.50` |
| `:x`, `:X` | an integer's digits in base 16, lowercase or capital | `{byte:02X}` → `0A` |
| `:?` | write through `Debug`; combines with every part but `x` and `X`, as in `:>12?` | `{today:?}` |

Width counts Unicode scalars, so `"café"` takes four columns. A value wider
than its width is written whole. Parts that make no sense for the value are
refused rather than ignored:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let item = "croissant"
    let quantity = 12
    io.println("{item:.3} x {quantity:.2}")?
    .Ok(0)
}
```

```
error[T-Format]: `Str` is not a float, so its format spec cannot ask for a precision
 --> spec_bad.lin:6:18
  |
6 |     io.println("{item:.3} x {quantity:.2}")?
  |                  ^^^^ a precision counts the digits after a float's point
error[T-Format]: `Int64` is not a float, so its format spec cannot ask for a precision
 --> spec_bad.lin:6:30
  |
6 |     io.println("{item:.3} x {quantity:.2}")?
  |                              ^^^^^^^^ a precision counts the digits after a float's point
```

Rust would truncate the text to three characters; Linea asks you to say that
with `slice`.

The spec's numbers are written in the literal. A width chosen while the
program runs goes through a `fmt.Spec` value instead: `fmt.Spec.padded(width)`
pads to `width` columns, its other fields choose the alignment, fill, sign and
precision, and `fmt.write_display(value, spec, &writer)` writes a value laid
out that way. Here the longest item sets the column's width:

```linea
import std.fmt
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let items = ["coffee", "croissant", "jam"]
    // The longest name sets the column's width, so it is known only at run time.
    let width = items.as_slice().map(|sink item| item.length()).max().unwrap_or(0)
    // `spec` is `{…:<width}`, with the width chosen while the program runs.
    let spec = fmt.Spec { align = .Some(.Left), ..fmt.Spec.padded(width) }
    for read item in items {
        defer var cell = String.new()
        if fmt.write_display(item, spec, &cell).is_err() {
            return .Ok(1)
        }
        io.println("{cell.view()}|")?
    }
    .Ok(0)
}
```

```
coffee   |
croissant|
jam      |
```

## Hexadecimal: numbers and bytes in base 16

Colours, checksums and byte dumps are written in hexadecimal, base 16, where
the digits ten to fifteen are the letters `a` to `f`. An `x` at the end of a
format spec writes an integer that way and `X` uses capital letters. The other
parts lay the digits out as they lay out decimal ones, so `{color:06x}` pads
with zeros to six digits. To write the bytes of text or a slice, two digits a
byte, interpolate `text.hex_encoded(bytes)`; like `html.escaped`, it borrows
what it writes and allocates nothing. `text.hex_decode(digits)` reads such
digits back into bytes, in either case:

```linea
import std.io
import std.text

fn main() -> Result[UInt8, io.IoError] {
    let color: UInt32 = 16737945
    let byte: UInt8 = 10
    io.println("#{color:06x} 0x{byte:02X} [{byte:>4x}] [{-255:x}]")?

    // `hex_encoded` writes each byte of the slice as two digits.
    let name = "Zoë"
    io.println("{name} is {text.hex_encoded(name.as_bytes())}")?

    // `hex_decode` returns the bytes, which become text again when they are UTF-8.
    let decoded = text.hex_decode("5a6fC3AB").unwrap()
    defer let again = String.from_bytes(decoded).unwrap()
    io.println("and back: {again}")?

    // A byte that is not a hexadecimal digit is refused, with where it is.
    match text.hex_decode("5g") {
        Ok(bytes) => bytes.release(),
        Err(error) => io.println("refused: {error}")?,
    }
    .Ok(0)
}
```

```
#ff6699 0x0A [   a] [-ff]
Zoë is 5a6fc3ab
and back: Zoë
refused: the byte at 1 is not a hexadecimal digit
```

A negative integer is written as its sign and its digits, `-ff`, rather than
as the bits of its type the way Rust's `{:x}` writes it, so the text does not
depend on whether the integer is an `Int8` or an `Int64`. A program that wants
the bits converts to the unsigned type first. No `0x` is written; put it in
the literal, as above. An odd count of digits is refused too, since each byte
is two.

Hexadecimal digits are a way of writing an integer, so a spec that asks for
them on any other value is refused, and the message names the function that
writes bytes:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let price = 2.5
    io.println("{price:x}")?
    .Ok(0)
}
```

```
error[T-Format]: `Float64` is not an integer, so its format spec cannot ask for hexadecimal digits
 --> hex_bad.lin:5:18
  |
5 |     io.println("{price:x}")?
  |                  ^^^^^ `x` and `X` write an integer in base 16; to write the bytes of text or a slice in base 16, interpolate `text.hex_encoded(bytes)`
```

## Cutting text apart: `lines` and `split_once`

Most text a program reads is lines, and most lines are a name and a value
around a separator. `lines()` walks the lines of a text, and `split_once`
cuts one at the first occurrence of a separator:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let report = "ada -> 36\r\nbob -> 41\r\n\r\nno arrow here\r\n"
    for line in report.lines() {
        // `split_once` answers the text before and after the first ` -> `, or
        // `.None` when the line has none; `else` handles that case.
        let (name, score) = line.split_once(" -> ") else {
            io.println("skipped: \"{line}\"")?
            continue
        }
        io.println("{name} scored {score}")?
    }
    .Ok(0)
}
```

```
ada scored 36
bob scored 41
skipped: ""
skipped: "no arrow here"
```

A line ends at `\n` or `\r\n`, and the terminator is not part of the line, so
a file written on Windows reads the same as one written elsewhere. Text that
ends with a terminator has no empty line after it, but a blank line in the
middle is an empty line, as the third line of `report` shows. `split_once`
takes a separator of any width: it cuts out all of ` -> `, where `find` and
`slice` would leave you to add the separator's length yourself. Both halves
are views into the original text. An empty separator occurs at the very start,
so it gives an empty first half and the whole text. `split` is the operation
for every field rather than the first two parts, and it refuses an empty
separator.

## Putting text together: `join` and `from_parts`

Going the other way, `String.join(parts, separator)` builds one `String` out of
several pieces with a separator between each neighbouring pair, and
`String.from_parts(parts)` puts the pieces side by side with nothing between
them. Both take the parts as a slice, so an array of literals is lent with
`as_slice()`:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let toppings = ["cheese", "basil", "olives"]
    // `join` writes the separator between neighbouring parts only, so no
    // comma follows the last topping.
    let menu_line = String.join(toppings.as_slice(), ", ") else |refusal| {
        return .Ok(refusal.report("the menu line"))
    }
    defer menu_line.release()
    io.println("pizza with {menu_line}")?

    // `from_parts` puts the parts side by side, with nothing between them.
    let file_name = String.from_parts(["report-", "2026", ".csv"].as_slice()) else |refusal| {
        return .Ok(refusal.report("the file name"))
    }
    defer file_name.release()
    io.println(file_name.view())?
    .Ok(0)
}
```

```
pizza with cheese, basil, olives
report-2026.csv
```

The separator goes only between parts, so a list of one part is that part
alone, and joining no parts answers empty text. This is JavaScript's
`["cheese", "basil"].join(", ")` and Rust's `parts.join(", ")`, except that
the result is memory the program owns: both answer a `Result` whose error is
a `mem.Oom`, and the `String` is released like any other. Before copying
anything they add up the length of every part and every separator and ask the
allocator for all of it at once, so the text is allocated once however many
parts there are, and a refusal leaves no half-built text behind.

The parts can be owned text as well as views. A `Vec[String]` lends its
elements with `as_slice()` too, and `join` reads each one through its view:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    defer var guests: Vec[String] = Vec.new()
    for name in ["ada", "grace", "linus"] {
        // `to_owned` copies each name into a `String` the vector keeps.
        let owned = name.to_owned() else |refusal| {
            return .Ok(refusal.report("a guest's name"))
        }
        if &guests.push(owned).settled().is_err() {
            return .Ok(1)
        }
    }
    // The parts may be owned text too: `join` reads each `String` through
    // its view.
    let list = String.join(guests.as_slice(), " and ") else |refusal| {
        return .Ok(refusal.report("the guest list"))
    }
    defer list.release()
    io.println("tonight: {list}")?
    .Ok(0)
}
```

```
tonight: ada and grace and linus
```

`String.join_in(allocator, parts, separator)` and
`String.from_parts_in(allocator, parts)` build the text in an allocator you
choose, such as an arena ([Memory](07-memory.md)). A part can be any type that
implements `text.AsStr`, the trait that views a value as a `Str`; `Str` and
every `String` implement it.

When you already own a `String`, `&text.append_joined(parts, separator: ", ")`
appends the joined sequence after its existing contents. The separator defaults
to the empty string and appears only between the supplied parts. The operation
reserves their entire byte length first, and an allocation refusal leaves the
original prefix intact. Use `&text.truncate(length)` to shorten a string by
byte offset while keeping its allocated capacity. It answers `.None` and
leaves the text unchanged if the offset is beyond its end or bisects a UTF-8
scalar.

## Reading text as a value

`parse` goes the other way: `"8080".parse[UInt16]()` reads text as a number
and answers a `Result` whose error, a `text.ParseError`, says which byte was
wrong. Every integer type, `Float64` and `Float32` can be read this way, and
[Errors](03-errors.md) uses `parse` throughout. A type of your own joins them
by implementing the `text.Parse` trait:

```linea
import std.io
import std.text

@(copyable, derive(Debug))
struct Time {
    hours: UInt8,
    minutes: UInt8,
}

// With `Parse`, `parse[Time]()` reads a `Time` the way it reads a number.
// The `ParseError` says which byte is wrong.
impl text.Parse for Time {
    fn parse(text: Str) -> Result[Time, text.ParseError] where carries() {
        let (hours_text, minutes_text) = text.split_once(":") else {
            return .Err(.Syntax(text.length()))
        }
        let hours = hours_text.parse[UInt8]()?
        let minutes = minutes_text.parse[UInt8]()?
        if hours > 23 {
            return .Err(.Syntax(0))
        }
        if minutes > 59 {
            return .Err(.Syntax(hours_text.length() + 1))
        }
        .Ok(.{ hours, minutes })
    }
}

fn main() -> Result[UInt8, io.IoError] {
    let alarms = ["07:30", "7h30", "25:00"]
    for alarm in alarms {
        match alarm.parse[Time]() {
            Ok(time) => io.println("{alarm}: {time:?}")?,
            Err(error) => io.println("{alarm}: {error:?}")?,
        }
    }
    .Ok(0)
}
```

```
07:30: Time { hours: 7, minutes: 30 }
7h30: Syntax(4)
25:00: Syntax(0)
```

`Parse.parse` takes the text and answers the value or a `text.ParseError`.
Inside it, `?` passes up the errors of the numbers it reads, which already
point at the right byte. `where carries()` promises that a `Time` points into
nothing: it holds two numbers, not a view of the text. Rust's `FromStr` and
`str::parse` work the same way.

An implementation writes a trait's operation with the parameter names the
trait gives it, as `From`'s `from` takes `source` in
[Errors](03-errors.md#-converts-errors-with-from). `Parse` declares
`parse(text: Str)`, so the parameter here is `text` too. Rename it to
`written` throughout and the implementation is refused:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[T-Impl]: `Parse` declares `parse`'s parameter `text`, and this declares it `written`
  --> time_renamed.lin:13:8
   |
13 |     fn parse(written: Str) -> Result[Time, text.ParseError] where carries() {
   |        ^^^^^ name it what the signature names it
```

So one name does two jobs in `parse`. In a type, such as `text.ParseError` in
the signature, `text` names the `std.text` module. As a value, inside the
body, `text` is the parameter, which shadows the module there: `text.split_once(":")`
cuts the text being parsed.

A nominal type can derive `text.Parse` from its base type. For a refinement,
the derived implementation also checks the range before returning the
nominal value. The base's grammar and its parsing errors are preserved;
a value that parses successfully but fails the refinement yields
`OutOfRange`.

```linea
import std.io
import std.text

@derive(text.Parse)
type Percent = UInt8 where it in 0..=100

fn main() -> Result[UInt8, io.IoError] {
    for offered in ["15", "101", "1x"] {
        match offered.parse[Percent]() {
            Ok(rate) => {
                let Percent(value) = rate
                io.println("{offered}: {value}%")?
            },
            Err(error) => io.println("{offered}: {error:?}")?,
        }
    }
    .Ok(0)
}
```

```
15: 15%
101: OutOfRange
1x: Syntax(1)
```

## Raw literals: text exactly as written

Routes, JSON and Windows paths are full of braces, quotes and backslashes. A
raw literal, `r"…"`, holds its text exactly: no escapes, no interpolation.

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let route = r"GET /forecast/{city}"
    let folder = r"C:\weather\today"
    let json = r#"{"city":"Lisbon","high":27}"#
    io.println(route)?
    io.println(folder)?
    io.println(json)?
    io.println("{json.length()} bytes")?
    .Ok(0)
}
```

```
GET /forecast/{city}
C:\weather\today
{"city":"Lisbon","high":27}
27 bytes
```

Which form to use depends on the quotes in the text:

- `r"…"` for text without a `"`: a route, a path, a pattern.
- `r#"…"#` for text that contains `"`, such as JSON. It ends at the first `"#`.
- `r##"…"##`, and so on up to eight hashes, for text that itself contains
  `"#`.

The braces in `r"GET /forecast/{city}"` are text, which is what an HTTP route
pattern needs: the router, not the compiler, fills in `{city}`. Leave the `r`
off and the compiler interpolates a local `city` if there is one, so the two
lines below print different things:

```linea
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let city = "Lisbon"
    io.println(r"GET /forecast/{city}")?
    io.println("GET /forecast/{city}")?
    .Ok(0)
}
```

```
GET /forecast/{city}
GET /forecast/Lisbon
```

Rust's raw strings work the same way.

## Multi-line text

Text of several lines is written as a run of lines that each start with `\\`:

```linea
import std.io

// Every line starts with `\\`; the lines are joined with line breaks.
let usage =
    \\usage: forecast CITY [DAYS]
    \\  CITY  the city to forecast, such as "Lisbon"
    \\  DAYS  how many days ahead, 1 to 7

// Braces in a `\\` line are text, so the part that names someone is written apart.
let advice =
    \\Rain is expected tomorrow.
    \\Take an umbrella, and "stay dry".

fn main() -> Result[UInt8, io.IoError] {
    io.println(usage)?
    let name = "Ada"
    defer var letter = String.new()
    // `Display.fmt` writes the greeting, then the fixed text, into one String.
    if Display.fmt("Dear {name},\n{advice}", &letter).is_err() {
        return .Ok(1)
    }
    io.println(letter.view())?
    .Ok(0)
}
```

```
usage: forecast CITY [DAYS]
  CITY  the city to forecast, such as "Lisbon"
  DAYS  how many days ahead, 1 to 7
Dear Ada,
Rain is expected tomorrow.
Take an umbrella, and "stay dry".
```

Each `\\` line holds the rest of its line exactly, like a raw literal: quotes,
backslashes and braces are text. The indentation before `\\` is not part of
the text, so the literal can sit indented in your code. The lines are joined
with line breaks, and there is none after the last one; end with an empty `\\`
line if you want one. This is Zig's multi-line string syntax.

Because braces are text in a `\\` line, a multi-line literal has no
interpolation: `\\Dear {name},` prints `{name}` as it is. When part of the text
changes, write the fixed part as a `\\` constant and the changing part with an
ordinary literal, and let `Display.fmt` write both into one `String`, as the
letter above does. `{advice}` interpolates the whole constant.

A multi-line literal is an ordinary `Str`, and it can be a module constant, as
`usage` and `advice` are. The [frequency report example](../../examples/frequency_report.lin)
keeps its usage text this way. Text longer than a few lines can also live in a
file of its own, as the next section shows, and the
[form letters example](../../examples/form-letters/main.lin) keeps its letter
and its orders that way. For a command-line tool with flags, options, and
subcommands, `std.cli` formats usage and option tables from a schema instead
(see the [notes example](../../examples/notes/) and
[TCP echo example](../../examples/tcp_echo.lin)).

## Text from a file the program carries

Text that is long, or that is something other than Linea, reads better in a
file of its own: a page template, a SQL schema, the help a command prints.
`embed("path")` reads such a file when the program is compiled and keeps its
text in the program:

`usage.txt`:

```text
usage: forecast CITY [DAYS]
  CITY  the city to forecast, such as "Lisbon"
  DAYS  how many days ahead, 1 to 7
```

```linea
import std.io

// `embed` reads `usage.txt`, which sits beside this file, when the program is
// compiled. The text is part of the program from then on.
let usage = embed("usage.txt")

fn main() -> Result[UInt8, io.IoError] {
    io.print(usage)?
    .Ok(0)
}
```

```
usage: forecast CITY [DAYS]
  CITY  the city to forecast, such as "Lisbon"
  DAYS  how many days ahead, 1 to 7
```

The value is a `Str`, exactly as if the text had been written as a literal:
every byte of the file, its last line break included, and nothing in it is an
escape or an interpolation. It lives as long as the program, so it needs no
allocator and can be returned from any function, even one whose result
`carries()` nothing. The program needs nothing beside it when it runs: edit
`usage.txt` and the change shows the next time you compile.

`embed_bytes("path")` reads a file of any bytes, an image or a font, as a
`mem.Slice[UInt8]`. Each element is a byte, a number, and nothing promises the
file is text:

`stations.csv`:

```text
Lisbon,38.72
Porto,41.15
Faro,37.02
```

```linea
import std.io

// `embed_bytes` holds the file as bytes. A walk over them borrows each one,
// and `*byte` reads its value; 10 is the line break.
let stations = embed_bytes("stations.csv")

fn main() -> Result[UInt8, io.IoError] {
    // `filter` keeps the line breaks, and `count` says how many it kept.
    let lines = stations.filter(|byte| *byte == 10).count()
    io.println("{stations.length()} bytes in {lines} lines")?
    .Ok(0)
}
```

```
36 bytes in 3 lines
```

The [site icon example](../../examples/site-icon/main.lin) serves an icon this
way, from a CGI program that answers its bytes with `http.bytes`.

`embed` checks that the file is UTF-8, because a `Str` always is. Here
`price.txt` was saved with its last character, a euro sign, cut off after two of
its three bytes:

<!-- guide: unchecked a file that is not UTF-8 cannot be pasted into this page -->
```linea
fn main() -> UInt8 {
    UInt8(embed("price.txt").length())
}
```

```
error[M-EmbedText]: "price.txt" is not UTF-8 text
 --> main.lin:2:17
  |
2 |     UInt8(embed("price.txt").length())
  |                 ^^^^^^^^^^^ byte 9 is 0xE2, which begins a character the file ends before completing
  |
  = note: that byte is at line 1, column 10 of the file
  = help: `embed_bytes("price.txt")` embeds a file of any bytes as a `mem.Slice[UInt8]`
```

The note says where in the file to look, and the help names the form that takes
the file as it is.

The path is a string literal written right there, never a variable, because the
file is read before the program runs. It is relative to the file that writes
it, so a module carries the files beside it wherever it moves. It may climb
with `..` as far as the directory holding the program's `linea.json`, so a
program whose source sits in `src/` reaches `../templates/page.html`, and no
further: a path that leaves the program is refused, as is an absolute one or one
that goes through a symbolic link. This file belongs to no program, so it may
not climb at all:

```linea
fn main() -> UInt8 {
    UInt8(embed("../secret.txt").length())
}
```

```
error[M-Embed]: "../secret.txt" climbs above the directory of the file that writes it
 --> main.lin:2:17
  |
2 |     UInt8(embed("../secret.txt").length())
  |                 ^^^^^^^^^^^^^^^ a file that no program holds embeds only what sits beside it or below it
```

In Rust, `embed` is `include_str!` and `embed_bytes` is `include_bytes!`; Rust's
paths are also relative to the file that writes them.

## Escaping text for HTML

A page that shows text a visitor typed must not let that text become markup. A
name such as `<script>` would otherwise run in every browser that opens the
page. `html.escaped(text)` replaces the five characters that matter, `&`, `<`,
`>`, `"` and `'`, with entities. It returns a small value that borrows the text,
allocates nothing, and writes the escaped form when something displays it, so it
sits inside an interpolation like any other value:

```linea
import std.html
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let name = "Ada <ada@example.com>"
    let message = "I <3 \"Linea\" & it's fast"
    io.println("<li><b>{html.escaped(name)}</b>: {html.escaped(message)}</li>")?
    io.println("<a title=\"{html.escaped(message)}\">link</a>")?
    .Ok(0)
}
```

```
<li><b>Ada &lt;ada@example.com&gt;</b>: I &lt;3 &quot;Linea&quot; &amp; it&#39;s fast</li>
<a title="I &lt;3 &quot;Linea&quot; &amp; it&#39;s fast">link</a>
```

The same five characters make text safe as an element's content and inside a
quoted attribute whose value is plain text, such as `title`, `alt` or `value`,
in either kind of quote, so there is one function for both. Text
that already holds an entity is escaped again, `&amp;` becoming `&amp;amp;`,
because escaping cannot tell an entity from text that happens to look like one.
Escape each piece of untrusted text once, where it enters the markup, and write
the markup around it yourself.

To write into a `String` or any other `Writer` without an interpolation,
`html.escape(&writer, text)` appends the escaped text:

```linea
import std.html
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let names = ["Ada", "<script>", "Tom & Jerry"]
    defer var page = String.new()
    if &page.append("<ul>").is_err() {
        return .Ok(1)
    }
    for name in names {
        if &page.append("<li>").is_err() || html.escape(&page, name).is_err() || &page.append("</li>").is_err() {
            return .Ok(1)
        }
    }
    if &page.append("</ul>").is_err() {
        return .Ok(1)
    }
    io.println(page.view())?
    .Ok(0)
}
```

```
<ul><li>Ada</li><li>&lt;script&gt;</li><li>Tom &amp; Jerry</li></ul>
```

`escaped` calls `escape`, so the two always agree. Neither makes text safe in
an attribute whose value is a URL (`href`, `src`, `action`), an event handler
(`onclick` and the other `on…` attributes) or a style (`style`):
`javascript:alert(1)` holds none of the five characters, and a browser decodes
the entities in `onclick="..."` before it runs the script. Nor is either enough
in an unquoted attribute or inside a `<script>` or `<style>` element. Keep
untrusted text out of those places. An HTTP handler answers a page with
`http.text` and `set_header("Content-Type", "text/html; charset=utf-8")`
([Networking](09-networking.md#handlers-return-responses)). The [welcome-back
server](../../examples/welcome_back.lin) escapes a name taken from the address.

For a quoted URL attribute that accepts a path on the document's trusted base
origin, construct an `html.LocalPath`. It checks the leading slash and rejects
network-relative paths, backslashes and ASCII spaces and control characters.
Its Display implementation writes the checked path through HTML escaping:

```linea
import std.html
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let path = html.LocalPath.parse("/search?q=a&name=\"b\"").unwrap()
    io.println("<form action=\"{path}\">")?
    let outside = html.LocalPath.parse("//example.test/").is_none()
    io.println("Network-relative path refused: {outside}")?
    .Ok(0)
}
```

```
<form action="/search?q=a&amp;name=&quot;b&quot;">
Network-relative path refused: true
```

## What you have seen

| You want | Write |
| --- | --- |
| a view of text | `Str`; slice with `line.slice(from, to)` |
| text you own and can grow | `String.new_in(allocator)`, then `&s.append(…)` |
| a copy with CRLF and CR normalized to LF | `text.normalized_lf()`, or `normalized_lf_in(allocator)` |
| to count Unicode scalars (code points) | `text.scalars().count()` |
| a value inside text | `"{value}"`, or `"{value:?}"` for `Debug` |
| an interpolation in a `String` | `Display.fmt("…{value}…", &string)` |
| an interpolation as a new `String` | `fmt.render_owned("…")`, or `fmt.render_owned_in(allocator, "…")` |
| a function that takes any displayable value | `fn f[D: Display](value: D)` |
| a column, padding or decimals | `{value:>8}`, `{day:02}`, `{price:.2}` |
| an integer in hexadecimal | `{color:06x}`, `{byte:02X}` |
| bytes as hexadecimal digits, and back | `text.hex_encoded(bytes)`, `text.hex_decode(digits)` |
| a layout chosen at run time | `fmt.write_display(value, spec, &writer)` with a `fmt.Spec` |
| a view of a computed value past its statement | bind the value with `let` first; a temporary lasts to the end of its statement |
| the lines of a text, without their terminators | `for line in text.lines()` |
| the parts of a line around a separator | `let (name, value) = line.split_once("=") else { … }` |
| one text from several parts, with a separator between them | `String.join(parts.as_slice(), ", ")`, or `String.join_in(allocator, …)` |
| several parts side by side | `String.from_parts(parts.as_slice())`, or `String.from_parts_in(allocator, …)` |
| append multiple parts to existing text | `&text.append_joined(parts.as_slice(), separator: ", ")` |
| shorten owned text at a UTF-8 byte boundary | `&text.truncate(length)` |
| a number or your own type from text | `"80".parse[UInt16]()`, `impl text.Parse for T` |
| braces or backslashes as text | `r"…"`, or `r#"…"#` when the text has a `"` |
| several lines | a run of `\\` lines |
| a file's text or bytes, read when compiling | `embed("usage.txt")`, `embed_bytes("logo.png")` |
| untrusted text in HTML | `"<p>{html.escaped(text)}</p>"`, or `html.escape(&writer, text)` |

Next: [Networking](09-networking.md) — TCP connections and HTTP servers.
