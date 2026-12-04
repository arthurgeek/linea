#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { elements = 64 };

typedef struct {
    uint64_t base;
    uint64_t length;
} View;

extern uint64_t test_borrowed_destination_full(const float *, View *);

static int observed_path = -2;

void test_borrowed_destination_path(int direct) {
    if (observed_path == -2)
        return;
    if (observed_path != -1)
        exit(1);
    observed_path = direct;
}

static void check(const char *name, float *input, unsigned char *output, int path) {
    float expected[elements];
    for (unsigned i = 0; i < elements; ++i) {
        input[i] = (float)(i + 1);
        expected[i] = input[i] * input[i] + 0.25f;
    }
    View destination = {(uint64_t)(uintptr_t)output, elements};
    observed_path = -1;
    test_borrowed_destination_full(input, &destination);
    if (observed_path != path || memcmp(output, expected, sizeof expected) != 0) {
        fprintf(stderr, "borrowed destination: %s (expected path %d, got %d)\n",
                name, path, observed_path);
        exit(1);
    }
}

__attribute__((constructor)) static void check_borrowed_destinations(void) {
    float input[elements + 1], separate[elements + 1];
    check("aligned disjoint", input, (unsigned char *)separate, PACKED ? 1 : -1);
    check("forward overlap", input, (unsigned char *)(input + 1), PACKED ? 0 : -1);
    check("unaligned view", input, (unsigned char *)separate + 1, PACKED ? 0 : -1);
    observed_path = -2;
}
