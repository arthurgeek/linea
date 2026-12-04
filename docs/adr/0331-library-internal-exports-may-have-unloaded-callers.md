# 331. Library internal exports may have unloaded callers

Status: Accepted — 2026-12-04

Extends [0014](0014-unused-declarations-are-errors.md).

## Context

An internal declaration is accessible to the modules in its own root.
A program loads only the part of a dependency needed by its imports.
This can load a declaration while leaving its callers in other modules
unloaded. The same happens when a program reaches part of the standard
library.

## Decision

During a consumer compilation, exempt internal declarations and members
of the standard library and dependency roots from the unused-declaration check.
The resolver uses the root identity assigned by the loader. The primary
root continues to check its internal declarations. Private declarations
and import aliases keep their existing checks.

## Consequences

Library helpers exported to sibling modules can keep their ordinary names.
Their existing visibility boundary still controls who can call them.
Unused-name checking in a consumer no longer depends on reaching every
sibling of the library modules it imports.

## Alternatives considered

Loading every library module would allow more complete unused checks.
It would also make the cost and diagnostics of a consumer depend on modules
it never imports.
