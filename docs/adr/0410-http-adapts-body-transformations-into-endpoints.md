# 410. HTTP adapts body transformations into endpoints

Status: Accepted — 2026-12-20. Extends [0185](0185-a-handler-reads-its-inputs-through-extractors.md), [0214](0214-a-route-takes-a-function-whose-parameters-name-its-inputs.md) and [0297](0297-a-handler-test-sends-a-request-built-in-the-arena-serve-would-give-it.md).

## Context

A stateless endpoint that turns a text or JSON body into a JSON response
has an ordinary application function at its center. Its request adapter
must also read the body, validate it, convert failures to HTTP errors,
serialize the answer, and settle what it read. The Word Count Server and
Hello HTTP previously wrote those steps in their own handlers. Their
stateless tests also declared an empty state to pass into `send_to`.

## Decision

`http.text_to_json(transform)` and `http.json_to_json(transform)` produce
values implementing the existing `Endpoint` trait. A router registers
these with `route`. The function takes either a textual body or a typed
JSON document and returns a value that implements `json.Encode` and
`Release`. Its result can borrow its input, because the endpoint encodes
and releases it while the input is live.

The text adapter uses `RequestBody.text` to enforce the existing body
limits and UTF-8 validation. The JSON adapter materializes the body and
uses the existing `Json[T]` extractor, with its established refusal of
wrong media types, malformed JSON and incompatible schemas. Both use
`http.json` to construct the response in the request arena. No new
routing representation or server lifecycle is needed.

`&sent.send(&handler)` is the stateless form of `send_to`; it supplies the
unit state and delegates to the existing request dispatch. The response
has the same lifetime as one sent with an explicit state.

## Consequences

Applications describe a body transformation as an ordinary typed function.
The raw body and typed extractor interfaces remain available for streaming,
stateful handlers, and custom responses. Each serving task continues to
own its router, and the concurrency and request-limit defaults are unchanged.
