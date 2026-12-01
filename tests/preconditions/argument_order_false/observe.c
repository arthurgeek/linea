#include <stdint.h>
#include <stdio.h>

uint64_t precondition_visit(uint64_t number) {
    printf("visit:%llu\n", (unsigned long long)number);
    fflush(stdout);
    return number;
}

uint64_t precondition_body(void) {
    puts("body");
    fflush(stdout);
    return 0;
}
