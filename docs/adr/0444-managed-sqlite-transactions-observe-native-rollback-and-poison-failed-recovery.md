# 444. Managed SQLite transactions observe native rollback and poison failed recovery

Status: Accepted — 2026-12-21.

Refines [0412](0412-typed-sql-operations-own-statement-settlement.md).

## Context

The transaction callback owns an exclusive connection loan, and an authorizer
rejects transaction-control SQL inside it. SQLite can nevertheless roll back
an explicit transaction itself: an `OR ROLLBACK` conflict, a trigger using
`RAISE(ROLLBACK)`, and some storage failures terminate the native transaction.
If the callback catches the failure, later SQL can otherwise succeed in
autocommit. An error returned after that write cannot undo the publication.
A refused guard restoration or rollback also leaves the connection's recovery
state uncertain.

## Decision

A managed transaction owns a private native observation handle alongside its
connection. Its authorizer denies explicit transaction and savepoint actions.
The managed prepare, execute, step and mandatory finalize paths observe
`sqlite3_get_autocommit`; script execution checks each prepared statement and
actual step, including statements prepared before a rollback. The first
implicit rollback's SQLite code and message are captured before finalization
or any later operation can replace them. A failed message copy preserves the
code. All subsequent SQL preparation and execution in that callback are refused
once this state is observed. Ordinary constraint policies that do not roll
back the transaction can still be handled by the callback.

The callback's final outcome is settled together with that observation. An
implicit rollback returns `TransactionError.Aborted`, retaining the first
failure, an optional callback error and an optional restoration error. A
successful callback result is released on that failure path. Rollback cleanup
checks the native state and omits redundant ROLLBACK once SQLite has already
settled. A failed authorizer restoration or required rollback marks the
connection `RecoveryRequired`. Public SQL execution/preparation and timeout
mutation then refuse, while close/release remains available. The observation
handle is independent of the authorizer context and can be released safely
even if restoration failed. Read-only state inspection is available through
`is_autocommit()` and `requires_recovery()`.

Normal manual transactions and savepoints remain available outside a managed
callback, as does reuse after a clean managed commit or rollback. Statement
and connection ownership stay under the existing Linea loans. The native
shim provides only the observation and operation boundary that must access
SQLite's interior state; the Linea wrapper owns the typed errors and recovery
policy.

## Alternatives considered

**Check only the final COMMIT.** A later statement can already have committed
in autocommit by then. A final error cannot restore atomicity.

**Check only `Database.execute`.** A prepared statement can trigger the same
implicit rollback, and an already-prepared statement could write afterward.
The invariant belongs at every actual SQL execution boundary.

**Continue using a connection after failed recovery.** The native transaction
or authorizer may still be active. Retaining the owner for explicit close gives
its caller an observable failure without permitting uncertain writes.
