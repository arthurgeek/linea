#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
static uint64_t created;
static uint64_t released;
void observer_reset(void) { created = 0; released = 0; }
uint64_t observer_created(uint64_t value) {
    if (value >= 5 || (created & (UINT64_C(1) << value))) abort();
    created |= UINT64_C(1) << value;
    return value;
}
void observer_released(uint64_t value) {
    if (value >= 5 || !(created & (UINT64_C(1) << value)) ||
        (released & (UINT64_C(1) << value))) {
        fputs("a linear value was released twice or was not created\n", stderr);
        abort();
    }
    released |= UINT64_C(1) << value;
}
void observer_complete(void) {
    if (created != released) {
        fputs("a refused or stored linear value was not released\n", stderr);
        abort();
    }
}
