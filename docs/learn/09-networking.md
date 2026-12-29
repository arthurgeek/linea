# Networking

This chapter puts the earlier ones to work on a network. `std.net` gives you
TCP: listening, accepting and connecting. `std.http` builds an HTTP/1.1 server
on top of it: handlers that return responses, a router that picks the handler,
extractors that read a request's inputs, state that every handler shares,
logging, bodies streamed as they are written, and the same handlers run as CGI
programs. The chapter ends on the other side of HTTP: `http.Client`, which
calls a service and reuses its connections.

Three ideas from earlier chapters carry most of the weight here. Sockets are
**linear** ([Copying, settling and
sealing](04-copying-settling-and-sealing.md#linear-values-you-must-not-forget)):
a listener or connection you forget to close is a compile error. Every HTTP
request lives in **an arena** ([Memory](07-memory.md#one-arena-per-http-request)),
so a handler never releases anything. And **closures** ([Calling
things](02-calling-things.md#closures-functions-that-capture)) carry what a
handler computed into a streamed body or a route.

Several earlier mechanisms combine in this chapter's code: `?`, `let ... else`,
`defer` and closing a linear value. You do not need to follow every line yet;
each section below takes them one at a time, and the programs read the same
once you have seen them used.

## TCP with `std.net`

A server listens on an address and accepts connections; a client connects to
one. Both ends of a connection are an `io.Reader` and a `Writer`, so the
reading and writing tools of `std.io` work on them.

### Both ends in one program

This program plays both sides on one machine, so you can run it without a
second terminal:

```linea
import std.io
import std.mem
import std.net

use mem.Lender
use net.Accepted
use net.Acceptor

// Read everything the other side sends until it stops writing, and print it.
fn print_all(label: Str, inout connection: net.Connection) -> Result[(), io.IoError] {
    let arena = mem.Arena.open(mem.system(), size: 4096)
    defer arena.release()
    // `read_text_in` reads until the other side stops writing and checks that
    // the bytes are UTF-8. The text lives in the arena, and the error owns
    // nothing, so a failure needs no release.
    let message = io.read_text_in(arena.handle(), &connection, max_bytes: 1024) else |error| {
        return io.println("{label}: the read failed: {error}")
    }
    io.println("{label} received: {message.view()}")
}

// The client says ping, the server answers pong. `shutdown_write` tells the
// other side that nothing more is coming, which ends its `read_text_in`.
fn exchange(inout client: net.Connection, inout server: net.Connection) -> Result[(), io.IoError] {
    &client.write_str("ping")?
    &client.shutdown_write()?
    print_all("server", &server)?
    &server.write_str("pong")?
    &server.shutdown_write()?
    print_all("client", &client)
}

fn main() -> UInt8 {
    // Port 0 asks the operating system for any free port.
    var listener = net.listen(net.Address.loopback(0)) else |error| {
        io.eprintln("cannot listen: {error}")
        return 1
    }
    let address = listener.local_address() else |error| {
        io.eprintln("no address: {error}")
        match listener.close() { _ => () }
        return 1
    }
    // The operating system queues a connection until the listener accepts it,
    // so one program can play both sides.
    var client = net.connect(address) else |error| {
        io.eprintln("cannot connect to {address}: {error}")
        match listener.close() { _ => () }
        return 1
    }
    let Accepted { connection, address: _ } = &listener.accept() else |error| {
        io.eprintln("cannot accept: {error}")
        match client.close() { _ => () }
        match listener.close() { _ => () }
        return 1
    }
    var server = connection
    let exchanged = exchange(&client, &server)
    // Every connection and the listener are closed whatever happened above.
    let server_closed = server.close()
    let client_closed = client.close()
    let listener_closed = listener.close()
    match exchanged {
        Ok(_) => if server_closed.is_ok() && client_closed.is_ok() && listener_closed.is_ok() { 0 } else { 1 },
        Err(error) => {
            io.eprintln("the exchange failed: {error}")
            1
        },
    }
}
```

```
server received: ping
client received: pong
```

### What the program does

- `net.listen(net.Address.loopback(0))` listens on 127.0.0.1. Port 0 asks the
  operating system for any free port, and `local_address()` says which one it
  chose. `net.Address.any(port)` listens on every interface instead, and
  `net.Address.parse("10.0.0.5:80")` reads an address from text.
- `net.connect(address)` connects. The operating system holds the new
  connection in a queue until the listener accepts it, which is why one
  program can connect first and accept second.
- `&listener.accept()` takes the next connection from the queue and returns an
  `Accepted`: the `connection` and the `address` it came from. `accept`
  belongs to the `net.Acceptor` trait, hence `use net.Acceptor`; `close` is the
  listener's own and needs no `use`.
- `write_str` sends text; `shutdown_write` tells the other side nothing more
  is coming, which is what lets `io.read_text_in` on the far end finish.
- `io.read_text_in(arena.handle(), &connection, max_bytes: 1024)` reads until
  the other side stops writing and decodes the bytes as UTF-8, answering the
  text or a `ReadTextError` that says which step failed and owns nothing.
  `io.read_all_in` answers the raw bytes instead, which a server echoing what
  it received wants. Both refuse input past `max_bytes`.
- Every early `return` closes what is open so far, and the end of `main`
  closes both connections and the listener. Leave any of those out and the
  program does not compile.

### Closing each resource in its own `let`

`main` closes each resource in its own `let`, and checks the results
afterwards. The shorter-looking `server.close().is_ok() && client.close().is_ok()`
is refused, and the reason is worth seeing. Put this line in place of the three
`close` lets:

<!-- guide: edit 60-62 let server_closed = server.close() … let listener_closed = listener.close() -->
```linea
    let closed = server.close().is_ok() && client.close().is_ok() && listener.close().is_ok()
```

and this arm in the `match`:

<!-- guide: edit 64 Ok(_) => if server_closed.is_ok() &&… -->
```linea
        Ok(_) => if closed { 0 } else { 1 },
```

```
error[O-Merge]: the paths here disagree about `client`
  --> loopback_shortcircuit.lin:60:18
   |
60 |     let closed = server.close().is_ok() && client.close().is_ok() && listener.close().is_ok()
   |                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ consume it on the other path too, or on neither
error[O-Merge]: the paths here disagree about `listener`
  --> loopback_shortcircuit.lin:60:18
   |
60 |     let closed = server.close().is_ok() && client.close().is_ok() && listener.close().is_ok()
   |                  ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ consume it on the other path too, or on neither
```

`&&` stops at the first `false`, so if closing the server connection failed,
the client and the listener would never be closed. The compiler follows that
path too.

### A socket must be closed

`net.Listener` and `net.Connection` are linear ([Copying, settling and
sealing](04-copying-settling-and-sealing.md#linear-values-you-must-not-forget)),
which is why the program above closes every one on every path. Open a listener
and forget to close it:

```linea
import std.io
import std.net

fn main() -> UInt8 {
    let address = net.Address.loopback(0)
    let listener = net.listen(address) else |error| {
        io.eprintln("cannot listen on {address}: {error}")
        return 1
    }
    match listener.local_address() {
        Ok(bound) => io.eprintln("listening on port {bound.port}"),
        Err(error) => io.eprintln("no address: {error}"),
    }
    0
}
```

```
error[O-Leak]: `listener` (a linear `net.Listener`) is still owned when this path leaves
  --> listener_forgot.lin:6:9
   |
6  |     let listener = net.listen(address) else |error| {
   |         ^^^^^^^^ never settled on the path that reaches the end of this block
15 | }
   | - the block ends here
   |
   = help: settle it first with `listener.release()` or `listener.close()`
```

A listener has two endings. `close()` closes it and reports a failure as a
`Result` for you to handle. `release()` closes it too, but has nowhere to
report a failure, so it drops one; it is what a `defer` usually calls. Here
`close` is the right choice, in place of the final `0`:

<!-- guide: edit 14 0 -->
```linea
    match listener.close() {
        Ok(_) => 0,
        Err(error) => {
            io.eprintln("cannot close the listener: {error}")
            1
        },
    }
```

The help does not offer to take the listener apart, the way `redeem` took a
`Ticket` apart in [Copying, settling and
sealing](04-copying-settling-and-sealing.md#linear-values-you-must-not-forget).
That works for your own types, but not for a listener: its type is `@opaque` in
the `net` module, so no pattern outside `net` can open it.
Try it anyway, with `use net.Listener` at the top of the file and
`let Listener {} = listener` in place of the `close`:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[M-Opaque]: `Listener` is opaque outside `net`
  --> listener_apart.lin:19:9
   |
19 |     let Listener {} = listener
   |         ^^^^^^^^^^^ only its own module can take one apart
```

In Go you would write `defer listener.Close()` and hope nobody forgets. In
Linea, forgetting is a compile error.

### Serving each connection with `net.serve`

The accept loop above is the same for every TCP server: accept, hand the
connection to something, repeat. `net.serve` is that loop. You write the
function that deals with one connection, and `serve` calls it for each one:

`greeting.lin`:

```linea
import std.io
import std.mem
import std.net

use mem.Lender

// Print everything the server sent, then close the connection.
fn print_greeting(label: Str, sink client: net.Connection) {
    var visitor = client
    let arena = mem.Arena.open(mem.system(), size: 4096)
    defer arena.release()
    match io.read_text_in(arena.handle(), &visitor, max_bytes: 64) {
        Ok(text) => {
            match io.print("{label}: {text.view()}") { _ => () }
        },
        Err(error) => io.eprintln("{label}: the read failed: {error}"),
    }
    match visitor.close() { _ => () }
}

// The handler owns the connection: it greets the visitor and closes it.
fn welcome(sink connection: net.Connection, peer: net.Address) {
    var visitor = connection
    if &visitor.write_str("welcome\n").is_err() {
        io.eprintln("cannot greet {peer}")
    }
    match visitor.close() { _ => () }
}

fn main() -> UInt8 {
    var listener = net.listen(net.Address.loopback(0)) else |error| {
        io.eprintln("cannot listen: {error}")
        return 1
    }
    let address = listener.local_address() else |error| {
        io.eprintln("no address: {error}")
        match listener.close() { _ => () }
        return 1
    }
    // The kernel queues a connection until the listener accepts it, so both
    // clients can connect before `serve` runs.
    let first = net.connect(address) else |error| {
        io.eprintln("cannot connect: {error}")
        match listener.close() { _ => () }
        return 1
    }
    let second = net.connect(address) else |error| {
        io.eprintln("cannot connect: {error}")
        match first.close() { _ => () }
        match listener.close() { _ => () }
        return 1
    }
    // `serve` takes the listener, hands each connection to `welcome`, and
    // closes the listener when it returns after two.
    var handler = welcome
    let ended = net.serve(listener, &handler, connections: .Some(2))
    print_greeting("first", first)
    print_greeting("second", second)
    match ended {
        Ok(_) => 0,
        Err(error) => {
            io.eprintln("{error}")
            1
        },
    }
}
```

```
first: welcome
second: welcome
```

- `net.serve(listener, &handler, connections: .Some(2))` takes the listener,
  accepts connections, and passes each to the handler along with the address
  of the peer that opened it. With `connections: .Some(2)` it returns after
  two. Leave the argument out and it serves for ever, which is what a real
  server wants. The listener is closed on every way out of `serve`, so
  `main` has nothing left to close.
- The handler takes the connection with `sink`, so it owns it. `net.Connection`
  is linear, which means the handler must close or release it, and the
  compiler holds it to that. Take the `close` out of `welcome`:

<!-- guide: unchecked the error an edit of the program above produces -->
```
error[O-Leak]: `visitor` (a linear `net.Connection`) is still owned when this path leaves
  --> welcome_forgot.lin:29:9
   |
29 |     var visitor = connection
   |         ^^^^^^^ never settled on the path that reaches the end of this block
33 | }
   | - the block ends here
   |
   = help: settle it first with `visitor.release()`, `visitor.close()` or `visitor.reset()`
```

- The handler returns `()`. It reports its own failures, as `welcome` does with
  `io.eprintln`, and a connection that failed never stops the server.
- `serve` handles one connection at a time. The handler finishes with a
  connection before the next is accepted, so a slow client holds up the
  clients queued behind it. A server that must not wait needs a different
  design, and one that waits bounds each connection: `set_deadline` limits
  every read and write together, so a client that stays silent or sends a
  byte at a time cannot hold the server either.
- When accepting fails because the peer reset the connection or the process ran
  out of descriptors, `serve` waits and tries again, starting at 5
  milliseconds and doubling up to a second, without telling anyone. Any other
  failure ends `serve` with `Accept`, and a listener that fails to close ends
  it with `Close`; both print as a sentence, such as `accepting a connection
  failed: Accept failed (ConnectionReset) after 0 bytes`.
- Both clients connect before `serve` runs. That is legitimate: the operating
  system queues a connection, and what the client sent, until the listener
  accepts it. It is also how a test drives `serve` without threads:

```linea
import std.net
import std.testing

// Closes whatever connection it is handed.
fn hang_up(sink connection: net.Connection, _: net.Address) {
    match connection.close() { _ => () }
}

test "serve stops after the connections it was given" {
    let listener = net.listen(net.Address.loopback(0)).unwrap()
    let address = listener.local_address().unwrap()
    // Both clients connect first; the kernel holds them until `serve` accepts.
    let first = net.connect(address).unwrap()
    let second = net.connect(address).unwrap()
    var handler = hang_up
    let ended = net.serve(listener, &handler, connections: .Some(2))
    match first.close() { _ => () }
    match second.close() { _ => () }
    testing.assert(ended.is_ok(), "serve did not stop cleanly after two connections")?
}
```

```
ok    serve stops after the connections it was given

1 passed, 0 failed
```

State that lasts across connections lives in a closure. The handler is lent
`inout`, so a closure that owns a counter, `inout [sink greeted = UInt64(0)]`,
changes it on every call, and `into_captures()` hands the counter back when
`serve` is done ([Calling things](02-calling-things.md#a-closure-that-changes-what-it-owns)
shows the same closure on its own). Only the handler in `main` changes:

<!-- guide: edit greeting.lin 55-56 var handler = welcome … let ended = net.serve(listener, &handler,… -->
```linea
    var handler = inout [sink greeted = UInt64(0)] |sink connection: net.Connection, peer: net.Address| {
        greeted += 1
        welcome(connection, peer)
    }
    let ended = net.serve(listener, &handler, connections: .Some(2))
    let { greeted } = handler.into_captures()
    match io.println("greeted {greeted} visitors") { _ => () }
```

```
greeted 2 visitors
first: welcome
second: welcome
```

The [visitor counter](../../examples/visitor_counter.lin) is that program with
a name read from each visitor, and it counts them the same way.

### An echo server

Everything so far fits together as a small `nc`: the
[TCP echo example](../../examples/tcp_echo.lin) is a server that sends back
what a client sends, and the client that talks to it. `serve` listens, accepts
one client at a time, echoes it and closes its connection. Each step that can
fail has one `let ... else` that reports the failure and leaves, and each
resource is closed in exactly one place: the listener in `serve`, and the
connection in `accept_clients`, after `echo` has borrowed it. This chapter
writes the command schema using the imperative builder to demonstrate
its variadic positional API. The shipped example's derived command record
uses the same parser through `cli.VariadicTextPositional`.

<!-- guide: check the program is a server and a client started from the command line -->
```linea
// Echo text over TCP. `tcp_echo serve PORT` waits for a client, sends back
// everything the client sends, closes that connection, and waits for the next
// client. Add a number, as in `tcp_echo serve PORT 3`, to stop after that many
// clients. `tcp_echo send PORT MESSAGE...` connects, sends each message as a
// line, and prints what comes back.
import std.cli
import std.env
import std.io
import std.mem
import std.net

use mem.Lender
use net.Accepted
use net.Acceptor

// Build the command schema. A refused allocation is kept on the command and
// reported when it parses or writes its usage.
fn build_cli() -> cli.Command {
    var cmd = cli.Command.new("tcp_echo", "Echo text over TCP")
    var serve_cmd = cli.Command.new("serve", "listen for and echo connections")
    &serve_cmd.positional("port", "port to listen on", required: true)
    &serve_cmd.positional("clients", "number of clients to serve", required: false)
    &cmd.subcommand(serve_cmd)

    var send_cmd = cli.Command.new("send", "send messages to an echo server")
    &send_cmd.positional("port", "server port to connect to", required: true)
    &send_cmd.positional("message", "messages to send", required: true, variadic: true)
    &cmd.subcommand(send_cmd)
    cmd
}

fn main() -> UInt8 {
    defer var cmd = build_cli()
    var cursor = cli.ArgCursor.new(env.args())
    // `cmd.report` writes the error and the help of the command it is about
    // to standard error, and answers 64, the exit status for a program called
    // wrongly. `cmd.print_help` answers `--help` with the help the schema
    // declares, and `cmd.usage_error` reports a mistake `parse` accepts.
    defer let matches = cmd.parse(&cursor) else |error| {
        return cmd.report(env.args(), error)
    }
    if matches.is_help() {
        return cmd.print_help(borrow matches)
    }
    let sub = matches.subcommand() else {
        return cmd.usage_error(env.args(), "no command given")
    }
    if sub.name == "serve" {
        let port: UInt16 = sub.matches.get_positional("port") else |error| {
            return cmd.report(env.args(), error)
        }
        // `clients` is optional: without it the server serves for ever.
        let clients = sub.matches.get_optional_positional[UInt64]("clients") else |error| {
            return cmd.report(env.args(), error)
        }
        return serve(port, clients)
    }
    if sub.name == "send" {
        let port: UInt16 = sub.matches.get_positional("port") else |error| {
            return cmd.report(env.args(), error)
        }
        defer let messages = sub.matches.positionals_all("message") else |reason| {
            return cmd.report(env.args(), .Allocation(reason))
        }
        return send(port, messages)
    }
    // `parse` refuses a command the schema does not declare.
    cmd.report(env.args(), .UnknownCommand(copy(sub.name)))
}

fn serve(port: UInt16, clients: Option[UInt64]) -> UInt8 {
    // Each fallible step has one `let ... else`: report the failure and leave.
    // The listener is linear, so every way out of `serve` closes it.
    var listener = net.listen(net.Address.loopback(port)) else |error| {
        io.eprintln("cannot listen on port {port}: {error}")
        return 1
    }
    let address = listener.local_address() else |error| {
        io.eprintln("cannot read the listening address: {error}")
        match listener.close() { _ => () }
        return 1
    }
    io.eprintln("listening on {address}")
    let accepted = accept_clients(&listener, clients)
    // The listener is closed here, once, whether or not accepting worked.
    let closed = listener.close()
    if closed.is_err() {
        io.eprintln("cannot close the listener")
        return 1
    }
    if accepted {
        0
    } else {
        1
    }
}

// Echo clients one at a time, optionally stopping after a fixed count.
// This loop demonstrates accepting and closing connections explicitly.
fn accept_clients[L: Acceptor](inout listener: L, clients: Option[UInt64]) -> Bool {
    var remaining = copy(clients)
    while remaining != .Some(0) {
        // `Accepted` holds the connection and the address of the client, and
        // the pattern takes both out of it as soon as `accept` succeeds.
        let Accepted { connection, address } = &listener.accept() else |error| {
            io.eprintln("cannot accept a client: {error}")
            return false
        }
        var open = connection
        echo(&open, address)
        // The connection is closed here, once, whether or not the echo worked.
        match open.close() { _ => () }
        remaining = match read remaining {
            Some(count) => .Some(count - 1),
            None => .None,
        }
    }
    true
}

// Send everything the client sent back to it. A client shuts down its side
// when it has sent everything, which is what ends `read_all`.
fn echo(inout connection: net.Connection, client: net.Address) {
    defer let arena = mem.Arena.open(mem.system(), size: 8192)
    let received = io.read_all_in(arena.handle(), &connection, max_bytes: 4096) else |failure| {
        io.eprintln("cannot read from {client}: {failure}")
        // The failure owns any bytes read before it, so it is released.
        failure.release()
        return
    }
    let _ = io.write_all(&connection, received.as_slice()) else |error| {
        io.eprintln("cannot echo to {client}: {error}")
        return
    }
    io.eprintln("echoed {received.length()} bytes to {client}")
}

fn send(port: UInt16, messages: Vec[Str]) -> UInt8 {
    var connection = net.connect(net.Address.loopback(port)) else |error| {
        io.eprintln("cannot connect to port {port}: {error}")
        return 1
    }
    let echoed = exchange(&connection, messages)
    // The connection is closed here, once, whether or not the exchange worked.
    let closed = connection.close()
    if closed.is_err() {
        io.eprintln("cannot close the connection")
        return 1
    }
    if echoed {
        0
    } else {
        1
    }
}

// Send the messages, one per line, and print what the server sends back. Report
// the first step that fails and answer whether every step worked.
fn exchange(inout connection: net.Connection, messages: Vec[Str]) -> Bool {
    defer var text = String.new()
    for read message in messages {
        let _ = io.line(message, &text) else |_| {
            io.eprintln("a message is too long to send")
            return false
        }
    }
    let _ = io.write_all(&connection, text.view().as_bytes()) else |error| {
        io.eprintln("cannot send: {error}")
        return false
    }
    // Shutting down writes tells the server nothing more is coming.
    let _ = &connection.shutdown_write() else |error| {
        io.eprintln("cannot finish sending: {error}")
        return false
    }
    // `read_text` reads until the server stops writing and checks that the
    // bytes are UTF-8; its error says which of the two failed.
    defer let echoed = io.read_text(&connection, max_bytes: 4096) else |error| {
        io.eprintln("cannot read the echo: {error}")
        return false
    }
    io.print(echoed.view()).is_ok()
}
```

Start the server in one terminal. Port 0 asks for any free port, and the
second number stops it after that many clients:

```
$ linea run tcp_echo.lin -- serve 0 1
listening on 127.0.0.1:64541
```

Send it two messages from another terminal, using the port it printed:

<!-- guide: unchecked a session with a server on a port the operating system chose -->
```
$ linea run tcp_echo.lin -- send 64541 hello "two words"
hello
two words
```

The server reports the echo and, having served its one client, stops:

<!-- guide: unchecked the log of the server in the other terminal -->
```
echoed 16 bytes to 127.0.0.1:64543
```

With the server gone, the same command reports the refusal and exits with
status 1:

<!-- guide: unchecked a session after the server has stopped -->
```
$ linea run tcp_echo.lin -- send 64541 hi
cannot connect to port 64541: Connect failed (ConnectionRefused) after 0 bytes; errno 61
```

A mistake on the command line prints the error and the help of the command it
is about, and exits with status 64. `cmd.report` hands `help_for_arguments` the
same arguments and the error; it reads the arguments again and stops where the
parse refused them. `send` without a message is a mistake in `send`, so the
help is that of `send`:

<!-- guide: unchecked a session at a terminal -->
```
$ linea run tcp_echo.lin -- send 64541
error: missing required argument 'message'
usage: tcp_echo send <port> <message>...

send messages to an echo server

arguments:
  <port>             server port to connect to
  <message>...       messages to send
```

An option `tcp_echo` does not declare, written before `send`, is refused before
`send` is read, so the help is that of `tcp_echo`, which lists its commands:

<!-- guide: unchecked a session at a terminal -->
```
$ linea run tcp_echo.lin -- --verbose send 64541 hi
error: unrecognized option '--verbose'
usage: tcp_echo <command>

Echo text over TCP

commands:
  serve <port> [clients]      listen for and echo connections
  send <port> <message>...    send messages to an echo server
```

### Bounding what a client can do

That server trusts its clients. It answers one at a time, so a client that
connects and says nothing, or sends a byte at a time, holds every client queued
behind it. The [bounded echo](../../examples/bounded_echo.lin) is the same
server and client with two limits added, and `net.serve` in place of the
accept loop:

- `set_deadline` bounds every read and write of the connection together. Its
  argument is a `time.Deadline`, a moment on the monotonic clock, and
  `time.Deadline.after(duration)` makes the one `duration` from now. Once it
  has passed, a read or write answers `TimedOut` without taking any waiting
  bytes and leaves the connection usable, so a client that sends a byte at a
  time cannot stretch it.
- A cap on the text a connection may send, past which nothing is echoed.

It also logs what happens, and reads lines through an `io.BufferedReader`
instead of reading until the client stops. The limits are a few lines at the top
of its connection handler:

<!-- guide: excerpt examples/bounded_echo.lin -->
```linea
    var bounded = connection
    &bounded.set_deadline(time.Deadline.after(bounds.session))
```

Run it the same way. It takes its port with a `--port` flag, and its log goes
to standard error with a timestamp:

<!-- guide: unchecked a session with a server on a port the operating system chose -->
```
$ linea run bounded_echo.lin -- serve --port 0 --connections 1
2026-10-06T16:46:16Z INFO listening address=127.0.0.1:64531
2026-10-06T16:46:22Z INFO echoed peer=127.0.0.1:64532 lines=2
```

<!-- guide: unchecked a session with a server on a port the operating system chose -->
```
$ linea run bounded_echo.lin -- send --port 64531 hello "two words"
hello
two words
```

`set_timeouts(read_ms:, write_ms:)` bounds something else: how long each
single read or send attempt may wait, however long the connection lives.
A stream that sends for an hour, each write prompt, needs that bound and no
deadline. When a connection has both, an operation ends at whichever comes
first.

### One deadline for a whole exchange

A deadline is absolute: it names the moment the work must be done by, not how
long one step may take. Made once, at the start of an exchange, it is passed
to every wait in it, and they all share its budget. Rust's and JavaScript's
socket APIs give each call a timeout of its own, so an exchange of three steps
with a one-second timeout each may take three seconds; with one deadline it
takes one.

`net.connect(address, deadline:)` gives up connecting when its deadline
passes, and `listener.accept_by(deadline)` gives up waiting for a client.
`time.never` is the deadline that never passes, and `connect` waits that long
unless told otherwise, as `accept` does. Each fails with an `io.IoError` whose
category is `TimedOut` (inside `net.NetError.Io` for `connect` and
`accept_by`), and a listener whose accept timed out keeps listening:
a client that connects later waits for the next accept. Here a client connects
with a deadline 100 milliseconds away and hands the same deadline to the
connection, so its read shares what is left of it:

```linea
import std.io
import std.mem
import std.net
import std.time

use io.Reader
use net.Accepted

fn main() -> Result[UInt8, io.IoError] {
    defer var listener = net.listen(net.Address.loopback(0)).unwrap()
    let address = listener.local_address().unwrap()

    // Nobody has connected yet, so this accept gives up once its deadline,
    // 50 milliseconds from now, has passed.
    match &listener.accept_by(time.Deadline.after(time.Duration.from_milliseconds(50))) {
        Ok(Accepted { connection, address: _ }) => connection.close()?,
        Err(Io(error)) => io.println("accept: {error.category}")?,
        Err(_) => io.println("accept failed")?,
    }

    // One deadline bounds the client's whole exchange: the connect, then
    // every read and write on the connection.
    let deadline = time.Deadline.after(time.Duration.from_milliseconds(100))
    defer var client = net.connect(address, deadline: deadline).unwrap()
    &client.set_deadline(deadline)
    let Accepted { connection, address: _ } = &listener.accept_by(deadline).unwrap()
    defer connection.release()

    // The server says nothing, so the read waits until the deadline passes.
    defer var buffer = mem.system().acquire(16).unwrap()
    match &client.read_some(&buffer, offset: 0, count: 16) {
        Ok(count) => io.println("read {count} bytes")?,
        Err(error) => io.println("read: {error.category}")?,
    }
    io.println("deadline passed: {deadline.expired()}")?
    .Ok(0)
}
```

```text
accept: TimedOut
read: TimedOut
deadline passed: true
```

A connection that is ready just as the deadline passes is accepted, not
dropped, and bytes that arrive just then are read. `deadline.remaining()`
answers how long is left, zero once it has passed, and `.None` for
`time.never`, which has no end to count to. `a.earlier(b)` is whichever of two
deadlines comes first, for a step that has a limit of its own but must still
finish when the whole exchange must.

A `time.Duration` stores nanoseconds in a `UInt64`. Use
`Duration.checked_from_seconds(value)` or `checked_from_milliseconds(value)`
when reading a user-supplied duration. Each answers an `Option[Duration]`
and refuses a length that cannot fit; the direct constructors trap on
overflow. A checked duration can still extend past the monotonic clock's
range, where `Deadline.after` answers `time.never`. Network and HTTP timeout
settings treat zero or an unrepresentable duration as no limit.

### Retrying until the deadline

A service that is still starting refuses connections for a moment, and a
client that waits for it tries again. Trying again at once floods the
service; a pause that doubles after each failure does not. `time.Backoff`
holds that schedule, and is given the deadline: `next_pause(deadline)` answers
the pause before the next attempt, and `.None` once the pause would end past
the deadline, since no attempt could start in time. The loop then stops while
it can still say why, instead of sleeping into the deadline:

```linea
import std.io
import std.net
import std.time

fn main() -> Result[UInt8, io.IoError] {
    // Listen on a free port and close it, so nothing listens there.
    let listener = net.listen(net.Address.loopback(0)).unwrap()
    let address = listener.local_address().unwrap()
    listener.close()?

    let deadline = time.Deadline.after(time.Duration.from_seconds(1))
    var backoff = time.Backoff.new(first: time.Duration.from_milliseconds(50), longest: time.Duration.from_seconds(1))
    var attempts: UInt64 = 0
    loop {
        attempts += 1
        match net.connect(address, deadline: deadline) {
            Ok(connection) => {
                connection.close()?
                io.println("connected after {attempts} attempts")?
                break
            },
            Err(error) => match &backoff.next_pause(deadline) {
                Some(pause) => time.sleep(pause),
                None => {
                    let reason = match error {
                        Io(failure) => failure.category,
                        _ => io.IoCategory.Other,
                    }
                    io.println("gave up after {attempts} attempts: {reason}")?
                    break
                },
            },
        }
    }
    .Ok(0)
}
```

```text
gave up after 5 attempts: ConnectionRefused
```

The attempts start 0, 50, 150, 350 and 750 milliseconds in. The next pause
would be 800 milliseconds and end past the one-second deadline, so the loop
gives up a quarter of a second early, with its reason. `backoff.reset()` starts
the pauses again from the first, as a loop that keeps a connection open does
after each success. The [wait for service](../../examples/wait_for_service.lin)
example is this loop as a tool, the kind a deployment script runs before it
starts a program that needs a database.

### Testing a timeout without waiting

A test of a timeout that waits for real is slow, and a race between bytes
arriving and a deadline passing goes one way on one run and the other way on
the next. `io.Simulation` runs a test against a virtual clock and an in-memory
network instead. Inside `&sim.run(...)`, `net.listen` and `net.connect` make
simulated sockets, `time.Instant.now()` reads the virtual clock, and a wait
moves that clock straight to the next thing that can happen: a delivery, or the
wait's own deadline. This test checks that a server gives up on a silent client
after thirty seconds, and takes no time doing it:

```linea
import std.io
import std.mem
import std.net
import std.testing
import std.time

use io.Reader
use net.Accepted
use net.Acceptor

// Wait at most `ms` milliseconds for the client's first byte, and say
// whether it came.
fn first_byte_arrives(inout connection: net.Connection, ms: UInt64) -> Bool {
    &connection.set_timeouts(read_ms: ms, write_ms: ms)
    var buffer = mem.system().acquire(1).unwrap()
    let arrived = &connection.read_some(&buffer, offset: 0, count: 1).is_ok()
    buffer.release()
    arrived
}

test "a silent client is given up on after thirty seconds" {
    var sim = io.Simulation.open(seed: 1).unwrap()
    let (arrived, waited) = &sim.run(
        |inout _| {
            var listener = net.listen(net.Address.loopback(80)).unwrap()
            let client = net.connect(net.Address.loopback(80)).unwrap()
            let Accepted { connection, address: _ } = &listener.accept().unwrap()
            var server = connection
            let started = time.Instant.now()
            let arrived = first_byte_arrives(&server, ms: 30000)
            let waited = started.elapsed()
            server.close().unwrap()
            client.close().unwrap()
            listener.close().unwrap()
            (arrived, waited)
        },
    )
    sim.close()
    testing.assert(!arrived, "a silent client sent a byte")?
    testing.assert_eq(waited, time.Duration.from_seconds(30), "the server waited other than 30 seconds")?
}
```

```text
ok    a silent client is given up on after thirty seconds

1 passed, 0 failed
```

`run` lends the simulation to its body, so the call is marked `&` and no other
task can run the same simulation meanwhile. It hands the
body a `world`, whose `advance` moves the virtual clock forward
by a duration, as a client that pauses would. The network's choices come from
the seed: `io.Simulation.open(seed: 7, network: io.Network { latency_ms = 20,
jitter_ms = 5, chunk_bytes = 3, ..io.Network.default() })` delivers each write
in chunks of up to three bytes, 20 to 25 milliseconds after it is sent, and
`sim.fingerprint()` digests every event of the run, so two runs with one seed
can be compared. Running with the same seed repeats the same deliveries at the
same virtual instants.

A simulation stops the program rather than let a run depend on the machine:
a simulated socket used outside a run of its simulation stops with `linea: a
simulated descriptor was used outside its simulation`, a real socket used
inside `run` with `linea: a real socket was used inside a simulation`.
Tasks started inside `run` inherit its simulated Io and run as fibers on its
one carrier; the seed chooses their scheduling as well as network events.
They can exchange session messages and wait on one another without a real
thread deciding the order. Join them during a run before closing the
simulation. Pending children can remain between runs on the same
operating-system thread. Rust's
`tokio::time::pause` and JavaScript's fake timers stop the clock the same way,
though neither simulates the network.

## An HTTP server

`std.http` answers HTTP/1.1 requests. You write **handlers** — functions that
take a request and return a response — and register them on a **router** with
a pattern. `http.listen_and_serve` opens a listener, accepts connections and
answers one request on each.

### The smallest service

Most services start from this: a few functions that each answer one kind of
request, a table that says which request goes to which function, and a `main`
that starts the server. Save it as `hello_http.lin`
([the example](../../examples/hello_http.lin) carries its tests and uses the
body transformation adapter and generated CLI help; the version here shows
explicit extraction and response construction before introducing adapters):

<!-- guide: check the server runs until it is stopped and the output is a curl session -->
```linea
// A small HTTP service with two routes.
// GET /health answers `ok`. POST /echo reads a JSON message such as
// `{"text":"hello"}` and answers it as `{"echo":"hello"}`. The service listens
// on 127.0.0.1 at the port its first argument names.
import std.env
import std.http
import std.io
import std.json
import std.mem
import std.net

// `Message` is the JSON object POST /echo expects. `json.Decode[A]` builds one
// from a document and refuses an object that lacks `text`, gives it the wrong
// kind of value, or has a field `Message` does not. `mem.Handle` is the memory
// that holds the text, and `Release` is what lets a `Message` free it.
@derive(Release, json.Decode[mem.Handle])
struct Message {
    text: String[mem.Handle],
}

// `Reply` is what POST /echo answers, and `json.Encode` writes it as the
// JSON object `{"echo":"hello"}`.
@derive(json.Encode)
struct Reply {
    echo: Str,
}

// A handler is a function from a request to an answer. `http.Request` and
// `http.Response` take their memory from the system allocator, so a handler
// needs no type parameter for it.
fn health(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    let _ = borrow incoming
    // The handler takes the request because every answer is built in the
    // memory the request came with: `http.text` puts the body there.
    http.text(request, "ok")
}

// A handler asks for what it reads by naming it as a parameter. `Message`
// implements `http.Extract`, so the router reads the JSON body into one before
// calling `echo`, and answers the request with the refusal when it cannot: 400
// for a body that is not JSON, and 422 naming the field for one that is not a
// `Message`. The router releases the message when `echo` returns.
impl http.Extract[mem.SystemAllocator] for Message {
    fn extract(request: http.Request) -> Result[Message, http.Error] {
        request.extract[http.Json[Message]]()
    }
}

// `http.Request` is a carrier, so the answer may borrow from the request, as it
// does from the message's text held in the request's memory.
fn echo(message: Message, request: http.Request) -> Result[http.Response, http.Error] {
    // `http.json` encodes the reply and answers with it.
    http.json(request, Reply { echo = message.text.view() })
}

// A route pairs a method and a path with a handler. `?` stops at a pattern
// the router refuses.
fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
    &router.route("GET /health", health)?
    &router.route("POST /echo", echo)
}

fn main() -> UInt8 {
    match port_argument() {
        Some(port) => serve(port),
        None => {
            io.eprintln("usage: hello_http PORT")
            64
        },
    }
}

// Read the first command-line argument as a port number. `?` returns `None`
// when there is no argument, and `parse` fails on text that is not a port.
fn port_argument() -> Option[UInt16] {
    let text = env.args().at(1)?
    match text.parse[UInt16]() {
        Ok(port) => .Some(port),
        Err(_) => .None,
    }
}

// A serving task's router. Registering a route can be refused, so the
// function answers with the router or with the reason, and releases the
// router it could not finish.
fn serving_router() -> Result[http.Router[()], http.RouteError] {
    var router: http.Router[()] = http.Router.new()
    match routes(&router) {
        Ok(_) => .Ok(router),
        Err(error) => {
            router.release()
            .Err(error)
        },
    }
}

fn serve(port: UInt16) -> UInt8 {
    io.eprintln("listening on http://127.0.0.1:{port}")
    // `listen_and_serve` opens the listener and answers many requests at once
    // until it fails. Each serving task builds its own router with
    // `serving_router`, so no router is reached by two tasks, and a task
    // whose router is refused ends serving before a connection is accepted.
    // One `else` handles a failure to listen, a refused route and a failure
    // while serving.
    let _ = http.listen_and_serve(net.Address.loopback(port), serving_router) else |error| {
        io.eprintln("{error}")
        return 1
    }
    0
}
```

Each handler is a function from a request to a `Result` of a response or an
error. A handler names what it reads as parameters: `echo` asks for a
`Message`, and because `Message` implements `http.Extract` the router reads the
JSON body into one before calling it. When the body cannot be decoded the
router answers the request itself, 400 or 422, and `echo` never runs. `health`
reads nothing, so it takes only the request. `routes` registers the two
handlers, and
`main` hands `serving_router` to `listen_and_serve`, which answers many
requests at once, each serving task with a router of its own, until it fails. The
program needs a port, so run it with `linea run hello_http.lin -- 8080` and ask
it things from another terminal:

```
$ curl -i http://127.0.0.1:8080/health
HTTP/1.1 200 OK
Content-Length: 2
Content-Type: text/plain; charset=utf-8

ok
$ curl -i -X POST -H "Content-Type: application/json" -d '{"text":"hello"}' http://127.0.0.1:8080/echo
HTTP/1.1 200 OK
Content-Length: 16
Content-Type: application/json

{"echo":"hello"}
$ curl -i -X POST -H "Content-Type: application/json" -d '{}' http://127.0.0.1:8080/echo
HTTP/1.1 422 Unprocessable Content
Content-Length: 27
Content-Type: text/plain; charset=utf-8

missing field at $["text"]
```

The server prints `listening on http://127.0.0.1:8080` to standard error and
runs until you stop it with Ctrl-C. The rest of this section builds on this
shape: other routes, shared state and logging.

### A first server

<!-- guide: check the server runs until it is stopped and the output is a curl session -->
```linea
import std.http
import std.io
import std.json
import std.net

// A handler takes what it reads and the request, and returns the answer.
// `http.Path[Str]` reads the route's one path value, `{city}`, and `.value` is
// the text. The answer may borrow from the request, as the city does, because
// `http.Request` is a carrier.
fn forecast(city: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, "Sunny in {city.value}.\n")
}

// A literal segment wins over `{city}`, so this answers `/forecast/today`.
fn today(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    let _ = borrow incoming
    http.text(request, "Today is sunny everywhere.\n")
}

// `derive(json.Encode)` writes a `Reading` as a JSON object.
@derive(json.Encode)
struct Reading {
    station: Str,
    celsius: Int64,
}

fn reading(station: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    if station.value.length() > 12 {
        return .Err(http.error(request, .BadRequest, "a station name has at most 12 letters"))
    }
    http.json(request, Reading { station = copy(station.value), celsius = 21 })
}

// `{rest...}` matches the rest of the path, slashes included.
fn archive(rest: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, "archived under {rest.value}\n")
}

fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
    &router.route(r"GET /forecast/{city}", forecast)?
    &router.route("GET /forecast/today", today)?
    &router.route(r"GET /stations/{station}", reading)?
    &router.route(r"GET /archive/{rest...}", archive)
}

// Each serving task builds its own router. Registering a route can be refused, so the
// function answers with the router or with the reason, and releases the
// router it could not finish.
fn serving_router() -> Result[http.Router[()], http.RouteError] {
    var router: http.Router[()] = http.Router.new()
    match routes(&router) {
        Ok(_) => .Ok(router),
        Err(error) => {
            router.release()
            .Err(error)
        },
    }
}

fn main() -> UInt8 {
    // The program chooses the address and how each serving task builds its
    // handler. `listen_and_serve` opens the listener and serves many requests
    // at once until it fails, then joins every serving task and closes the
    // listener, whichever way it stopped. One `else` handles a failure to
    // listen, a refused route and a failure to serve.
    let _ = http.listen_and_serve(net.Address.loopback(8080), serving_router) else |error| {
        io.eprintln("{error}")
        return 1
    }
    0
}
```

`listen_and_serve` takes the router, so the program no longer closes or
releases anything after the call. Its error says what stopped it: `Listen`
when the address could not be opened (a port another program holds, for
example), and `Serve` carries the `ServeError` that ended serving: `Accept`,
`Close`, `ArenaTooSmall` or `Memory`, or `Handler` when the function that
builds a serving task's handler returns a `Result` and it is `.Err`, as when
a task cannot open its database ([A guest book](12-a-guest-book.md#when-a-connection-cannot-be-opened)
shows one). Such an error must be `Owned` and `Isolated` and implement
`Release`, since it is moved from the task that met it to the caller, and the
server releases the error of a second failure while the other serving tasks
wait for it, so it may hold no end of a session that could wait on them. `http.serve` is the same loop for a
program that opens the listener itself. A service whose routes share state
serves through `listen_and_serve_with`, which keeps the state in an owning task
and returns it when serving ends ([Shared state](#shared-state)); a service
that shares nothing, like this one, calls `listen_and_serve`. Each request is served from memory that comes from the system
allocator; `http.listen_and_serve_in` takes another first
([Limits](#limits)).

### Asking the first server questions

Run it with `linea run weather.lin` and ask it things from another terminal:

```
$ curl -i http://127.0.0.1:8080/forecast/lisbon
HTTP/1.1 200 OK
Content-Length: 17
Content-Type: text/plain; charset=utf-8

Sunny in lisbon.
$ curl http://127.0.0.1:8080/forecast/today
Today is sunny everywhere.
$ curl http://127.0.0.1:8080/stations/harbour
{"station":"harbour","celsius":21}
$ curl -i http://127.0.0.1:8080/stations/a-very-long-station-name
HTTP/1.1 400 Bad Request
Content-Length: 38
Content-Type: text/plain; charset=utf-8

a station name has at most 12 letters
$ curl http://127.0.0.1:8080/archive/2026/09/25
archived under 2026/09/25
$ curl -i -X POST http://127.0.0.1:8080/forecast/lisbon
HTTP/1.1 405 Method Not Allowed
Content-Length: 19
Allow: GET, HEAD
Content-Type: text/plain; charset=utf-8

method not allowed
$ curl -i http://127.0.0.1:8080/radar
HTTP/1.1 404 Not Found
Content-Length: 10
Content-Type: text/plain; charset=utf-8

not found
```

### Handlers return responses

A handler's parameters name what it needs, and the router builds each one
from the request before it calls the handler:

<!-- guide: unchecked a signature without its body -->
```linea
fn forecast(city: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error]
```

The parameters take one of these shapes, and `route` accepts any of them:

- an optional first `inout state`, the application's state the next server
  shares; a handler that does not use the state leaves it out, and a router
  of any state takes it, as `today` and `health` show;
- up to six **extractors**, the values the handler reads, such as `city`
  ([Extractors](#extractors) lists them);
- the `request`, last when extractors precede it, because the answer is built
  in its memory. The router materializes the body once for those extractors.

A handler without extractors takes the request followed by
`inout incoming: http.RequestBody`. A raw route takes
`inout state`, the request, and that exclusive body argument too. Request
metadata stays copyable; body reads change one stream position and therefore
need `inout`. A handler that leaves the body untouched can write
`let _ = borrow incoming` and still name `incoming` in its contract. The server
drains unread bytes before serving the next request on that connection.

The handler returns either a response or an error. The extractors are read in
the order they are written, and the first one that refuses answers the request
with its error, so the handler never runs and the extractors already read are
released, last first. A handler is lent each extractor, so it reads one but
does not keep it: a handler that must own what it reads, or must act on a
refusal, takes the request and calls `request.extract[T]()` itself, and is
registered with `route_raw`, which takes a function of the state, request metadata and an exclusive
`inout` body.

A handler whose answer may borrow from an extractor as well as from the
request, such as one that holds a `Str` or an owned `String`, still writes no
`where` clause: `http.Request` is a carrier (chapter 6), so the compiler reads
the answer as living as long as the request. A handler whose answer comes from
an extractor instead writes the clause that says so.

`http.Request`, `http.Response` and `http.Error` take
their memory from the system allocator unless a type argument says otherwise,
so a handler names no allocator. Everything a handler builds lives in the
request's arena, so it releases nothing
([Memory](07-memory.md#one-arena-per-http-request) walks through why).

The response helpers each build one kind of answer:

| Helper | Answers with |
| --- | --- |
| `http.text(request, value)` | any `Display` value as `text/plain`, interpolations included |
| `http.html(request, value)` | any `Display` value as `text/html; charset=utf-8` |
| `http.redirect(request, status, location)` | a redirect with the status and `Location` header |
| `http.json(request, value)` | any `json.Encode` value as `application/json`; `@derive(json.Encode)` writes the encoder |
| `http.bytes(request, bytes)` | bytes already built in the request's arena |
| `http.status(request, .NoContent)` | a status with an empty body |
| `http.stream(request, write)` | a body `write` produces after the head is sent |
| `http.error(request, .BadRequest, message)` | an error: the status, with the message as a plain-text body |

A response can take extra headers with `&response.set_header(name, value)?`
before it is returned, and cookies with `&response.set_cookie(name, value)?`
([Cookies](#cookies)). `set_header` accepts any `Display` value. A page of HTML
is built with `http.html`, escaping any text a visitor supplied with
[`html.escaped`](08-text.md#escaping-text-for-html).

A handler that changes something in answer to a posted form usually answers
`303 See Other`, `http.Status.SeeOther`, with a `Location` header: the browser
then fetches that page with a `GET`, so reloading it does not post the form a
second time. `http.redirect` builds the redirect response:

```linea
import std.http
import std.io

// A posted form is answered with 303, so the browser fetches `/` next with a GET.
fn signed(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    let _ = borrow incoming
    http.redirect(request, .SeeOther, "/")
}

fn main() -> Result[UInt8, io.IoError] {
    // `http.TestExchange` holds the arena `serve` gives one request, and
    // `request` builds the request a client would send in it.
    defer let exchange = http.TestExchange.open()
    defer var sent = exchange.request("POST", "/sign").unwrap()
    // A function of a request and its body is a handler, and `send_to` hands
    // it the request as `serve` would, with `()` for the state it takes.
    var handler = signed
    var nothing = ()
    let response = &sent.send_to(&handler, &nothing).unwrap()
    let status = response.status()
    io.println("{status.code()} {status.reason()}, Location: {response.header("Location").unwrap()}")?
    .Ok(0)
}
```

```
303 See Other, Location: /
```

Errors travel with `?` like any other `Result`. The library's own failures —
a body that is not JSON, an arena that is full, a push that ran out of room —
convert into the `http.Error` whose status answers them (400, 422 or 500), so
a handler writes `?` and lets a bad input answer itself.

### Every request lives in an arena

[Memory](07-memory.md#one-arena-per-http-request) listed the four steps
`serve` takes for each request: carve an arena, read the request head into it, run
the handler, and rewind the arena. A router can be driven through the same
steps by hand, without a network, which is also how [Testing](10-testing.md#testing-a-server)
tests a handler:

```linea
import std.http
import std.io

// Everything this handler builds comes from `request.allocator()`, the
// request's arena, so it releases nothing.
fn receipt(item: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    var body = String.new_in(request.allocator())
    &body.append("Receipt\n")?
    Display.fmt("item: {item.value}\n", &body)?
    &body.append("paid: yes\n")?
    // `into_bytes` hands the body's bytes to the response.
    .Ok(http.bytes(request, body.into_bytes()))
}

fn main() -> Result[UInt8, io.IoError] {
    defer var router = http.Router.new()
    if &router.route(r"GET /receipt/{item}", receipt).is_err() {
        return .Ok(2)
    }
    // `serve` does this for every request: carve an arena, read the request
    // into it, run the handler, write the response, and rewind the arena.
    // Each pass of the loop opens an `http.TestExchange`, the arena of one
    // request, and releases it when the pass ends.
    // The router's state is `()`, so the loop passes its one value, `()`.
    var nothing = ()
    let paths = ["/receipt/tea", "/receipt/scones"]
    for path in paths {
        defer let exchange = http.TestExchange.open()
        defer var sent = exchange.request("GET", path) else |_| {
            return .Ok(1)
        }
        let response = &sent.send_to(&router, &nothing) else |_| {
            return .Ok(1)
        }
        // `text()` reads the held body as text.
        let body = response.text().unwrap()
        // `io.print` writes the text without adding a line break.
        io.print(body)?
    }
    .Ok(0)
}
```

```
Receipt
item: tea
paid: yes
Receipt
item: scones
paid: yes
```

`receipt` never names an allocator of its own: `request.allocator()` is the
arena, so the body, and the response `http.bytes` wraps around it, live there.
`body.into_bytes()` hands the finished `String`'s bytes to the response.
`Display.fmt("item: {item}\n", &body)?` writes an interpolated line into the
string ([Text](08-text.md#an-interpolation-is-a-value-not-a-str) explains why
an interpolation is written this way rather than passed to `append`).

The loop in `main` plays `serve`. `http.TestExchange.open()` opens the arena
`serve` gives one request, as large as `serve`'s limits allow, and
`exchange.request(method, target)` builds the request a client would send in
it, held to the same limits. `&sent.send_to(&router, &state)` runs the router on
it, as `serve` does for each connection: the router reads the request and the
body it was sent with. The request holds the body the handler reads, so it is
released like the exchange, here with `defer`. This router has no state, so the
loop passes `()`, the unit type's one value, from a `var`, because the state is
lent `inout`.
`response.text()` reads the body held in the arena as text, and `io.print`
writes that text without adding a line break. It answers an error for a
streamed body, which exists only as it is written, and for bytes that are not
UTF-8; `unwrap()` is right here because this router only holds text.

Releasing the exchange at the end of each pass protects every request the way
rewinding protected `first` in
[Memory](07-memory.md#rewinding-one-arena-used-again-and-again). Keep the last
receipt's text in a variable declared before the loop, and print it after:

<!-- guide: edit after 26 let paths = ["/receipt/tea", "/receipt/scones"] -->
```linea
    var last = ""
```

<!-- guide: edit 38 io.print(body)? -->
```linea
        last = body
```

<!-- guide: edit 40 .Ok(0) -->
```linea
    io.print(last)?
    .Ok(0)
```

```
error[O-Borrow]: this operation invalidates a place that a later observation still needs
  --> request_kept.lin:29:19
   |
29 |         defer let exchange = http.TestExchange.open()
   |                   ^^^^^^^^ keep this place available until the last use of its observation
41 |     io.print(last)?
   |              ---- the observation is still used here
error[O-Borrow]: this operation invalidates a place that a later observation still needs
  --> request_kept.lin:30:19
   |
30 |         defer var sent = exchange.request("GET", path) else |_| {
   |                   ^^^^ keep this place available until the last use of its observation
41 |     io.print(last)?
   |              ---- the observation is still used here
error[O-Borrow]: `response` ends while a value borrowing it is still used
  --> request_kept.lin:40:5
   |
39 |         last = body
   |                ---- borrowed here
40 |     }
   |     ^ `response` ends here
41 |     io.print(last)?
   |              ---- the observation is still used here
   |
   = help: keep the borrowing value inside the scope, or declare what it borrows outside it
```

The text lives in the exchange's arena and may view the request, so neither
can end while `last` is still read.
Inside `serve`, the same check means a handler cannot keep a request's text or
a response past the request it belongs to: the program would not compile.

### Router patterns

A pattern is a method and a path. Write it as a raw literal
([Text](08-text.md#raw-literals-text-exactly-as-written)) so the braces are the
router's, not an interpolation:

| Segment | Matches |
| --- | --- |
| `forecast` | exactly that segment |
| `{city}` | any one segment, percent-decoded |
| `{rest...}` | the rest of the path, slashes included |

A pattern without `{rest...}` matches its own path and nothing beneath it:
`GET /` answers the root alone, and `GET /static/` answers `/static/` but not
`/static/site.css`. To answer every path beneath one, end the pattern with
`{rest...}`: `GET /static/{file...}` answers `/static/site.css` and
`/static/css/print.css`, and `/static/` too, with an empty `file`.

When several patterns match, the most specific wins: at the first segment
where two patterns differ, a literal beats `{name}`, which beats `{name...}`.
That is why `/forecast/today` reached `today` although `{city}` matches it
too, and the order you register routes in does not matter. A path that matches
only under another method is answered 405 with an `Allow` header, and a path
nothing matches is answered 404, both without a handler of yours.
`&router.route(…)` refuses a malformed pattern with an `http.RouteError`, so
`routes` passes it up with `?`.

## Reading inputs, sharing state and logging

A real service reads more than the path, keeps something between requests, and
says what it did.

### A server that reads, remembers and logs

This server takes readings from weather stations; save it as `stations.lin`:

`stations.lin`:

<!-- guide: check the server runs until it is stopped and the output is a curl session -->
```linea
import std.http
import std.io
import std.json
import std.log
import std.mem
import std.net
import std.task

// `App` is the state every route shares: how many readings were recorded. The
// server answers many requests at once, so `http.listen_and_serve_with` keeps
// it in an owning task, which runs each call against it one at a time.
@derive(Release)
struct App {
    readings: UInt64,
}

// `Ctx` is what each serving task lends its routes on every request: a client
// of the task that owns the `App`, and a logger of its own.
@derive(Release)
struct Ctx {
    app: task.Client[App],
    logger: log.Logger[io.Descriptor],
}

// `Reading` is the JSON a station posts, such as `{"celsius":21,"sky":"clear"}`.
// `json.Decode[mem.Handle]` reads one from a JSON document, allocating the text
// of `sky` in `mem.Handle`, and `Release` frees that text.
@derive(Release, json.Decode[mem.Handle])
struct Reading {
    celsius: Int64,
    sky: String[mem.Handle],
}

// A `Reading` reads itself from the request's JSON body, so a handler can ask
// for one.
impl http.Extract[mem.SystemAllocator] for Reading {
    fn extract(request: http.Request) -> Result[Reading, http.Error] {
        request.extract[http.Json[Reading]]()
    }
}

// `Recorded` is the answer, such as `{"station":"harbour","sky":"clear","count":1}`.
@derive(json.Encode)
struct Recorded {
    station: Str,
    sky: Str,
    count: UInt64,
}

// `Station` names the station that sent a request, read from its
// `Authorization: Bearer <name>` header.
@derive(Release)
struct Station {
    name: Str,
}

// Any type becomes an extractor by implementing `http.Extract` for every
// allocator `P`. `extract` answers the value, or the error that answers the
// request instead. The name borrows the request's header, so it lives as long
// as the request, which is a carrier.
impl[P: Allocator] http.Extract[P] for Station {
    fn extract(request: http.Request[P]) -> Result[Station, http.Error[P]] {
        let header = request.header("Authorization").unwrap_or("")
        if header.slice(0, 7).unwrap_or("") != "Bearer " || header.length() == 7 {
            return .Err(http.error(request, .Unauthorized, "name the station with `Authorization: Bearer <name>`"))
        }
        let name = header.slice(7, header.length()).unwrap()
        .Ok(.{ name })
    }
}

// POST /readings records one reading. After the context, each parameter is an
// extractor: the station, then the reading. The router reads them in this
// order and answers the request with the first refusal. One call adds the
// reading and answers the new count, so two stations reporting at once are
// counted as two.
fn record(inout ctx: Ctx, station: Station, reading: Reading, request: http.Request) -> Result[http.Response, http.Error] {
    let count = ctx.app.call(|inout app: App| {
        app.readings += 1
        app.readings
    })
    ctx.logger.info("reading", log.field("station", station.name).and("celsius", reading.celsius))
    http.json(request, Recorded { station = copy(station.name), sky = reading.sky.view(), count })
}

// `derive(http.Params)` reads a struct from a query's `name=value` pairs.
// An `Option` field may be left out of the query.
@derive(http.Params, Release)
struct Outlook {
    days: Option[UInt64],
}

// GET /outlook?days=3 streams one line per day. The closure captures the
// checked `count` with `sink`, so it keeps the number after `outlook` returns.
fn outlook(query: http.Query[Outlook], request: http.Request) -> Result[http.Response, http.Error] {
    let count = copy(query.value.days).unwrap_or(3)
    if count > 7 {
        return .Err(http.error(request, .BadRequest, "the outlook covers at most 7 days"))
    }
    http.stream(request, [sink count] |inout body| write_outlook(count, &body))
}

fn write_outlook(days: UInt64, inout body: http.BodyWriter) -> Result[(), http.Error] {
    for day in 1..=days {
        Display.fmt("day {day}: sunny\n", &body)?
    }
    .Ok(())
}

// GET /stats reads the count `record` keeps in the state.
fn stats(inout ctx: Ctx, request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    let _ = borrow incoming
    let readings = ctx.app.call(|inout app: App| app.readings)
    http.text(request, "{readings} readings\n")
}

// `retains(router: greeting)` says the router keeps what `greeting` points at.
fn routes(inout router: http.Router[Ctx], greeting: Str) -> Result[(), http.RouteError] where retains(router: greeting) {
    &router.route("POST /readings", record)?
    &router.route("GET /outlook", outlook)?
    &router.route("GET /stats", stats)?
    // A route can be a closure, registered with `route_raw`. This one captures
    // a copy of `greeting`.
    &router.route_raw("GET /", [sink greeting = copy(greeting)] |inout _, request, inout _| http.text(request, greeting))
}

// A router holding the routes, or the reason one was refused. The annotation
// names what the routes take. A router that could not be finished is released
// before the reason is returned.
fn routed() -> Result[http.Router[Ctx], http.RouteError] {
    var router: http.Router[Ctx] = http.Router.new()
    match routes(&router, "Weather stations report here.\n") {
        Ok(_) => .Ok(router),
        Err(error) => {
            router.release()
            .Err(error)
        },
    }
}

fn main() -> UInt8 {
    let logger = log.to_stderr(minimum: .Info)
    // Each serving task builds its handler with this closure, given a client
    // of the task that owns the `App`: `http.with_state` lends the task's `Ctx`
    // to the router, `http.logged` logs the address the server listens on and
    // one line per request, and `http.with_request_ids` around it gives each
    // request an id, the one its client sent or a new time-ordered UUID, so
    // the id is in the response and in the logged line. Registering a route
    // can be refused, so the closure returns the `Result` of `routed`, whose
    // `map` turns a finished router into the handler, and a task whose router
    // is refused ends serving before a connection is accepted.
    let serving = [sink logger = copy(logger)] |app: task.Client[App]| -> where carries(app) {
        routed().map(
            [sink logger = copy(logger), sink app = copy(app)] |sink router: http.Router[Ctx]| {
                let ctx = Ctx { app = copy(app), logger = copy(logger) }
                http.with_request_ids(http.logged(copy(logger), http.with_state(ctx, router)))
            },
        )
    }
    // `listen_and_serve_with` keeps `App` in an owning task while serving and
    // hands it back when serving ends.
    let finished = http.listen_and_serve_with(net.Address.loopback(8080), serving, App { readings = 0 }) else |error| {
        logger.error("serving stopped", log.field("error", error))
        return 1
    }
    logger.info("stopped", log.field("readings", finished.readings))
    finished.release()
    0
}
```

### Trying the station server

Run it with `linea run stations.lin`. Each `curl` command below is followed by
what the server answers:

```
$ curl http://127.0.0.1:8080/
Weather stations report here.
$ curl -X POST -H 'Authorization: Bearer harbour' -H 'Content-Type: application/json' -d '{"celsius":21,"sky":"clear"}' http://127.0.0.1:8080/readings
{"station":"harbour","sky":"clear","count":1}
$ curl -i -X POST -H 'Content-Type: application/json' -d '{"celsius":21,"sky":"clear"}' http://127.0.0.1:8080/readings
HTTP/1.1 401 Unauthorized
Content-Length: 53
X-Request-Id: 01a0e2f7-c2ac-7e8e-9099-6f031600a35a
Content-Type: text/plain; charset=utf-8

name the station with `Authorization: Bearer <name>`
$ curl -i -X POST -H 'X-Request-Id: harbour-check-4' -H 'Authorization: Bearer harbour' -H 'Content-Type: application/json' -d '{"celsius":21}' http://127.0.0.1:8080/readings
HTTP/1.1 422 Unprocessable Content
Content-Length: 26
X-Request-Id: harbour-check-4
Content-Type: text/plain; charset=utf-8

missing field at $["sky"]
$ curl http://127.0.0.1:8080/stats
1 readings
$ curl 'http://127.0.0.1:8080/outlook?days=2'
day 1: sunny
day 2: sunny
$ curl -i 'http://127.0.0.1:8080/outlook?days=many'
HTTP/1.1 400 Bad Request
Content-Length: 77
X-Request-Id: 01a0e2f7-c325-7f29-893b-658c95e60af5
Content-Type: text/plain; charset=utf-8

cannot read query value "days" from "many": invalid decimal syntax at byte 0
```

While it runs, standard error shows what happened:

<!-- guide: unchecked the output of an edited or partial program -->
```text
2026-09-27T13:04:43Z INFO listening address=127.0.0.1:8080
2026-09-27T13:04:43Z INFO request method=GET path=/ request_id=01a0e2f7-c204-752e-9651-0c5ca6a3a450 status=200 bytes=30 duration=91µs
2026-09-27T13:04:43Z INFO reading station=harbour celsius=21
2026-09-27T13:04:43Z INFO request method=POST path=/readings request_id=01a0e2f7-c28f-7128-85d9-0ed99531985d status=200 bytes=45 duration=144µs
2026-09-27T13:04:43Z WARN request method=POST path=/readings request_id=01a0e2f7-c2ac-7e8e-9099-6f031600a35a status=401 bytes=53 duration=28µs error="the handler refused the request: name the station with `Authorization: Bearer <name>`"
2026-09-27T13:04:43Z WARN request method=POST path=/readings request_id=harbour-check-4 status=422 bytes=26 duration=37µs error="the handler refused the request: missing field at $[\"sky\"]"
2026-09-27T13:04:43Z INFO request method=GET path=/stats request_id=01a0e2f7-c2ee-76ca-8d3a-1fb190c192cf status=200 bytes=11 duration=25µs
2026-09-27T13:04:43Z INFO request method=GET path=/outlook request_id=01a0e2f7-c30b-7f28-9a17-953fa09f76b5 status=200 bytes=26 duration=27µs
2026-09-27T13:04:43Z WARN request method=GET path=/outlook request_id=01a0e2f7-c325-7f29-893b-658c95e60af5 status=400 bytes=77 duration=28µs error="the handler refused the request: cannot read query value \"days\" from \"many\": invalid decimal syntax at byte 0"
```

The rest of this section takes it apart.

### Extractors

An **extractor** is a type the router can read out of a request. A handler asks
for one by naming it as a parameter, one per input, and the router answers the
request with the refusal when an input cannot be read. If you know axum, these
are its extractors, named in the handler's signature as axum names them.

| Extractor | Reads | Refuses with |
| --- | --- | --- |
| `http.Path[T]` | the route's path values: one into a `Str` or a number, several into a struct | 400 when a value does not parse |
| `http.Query[T]` | the query, `?days=2`, into a struct that derives `http.Params` | 400 when a value does not parse, or a name appears twice |
| `http.Json[T]` | a JSON body into a `T` that derives `json.Decode[A]`, decoded into the request's arena | 415 when it is not sent as JSON, 400 when it is not JSON, 422 when it is not a `T` |
| `http.Form[T]` | a form body, `name=Ada&age=30`, into a struct that derives `http.Params` | 415 when it is not sent as a form, 400 when a value does not parse |
| a type of your own | whatever its `http.Extract` implementation reads | whatever its implementation answers |

For a handler that only transforms a body into a JSON reply, the route can
register `http.text_to_json(transform)` or `http.json_to_json(transform)`.
For text, the transform reads a `Str`; for JSON, its input implements
`json.Decode[mem.Handle[P]]` and `Release` for the router's arena parent `P`.
Its output implements both `json.Encode` and `Release`. The output can own
its storage or borrow the decoded input through a checked function contract.
The adapter serializes the output before releasing it, then releases the
input. Admission, body reads, UTF-8 and JSON refusals use the same checks as
`http.Json`, and a JSON transform does not prepare form fields.

`http.JsonTransform` gives an independent named callable and a callable
borrowing its decoded input a common endpoint interface with explicit `Input`
and `Output` types. A read-only transform object can implement the trait to
retain configuration. A captured anonymous closure's concrete type does not
implement this trait. The original `text_to_json` takes a function pointer,
so it accepts independent and input-borrowing functions and refuses capturing
closures. Both adapter wrapper types are opaque but can be returned by a
factory and passed to a router.

For a transform returning `Result[T, E]`, register `http.text_to_json_result`
or `http.json_to_json_result` with an explicit `on_error` function mapping
`E` to an HTTP `Status`. The mapper reads the error; the adapter releases it
on return. A success is serialized as JSON, and a domain failure produces
an HTTP error with the selected status. The fallible text adapter also accepts
a generic read callable with safely retained captures. Use an exhaustive
match in the mapper to select the status for each domain error. Transport and
decoding failures take their existing statuses before the transform runs.

The [Word Count Server](../../examples/word_count_server.lin) registers its
ordinary counting function directly through the adapter:

<!-- guide: excerpt examples/word_count_server.lin -->
```linea
fn serving_router() -> Result[http.Router[()], http.RouteError] {
    defer var router: http.Router[()] = http.Router.new()
    &router.route("POST /count", http.text_to_json(counted))?
    .Ok(router)
}
```

[Hello HTTP](../../examples/hello_http.lin) uses `@derive(http.Routes)` to
build a stateless router from its two annotated fields. The echo field holds
a `json_to_json` adapter whose reply borrows the decoded input.

<!-- guide: excerpt examples/hello_http.lin -->
```linea
alias CheckHandler = fn(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming)
alias ReplyHandler = http.JsonToJson[fn(message: Message) -> Reply where carries(message), borrows(message)]

@derive(http.Routes)
struct HelloService {
    @http.route("GET /health")
    check: CheckHandler,
    @http.route("POST /echo")
    reply: ReplyHandler,
}

fn serving_router() -> Result[http.Router[()], http.RouteError] {
    let service = HelloService {
        check = health,
        reply = http.json_to_json(echo),
    }
    http.Routes.router(service)
}
```

In tests, `&sent.send(&router)`
sends to a stateless router; use `send_to` when the test lends application state.
`http.expect_response` checks the returned response's status and can check
its text body and content type. `http.expect_handler_error` checks a handler's
refusal and optionally its message. `http.expect_request_error` consumes the
request-construction result to check a pre-dispatch refusal. A returned
response with an error status and a handler refusal stay distinct.

`http.Path`, `http.Query`, `http.Json` and `http.Form` wrap the value they
read, so a handler writes `query.value.days`. A type that implements
`http.Extract` itself is read straight into the parameter: `Reading` reads its
JSON body, so `record` takes `reading: Reading` and uses `reading.sky`. The
implementation is the one line `request.extract[http.Json[Reading]]()`, which
reads the wrapper and hands over what it holds. Each extractor must implement
`Release`, which the router calls after the handler returns; in the request's
arena that costs nothing, but the type does not know where it lives.

`derive(http.Params)` fills a struct field by field from values of the same
names: a field that implements `text.Parse`, such as a number, is parsed, a
`Str` is taken as sent, and an `Option` of either is `.None` when the request
leaves it out. `Outlook { days: Option[UInt64] }` is that. The [JSON echo
server](../../examples/http-json-echo/main.lin) reads a form with `http.Form`.
Use `@http.param(name: "page-size")` on a field named `size` to read
`page-size` from the request. The same spelling appears in error messages,
and the derive rejects two fields that claim it.

`Station` is an extractor of the program's own. Any type becomes one by
implementing `http.Extract` for every allocator `P`. `impl[P: Allocator]` is a
generic implementation: its brackets declare a type parameter for the whole
`impl`, as a generic function's do, so one block implements
`http.Extract[P]` for every `P` at once. `extract` looks at the
request and answers the value, or the `http.Error` that answers the request
instead. `Station` reads its name out of the `Authorization` header, and the
name points into the request, so it lives as long as the request does. A real service would check a token there; this one
trusts the name.

A handler that wants to read an input itself, to log a refusal before
answering it, say, registers with `route_raw`. Metadata extractors use
`request.extract[T]()` directly. For a body extractor, first call
`let ready = &incoming.materialize(request)?`, then `ready.extract[T]()`.
The materialized request views the body cache, which stays alive until the
response has been written. `request.extract[http.Path[UInt64]]()` returns the number itself,
where a parameter holds the `Path`, and `?` answers the request with the
refusal. The [calendar
export](../../examples/calendar-export/main.lin) does this.

### A typed HTTP service and its OpenAPI document

[Storage planning](../../examples/storage_plan.lin) uses one trait to describe
a service that stores data in 4096-byte chunks. The operation names become
the names a client calls and the operation IDs in the OpenAPI document.
The methods of `Disk` implement the calculations. A client can use
`StorageContract` and a documentation tool can use `StorageDescribe`
with just the trait and its types. Only the server needs the implementation
when it builds `StorageApi[Disk]`.

<!-- guide: excerpt examples/storage_plan.lin -->
```linea
@derive(http.Contract, http.Api, openapi.Describe)
pub trait Storage {
    /// Capacity in bytes for a fixed number of chunks.
    @http.get(path: r"/chunks/{count}/capacity")
    fn capacity(count: ChunkCount) -> UInt64

    /// Number of chunks required to store a file.
    @http.query(path: "/chunks")
    fn required(bytes: UInt64) -> UInt64

    /// Plan a transfer and report its unused space.
    @http.post(path: "/chunks")
    fn plan(transfer: Transfer) -> Plan where carries(transfer)
}
```

The router reads `count` from the path, `bytes` from the query string and
`transfer` from a JSON body. The path parameter must have the same name as
the method argument. The router checks the `ChunkCount` refinement before
calling `capacity`. A count of zero gives a 400 response.

Use literal ASCII segments in route patterns. For example, a client can
pass a title containing a space as a captured value. The reverse URL
builder escapes the value and the router decodes it before calling the
method. A tab in the pattern itself is invalid.

A GET can capture both arguments from the path. Each capture names its
argument in signature order. For example, a library can use this contract
to identify a book by shelf and title.

```linea
import std.http
import std.openapi

@derive(http.Api, openapi.Describe)
pub trait Library {
    @http.get(path: r"/shelves/{shelf}/entries/{title}")
    fn entry(shelf: UInt64, title: Str) -> UInt64
}
```

The client's `entry.target((UInt64(7), "a/b+c"))` produces
`/shelves/7/entries/a%2Fb%2Bc`. The router decodes each segment separately.
The OpenAPI document lists two required path values.

With just the first argument in the path, the second defaults to a query
parameter named after the argument. For example,
`fn size(id: UInt64, unit: Option[Str]) -> UInt64` on `/items/{id}/size`
accepts both `/items/7/size` and `/items/7/size?unit=bytes`. The client's
`size.target((UInt64(7), Option.None))` omits the query. The OpenAPI
operation lists the required integer path value and optional string query
separately.

For a service that updates application state, derive
`http.StatefulApi[Counter]` and put `inout state: Counter` first on each
method. The router supplies the state. The client and the document see
only the arguments that travel over HTTP.

<!-- guide: excerpt tests/construction_derive/http_stateful_api.lin -->
```linea
@derive(http.StatefulApi[Counter], openapi.Describe)
trait Meter {
    @http.patch(path: r"/meters/{key}")
    fn accumulate(inout state: Counter, @http.body amount: UInt64, key: UInt64, @http.query_param(name: "factor") factor: UInt64) -> UInt64

    @http.get(path: "/total")
    fn total(inout state: Counter) -> UInt64

    @http.query(path: "/scaled")
    fn scaled(inout state: Counter, factor: UInt64) -> UInt64

    @http.get(path: r"/adjusted/{factor}/{offset}")
    fn combined(inout state: Counter, factor: UInt64, offset: UInt64) -> UInt64

    @http.get(path: "/adjusted", header: "X-Offset")
    fn adjusted(inout state: Counter, offset: Option[UInt64]) -> UInt64

    @http.post(path: "/add")
    fn add(inout state: Counter, amount: UInt64) -> UInt64

    @http.patch(path: r"/scale/{factor}")
    fn scale(inout state: Counter, factor: UInt64, offset: UInt64) -> UInt64

    @http.get(path: r"/next/{amount}")
    fn next(inout state: Counter, amount: UInt64, bonus: Option[UInt64]) -> UInt64
}
```

The [meter example](../../tests/construction_derive/http_stateful_api.lin)
builds the router with `http.stateful_router[Counter, MeterStatefulApi[Counting]]()`
and sends requests to the same counter. Starting from 1, posting the JSON
number 4 to `/add` changes the total to 5. A subsequent request for
`/scaled?factor=3` returns 15. To serve the router, have the handler
factory passed to `http.serve` return `http.with_state(counter, router)`.
Each handler owns its own state. Use shared storage when all connections
need to see the same updates.

For a GET, use `header` or `cookie` to name a value outside the URL.
This contract binds the required edition number from an HTTP header and
the optional theme from a cookie.

```linea
import std.http
import std.openapi

@derive(http.Api, openapi.Describe)
pub trait Catalog {
    @http.get(path: "/edition", header: "X-Edition")
    fn edition(number: UInt64) -> UInt64

    @http.get(path: r"/items/{id}", cookie: "theme")
    fn item(id: UInt64, theme: Option[Str]) -> UInt64
}
```

The generated client sends `X-Edition: 42` for `edition(42)`. A call with
`(7, .Some("a+b c"))` for `item` sends `Cookie: theme=a%2Bb%20c`.
The reverse URL is `/items/7` in either case. The client omits the cookie
for `.None`. The server reports 400 for a missing or invalid edition.
OpenAPI lists the sources as `header` and `cookie` and marks only the
edition and path values as required.

For a mixed operation, bind each argument where it is declared.
The following method comes from the inventory contract. Its two path
captures use the names of the unannotated arguments.

<!-- guide: excerpt tests/construction_derive/http_bindings.lin -->
```linea
    @http.patch(path: r"/warehouses/{warehouse}/products/{sku}")
    fn update(
        warehouse: UInt64,
        sku: Str,
        @http.query_param(name: "notify") notify: Bool,
        @http.header(name: "X-Request-ID") request_id: Str,
        @http.cookie(name: "theme") theme: Option[Str],
        @http.body changes: Change,
    ) -> UInt64
```

The client takes the arguments as a tuple in declaration order. With
warehouse 3, SKU `a/b` and notifications enabled, its reverse target is
`/warehouses/3/products/a%2Fb?notify=true`. The request also carries the
request ID, the optional cookie and the JSON body. The router decodes
each input before calling the method. The same bindings determine the
parameter names, required flags and schemas in OpenAPI.

For more than eight arguments, the client groups consecutive values into
nested tuples. For example, a method taking nine path values and one query
value takes `((a, b), (c, d), (e, f), (g, h), (i, page))` on the client.
The service method still receives its ten arguments separately. The
[ten-argument example](../../tests/construction_derive/http_binding_arity.lin)
checks the target, dispatch and all ten documented parameters.

A repeated query value uses `@http.repeated(name: "tag")` on a vector.
The client writes one query pair per item. The router preserves the order
of the values, gives an empty vector when the name is absent, and rejects
the request if any item fails to decode. A single-value parameter rejects
duplicate pairs.

Use `http.PlainText` for a UTF-8 body that travels as `text/plain`.
The typed client sends the text without JSON quoting. The server checks
the media type before decoding the body. The client checks it again on
the response, and OpenAPI describes both bodies as strings.
For a JSON body the generated server expects one `Content-Type` header.
The default is `application/json`. Implement `http.EntityMedia` on the
body type to use a vendor media type ending in `+json`. The server accepts
an absent charset or a single UTF-8 charset. Conflicting headers, duplicate
charsets and malformed parameters produce 415. For a JSON success the typed
client makes the same check before decoding. A different media type produces
`OperationError.Transport(.MalformedResponse)` even if the bytes parse as JSON.

<!-- guide: excerpt tests/construction_derive/http_trait.lin -->
```linea
    @http.post(path: "/echo")
    fn echo(@http.body message: http.PlainText) -> http.PlainText

    @http.post(path: "/artifacts", status: 201)
    fn create(size: UInt64) -> http.WithHeader[UInt64, String[mem.SystemAllocator], http.Location]
```

The creation operation returns a JSON number with a required `Location`
header. The client returns the number in `value` and an owned string in
`header`. Both appear under the 201 response in the document.

To name another response header, declare a marker and use it as the
last type argument of `http.WithHeader`. This marker declares the same
wire name as `http.Location`.

<!-- guide: excerpt tests/construction_derive/http_bindings.lin -->
```linea
@derive(http.HeaderName)
@http.response_header(name: "Location")
struct CreatedLocation {}
```

Nest `http.WithHeader` to return several fields. The compiler compares
declared names without regard to case within each operation. Using both
`CreatedLocation` and `http.Location` in one response is a duplicate.
Different operations can use the same header. For a handwritten
`http.HeaderName` implementation, the operation checks the returned
name when it constructs the descriptor.

To use a different wire representation, put the format beside the value
type. This service sends an integer as the bytes of `count=7`.

<!-- guide: excerpt tests/construction_derive/http_registration_guards.lin -->
```linea
struct RawCount {}

alias VendorRecord = http.WireEntity[UInt64, RawCount]
```

The format implements `http.EntityFormat[UInt64]`. It supplies the media
type, the encoder, the decoder and the decoder's 422 refusal. Both sides
use those same functions for requests and responses. Its `json.Schema`
implementation describes the string on the wire. See the
[round-trip example](../../tests/construction_derive/http_registration_guards.lin).

List the decoder's additional refusal statuses in `refusals()`. If the
decoder returns a status outside the operation's contract, the adapter
answers 500. A format that declares 401 requires `@http.bearer` on the
method. The adapter includes the bearer challenge even when the token
passed verification and the decoder refused the body.

For a POST, PUT or PATCH with two unannotated arguments, the first matches the
captured path segment and the second is the JSON body. In the meter
example, `PATCH /scale/2` with the JSON number `1` multiplies the total
by 2 and adds 1. The client builds this request from `(UInt64(2), UInt64(1))`.
The document lists `factor` as a required path parameter and the offset
as a required JSON request body.

A DELETE can take no arguments for a literal path or bind several path
values. For example, a method with
parameters `shelf` and `title` can bind
`@http.delete(path: r"/shelves/{shelf}/entries/{title}")`. Put captures
in signature order. The client takes a pair, and the document lists
both path parameters.

OpenAPI describes the operations in a form that tools can read. The document
gives the path parameter its inclusive bounds of 1 and 1000000. The JSON
schemas use the names the codecs read and write. The request uses
`byteCount` and the response uses `paddingBytes`, even though the Linea
fields are `byte_count` and `padding_bytes`. The GET and POST operations
on `/chunks` share one path entry.

To require a bearer token on a generated route, put `@http.bearer` on
the method. Supply `authorize: .Some(verify)` to `router()` or
`http.serve_api`, where `verify` accepts the token as a `Str` and returns
a `Bool`. A missing verifier prevents installation. A missing or rejected
credential gives 401 with a `WWW-Authenticate: Bearer` challenge before
the server decodes any arguments. A domain error mapped to 401 also
requires this protection. For a variant annotated with
`@http.failure_code(401)`, the compiler points to the code if the
method lacks `@http.bearer`. A mapping supplied by a function is
checked when the operation is constructed.

<!-- guide: excerpt tests/construction_derive/http_bindings.lin -->
```linea
    @http.bearer
    @http.get(path: "/private")
    fn private_count() -> UInt64
```

Pass `credential: .Some(http.ScopedBearer.new(origin, token))` to the
generated client's `request` or `send` method. The credential must match
the target origin. Plaintext requires an explicit opt-in. OpenAPI picks
up the requirement directly from this operation.

When middleware checks bearer tokens, put `@openapi.bearer` on each
protected method. The document lists `bearerAuth` under
`components.securitySchemes` and references it in those operations.
Authentication still belongs to the service or its middleware.

The document writes named record schemas in `components.schemas` and
links to them with `$ref`. The component name uses the type's qualified
name, its type arguments and the direction. For example, `Plan.Output`
identifies the response even if a field's documentation changes.
For a record whose decoder accepts legacy field names, the input and
output schemas differ. The exporter keeps those contracts separate.

A method can return `Result[Plan, E]` when the service has a domain error.
Use one `Result` layer for the domain failure. The descriptor rejects
nested results because both layers would send the same kind of error.
Give `E` a JSON codec and implement `http.DomainFailure` to choose its
failure status. The server writes the domain error as
`application/vnd.linea.domain-error+json`, and OpenAPI lists that media type
for the failure response. The client checks both the status and the media
type before decoding the error. If the router rejects an invalid path with
the same status, the outer call returns `OperationError.Status`. The domain
result is inside the result of the HTTP call. A connection failure or an
unreadable body fails the outer call. A JSON success defaults to 200. For a creation
operation, specify `status: 201` on `@http.post`.

For a tagged JSON enum with several possible statuses, derive
`http.FailureMapping` and annotate each variant with `@http.failure_code`.

<!-- guide: excerpt tests/construction_derive/http_trait.lin -->
```linea
@derive(Release, json.Encode, json.Decode[mem.SystemAllocator], json.Schema, http.FailureMapping)
@json.tagged
enum InvalidArtifact {
    @http.failure_code(409)
    Stale(UInt64),
    @http.failure_code(400)
    Invalid(UInt64),
    @http.failure_code(409)
    Conflict(UInt64),
}
```

Two variants here share 409. OpenAPI uses `oneOf` for their two wire shapes.
The client checks that the decoded variant matches the response status.
If a malformed path and a domain error can both return
400, the same OpenAPI response lists the plain-text refusal and the tagged
JSON error under separate media types. The document also lists failures the
HTTP adapter can produce on its own. A JSON body adds 413 for a size limit,
415 for an unsupported media type and 422 for a value of the wrong shape.
These responses have plain-text bodies. A malformed JSON document returns
400.

For a deletion that has no response body, return `http.NoContent` from the
method. The server answers 204, the client skips JSON decoding, and the
OpenAPI response has a description without a `content` entry.

<!-- guide: excerpt examples/storage_plan.lin -->
```linea
fn document(yaml: Bool = false) -> Result[String[mem.SystemAllocator], openapi.Error] {
    defer let spec = openapi.generate[StorageDescribe](title: "Storage planning", version: "1.0.0")?
    if yaml {
        return spec.yaml()
    }
    spec.json()
}
```

`openapi.generate` builds a typed `Document`. You can inspect its operations
with `spec.operations()` or add another service with `Document.add` before
serializing it with `spec.json()`. The view borrows the document. If an
operation conflicts, the entire addition fails and the earlier services
keep their routes. The server builds the document once when you pass `--docs`.
The `openapi.docs` helper owns the rendered bytes. Its `view()` lends them
to `http.serve_api` for the lifetime of the server.
Without `--docs`, the server exposes only the application routes.

Start the service on loopback with the specification enabled.

```sh
linea run examples/storage_plan.lin -- --port 8080 --docs
```

In a second terminal, run these commands.

```sh
curl -fsS http://127.0.0.1:8080/openapi.json
curl -fsS 'http://127.0.0.1:8080/chunks?bytes=4097'
curl -fsS -H 'Content-Type: application/json' -d '{"byteCount":4097}' http://127.0.0.1:8080/chunks
```

The query returns `2`. The POST returns `{"chunks":2,"paddingBytes":4095}`.
A client can also build the query target without spelling the URL itself.
The [example's test](../../examples/storage_plan.lin) sends that target
through the router and checks the result.

<!-- guide: excerpt examples/storage_plan.lin -->
```linea
test "the typed client targets the same query as the router" {
    let api: StorageContract = http.Contract.contract()
    defer http.Contract.release_contract(api)
    defer let target = api.required.target(UInt64(4097)).unwrap()
    testing.assert_eq(target.view(), "/chunks?bytes=4097", "query encoding changed")?
    defer let spec = document().unwrap()
    defer var routes = router(spec.view()).unwrap()
    defer let exchange = http.TestExchange.open()
    defer var sent = exchange.request("GET", target.view()).unwrap()
    http.expect_response(&sent.send(&routes), .Ok, body: .Some("2"))
}
```

For a build that checks the public contract or generates a client, export
the same document without opening a socket.

```sh
linea run examples/storage_plan.lin -- --export-openapi > openapi.json
linea run examples/storage_plan.lin -- --export-yaml > openapi.yaml
```

A standalone exporter needs only the service trait and its description.
The `std.openapi.exporter` command handles the arguments and writes a new
file when you pass `--output`. Omit the path to write to standard output.
The optional `--yaml` switch selects YAML. The summary and tags below
appear on the operation in both formats.

<!-- guide: check the export command needs a title and version -->
```linea
import std.openapi
import std.openapi.exporter
import std.http

@derive(openapi.Describe)
trait Catalog {
    @openapi.details(summary: "Inventory", tags: ["products"])
    @http.get(path: "/items")
    fn list() -> UInt64
}

fn main() -> Result[UInt8, exporter.Error] {
    exporter.run[CatalogDescribe]()
}
```

The example serves the specification alone. For an interactive reference,
bundle Scalar's browser script alongside your application and pass
`ui: .Some(openapi.scalar(embed("scalar.js")))` to `openapi.docs`. With
the default paths, `/docs` loads `/docs/scalar.js` and reads
`/openapi.json` from the same server. The application supplies the script,
so the page can load offline. Set `path` and `spec_path` on `openapi.docs`
and `script_path` on `openapi.scalar` to customize the URLs. The page uses
the same URLs the router publishes. A custom `http.UiAssets` can supply a
fixed `http.UiPage.Html` or a `http.UiPage.Render` function that accepts
both paths. If any route conflicts, the router publishes none of the new
documentation routes.

### Percent-encoding text for a URL

A path segment, a query value and a cookie can each hold only some
characters: a space, `/`, `?`, `&` or `é` in a title would end the segment or
the value early, or not be sent at all. Percent-encoding writes such a byte as
`%` and two hexadecimal digits, so `Zoë` becomes `Zo%C3%AB`.
`http.percent_encoded(text)` writes every byte but the ASCII letters, digits,
`-`, `.`, `_` and `~` that way, which is safe in all three places; like
`html.escaped`, it is interpolated and allocates nothing. `http.percent_decode`
reads the text back into a `String`, and `percent_decode_in(allocator, text)`
into one from another allocator, such as `request.allocator()`:

```linea
import std.http
import std.io

fn main() -> Result[UInt8, io.IoError] {
    let title = "Zoë & friends: 100%"
    // Every byte but letters, digits, `-`, `.`, `_` and `~` becomes `%XX`, so
    // the whole title fits in one path segment.
    io.println("/notes/{http.percent_encoded(title)}")?

    // Decoding reads each `%XX` back as its byte. A `+` stays a `+`.
    defer let decoded = http.percent_decode("Zo%C3%AB%20%26%20friends+more").unwrap()
    io.println(decoded.view())?

    // A `%` that is not followed by two hexadecimal digits is refused.
    match http.percent_decode("100%") {
        Ok(text) => text.release(),
        Err(error) => io.println("refused: {error}")?,
    }
    .Ok(0)
}
```

```
/notes/Zo%C3%AB%20%26%20friends%3A%20100%25
Zoë & friends+more
refused: the % at byte 3 is not followed by two hexadecimal digits
```

Decoding refuses rather than guesses: a `%` without two hexadecimal digits
after it is `PercentError.Escape`, since no encoder writes one, and bytes that
are not UTF-8 once decoded are `PercentError.Encoding`, since the result is
text. Propagated with `?` in a handler, either answers 400, because the text
came from the client. A `+` means a space only in an HTML form's encoding,
which the query and a form body use and which `http.Query` and `http.Form`
decode for you; in a path or a cookie `+` is itself, so `/notes/C++` names
`C++`, and `percent_decode` keeps it. The router decodes path values with the
same routine.

### Cookies

A browser sends the cookies it holds in a `Cookie` header, `theme=dark;
visits=3`, and a server sets one with a `Set-Cookie` header on a response.
`request.cookie(name)` returns the value of the cookie with that name, decoded
into the request's arena, or `None`; `?` passes on the error when the arena is
full. `request.cookies()` walks every `name=value` pair in the order they
arrived, borrowing the request and allocating nothing, with each value exactly
as the browser sent it. Names are case-sensitive, whitespace around a pair is
ignored, a pair that is not `name=value` is skipped without hiding the others,
and quotes around a value are dropped.

`&response.set_cookie(name, value, ...)?` adds a `Set-Cookie` header. Its
attributes are named arguments, each left out unless given: `path` and `domain`,
`max_age` in seconds, `expires` as a `time.Timestamp`, `secure`, `http_only`
and `same_site` (`.Strict`, `.Lax` or `.Unrestricted`, which sends
`SameSite=None`). `clear_cookie(name, path:, domain:, secure:)` asks the
browser to delete one, as the second program below shows.

```linea
import std.http
import std.io

fn main() -> Result[UInt8, io.IoError] {
    defer let exchange = http.TestExchange.open()
    defer var sent = exchange.request("GET", "/").unwrap()
    &sent.add_header("Cookie", "theme=dark; visits=3").unwrap()
    let request = sent.request()

    // `cookie` finds one cookie by name; `cookies` walks them all.
    io.println("theme: {request.cookie("theme").unwrap():?}")?
    io.println("lang: {request.cookie("lang").unwrap():?}")?
    for pair in request.cookies() {
        io.println("{pair.name} = {pair.value}")?
    }

    var response = http.text(request, "ok").unwrap()
    &response.set_cookie("visits", "4", path: "/", max_age: .Some(3600), http_only: true, same_site: .Some(.Lax)).unwrap()
    io.println(response.header("Set-Cookie").unwrap())?

    // A name must be an HTTP token, so one holding a space is refused.
    match &response.set_cookie("full name", "Ada") {
        Ok(_) => io.println("accepted")?,
        Err(error) => io.println("refused: {error}")?,
    }
    .Ok(0)
}
```

```
theme: Some("dark")
lang: None
theme = dark
visits = 3
visits=4; Path=/; Max-Age=3600; SameSite=Lax; HttpOnly
refused: the cookie name must be an HTTP token: ASCII letters, digits and !#$%&'*+-.^_`|~, with no space, `=`, `;` or other separator
```

A value may hold any text. A cookie value can carry only some ASCII bytes, so
`set_cookie` writes the value [percent-encoded](#percent-encoding-text-for-a-url)
and `cookie` decodes it: a name with a space, an `ë` or a `<` comes back as it
went in.

```linea
import std.http
import std.io

fn main() -> Result[UInt8, io.IoError] {
    defer let exchange = http.TestExchange.open()
    defer var signing = exchange.request("POST", "/sign").unwrap()
    var response = http.text(signing.request(), "signed").unwrap()
    &response.set_cookie("name", "Zoë Lovelace <b>", path: "/").unwrap()
    let header = response.header("Set-Cookie").unwrap()
    io.println(header)?

    // The browser sends back the pair before the first `;` on the next visit.
    let (pair, _) = header.split_once("; ").unwrap()
    defer var visit = exchange.request("GET", "/").unwrap()
    &visit.add_header("Cookie", pair).unwrap()
    let name = visit.request().cookie("name").unwrap().unwrap()
    io.println("welcome back, {name}")?
    .Ok(0)
}
```

```
name=Zo%C3%AB%20Lovelace%20%3Cb%3E; Path=/
welcome back, Zoë Lovelace <b>
```

A cookie `set_cookie` wrote always decodes. One whose value holds a `%`
without two hexadecimal digits after it, or bytes that are not UTF-8 once
decoded, was written by another program on the domain or changed by the
client, and `cookie` reads it as `None`. The browser keeps sending such a
cookie until it expires, so refusing the request would lock the visitor out;
read as absent, the handler takes the path a first visit takes, and its next
`set_cookie` replaces the cookie. `cookies()` still shows the value as sent,
and `http.percent_decode` reports what is wrong with it.

`set_cookie` refuses a cookie that would be sent malformed rather than send it,
with a `CookieError`: a name that is not an HTTP token, a path that does not
start with `/` or holds a space, `;`, a control byte or anything outside ASCII
(percent-encode it), and a domain that is not letters, digits, hyphens and
dots. It also refuses what
browsers would silently discard: `SameSite=None` without `secure`, an `expires`
before 1601, a name starting with `__Secure-` without `secure`, and a name
starting with `__Host-` without `secure`, with a `domain`, or with a `path`
other than `/`. Because a handler's own mistake is not the client's, `?`
answers 500 for it. Set `http_only` on a cookie scripts do not need to read,
and `secure` on any cookie that matters over HTTPS.

A browser deletes a cookie only when the clearing header names the same `path`
and `domain` the cookie was set with, and it deletes a `__Secure-` or `__Host-`
cookie only through a `secure` header. A `__Host-` name is the safest choice
for a session: no other subdomain can set a cookie of that name for yours. A
handler that signs a visitor out clears both of its cookies:

```linea
import std.http
import std.io

fn main() -> Result[UInt8, io.IoError] {
    defer let exchange = http.TestExchange.open()
    defer var sent = exchange.request("POST", "/logout").unwrap()
    let request = sent.request()

    // The theme cookie was set with `path: "/app", domain: "example.com"`.
    var forget_theme = http.text(request, "signed out").unwrap()
    &forget_theme.clear_cookie("theme", path: "/app", domain: "example.com").unwrap()
    io.println(forget_theme.header("Set-Cookie").unwrap())?

    // A `__Host-` cookie is cleared only by a secure header with the path /.
    var end_session = http.text(request, "signed out").unwrap()
    match &end_session.clear_cookie("__Host-session", path: "/") {
        Ok(_) => io.println("accepted")?,
        Err(error) => io.println("refused: {error}")?,
    }
    &end_session.clear_cookie("__Host-session", path: "/", secure: true).unwrap()
    io.println(end_session.header("Set-Cookie").unwrap())?
    .Ok(0)
}
```

```
theme=; Path=/app; Domain=example.com; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT
refused: a cookie named __Secure- must be secure, and one named __Host- must also have the path / and no domain
__Host-session=; Path=/; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Secure
```

The [welcome-back server](../../examples/welcome_back.lin) counts a browser's
visits in a cookie and shows the visitor's name with
[`html.escaped`](08-text.md#escaping-text-for-html).

### Handlers over another allocator

Every request lives in an arena of its own, carved from a parent allocator
`P`. `http.Request`, `http.Response` and `http.Error` default `P` to
`mem.SystemAllocator`, so the handlers above serve requests whose arenas come
from the system. A handler for a server whose parent is another allocator, or
a handler that must serve any parent, writes `P` as a type parameter and
passes it to each of the three, as a library would. Such a handler takes the
state and the request and is registered with `route_raw`, because `route` takes a
function whose types are settled and a generic function is not a value until
its `P` is. A decoded type that holds text names its allocator in the same way,
as `Note[mem.Handle[P]]` for a generic handler and `Note[mem.Handle]` for the
system one. The handlers of this program have no type parameter, so `route`
registers them by name:

```linea
import std.http
import std.io
import std.json
import std.mem

@derive(Release, json.Decode[mem.Handle])
struct Note {
    text: String[mem.Handle],
}

impl http.Extract[mem.SystemAllocator] for Note {
    fn extract(request: http.Request) -> Result[Note, http.Error] {
        request.extract[http.Json[Note]]()
    }
}

fn health(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    let _ = borrow incoming
    http.text(request, "ok")
}

fn echo(note: Note, request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, note.text.view())
}

fn main() -> Result[UInt8, io.IoError] {
    var router = http.Router.new()
    defer router.release()
    if &router.route("GET /health", health).is_err() {
        return .Ok(2)
    }
    if &router.route("POST /echo", echo).is_err() {
        return .Ok(2)
    }
    defer let exchange = http.TestExchange.open()
    var nothing = ()
    defer var sent = exchange.request("POST", "/echo", body: r#"{"text": "hello"}"#, content_type: "application/json") else |_| {
        return .Ok(1)
    }
    let response = &sent.send_to(&router, &nothing) else |_| {
        return .Ok(1)
    }
    io.println(response.text().unwrap())?
    .Ok(0)
}
```

```
hello
```

`health` and `echo` have no type parameter, and `Note` reads itself, so the router
reads the body into one before it calls `echo`. The same handler written for any parent is
`fn health[P: Allocator](inout _: (), request: http.Request[P], inout incoming: http.RequestBody[P]) -> Result[http.Response[P], http.Error[P]] where carries(request), borrows(incoming), retains(incoming: incoming)`:
inside a declaration with its own allocator parameter, a type that leaves the
allocator to its default is refused with `[T-DefaultedAllocator]`, so a generic
handler writes `P` in each of them
([Memory](07-memory.md#the-allocator-is-part-of-the-type)).

### Shared state

`App` is the **state**: the count of readings. The server answers many
requests at once, each on one of its serving tasks, so no route may hold the
count itself: two routes adding to it at the same moment would lose one.
`http.listen_and_serve_with(address, serving, App { readings = 0 })` starts an
owning task that holds the `App`, and gives `serving` a `task.Client[App]` for
each serving task. A route reaches the count through the client's `call`,
which runs the closure it is given on the owning task, against the `App`, one
call at a time, and returns what the closure answers. So `record` adds a
reading and reads the new count in one call, and `stats` reads it, with no
global variable and no lock. The compiler holds this to the language's
promise: a closure given to `call` runs on another thread, so it must own
everything it captures (`Owned`), and a value that views the request has to be
copied into one of its own first.

`Ctx` is what each serving task lends its routes on every request: the client
and a logger of its own. `http.with_state(ctx, router)` lends it, as
`inout ctx`, to the route that answers. The annotation `http.Router[Ctx]` on
the router names what its routes take, and `Router.new()` makes it. A route
that does not use it leaves it out, like `outlook`, and the router lends it
only to the routes that ask. Leave the annotation out and `Router.new()` makes
a `Router[()]`, whose routes take nothing: registering `record` on it is a
mismatch, and its help says that `Router.new()` left `S` to its default `()`.

The state is released on a failure, so it may hold something that must be
settled, such as a vector from `mem.system()` or a database connection. When
serving ends normally `listen_and_serve_with` joins every serving task, closes
the owning task and returns the state, as the last lines of `main` do to log a
final count, and the program releases it. A service that shares nothing calls
`http.listen_and_serve` with a function that builds each task's handler, as
the first server does. Either one serves one connection at a time when it is
given `policy: .Sequential`: a single serving task builds one handler with the
same function and answers every connection in turn, on the caller's Io.
All serving wrappers accept `on:` to select where new workers and owning tasks
start. For example, open `io.Loop.open(carriers: 2)` once and pass its Io as
`on:` to `listen_and_serve` to run its workers as fibers. The default
`.Threads(128)` still limits concurrent workers. The dispatcher stays on the
calling task's Io with either policy; to put it on a loop too, start the
calling task on that loop. `.Sequential` keeps its
handler and dispatcher inline on the caller's Io; passing `on:` changes only
any owning tasks that are started.

A route can be a closure instead of a named function, registered with
`route_raw`, which takes a function of the state, request metadata and an exclusive body: `GET /` is
`[sink greeting = copy(greeting)] |inout _, request, inout _| http.text(request, greeting)`.
The router keeps the closure for as long as it lives and calls it for reading,
so its captures are fixed configuration, such as this greeting; they may hold
nothing that must be released. A count that changes belongs in the state.
Because the router keeps a copy of the `greeting` view, `routes` says so with
`where retains(router: greeting)` ([Borrowing](06-borrowing.md#retains--i-am-putting-it-inside-something-of-yours)).

### Reading an upload without keeping it

A raw handler receives the request metadata and an exclusive body. It can
implement `io.Reader`'s normal read loop with a fixed buffer, so the upload
need not fit in the request arena. Each read advances the same body position;
zero means the declared body has ended, and a truncated upload or a timeout is
an error. This handler counts the bytes without collecting them:

```linea
import std.http
import std.io
import std.testing

use io.Reader

fn count(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    var buffer = request.allocator().acquire(4096)?
    var total: UInt64 = 0
    loop {
        let got = &incoming.read_some(&buffer, offset: 0, count: 4096)?
        if got == 0 {
            break
        }
        total += got
    }
    http.text(request, "{total} bytes")
}

test "an upload is counted without collecting it" {
    defer let exchange = http.TestExchange.open()
    defer var sent = exchange.request("POST", "/count", body: "hello").unwrap()
    var handler = count
    var nothing = ()
    let response = &sent.send_to(&handler, &nothing).unwrap()
    testing.assert_ok_eq(response.text(), "5 bytes", "the upload length changed")?
}
```

```
ok    an upload is counted without collecting it

1 passed, 0 failed
```

The test sends `count` a request whose body is `hello`, built in an
`http.TestExchange` as [Testing](10-testing.md#testing-a-server) shows: a
function of a request and its body is a handler, so `send_to` hands it the
request from a `var`, with `()` for its state. Register this shape with
`route_raw` by adding its leading `inout state` parameter. A route that wants the whole body instead calls
`&incoming.read_all(request)` for bytes or `&incoming.text(request)` for UTF-8
text. These calls cache the remaining body; bytes already consumed by `read_some`
are excluded. Repeated calls return the same cached view. `&incoming.materialize(request)` returns request metadata viewing that
cache, so existing JSON and form extractors can read it. A response may view
the cached body, so keep `incoming` alive until the response is written.

### Streaming

`outlook` answers with a **streamed** body. `http.stream(request, write)`
sends the head straight away, then calls `write` with an `http.BodyWriter`,
which is a `Writer`, and sends what it writes as it writes it. Use it for a
body larger than the request's arena, such as a generated report, or for one
that arrives over time. `write` is a closure here, `[sink count] |inout body|
write_outlook(count, &body)`: the handler checks `count` first, refusing more
than seven days with a 400 before anything is sent, and the closure carries the
checked number into the body. If `write` fails partway, the server resets the
connection, so the client cannot mistake half a body for a whole one. The
closure lives in the request's arena with the rest of the response, so it too
may capture nothing that must be released.

#### A body that arrives over time

What `write` produces is buffered and sent 4 KiB at a time. A body that paces
itself — a line now, the next a second later — calls `body.flush()` to send
each line before it waits. The [countdown server](../../examples/countdown-server/main.lin)
counts down to a launch this way. Its handler converts the path number to a
refined countdown, preserving the HTTP error message if the value is out of
range. Only a checked countdown reaches the streaming body:

<!-- guide: excerpt examples/countdown-server/main.lin -->
```linea
// `http.Path[UInt64]` reads the route's only path value, `{seconds}`, as a
// number before `countdown` runs, and the router answers 400 when it is not
// one. `.value` is the number.
fn countdown(inout app: App, path: http.Path[UInt64], request: http.Request) -> Result[http.Response, http.Error] {
    let seconds = CountdownSeconds?(path.value) else {
        return .Err(http.error(request, .BadRequest, "{path.value} is not a count from 1 to 10"))
    }
    app.logger.info("starting a countdown", log.field("seconds", path.value))
    http.stream(request, [sink seconds] |inout body| count_down(seconds, &body))
}
```

and the body writes one line a second:

<!-- guide: excerpt examples/countdown-server/main.lin -->
```linea
fn count_down(count: CountdownSeconds, inout body: http.BodyWriter) -> Result[(), http.Error] {
    let read CountdownSeconds(seconds) = count
    let tick = time.Duration.from_seconds(1)
    // `seconds..0` counts down to 1.
    for left in seconds..0 {
        "T-{left}\n".fmt(&body)?
        let _ = &body.flush()?
        time.sleep(tick)
    }
    &body.write_str("liftoff\n")?
    .Ok(())
}
```

`"T-{left}\n".fmt(&body)` is `Display.fmt("T-{left}\n", &body)` written as a
dot call. The application selects a shared fiber loop for its serving tasks,
so `time.sleep` suspends this fiber for at least the duration it is given while
other fibers use the carriers, and
`flush` comes from the `io.ByteWriter` trait, so the example has
`use io.ByteWriter`. Run it
with `linea run examples/countdown-server -- --port 8080`, and ask for a
countdown with `curl -N`, which prints each line as it arrives instead of
waiting for the whole body:

<!-- guide: unchecked a shell session, not the output of one program -->
```
$ curl -N http://127.0.0.1:8080/countdown/3
T-3
T-2
T-1
liftoff
```

The lines appear a second apart. The server's log shows the request took as
long as the countdown did:

<!-- guide: unchecked the output of an edited or partial program -->
```text
2026-09-27T13:05:02Z INFO listening address=127.0.0.1:8080
2026-09-27T13:05:03Z INFO starting a countdown seconds=3
2026-09-27T13:05:06Z INFO request method=GET path=/countdown/3 status=200 bytes=20 duration=3.027366s
2026-09-27T13:05:06Z WARN request method=GET path=/countdown/11 status=400 bytes=31 duration=32µs error="the handler refused the request: 11 is not a count from 1 to 10"
```

### Logging

`log.to_stderr(minimum: .Info)` makes a logger that writes lines
at `Info` and above to standard error. `logger.info(message, fields)` writes
one line; `log.field("station", name).and("celsius", celsius)` builds its
fields, each looking at its value. A line with no fields passes `()`, the one
value of the unit type from [Linea in an
hour](01-linea-in-an-hour.md#read-inout-and-sink): `logger.info("stopping", ())`.
A logger to standard error owns nothing, so `copy(logger)` gives the state and
the middleware loggers of their own, and `main` keeps one for its own lines.

`http.logged(logger, handler)` is **middleware**: a handler that holds another
handler and passes each request on. It logs one line per request once the
answer has been sent, with its status, size and duration: `Info` for 2xx and
3xx, `Warn` for 4xx, `Error` for 5xx. The `reading` line comes from `record`
itself, through `app.logger`, while it answers.

`http.with_request_ids(handler)` is middleware too. It gives every request it
passes on an id, so a client can quote the id when reporting a problem and the
lines several services log about one request can be found together. When the
client, or a proxy in front of the server, sent an `X-Request-Id` header that
is 1 to 128 bytes of visible ASCII, that is the id. Otherwise the id is a new
version 7 UUID from `std.uuid`, which begins with the millisecond it was made,
so ids sort by time. Each serving task makes its ids on its own, so serving on
many tasks needs nothing shared between them.

Each request the handler receives carries the id as an `X-Request-Id` header,
read with `request.header("X-Request-Id")`; any other header of that name the
client sent is removed. The handler's answer, a response or a refusal, carries
the same header, replacing one the handler set itself. An answer the server
writes without the handler, such as a 413 or a 503, has no id.

Wrap it around `logged`, as `stations.lin` does, and each logged line gains
`request_id=` and the id. The id is printed from a field only
`with_request_ids` sets, never from a header, so plain `http.logged` never logs
a client's value, and a malformed one never reaches the log at all. Wrapped
inside `logged`, the handler and the answer still carry the id, but the line
has no `request_id` field. You do not need `http.Observer` for any of this.

`serve` writes no log of its own. It reports each finished exchange, failures
included, to its handler through the `http.Observer` trait, which every handler
ignores unless it implements it; `http.logged` is what turns those reports into
lines. `listen_and_serve` also reports the address it bound, so `logged` writes
`INFO listening address=127.0.0.1:8080` before the first request.

#### Writing middleware of your own

A middleware of your own implements `http.Handler` to pass requests and the
state on, and `http.Observer` to pass the reports on; without the second, the
handler it holds, and anything logging inside it, would never see an event.
This one counts the responses it has passed on, works over any state `S`, and
keeps its count in a field of its own:

```linea
import std.http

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
on. The [JSON echo server](../../examples/http-json-echo/main.lin) wraps its
router in `http.logged` and then in `http.with_request_ids`. A middleware placed
inside `http.logged` is timed with the handler it holds.

## Limits

`http.listen_and_serve_with(address, serving, state)` uses the standard
limits. Pass `limits:` to change them. `http.Limits.default()` gives the
standard ones, so struct update changes only what you write. In
`stations.lin`, this serves one connection and returns:

<!-- guide: edit stations.lin 162 let finished =… -->
```linea
    let limits = http.Limits { connections = .Some(1), ..http.Limits.default() }
    let finished = http.listen_and_serve_with(net.Address.loopback(8080), serving, App { readings = 0 }, limits: limits) else |error| {
```

Each request is served from an arena carved from the system allocator. To
carve it from another one, call `http.listen_and_serve_in` (or
`http.serve_in`) with that allocator first; every serving task carves from it,
so it must be `Shareable`. An arena's handle is not, since taking memory from
it moves the arena's cursor, so a server cannot carve its requests from an
arena it was handed, even with `policy: .Sequential`. Code that is generic
over an allocator calls the `_in` form, so the allocator it was given reaches
every request.

| Field | Default | What it bounds |
| --- | --- | --- |
| `max_line_bytes` | 8 KiB | the request line and each header line |
| `max_headers` | 100 | how many headers a request may send |
| `max_query_pairs` | 100 | how many `name=value` pairs a query may hold; more is answered 414 |
| `max_form_pairs` | 100 | how many pairs a form body may hold; more is answered 413 |
| `max_body_bytes` | 1 MiB | the body |
| `request_arena_bytes` | 48 MiB | the arena each request is served from; it holds the request, what decoding its JSON body reserves, and the response |
| `read_timeout_ms` | 5000 | how long the whole request, head and body together, may take from when the dispatcher observes its reader ready, including time waiting for a serving task; a slower one is answered 408 |
| `idle_timeout_ms` | 15000 | how long a kept-alive connection may wait between requests |
| `open_connections` | 1024 | the most connections held at once, serving and idle together |
| `first_byte_timeout_ms` | 500 | how long a new connection may wait for its first request, in milliseconds; if its reader is still waiting when the timer fires, the connection closes silently without a 408 |
| `write_timeout_ms` | 5000 | how long one write may wait, in milliseconds |
| `connections` | `.None` | how many connections to serve before `serve` returns; `.None` serves until the program ends |

The read timeout is the request's deadline: the server reads the head and
body by it, and the handler reads the same moment as `request.deadline()`. A
handler that waits on something else for the request, such as another
service, passes it on, or the earlier of it and a deadline of its own, so the
whole exchange has one budget:

```linea
import std.http
import std.net
import std.time

// Check that the inventory service on port 7000 accepts connections, giving
// it half a second at most, and never longer than the request has left.
fn stock(request: http.Request, inout incoming: http.RequestBody) -> Result[http.Response, http.Error] where carries(request), borrows(incoming), retains(incoming: incoming) {
    let _ = borrow incoming
    let half_second = time.Deadline.after(time.Duration.from_milliseconds(500))
    let deadline = request.deadline().earlier(half_second)
    match net.connect(net.Address.loopback(7000), deadline: deadline) {
        Ok(connection) => {
            match connection.close() { _ => () }
            http.text(request, "the inventory service is up\n")
        },
        Err(_) => .Err(http.error(request, .ServiceUnavailable, "the inventory service did not answer in time")),
    }
}
```

`connections = .Some(n)` is how tests and examples run a server for a fixed
number of connections. `serve` refuses to start, with `ArenaTooSmall`, when the
arena cannot hold the bounded request head and server reservations. A streamed
body may be larger than the arena. Materializing its bytes or decoded form
fields can still fail when that request's arena has too little room.

## What `listen_and_serve` and `serve` promise

`listen_and_serve` opens the listener, tells each handler the address it bound
(`http.logged` logs it), runs `serve`, and releases every handler it built.
`listen_and_serve_with` also keeps the state in its owning task until every
serving task has been joined, and releases it on a failure. So these hold for
`serve`, and for `listen_and_serve` with the handlers released too:

- It owns the listener it is given and closes it on every exit.
- It answers HTTP/1.1 requests in order on a kept-alive connection, on as
  many serving tasks at once as its policy allows (`.Threads(128)` unless it
  is given another), each with a handler of its own. Idle connections use
  registrations rather than tasks; `policy: .Sequential` answers ready
  connections on the caller's Io.
- A failed connection — a client that disconnects, a malformed request, a
  timeout — is answered or dropped, and never stops the server.
- It returns when `limits.connections` is reached or a shutdown signal is
  drained, and reports failures to accept, close the listener or satisfy its
  memory limits.

### Stopping a server gracefully

TCP serving functions default to `shutdown: .OnSignals`. `SIGTERM` and
`SIGINT` stop accepting new connections, close idle connections, and let
requests already in flight or ready finish. Those responses carry
`Connection: close`. Once every serving task has finished and the listener is
closed, `serve` returns `.Ok(())`, so the program can finish normally.

The server releases its signal registrations when shutdown begins. A second
signal during the drain therefore takes the action the process had before
serving. The ordinary request read and write timeouts still bound slow
clients during the drain. With `policy: .Sequential`, the current request
finishes before the dispatcher notices the signal. Its already-framed response
may advertise keep-alive; the server closes its connection after the response.

An application that handles shutdown itself passes `shutdown: .Manual`; the
server then leaves `SIGTERM` and `SIGINT` alone. An inherited ignored signal
stays ignored even under `.OnSignals`. A program may also register either
signal in its own wait set: one delivery wakes both that registration and the
server's registration.

## Serving over HTTPS

`std.tls` encrypts a connection with TLS, through rustls, the TLS library
written in Rust that curl also links. A server holds a certificate and its
private key; a client checks that the certificate names the host it meant
to reach and that a root it trusts issued it. `http.serve` and
`listen_and_serve` serve HTTPS when they are handed a server configuration.

### A server and a client over TLS in one program

The program below serves one request over TLS while a task of its own
fetches it, the way [Both ends in one program](#both-ends-in-one-program)
did for plain TCP:

```linea
import std.http
import std.io
import std.net
import std.session
import std.task
import std.tls

use session.Chan
use session.End
use session.Send

// A certificate for `localhost`, its private key, and the root that issued
// it. A real server reads its own from files; these are pasted in so the
// program runs anywhere.
let certificate: Str =
    \\-----BEGIN CERTIFICATE-----
    \\MIIBuDCCAV6gAwIBAgIJAMVQ5RDbfb9KMAoGCCqGSM49BAMCMBgxFjAUBgNVBAMM
    \\DUxpbmVhIFRlc3QgQ0EwIBcNMjYwMTAxMDAwMDAwWhgPMjEyNTEyMzEyMzU5NTla
    \\MBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IA
    \\BOyx5sbcw+iUIs0UqLFbnpr3vgse/wrS2UoTlUFKA5ZbD3Vdu8UXLmvlPpZKrRDT
    \\5IqWePA+hM0X7WTSKnxB62ejgZIwgY8wGgYDVR0RBBMwEYIJbG9jYWxob3N0hwR/
    \\AAABMBMGA1UdJQQMMAoGCCsGAQUFBwMBMAwGA1UdEwEB/wQCMAAwDgYDVR0PAQH/
    \\BAQDAgeAMB0GA1UdDgQWBBS2m5l8kcWT9Da37xG0QIB7t2fG2TAfBgNVHSMEGDAW
    \\gBRLW1Af/7FrpsGiqajDBfwqxer3kjAKBggqhkjOPQQDAgNIADBFAiEAjqD3xaN8
    \\oO5ByC4U1QaklyYvCm3goPCbmUw5wG4BvfUCIDoVC8ealPJVorXb1QPQT2DbJGHV
    \\Z/jbpJn7fLH7oa8U
    \\-----END CERTIFICATE-----

let private_key: Str =
    \\-----BEGIN PRIVATE KEY-----
    \\MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQggEEoZtZ9TXxAOrXi
    \\t/0JeoHsjNCeNuvwnxonOKD6tCWhRANCAATssebG3MPolCLNFKixW56a974LHv8K
    \\0tlKE5VBSgOWWw91XbvFFy5r5T6WSq0Q0+SKlnjwPoTNF+1k0ip8Qetn
    \\-----END PRIVATE KEY-----

let test_root: Str =
    \\-----BEGIN CERTIFICATE-----
    \\MIIBljCCAT2gAwIBAgIUSsW4seiSOjcP87a6c80h5oIQZcIwCgYIKoZIzj0EAwIw
    \\GDEWMBQGA1UEAwwNTGluZWEgVGVzdCBDQTAgFw0yNjAxMDEwMDAwMDBaGA8yMTI1
    \\MTIzMTIzNTk1OVowGDEWMBQGA1UEAwwNTGluZWEgVGVzdCBDQTBZMBMGByqGSM49
    \\AgEGCCqGSM49AwEHA0IABGX08dXM0oDGkm2iJBmKV6Z6rRQFLVyr+nGlD+SIirLZ
    \\FqZSteBNDRmNcqlE7MqjWu7Sc+MON5BW1PHMJ/YtV3KjYzBhMB0GA1UdDgQWBBRL
    \\W1Af/7FrpsGiqajDBfwqxer3kjAfBgNVHSMEGDAWgBRLW1Af/7FrpsGiqajDBfwq
    \\xer3kjAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAKBggqhkjOPQQD
    \\AgNHADBEAiBu8ZmGCoWd3LhEC8dEhZDU+12d8N/vaHelmxOXWHdZQAIgUSy+MKux
    \\NSBuwOQ5B7jtGQuVfweQHDoZ6GttBacU8oo=
    \\-----END CERTIFICATE-----

fn hello(name: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, "Hello, {name.value}.\n")
}

fn routed() -> Result[http.Router[()], http.RouteError] {
    var router: http.Router[()] = http.Router.new()
    match &router.route(r"GET /hello/{name}", hello) {
        Ok(_) => .Ok(router),
        Err(error) => {
            router.release()
            .Err(error)
        },
    }
}

// Connect over TLS, ask for one greeting, and answer the body.
fn fetch(address: net.Address) -> String {
    // The client trusts `test_root` alone, in place of the system's roots.
    let client = tls.ClientConfig.open(roots: test_root).unwrap()
    // `connect` checks the certificate the server presents before it answers.
    let opened = tls.Stream.connect(client, net.connect(address).unwrap(), server_name: "localhost")
    client.close()
    var stream = opened.unwrap()
    let _ = io.write_all(&stream, "GET /hello/ada HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n".as_bytes()).unwrap()
    let answer = io.read_text(&stream, max_bytes: 4096).unwrap()
    // `close` sends close_notify, so the server knows nothing was cut short.
    stream.close().unwrap()
    answer
}

fn main() -> UInt8 {
    let listener = net.listen(net.Address.loopback(0)).unwrap()
    let bound = listener.local_address().unwrap()
    let config = tls.ServerConfig.open(certificate, private_key).unwrap()
    let client = task.start(
        sink [bound] |sink me: Chan[Send[String, End]]| {
            me.send(fetch(bound)).close()
        },
    ).unwrap()
    // One connection, then serving returns.
    let limits = http.Limits { connections = .Some(1), ..http.Limits.default() }
    let served = http.serve(listener, routed, limits: limits, shutdown: .Manual, tls: .Some(borrow config))
    config.close()
    let (answer, done) = client.recv()
    done.close()
    // The answer is the response's head, a blank line, and the body.
    match answer.split_once("\r\n\r\n") {
        Some((head, body)) => io.print("{head.lines().count()} head lines, then: {body}").unwrap(),
        None => io.print("no body\n").unwrap(),
    }
    answer.release()
    match served {
        Ok(_) => 0,
        Err(_) => 1,
    }
}
```

```
3 head lines, then: Hello, ada.
```

`tls.ServerConfig.open(certificate, private_key)` builds the server's
configuration from PEM text: the certificate chain first, then its key.
`tls: .Some(borrow config)` lends it to serving, which wraps every
connection it accepts in a TLS stream and runs the handshake on the task that
answers the connection, so one slow client never holds up the others.
Serving only borrows the configuration, so `config.close()` frees it once
serving returns. A configuration is linear, like a connection: a path that
forgets to close it is refused.

On the client side, `tls.ClientConfig.open(roots: test_root)` trusts
the PEM roots it names and nothing else, as a program talking to servers of
its own certificate authority does; `tls.ClientConfig.open()` with no roots
trusts the operating system's, as a browser does.
`tls.Stream.connect(client, connection, server_name: "localhost")` runs the
handshake over the connection it takes and answers a `tls.Stream` only once
the server's certificate checked out. A stream reads and writes like any
byte stream, so `io.write_all` and `io.read_text` work on it unchanged, and
`close` sends TLS's close_notify before closing the connection, so the peer
can tell a whole answer from one cut short. In Rust, the same program would
build a `rustls::ServerConfig` and wrap a `TcpStream` in a
`rustls::StreamOwned`.

### When a certificate is refused

`connect` answers `.Err` when the certificate does not check out, with an
`OpenFailure` that hands the connection back to be closed and a
`tls.TlsError` saying why. Asking for `server_name: "example.test"` in the
program above fails with a `Refusal` whose `reason` is `WrongName`, a
certificate that has expired fails with `Expired`, and one no trusted root
issued with `UnknownIssuer`. `verify: .Insecure_AcceptAnyCertificate`
accepts any certificate; it is for a test against a server nothing can
verify, never for a real connection, which the name says.

A server that wants each client to present a certificate of its own, mutual
TLS, says so with `client_auth: .Required` and the roots it trusts for
clients, `client_roots:`; a client presents its own with
`certificate_chain:` and `private_key:`. Both ends can offer ALPN protocols
with `alpn: "h2,http/1.1"`, most preferred first, and
`stream.alpn_protocol()` answers the one they agreed. A client configuration
remembers the sessions of the servers it connected to, so a second
connection to the same server resumes and skips most of the handshake's
work; `stream.resumed()` says whether it did.

### A handshake that never finishes

A handshake waits for the other end, so a server that accepts the TCP
connection and never answers would hold the client forever.
`tls.Stream.connect` takes the same `deadline:` as `net.connect`, and a
handshake still running when it passes fails as timed out:

```linea
import std.io
import std.net
import std.time
import std.tls

use tls.OpenFailure

fn main() -> UInt8 {
    // The listener's queue completes the TCP connection, but nothing reads
    // the client's hello, so the server never answers it.
    let listener = net.listen(net.Address.loopback(0)).unwrap()
    let connection = net.connect(listener.local_address().unwrap()).unwrap()
    let client = tls.ClientConfig.open().unwrap()
    let opened = tls.Stream.connect(client, connection, server_name: "localhost", deadline: time.Deadline.after(time.Duration.from_milliseconds(100)))
    client.close()
    let status: UInt8 = match opened {
        Ok(stream) => {
            match stream.close() { _ => () }
            io.println("the handshake finished").unwrap()
            1
        },
        Err(OpenFailure { transport, error }) => {
            match transport.close() { _ => () }
            // A transport failure carries the `io.IoError` that ended it.
            let timed_out = match read error {
                Transport(reason) => reason.category == .TimedOut,
                _ => false,
            }
            if timed_out {
                io.println("the handshake timed out").unwrap()
                0
            } else {
                io.println("{error}").unwrap()
                1
            }
        },
    }
    listener.close().unwrap()
    status
}
```

```text
the handshake timed out
```

One deadline made before `net.connect` and passed to both bounds the
connection and its handshake together. `accept` takes `deadline:` too, and
`http.serve` bounds each handshake by the request's read deadline, so a
client that starts a handshake and stops answering is closed when its first
request would have been.

### Reading the certificate from files

A real server reads its certificate and key from files, which
`tls.ServerConfig.open_files` does:

<!-- guide: check the server runs until it is stopped -->
```linea
import std.fs
import std.http
import std.io
import std.net
import std.tls

fn hello(name: http.Path[Str], request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, "Hello, {name.value}.\n")
}

fn routed() -> Result[http.Router[()], http.RouteError] {
    var router: http.Router[()] = http.Router.new()
    match &router.route(r"GET /hello/{name}", hello) {
        Ok(_) => .Ok(router),
        Err(error) => {
            router.release()
            .Err(error)
        },
    }
}

fn main() -> UInt8 {
    // `open_files` reads a PEM certificate chain and its PEM private key.
    let chain = fs.Path.from_str("localhost.pem").unwrap()
    let key = fs.Path.from_str("localhost_key.pem").unwrap()
    let config = tls.ServerConfig.open_files(chain, key) else |error| {
        io.eprintln("{error}")
        return 1
    }
    // Serving borrows the configuration, so it is closed once serving ends.
    let served = http.listen_and_serve(net.Address.loopback(8443), routed, tls: .Some(borrow config))
    config.close()
    let _ = served else |error| {
        io.eprintln("{error}")
        return 1
    }
    0
}
```

A file that cannot be read, or text that is not a certificate and its key,
fails `open_files` before anything listens. `curl --cacert test_ca.pem
https://localhost:8443/hello/ada` asks it a question; the
[`https-greeting` example](../../examples/https-greeting/main.lin) is this
server with its certificate files beside it.

## Running a handler as a CGI program

`listen_and_serve` makes your program the server. CGI turns that around: a web
server you already run starts your program once for each request, and the
program answers that one request and exits. CGI is serverless, minus the
vendor (and surprise bills): a supervisor invokes your code per request, hands
it a bag of environment variables, and collects the result. The variables
describe the request, a body arrives on standard input, and the response goes
to standard output.

`http.serve_cgi` runs any handler that way: the same routers, extractors,
middleware and limits as `listen_and_serve`, with the request read from the
environment and standard input instead of a connection.

```linea
import std.http
import std.io
import std.log

// `Visitor` is the name a query or a form gives, such as `name=Ada`.
@derive(http.Params, Release)
struct Visitor {
    name: Str,
}

// GET /hello?name=Ada greets the name in the query.
fn hello(visitor: http.Query[Visitor], request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, "Hello, {visitor.value.name}!\n")
}

// POST /hello greets the name a form sends on standard input.
fn sign(visitor: http.Form[Visitor], request: http.Request) -> Result[http.Response, http.Error] {
    http.text(request, "Welcome, {visitor.value.name}.\n")
}

fn routes(inout router: http.Router[()]) -> Result[(), http.RouteError] {
    &router.route("GET /hello", hello)?
    &router.route("POST /hello", sign)
}

fn main() -> UInt8 {
    var router = http.Router.new()
    if routes(&router).is_err() {
        router.release()
        io.eprintln("a route pattern was refused")
        return 2
    }
    // `http.logged` writes one line for the request to standard error.
    let logger = log.to_stderr(minimum: .Info)
    // `serve_cgi` reads the request this process was started for from its
    // environment and standard input, answers it on standard output, and
    // returns.
    let _ = http.serve_cgi(http.logged(logger, router)) else |error| {
        io.eprintln("{error}")
        return 1
    }
    0
}
```

```sh
linea run greet.lin
```

```
REQUEST_METHOD is not set, so no web server started this program to answer a request
```

Run from a shell with nothing set, there is no request to answer, so
`serve_cgi` returns `NotCgi` and writes nothing to standard output. A web
server always sets `REQUEST_METHOD`, and so can you:

<!-- guide: unchecked the program reads its request from environment variables the gate does not set -->
```
$ REQUEST_METHOD=GET PATH_INFO=/hello QUERY_STRING=name=Ada linea run greet.lin
Status: 200 OK
Content-Type: text/plain; charset=utf-8

Hello, Ada!
2026-10-12T22:47:51Z INFO request method=GET path=/hello status=200 bytes=12 duration=7µs
```

The answer starts with a `Status` header instead of an HTTP status line,
because the web server writes the status line and frames the connection
itself. The last line is `http.logged`'s, on standard error, which a web
server keeps in its error log.

That is the other half of what CGI buys you: the web server calls your
handler directly, so you debug it as an ordinary program by piping it a
request and watching standard error. Standard error is also where a handler's
own output belongs: standard output is the response, so a line a handler
writes there with `io.println` lands before the `Status` header, and the web
server refuses the whole answer. A form's body goes to standard input, and `CONTENT_LENGTH` says
how much of it to read:

<!-- guide: unchecked the program reads its request from environment variables and standard input the gate does not set -->
```
$ printf 'name=Grace' | REQUEST_METHOD=POST PATH_INFO=/hello \
    CONTENT_TYPE=application/x-www-form-urlencoded CONTENT_LENGTH=10 linea run greet.lin
Status: 200 OK
Content-Type: text/plain; charset=utf-8

Welcome, Grace.
2026-10-12T22:48:15Z INFO request method=POST path=/hello status=200 bytes=16 duration=7µs
$ REQUEST_METHOD=GET PATH_INFO=/hello linea run greet.lin
Status: 400 Bad Request
Content-Type: text/plain; charset=utf-8

missing query value "name"
2026-10-12T22:48:48Z WARN request method=GET path=/hello status=400 bytes=27 duration=9µs error="the handler refused the request: missing query value \"name\""
$ REQUEST_METHOD=POST PATH_INFO=/hello CONTENT_LENGTH=2000000 linea run greet.lin < /dev/null
Status: 413 Content Too Large
Content-Type: text/plain; charset=utf-8

2026-10-12T22:49:22Z WARN request status=413 bytes=0 error="reading the request failed: the request was refused with 413 Content Too Large"
```

These are the variables `serve_cgi` reads:

| Variable | What it becomes |
| --- | --- |
| `REQUEST_METHOD` | the method; without it there is no request |
| `PATH_INFO` | the path after the program's own address, `/` when empty |
| `QUERY_STRING` | the query, as the client encoded it |
| `CONTENT_TYPE`, `CONTENT_LENGTH` | the `Content-Type` and `Content-Length` headers; the body is that many bytes of standard input, and without a length there is no body |
| `HTTP_*` | every other header: `HTTP_USER_AGENT` is `User-Agent` |

`SERVER_PROTOCOL`, such as `HTTP/2.0`, is how the browser spoke to the web
server, which your program never speaks, so it is not read. Nor are
`HTTP_TRANSFER_ENCODING` and `HTTP_CONTENT_LENGTH`: the web server has already
taken apart however the browser framed the body, and `CONTENT_LENGTH` alone
says how long it is. When a variable appears twice, the first is read.

The request is held to the same `http.Limits` as one read from a connection,
and refused with the same statuses: 413 for a body past `max_body_bytes`, as
above, 431 for too many headers, 400 for a malformed method or length, and 400
for a method, query or header that is not UTF-8. A path that is not UTF-8 is
encoded byte by byte, as a browser would send it. The
timeouts do not apply, since the web server decides how long a program may
run. `serve_cgi(handler, state: app, limits: limits)` lends `state:` to the
handler as `http.with_state` does and returns it once the request is answered,
takes the same `limits:` as `listen_and_serve`, and `serve_cgi_in(allocator,
handler)` carves the request's arena from another allocator. Any other variable, such as one your server sets for the program's
configuration, is yours to read with `env.variable`, which returns
`Option[Str]`: `env.variable("PARTY_DATE").unwrap_or("soon")`. The text it
returns views the environment the process started with, so it allocates
nothing and lives until the process exits.

### Behind a web server

Any web server that speaks CGI can run the program. Build it once with `linea
build greet.lin -o greet` and point the server at the executable: Apache's
`mod_cgi`, lighttpd's `mod_cgi`, OpenBSD's `httpd` with `slowcgi`, or nginx
through a CGI wrapper such as `fcgiwrap`. A request for
`/cgi-bin/greet/hello?name=Ada` then runs `greet` with `PATH_INFO=/hello` and
`QUERY_STRING=name=Ada`, and the router sees `/hello`. The server also sets
`SCRIPT_NAME=/cgi-bin/greet`, the program's own address, so
`env.variable("SCRIPT_NAME")` is how a page builds a link or a form that leads
back to the program, as the party RSVP example below does.

Two rules come from CGI rather than HTTP. A response cannot set a `Status`
header, which the response's own status writes; `set_header` refuses it as it
refuses `Content-Length`. And a 200 response whose `Location` is a path on the
same server, such as `/thanks`, is a local redirect: the web server answers
the browser with that path's response instead and drops yours. To send the
browser elsewhere, answer a redirect status such as `.SeeOther`, 303, with the
`Location`.

### CGI or `listen_and_serve`

Both run the same handler; what differs is who owns the process.

- `listen_and_serve` is one long-lived process that answers many connections
  at once, on serving tasks it starts and joins. State an owning task keeps
  lives between requests, and nothing is paid to start each one.
- CGI starts a process per request, so the web server runs as many at once as
  it lets programs run: concurrency comes from processes, and the operating
  system keeps each one's memory apart. Every request starts fresh, so state
  that must outlive it goes in a file or a database, and each request pays for
  starting a process.

The [party RSVP](../../examples/party_rsvp.lin) example is a complete CGI
program: an HTML form, a reply checked and confirmed as JSON, and a date read
with `env.variable`. It checks and escapes its form action using
[`html.LocalPath`](08-text.md#escaping-text-for-html) before writing the server's
`SCRIPT_NAME` into the page. [A guest book](12-a-guest-book.md) builds a complete web
application that runs both ways and stores its entries in SQLite.

## Calling a service with `http.Client`

A server answers requests; a client sends them. `http.Client` sends a request,
reads the head of its response, and hands you the body to read as it arrives.
It keeps each connection open after its response, in a pool keyed by the
server's scheme, host and port, so the next request to the same server skips
connecting. In Rust this is `reqwest::Client`, and in JavaScript `fetch` with
a keep-alive agent.

The program below serves two routes on one task and calls them from another:
`/hi` redirects to `/hello`, and the client follows the redirect on the same
connection.

```linea
import std.http
import std.io
import std.net
import std.session
import std.task

// `GET /hello` answers a greeting, and `GET /hi` redirects to it.
fn routes() -> http.Router[()] {
    var router = http.Router.new()
    &router.route_raw("GET /hello", hello).unwrap()
    &router.route_raw("GET /hi", hi).unwrap()
    router
}

fn hello[P: Allocator](inout _: (), request: http.Request[P], inout body: http.RequestBody[P]) -> Result[http.Response[P], http.Error[P]] where carries(request), borrows(body), retains(body: body) {
    let _ = borrow body
    http.text(request, "hello from the server")
}

fn hi[P: Allocator](inout _: (), request: http.Request[P], inout body: http.RequestBody[P]) -> Result[http.Response[P], http.Error[P]] where carries(request), borrows(body), retains(body: body) {
    let _ = borrow body
    http.redirect(request, .Found, "/hello")
}

// Ask the server at `port` for `/hi`, follow its redirect, and print what
// came back. The client is released on every path out, which closes the
// connection it kept.
fn ask(port: UInt16) -> Result[(), http.ClientError] {
    var client = http.Client.new()
    defer client.release()
    let request = http.ClientRequest.new("GET", "http://127.0.0.1:{port}/hi")?.with_header("Accept", "text/plain")?
    let response = &client.send(request)?
    let path = http.Url.parse(response.url()).unwrap().path()
    io.println("{response.status().code()} from {path}").unwrap()
    // `read_text` reads the rest of the body and settles the response, which
    // puts its connection back in the client's pool.
    let body = &client.read_text(response, max_bytes: 1024)?
    io.println(body.view()).unwrap()
    body.release()
    io.println("idle connections: {client.idle_connections()}").unwrap()
    .Ok(())
}

fn main() -> UInt8 {
    // Port 0 asks the operating system for any free port.
    let listener = net.listen(net.Address.loopback(0)) else |error| {
        io.eprintln("cannot listen: {error}")
        return 1
    }
    let port = listener.local_address().unwrap().port
    // The client runs on a task of its own while `main` serves, and sends
    // back what it found when it is done.
    let asking = task.prepare(
        sink [port] |sink me: session.Chan[session.Send[Result[(), http.ClientError], session.End]]| {
            me.send(ask(port)).close()
        },
    ).unwrap().start()
    // The client asks twice on one connection, so serving ends after one.
    let limits = http.Limits { connections = .Some(1), ..http.Limits.default() }
    let served = http.serve(listener, routes, limits: limits, policy: .Sequential)
    let (asked, done) = asking.recv()
    done.close()
    match (served, asked) {
        (Ok(_), Ok(_)) => 0,
        (Err(error), _) => {
            io.eprintln("serving failed: {error}")
            1
        },
        (_, Err(error)) => {
            io.eprintln("asking failed: {error}")
            1
        },
    }
}
```

```
200 from /hello
hello from the server
idle connections: 1
```

Reading it from the top:

For a URL built from application data, use the request's `with_path_segment`
and `with_query` operations; both accept unencoded input and percent-encode
it before it becomes part of the request. `with_scoped_bearer(origin, token)`
adds a bearer credential only to its configured origin, and requires an
explicit `allow_plaintext: true` for HTTP. A JSON response can be read with
`&client.read_json[Reply](response, max_bytes: ...)`, after checking the
status; this settles the response and distinguishes read and decode failures.
The `http.LinkPages` cursor follows relative or absolute next links up to a
page limit, using a request factory supplied at each `next`. It keeps one
next URL, resolves it against the actual response URL, and returns a response
for the caller to settle through its client. See the
[GitHub Issues example](../../examples/github-issues/main.lin) for a complete
report that uses these operations.

- `http.ClientRequest.new("GET", url)` builds a request; the URL is any value
  that displays as one, so an interpolation names it. Each `with_header`
  answers the request with one more header, or releases it and answers why
  the header was refused, so a chain of them ends in one `?`.
- `&client.send(request)` sends it and waits for the head of the response.
  A redirect is followed to its `Location`: `response.url()` is the URL that
  finally answered.
- `client.read_text(response, max_bytes:)` reads the rest of the body as
  text, refusing one longer than `max_bytes`, and gives the connection back to
  the pool. That is why the pool holds one idle connection at the end.
- A status such as `404` is an answer, not an error: read `status()` and
  decide. `http.ClientError` is a failure to get an answer at all: the host
  did not resolve, the connection was refused, a wait timed out
  (`error.is_timeout()`), or the response was malformed.

### Settling every response

A response holds the connection its body is still arriving on, so it is
linear, like the connection itself. The client that sent it is the only thing
that can end it, because ending it decides what happens to the connection:
`read_text` and `read_bytes` read the body and keep the connection,
`finish` reads what remains of a short body and keeps it, and `discard`
closes it. Forget, and the compiler says so:

```linea
import std.http
import std.io

// Answer the status `url` answers with.
fn status_of(url: Str) -> Result[UInt16, http.ClientError] {
    var client = http.Client.new()
    defer client.release()
    let response = &client.get(url)?
    .Ok(response.status().code())
}

fn main() -> UInt8 {
    // Port 1 on this machine has no server, so the connection is refused.
    match status_of("http://127.0.0.1:1/") {
        Ok(code) => io.println("answered {code}").unwrap(),
        Err(error) => io.println("no answer, timed out: {error.is_timeout()}").unwrap(),
    }
    0
}
```

```
error[O-Leak]: `response` (a linear `http.ClientResponse[mem.SystemAllocator]`) is still owned when this path leaves
  --> response_forgot.lin:8:9
   |
8  |     let response = &client.get(url)?
   |         ^^^^^^^^ never settled on the path that reaches the end of this block
10 | }
   | - the block ends here
   |
   = help: give it to something that takes it
```

The status is all this function wants, so `finish` settles the response,
reading the little that remains of its body so the connection can be reused:

<!-- guide: edit 9 .Ok(response.status().code()) -->
```linea
    let code = response.status().code()
    &client.finish(response)
    .Ok(code)
```

```
no answer, timed out: false
```

No server listens there, so the connection is refused: a failure to get an
answer, which `is_timeout()` tells apart from a server that is too slow.

Because only the client ends a response, it knows how many are still open.
`ClientLimits.max_outstanding` bounds them (16 by default), and a request
past the bound fails with `Saturated` before it connects. The other limits
bound the pool (16 idle connections, at most 4 to one server, each reused
within 4 seconds, before a server is likely to close it), the time to connect and each read and write, the
redirects followed, and the size of a response's head; `ClientLimits {
max_redirects = 0, ..http.ClientLimits.default() }` changes one.

### Sending a body

`with_body(content_type, bytes)` sends bytes you hold, and `with_json(value)`
encodes a value that derives `json.Encode`. A body too large to hold, such as
a file, is read as it is sent: `client.send_from(request, &reader, length:)`
copies any `io.Reader`, framed by its length when you give one and in chunks
when you do not. A streamed body cannot be read twice, so `send_from` never
follows a redirect.

### Calling an `https` service

An `https` URL is reached over TLS, as [Serving over HTTPS](#serving-over-https)
described: the client runs the handshake on each new connection and checks
that the server's certificate names the URL's host. `http.Client.new()`
checks it against the operating system's roots, as a browser does, so
`client.get("https://api.github.com/")` works with no setup. A service whose
certificate a private authority issued needs that authority's root:
`http.Client.with_tls(config)` hands the client a `tls.ClientConfig` of your
own, which the client owns and closes when it is released.

Every request also takes `deadline:`, one `time.Deadline` for the whole of
it: connecting, the handshake, each redirect and the body. The per-read
timeouts of `ClientLimits` still bound each wait; the deadline bounds what
they add up to. The program below serves over TLS with a certificate for
`localhost` and asks it with a client that trusts the root that issued it,
within two seconds:

```linea
import std.http
import std.io
import std.net
import std.session
import std.task
import std.time
import std.tls

use session.Chan
use session.End
use session.Send

// A certificate for `localhost`, its private key, and the root that issued
// it. A real server reads its own from files; these are pasted in so the
// program runs anywhere.
let certificate: Str =
    \\-----BEGIN CERTIFICATE-----
    \\MIIBuDCCAV6gAwIBAgIJAMVQ5RDbfb9KMAoGCCqGSM49BAMCMBgxFjAUBgNVBAMM
    \\DUxpbmVhIFRlc3QgQ0EwIBcNMjYwMTAxMDAwMDAwWhgPMjEyNTEyMzEyMzU5NTla
    \\MBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IA
    \\BOyx5sbcw+iUIs0UqLFbnpr3vgse/wrS2UoTlUFKA5ZbD3Vdu8UXLmvlPpZKrRDT
    \\5IqWePA+hM0X7WTSKnxB62ejgZIwgY8wGgYDVR0RBBMwEYIJbG9jYWxob3N0hwR/
    \\AAABMBMGA1UdJQQMMAoGCCsGAQUFBwMBMAwGA1UdEwEB/wQCMAAwDgYDVR0PAQH/
    \\BAQDAgeAMB0GA1UdDgQWBBS2m5l8kcWT9Da37xG0QIB7t2fG2TAfBgNVHSMEGDAW
    \\gBRLW1Af/7FrpsGiqajDBfwqxer3kjAKBggqhkjOPQQDAgNIADBFAiEAjqD3xaN8
    \\oO5ByC4U1QaklyYvCm3goPCbmUw5wG4BvfUCIDoVC8ealPJVorXb1QPQT2DbJGHV
    \\Z/jbpJn7fLH7oa8U
    \\-----END CERTIFICATE-----

let private_key: Str =
    \\-----BEGIN PRIVATE KEY-----
    \\MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQggEEoZtZ9TXxAOrXi
    \\t/0JeoHsjNCeNuvwnxonOKD6tCWhRANCAATssebG3MPolCLNFKixW56a974LHv8K
    \\0tlKE5VBSgOWWw91XbvFFy5r5T6WSq0Q0+SKlnjwPoTNF+1k0ip8Qetn
    \\-----END PRIVATE KEY-----

let test_root: Str =
    \\-----BEGIN CERTIFICATE-----
    \\MIIBljCCAT2gAwIBAgIUSsW4seiSOjcP87a6c80h5oIQZcIwCgYIKoZIzj0EAwIw
    \\GDEWMBQGA1UEAwwNTGluZWEgVGVzdCBDQTAgFw0yNjAxMDEwMDAwMDBaGA8yMTI1
    \\MTIzMTIzNTk1OVowGDEWMBQGA1UEAwwNTGluZWEgVGVzdCBDQTBZMBMGByqGSM49
    \\AgEGCCqGSM49AwEHA0IABGX08dXM0oDGkm2iJBmKV6Z6rRQFLVyr+nGlD+SIirLZ
    \\FqZSteBNDRmNcqlE7MqjWu7Sc+MON5BW1PHMJ/YtV3KjYzBhMB0GA1UdDgQWBBRL
    \\W1Af/7FrpsGiqajDBfwqxer3kjAfBgNVHSMEGDAWgBRLW1Af/7FrpsGiqajDBfwq
    \\xer3kjAPBgNVHRMBAf8EBTADAQH/MA4GA1UdDwEB/wQEAwIBBjAKBggqhkjOPQQD
    \\AgNHADBEAiBu8ZmGCoWd3LhEC8dEhZDU+12d8N/vaHelmxOXWHdZQAIgUSy+MKux
    \\NSBuwOQ5B7jtGQuVfweQHDoZ6GttBacU8oo=
    \\-----END CERTIFICATE-----

fn hello[P: Allocator](inout _: (), request: http.Request[P], inout body: http.RequestBody[P]) -> Result[http.Response[P], http.Error[P]] where carries(request), borrows(body), retains(body: body) {
    let _ = borrow body
    http.text(request, "hello over TLS")
}

fn routes() -> http.Router[()] {
    var router = http.Router.new()
    &router.route_raw("GET /hello", hello).unwrap()
    router
}

// Ask the server at `port` over HTTPS and answer the body. The client trusts
// `test_root` alone, and the request has two seconds in all.
fn ask(port: UInt16) -> Result[String, http.ClientError] {
    var client = http.Client.with_tls(tls.ClientConfig.open(roots: test_root).unwrap())
    defer client.release()
    let response = &client.get("https://localhost:{port}/hello", deadline: time.Deadline.after(time.Duration.from_seconds(2)))?
    &client.read_text(response, max_bytes: 1024)
}

fn main() -> UInt8 {
    let listener = net.listen(net.Address.loopback(0)).unwrap()
    let port = listener.local_address().unwrap().port
    let config = tls.ServerConfig.open(certificate, private_key).unwrap()
    let asking = task.start(
        sink [port] |sink me: Chan[Send[Result[String, http.ClientError], End]]| {
            me.send(ask(port)).close()
        },
    ).unwrap()
    let limits = http.Limits { connections = .Some(1), ..http.Limits.default() }
    let served = http.serve(listener, routes, limits: limits, policy: .Sequential, tls: .Some(borrow config))
    config.close()
    let (asked, done) = asking.recv()
    done.close()
    let served_whole = match served {
        Ok(_) => true,
        Err(error) => {
            io.eprintln("serving failed: {error}")
            false
        },
    }
    match asked {
        Ok(body) => {
            io.println(body.view()).unwrap()
            body.release()
            if served_whole {
                0
            } else {
                1
            }
        },
        Err(error) => {
            io.eprintln("asking failed: {error}")
            1
        },
    }
}
```

```
hello over TLS
```

A certificate that does not check out fails the request with
`http.ClientError.Tls`, holding the `tls.TlsError` that says why, before a
byte of the request is sent. The pool keeps `https` connections apart from
`http` ones to the same host, and a redirect from one scheme to the other is
a redirect to another server, so it drops the credentials the request
carried.

The [GitHub issues](../../examples/github-issues/main.lin) example is a
client for a real API: a token from the environment, pages followed through
the `Link` header, the rate limit read from the response's headers, and tests
that run against a local server answering recorded responses, over HTTP and
over HTTPS. The environment token is scoped to GitHub’s HTTPS origin by
default. A custom HTTPS origin needs `--trust-api`; HTTP cannot receive
the environment token. A failed Link paginator reports the same terminal
error until released. The [link
checker](../../examples/link-checker/main.lin) checks many links at once, one
client per task, through `task.lazy_map`, and reports each link as its check
finishes with `order: .Completion`.

## What you have seen

- A TCP listener and connection are linear and `@opaque`: `close` them on every
  path, and `&&` does not count as every path.
- A `time.Deadline` is a moment, not a length: one made with
  `time.Deadline.after(duration)` is passed to `net.connect(address,
  deadline:)`, `listener.accept_by(deadline)` and `connection.set_deadline`,
  and each gives up as `TimedOut` once it passes, so the whole exchange shares
  one budget.
- `time.Backoff` spaces retries and stops them when the next pause would end
  past the deadline.
- `io.Simulation` runs a test against a virtual clock and network, so a
  timeout takes no time and a seed repeats the same run.
- A handler's parameters name what it reads: an optional `inout` state, up to
  six extractors, and the request last. A handler without extractors takes
  an exclusive `inout RequestBody` after the request instead. The router reads
  each extractor,
  answers the first refusal with its status, and releases what it read.
- `http.Path`, `http.Query`, `http.Json` and `http.Form` are extractors, and a
  type of your own that implements `http.Extract` is read straight into its
  parameter. `request.extract[T]()` reads one in a handler's body, which
  `route_raw` registers.
- `http.percent_encoded(text)` writes text safely into a path segment, a
  query value or a cookie, and `http.percent_decode` reads it back, refusing
  a malformed `%`.
- Every request lives in an arena that `serve` rewinds; `http.TestExchange`
  holds one such arena, `exchange.request(…)` builds a request in it, and
  `&sent.send_to(&router, &state)` drives the same steps by hand.
- `listen_and_serve_with` keeps the state in an owning task, gives each
  serving task a client of it, and returns it when serving ends; a route
  reaches it through `call`. `listen_and_serve` serves a service that shares
  nothing.
- `http.logged` logs every request, and handlers log through a logger kept in
  the context each serving task lends them. `http.with_request_ids` gives each request and answer an
  id, the client's or a new UUID, and around `logged` puts the id in the line.
- A closure can be a route, registered with `route_raw`, or a streamed body that carries what its handler
  computed; `body.flush()` sends what has been written.
- `http.listen_and_serve(address, make_handler, limits:, policy:)` opens the
  listener, serves on as many tasks as `policy` allows, each with a handler
  `make_handler` builds, and closes and releases everything on every path;
  `make_handler` returns a handler, or a `Result` holding one when building
  it can fail, and nothing is accepted until every task has its handler;
  only the address and `make_handler` are required, and `http.serve` is the
  loop for a program that opens the listener itself.
  `listen_and_serve_with(address, make_handler, state)` keeps the state in an
  owning task and hands each serving task a client of it, and
  `policy: .Sequential` serves one connection at a time with one handler.
  Each `_in` form takes the allocator each request is carved from first.
- `http.Limits`, passed as `limits:`, bounds what a request may send and how
  many connections are answered.
- `http.serve_cgi(handler)` answers the one request a web server started the
  program for, read from the environment and standard input, on standard
  output; `env.variable(name)` reads any other variable the server sets.
- `http.Client` sends requests and pools their connections by server;
  `send` follows redirects, and a response, which holds its connection, is
  settled only by its client: `read_text`, `read_bytes`, `finish` or
  `discard`. `https` URLs go over TLS, checked against the system's roots or
  the configuration `with_tls` gives, and `deadline:` bounds a whole request.

Handlers are ordinary functions, so they are tested by calling them:
[Testing](10-testing.md#testing-a-server) shows how. The [JSON echo
server](../../examples/http-json-echo/main.lin) puts everything here together,
and the [calendar export](../../examples/calendar-export/main.lin) streams a
year of dates as CSV. Its checked `time.dates_in_year(year)` iterator visits
each Gregorian date in order, including leap days, without allocating a
collection of dates.

Next: [Testing](10-testing.md) — tests, helpers, allocation failures and
servers.
