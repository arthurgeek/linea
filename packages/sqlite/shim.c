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

/* A managed transaction can disappear even though the authorizer refused
 * explicit settlement: SQLite may roll back implicitly on a constraint
 * policy, trigger, I/O failure or allocation failure. Keep its first cause
 * until the Linea owner settles the callback. The authorizer context and all
 * guarded operations belong to the same exclusively borrowed connection. */
typedef struct {
    int32_t first_code;
    char *first_message;
} sqlite_shim_guard;

enum { managed_rollback = -100 };

int32_t sqlite_shim_guard_start(sqlite3 *database, sqlite_shim_guard **out) {
    *out = sqlite3_malloc(sizeof(**out));
    if (*out == NULL) return SQLITE_NOMEM;
    (*out)->first_code = SQLITE_OK;
    (*out)->first_message = NULL;
    /* The authorizer does not need a context pointer: the guard records
     * execution outcomes in the wrappers. This keeps state disposal safe
     * even when authorizer restoration itself fails. */
    return sqlite3_set_authorizer(database, deny_transaction_control, NULL);
}

int32_t sqlite_shim_guard_end(sqlite3 *database) {
    return sqlite3_set_authorizer(database, NULL, NULL);
}

void sqlite_shim_guard_release(sqlite_shim_guard *guard) {
    sqlite3_free(guard->first_message);
    sqlite3_free(guard);
}

int32_t sqlite_shim_guard_failure_code(const sqlite_shim_guard *guard) {
    return guard->first_code;
}

const char *sqlite_shim_guard_failure_message(const sqlite_shim_guard *guard) {
    return guard->first_message;
}

/* If SQLite has implicitly settled the transaction, capture the first
 * result and message before a finalize, subsequent call or cleanup can
 * overwrite them. Even when copying the message fails, retain its code. */
static int32_t observe_guard(sqlite3 *database, sqlite_shim_guard *guard, int32_t code) {
    if (guard->first_code != SQLITE_OK) return managed_rollback;
    if (!sqlite3_get_autocommit(database)) return code;
    if (code == SQLITE_OK || code == SQLITE_ROW || code == SQLITE_DONE) {
        guard->first_code = SQLITE_ABORT;
        guard->first_message = sqlite3_mprintf("managed transaction was rolled back");
        return managed_rollback;
    }
    guard->first_code = code;
    guard->first_message = sqlite3_mprintf("%s", sqlite3_errmsg(database));
    return code;
}

int32_t sqlite_shim_guard_step(sqlite3_stmt *statement, sqlite_shim_guard *guard) {
    sqlite3 *database = sqlite3_db_handle(statement);
    int32_t admission = observe_guard(database, guard, SQLITE_OK);
    if (admission != SQLITE_OK) return admission;
    return observe_guard(database, guard, sqlite3_step(statement));
}

int32_t sqlite_shim_guard_finalize(sqlite3_stmt *statement, sqlite_shim_guard *guard) {
    /* Finalization remains mandatory even after a transaction is lost. */
    sqlite3 *database = sqlite3_db_handle(statement);
    int32_t code = sqlite3_finalize(statement);
    (void)observe_guard(database, guard, code);
    return code;
}

/* sqlite3_exec stops on an error; here each actual statement is also
 * checked before preparing and stepping, because an implicitly settled
 * transaction must never let the remainder of a script run in autocommit. */
int32_t sqlite_shim_guard_exec(sqlite3 *database, sqlite_shim_guard *guard, const char *sql) {
    int32_t admission = observe_guard(database, guard, SQLITE_OK);
    if (admission != SQLITE_OK) return admission;
    while (*sql != '\0') {
        sqlite3_stmt *statement = NULL;
        const char *tail = sql;
        admission = observe_guard(database, guard, SQLITE_OK);
        if (admission != SQLITE_OK) return admission;
        int32_t code = sqlite3_prepare_v2(database, sql, -1, &statement, &tail);
        code = observe_guard(database, guard, code);
        if (code != SQLITE_OK) {
            if (statement != NULL) sqlite_shim_guard_finalize(statement, guard);
            return code;
        }
        if (statement != NULL) {
            do {
                code = sqlite_shim_guard_step(statement, guard);
            } while (code == SQLITE_ROW);
            int32_t finalized = sqlite_shim_guard_finalize(statement, guard);
            if (code != SQLITE_DONE) return code;
            if (finalized != SQLITE_OK) return finalized;
        }
        if (tail <= sql) break;
        sql = tail;
    }
    return observe_guard(database, guard, SQLITE_OK);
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

int32_t sqlite_shim_guard_prepare(sqlite3 *database, sqlite_shim_guard *guard, const char *sql, int32_t length, sqlite3_stmt **statement, int32_t *unused) {
    int32_t admission = observe_guard(database, guard, SQLITE_OK);
    if (admission != SQLITE_OK) return admission;
    int32_t code = sqlite_shim_prepare(database, sql, length, statement, unused);
    code = observe_guard(database, guard, code);
    if (code != SQLITE_OK && *statement != NULL) {
        sqlite_shim_guard_finalize(*statement, guard);
        *statement = NULL;
    }
    return code;
}
