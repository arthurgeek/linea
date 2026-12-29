# 442. Fallible body adapters map domain errors and share JSON decoding

Status: Accepted — 2026-12-20.

Extends [0410](0410-http-adapts-body-transformations-into-endpoints.md) and
[0297](0297-a-handler-test-sends-a-request-built-in-the-arena-serve-would-give-it.md).

## Context

Typed body adapters need to handle application validation failures while
retaining the existing request admission, JSON decoding and output ownership
contracts. A transform that borrows the decoded input can return either an
owned result or an error that owns resources. Tests need to observe the
handler's refusal separately from a returned response or a request rejected
before dispatch.

## Decision

The `text_to_json_result` and `json_to_json_result` constructors accept a
transform that returns `Result[T, E]`, and an explicit `on_error` callback
that reads `E` and selects an HTTP status. The adapter owns the result while
it serializes a success or maps a failure, then settles that result before
settling a decoded input. Mapping does not expose an error's contents by
default. The input and output keep the same request-allocator, JSON Encode,
Decode and Release requirements as the infallible adapters. A typed domain
error remains part of the transform's written contract, and its mapping can
exhaustively match its alternatives.

The existing `JsonTransform` trait admits ordinary named callables of either
input-borrow contract and custom read-only transform objects. The infallible
text adapter retains its concrete function-pointer interface. Its public
opaque type can still be named by a factory. Generic fallible text transforms
may retain a concrete callable environment, checked by the existing router's
ownership and capture rules. A JSON transform's result cannot carry a view of
its own state under the current trait contract.

Both JSON adapters read the same request-body bytes after the admission and
media checks. They share the extractor's UTF-8 validation, JSON decoding and
failure-to-status conversion. They need no form preparation or new parser.

The existing TestExchange supplies the request and response lifetime. Its
assertion helpers distinguish three outcomes: response (with status and
optional body/content type), handler error (with status and optional message),
and pre-dispatch request refusal (with status). A successful unexpected
request construction is released before reporting the assertion failure.

## Consequences

Ordinary validation functions can stay independent of HTTP and still specify
how each domain failure becomes an HTTP status. The existing router owns the
adapter and releases it on registration refusal. Request arena exhaustion is
handled by existing HTTP statuses; application-owned payloads settle on decode,
encode, status mapping and header failure as well as success.

## Alternatives considered

**Implicitly map all application errors to one status.** Such a policy would
lose distinctions the domain's explicit type already provides.

**An HTTP-specific error type for every transform.** That would couple the
mathematical or application function to transport and allocator details. The
explicit status mapping callback keeps that boundary in the adapter.

**Separate JSON preparation and validation for each adapter.** One shared
byte decoder gives all entry points the same failure semantics.
