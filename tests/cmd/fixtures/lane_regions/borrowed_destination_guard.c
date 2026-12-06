#include "../unoptimized_c.h"

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { elements = 64 };

typedef struct {
    uint64_t base;
    uint64_t length;
} View;

typedef struct {
    char padding;
    float value;
} FloatAlignment;

extern uint64_t test_borrowed_destination_full(const float *, View *);

static int observed_path = -2;

void test_borrowed_destination_path(int direct) {
    if (observed_path == -2)
        return;
    if (observed_path != -1)
        exit(1);
    observed_path = direct;
}

static uint32_t next_bits(uint32_t *state) {
    uint32_t bits = *state;
    bits ^= bits << 13;
    bits ^= bits >> 17;
    bits ^= bits << 5;
    return *state = bits;
}

static uint32_t reference(float input) {
    volatile float product = input * input;
    float result = product + 0.25f;
    uint32_t bits;
    memcpy(&bits, &result, sizeof(bits));
    return (bits & 0x7fffffffu) > 0x7f800000u ? 0x7fc00000u : bits;
}

static void check(ptrdiff_t delta, uint32_t *state) {
    static const uint32_t edges[] = {
        0, 0x80000000u, 1, 0x80000001u, 0x007fffffu, 0x00800000u,
        0x7f7fffffu, 0x7f800000u, 0xff800000u, 0x7f800001u, 0xffc10000u,
    };
    float storage[elements * 5];
    unsigned char expected[sizeof(storage)];
    uint32_t answer[elements];
    float *input = storage + elements * 2;
    unsigned char *bytes = (unsigned char *)&storage;
    unsigned char *output = bytes + elements * 2 * sizeof(float) + delta;
    memset(storage, 0xa5, sizeof(storage));
    for (size_t i = 0; i < elements; ++i) {
        uint32_t bits = i < sizeof(edges) / sizeof(*edges) ? edges[i] : next_bits(state);
        memcpy(&input[i], &bits, sizeof(bits));
        answer[i] = reference(input[i]);
    }
    memcpy(expected, storage, sizeof(storage));
    memcpy(expected + (output - bytes), answer, sizeof(answer));

    const ptrdiff_t extent = (ptrdiff_t)sizeof(answer);
    const int direct = (delta <= -extent || delta >= extent) &&
                       (uintptr_t)output % offsetof(FloatAlignment, value) == 0;
    const int wanted = PACKED ? direct : -1;
    View destination = {(uint64_t)(uintptr_t)output, elements};
    observed_path = -1;
    test_borrowed_destination_full(input, &destination);
    if (observed_path != wanted || memcmp(storage, expected, sizeof(storage)) != 0) {
        fprintf(stderr, "borrowed destination offset %td (expected path %d, got %d)\n",
                delta, wanted, observed_path);
        exit(1);
    }
}

__attribute__((constructor)) static void check_borrowed_destinations(void) {
    const ptrdiff_t edge = (ptrdiff_t)(elements + 4) * sizeof(float);
    uint32_t state = 0xa59291e3u;
    for (unsigned trial = 0; trial < 3; ++trial)
        for (ptrdiff_t delta = -edge; delta <= edge; ++delta)
            check(delta, &state);
    observed_path = -2;
}
