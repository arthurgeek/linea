#include <stdint.h>

static _Thread_local void *original_context;

uint32_t boundary_identity(uint32_t (*visit)(void *), void *context) {
    if (original_context != 0 && context != original_context) return 91;
    return visit(context);
}

uint32_t boundary_dispatch(uint32_t (*visit)(void *), void *context) {
    original_context = context;
    uint32_t result = visit(context);
    original_context = 0;
    return result;
}
