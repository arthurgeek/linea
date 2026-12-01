#include <stdint.h>
#include <stdio.h>

uint64_t precondition_body(void) {
    puts("body");
    fflush(stdout);
    return 0;
}

uint64_t precondition_call(uint64_t (*visit)(void *, uint64_t), void *context, uint64_t active) {
    puts("before");
    fflush(stdout);
    uint64_t answer = visit(context, active);
    puts("after");
    fflush(stdout);
    return answer;
}
