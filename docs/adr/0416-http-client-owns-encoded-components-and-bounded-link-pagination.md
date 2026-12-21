# 416. HTTP client owns encoded components and bounded Link pagination

Status: Accepted — 2026-12-20. Extends [0301](0301-an-http-client-settles-each-response-through-the-client-that-sent-it.md) and [0232](0232-a-cookie-value-is-percent-encoded-text.md).

Extended by [0453](0453-request-query-appends-retain-canonical-targets.md).

## Context

GitHub Issues owns a request and a report, but assembled URL components by
interpolation, managed the API's bearer authentication on each page, and
followed Link headers recursively. It read each response's text and then
decoded JSON itself. The existing client already owns requests, interprets
URLs, bounds bodies and settles connections. Reusable operations can use
that infrastructure directly.

## Decision

`ClientRequest.with_path_segment(segment)` appends an unencoded segment,
and `with_query(name, value)` appends an unencoded query pair (the value is
rendered through Display). Both use the existing percent encoder, keep the
origin and previous query, and settle the request on failure. Path segments
that are empty, `.` or `..` are refused; an empty query name is refused.
The parsed URL's fragment is omitted as it is when sending the request.

`with_scoped_bearer(origin, token, allow_plaintext: false)` replaces the
Authorization header only when the request's origin matches the specified
origin and a token is supplied. It removes previously supplied Authorization
headers otherwise. Sending a token to a matched HTTP origin requires
explicit plaintext opt-in. The existing redirect machinery still removes
credentials on a cross-origin redirect.

`Client.read_json[T](response, max_bytes)` settles the response through the
client that sent it, using its bounded UTF-8 reader, and decodes the body in
the client's allocator. `ClientJsonError[A]` distinguishes read and decode
failures and retains the original typed causes. It accepts a JSON document
regardless of its media-type header; an application may check status and
media type before reading.

`LinkPages.new(first, max_pages)` creates a cursor, and `next` takes an
exclusive client, a request factory and an optional deadline. The cursor
holds one next URL. The factory constructs a new owned request each time,
so the caller can supply headers and scoped credentials on every page.
Only a 200 response advances the cursor; other responses are returned to
the caller without following a link. The first `next` relation across the
Link fields is resolved against the actual response URL after redirects.
Delimiters inside an angle-bracketed reference or quoted parameter are not
split. Missing or unrelated links end the cursor, and invalid next URL
resolution settles the response and returns the URL/allocator error.
The finite page limit applies before another request is made, including
zero and self-referential links. The caller settles each returned response
through the existing client contract.

## Consequences

The application keeps its domain-specific response status policy and
accumulates its complete report before printing it. Each page independently
constructs credentials from its configured origin, allowing a pagination
chain to leave that origin and safely restore credentials on return. URL,
JSON and connection settlement use the existing implementations. The
high-level cursor introduces no new network driver, implicit authentication
forwarding, or unbounded retention of previous URLs.
