# 331. Check internal declarations in their owning root

Status: Accepted — 2026-12-04

Extends [0014](0014-unused-declarations-are-errors.md).

## Context

An internal declaration can be used from any module in its own root.
Import-based loading can reach the declaration while leaving a sibling
caller unread. This occurs both in a consumer and when a command selects
an individual module of the library itself.

## Decision

The loader records whether it loaded every source in the primary root.
An unused internal declaration or member is an error when that declaration
belongs to the primary root and the load covers the root. Private
declarations and import aliases remain subject to their local checks.

Checking a library through its root directory includes all of its own modules.
A consumer still reads only the dependency modules it imports. The language
server checks the library as a root when editing it and publishes the same
diagnostic in the file that declares the unused name.

## Consequences

A library can validate its internal exports in its own check, even in
modules that no single entry imports. A partial load may leave the question
open. Exported names retain their visibility.

## Alternatives considered

**Exempt internal declarations of dependencies based on root identity alone.**
This avoids complaints in consumers but still reports a false error when a
command selects a module of the owning root and misses a sibling caller.

**Read every dependency in every consumer.** This makes a consumer pay for
parsing and checking modules it never imports.
