#ifndef LINEA_IDENTITY_H
#define LINEA_IDENTITY_H

#include <stdint.h>

/* One process-local identity counter, saturated at the last nonzero value.
 * Keeping the counter explicit lets the native contract test exercise the
 * boundary without touching the production counter or changing its ABI. */
static inline uint64_t linea_next_identity(uint64_t *last) {
    uint64_t current = __atomic_load_n(last, __ATOMIC_RELAXED);
    for (;;) {
        if (current == UINT64_MAX) return 0;
        const uint64_t next = current + 1;
        if (__atomic_compare_exchange_n(last, &current, next, 1,
                                        __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
            return next;
        }
    }
}

#endif
