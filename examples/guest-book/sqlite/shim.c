#include <sqlite3.h>
#include <stdint.h>
#include <stddef.h>

/* `SQLITE_TRANSIENT` is `(sqlite3_destructor_type)-1`, a function pointer C
 * spells with a cast, which asks SQLite to copy the text before returning. */
int32_t sqlite_shim_bind_text(sqlite3_stmt *statement, int32_t index, const char *text, int32_t length) {
    return sqlite3_bind_text(statement, index, text, length, SQLITE_TRANSIENT);
}

int32_t sqlite_shim_bind_blob(sqlite3_stmt *statement, int32_t index, const uint8_t *bytes, int32_t length) {
    return sqlite3_bind_blob(statement, index, bytes, length, SQLITE_TRANSIENT);
}

const char *sqlite_shim_column_blob(sqlite3_stmt *statement, int32_t column) {
    return (const char *)sqlite3_column_blob(statement, column);
}

/* The wrapper owns settlement while a transaction callback borrows its
 * connection. SQLite checks transaction/savepoint SQL at prepare time,
 * including when a statement is re-prepared during stepping. */
static int deny_transaction_control(void *context, int action, const char *first, const char *second, const char *database, const char *trigger) {
    (void)context;
    (void)first;
    (void)second;
    (void)database;
    (void)trigger;
    return action == SQLITE_TRANSACTION || action == SQLITE_SAVEPOINT ? SQLITE_DENY : SQLITE_OK;
}

int32_t sqlite_shim_guard_transaction(sqlite3 *database, int32_t enabled) {
    return sqlite3_set_authorizer(database, enabled ? deny_transaction_control : NULL, NULL);
}

/* `sqlite3_prepare_v2` compiles the first statement and sets `tail` to the
 * text after it. Returning the unused byte count lets Linea refuse a string
 * that holds a second statement without subtracting two C addresses. */
int32_t sqlite_shim_prepare(sqlite3 *database, const char *sql, int32_t length, sqlite3_stmt **statement, int32_t *unused) {
    const char *tail = sql + length;
    int32_t code = sqlite3_prepare_v2(database, sql, length, statement, &tail);
    *unused = (int32_t)(sql + length - tail);
    return code;
}
