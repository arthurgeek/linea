# 412. Typed SQL operations own statement settlement

Status: Accepted, 2026-12-20. Extended by
[0426](0426-typed-sql-rows-preserve-storage-classes.md). Refined by
[0444](0444-managed-sqlite-transactions-observe-native-rollback-and-poison-failed-recovery.md).

## Context

The guest book keeps SQLite connections in owning system threads. Its native
wrapper checks column and parameter indices and provides linear connections
and statements. The application nevertheless repeats preparation, binding,
row collection and cleanup for each SQL operation.

## Decision

The SQLite library offers positional `Parameter` values for text and signed
integers. `execute_bound` and `query` prepare one statement and check the
parameter count before binding or stepping. Text is passed to SQLite as a
parameter, never interpolated into SQL. The existing statement APIs remain
available.

`query` accepts an ordinary function that maps a current statement row into
an owned, releasable value. It propagates the decoder's domain error, converts
SQLite and allocation errors through the result type, and releases rows already
collected if any step fails. No row may borrow from the current statement.
The `query_in` form takes an explicit allocator for its result vector.

`transaction` exclusively lends the connection to a callback. It begins,
commits on success and rolls back on callback or commit failure. Transaction
failure records keep any rollback error alongside the primary failure.
Callbacks must not execute transaction-control SQL themselves.

## Consequences

The same API works for different queries and record types with no application
statement bookkeeping. Ownership and error settlement are checked through
normal Linea generics; no runtime reflection or compiler-specific SQL
transformation is needed. A malformed or incorrectly bound SQL statement is
still rejected by SQLite or the wrapper at runtime.

Native SQLite integration stays in the existing separately trusted library.
A general standard library distribution mechanism for native dependencies is
outside this decision.

## Alternatives considered

A generated SQL-specific compiler pass could validate literal SQL against a
schema, but it would require a schema-loading and dialect contract. The
present design supplies reusable runtime validation with existing language
features while leaving such a compiler facility possible.

A transaction handle that performs implicit rollback in `Release` could
guarantee cleanup, but release cannot return rollback failures. The callback
boundary makes rollback and commit failures observable.
