# 426. Typed SQL rows preserve their storage classes

Status: Accepted — 2026-12-20. Extends
[0412](0412-typed-sql-operations-own-statement-settlement.md).

## Context

The SQLite wrapper settles statements and decodes query rows through ordinary
callbacks. Its initial binding and read operations cover integers and text.
SQLite's coercive column access can turn a nonnumeric text timestamp into zero.
An application that expects a dynamically stored integer needs to detect that
mismatch while retaining SQLite's existing coercive operations for callers
that deliberately use them.

## Decision

`Parameter` represents the five SQLite storage classes: integer, real, text,
blob and NULL. Binary and text binding copy their byte lengths before returning;
a zero-length blob remains a blob, and embedded NUL bytes remain data. Real
binding refuses NaN because SQLite would convert that value to SQL NULL.

`Statement.column_kind` observes the current column's storage class before a
coercive access. `DecodeColumn` implementations for the supported value types
check that class before reading it through the existing wrapper. An `Option[T]`
represents SQL NULL explicitly and otherwise decodes T. `Statement.get[T]`
uses this typed contract. The existing low-level coercive accessors retain their
behavior; a caller choosing typed decoding uses it before coercive reads of a
column.

`DecodeRow` uses ordinary structural construction in declaration order. Its
field values belong to the returned record, and width validation takes place
before publishing the constructed value. If reading a column or checking the
width fails, the generated owner settlement releases the earlier decoded fields.
`query_rows` and allocator-aware `query_rows_in` use the existing query operation
and its statement and vector settlement. The supplied allocator is for the
result vector; the built-in text and blob decoders own system-allocated values.
A custom decoder may choose other field allocators or domain conversions using
the existing query interface.

Guest Book's timestamp decoder uses typed integer access before applying the
existing checked conversion to Timestamp. A malformed stored timestamp now
reports its actual type or its invalid value.

The transaction wrapper enforces its exclusive settlement contract with
SQLite's per-connection authorizer. It installs a callback after BEGIN that
refuses transaction and savepoint SQL during the lent body, then removes the
callback before deciding commit or rollback. Guard installation/removal errors
retain the body and rollback errors when applicable. Ordinary transaction and
savepoint SQL outside the wrapped callback keeps its existing behavior.

## Alternatives

Inferring a SQL schema from query text at compile time would require a dialect
and schema source contract. Runtime storage-class checks apply equally to
runtime-created schemas, expressions and historical databases. Reflection
reuses the existing language's structural construction and ownership checking.

## Verification

The native wrapper regression binds all storage classes, verifies embedded NUL
blob bytes and an empty blob, checks nullable decoding, refuses NaN, and rejects
an incorrect stored class and an extra column. The Guest Book regression
inserts a nonnumeric timestamp alongside a valid row and checks its failure.
The native SQLite and Guest Book suites also cover transaction, SQL binding,
connection ownership and concurrent operations. The guard regression attempts
COMMIT, ROLLBACK and SAVEPOINT from inside the callback, checks rollback, and
executes manual transaction and savepoint commands after successful settlement.

Native SQLite linkage remains in the existing separately trusted library.
