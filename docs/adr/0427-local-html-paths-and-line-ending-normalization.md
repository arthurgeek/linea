# 427. Local HTML paths and line ending normalization carry explicit contracts

Status: Accepted — 2026-12-20.

## Context

Escaping visitor text for HTML content and ordinary quoted attributes preserves
markup boundaries. A URL-valued attribute also needs a policy for the URL's
shape. The guest book's form action is an origin-local path. Its message
processing separately translates a browser's CRLF line endings before checking
the visible character limit.

## Decision

`html.LocalPath` is an opaque, borrowed value constructed by checking a path
with exactly one initial slash. It refuses network-relative paths, backslashes,
ASCII whitespace and ASCII control characters. Its Display implementation uses
the existing HTML text escaping when written into a quoted URL attribute. The
contract covers resolution against a trusted document base origin; routing,
percent-decoding and the document's base-selection policy belong to the caller.

`Str.normalized_lf_in` copies UTF-8 text into the supplied allocator and replaces
each CRLF pair and each lone CR with LF. Every other byte remains unchanged.
`normalized_lf` uses the system allocator. Storage refusal remains an ordinary
allocation error, with incomplete ownership settled through `defer`.

Guest Book's typed page action accepts LocalPath. Its form already uses the
standard typed HTTP form extractor; message normalization now uses the reusable
text operation. Its character policy, form bounds and request-origin check
continue to apply before writing a signature. Party RSVP also assembles its CGI
`SCRIPT_NAME` action in the request allocator, checks the resulting LocalPath,
and escapes it into the form. A root script name uses `/reply`.

## Alternatives

General HTML template evaluation would need a context-aware markup and URL
binding contract. This change keeps the application's trusted embedded templates
and makes the relevant value type responsible for the URL validation. The
existing `html.escaped` remains the plain-text operation.

## Verification

The local-path test refuses active schemes, network-path references, backslashes
and control-character variants, and checks escaping of quotes and ampersands.
The normalization test covers UTF-8, paired and lone line endings, empty text,
embedded NUL bytes and allocator refusal. The Guest Book form and rendering tests
exercise the production integrations. Party RSVP tests cover escaping a script
name, the root script name and rejection of a network-relative action.
