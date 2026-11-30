#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The internal ABI receives a pointer to the descriptor's two words. */
typedef struct {
    uint64_t base;
    uint64_t length;
} Borrow;

extern uint64_t test_borrowed_packets(Borrow *, const Borrow *, uint64_t);
extern void test_borrowed_update(Borrow *, const Borrow *, uint64_t);

enum { active = 17, capacity = 64 };

static uint64_t entered_packets;

void test_borrowed_packet_entered(void) {
    ++entered_packets;
}

static uint64_t address(const void *value) {
    return (uint64_t)(uintptr_t)value;
}

static void require(int condition, const char *name) {
    if (!condition) {
        fprintf(stderr, "borrowed guard: %s\n", name);
        exit(1);
    }
}

static void compare_update(const char *name, unsigned destination, unsigned source,
                           int expect_packets) {
    float data[capacity], expected[capacity];
    for (unsigned index = 0; index < capacity; ++index)
        data[index] = expected[index] = (float)(index + 1);

    Borrow view = {address(data + destination), capacity - destination};
    const Borrow slice = {address(data + source), capacity - source};
    const uint64_t packets = test_borrowed_packets(&view, &slice, active);
    require((packets != 0) == expect_packets, name);

    /* Read expected after each store. A forward overlap depends on that
       traversal order, so an incorrectly packed execution differs here. */
    for (unsigned index = 0; index < active; ++index)
        expected[destination + index] = expected[source + index + 1] * 2.0f;
    entered_packets = 0;
    test_borrowed_update(&view, &slice, active);
    require(entered_packets == packets, name);
    require(memcmp(data, expected, sizeof data) == 0, name);
}

__attribute__((constructor)) static void check_borrowed_guards(void) {
    compare_update("disjoint active ranges in one allocation", 22, 0, 1);
    compare_update("adjacent destination after shifted source", 18, 0, 1);
    compare_update("adjacent destination before shifted source", 0, 16, 1);
    compare_update("identical active ranges", 1, 0, 0);
    compare_update("forward overlap keeps scalar dependence", 2, 0, 0);
    compare_update("reverse overlap stays scalar", 0, 0, 0);

    float from[active + 1] = {0}, to[active] = {0};
    Borrow view = {address(to), active};
    Borrow slice = {address(from), active + 1};
    require(test_borrowed_packets(&view, &slice, active) != 0, "separate buffers with exact extents");

    slice.length = active;
    require(test_borrowed_packets(&view, &slice, active) == 0, "shifted source exceeds extent");
    slice.length = UINT64_MAX / sizeof(float) + 1;
    require(test_borrowed_packets(&view, &slice, active) == 0, "descriptor length overflows bytes");

    slice.length = active + 1;
    slice.base = UINT64_MAX - 32;
    require(test_borrowed_packets(&view, &slice, active) == 0, "read address wraps");
    slice.base = address(from);
    view.base = UINT64_MAX - 32;
    require(test_borrowed_packets(&view, &slice, active) == 0, "write address wraps");

    /* Metadata is addressed here only by the probe. There is no element
       access through these intentionally invalid descriptors. */
    struct { Borrow value; uint64_t padding[16]; } read_metadata = {slice, {0}};
    struct { Borrow value; uint64_t padding[16]; } write_metadata = {view, {0}};
    write_metadata.value.base = address(&read_metadata.value.length);
    require(test_borrowed_packets(&write_metadata.value, &read_metadata.value, active) == 0,
            "write aliases source metadata");
    write_metadata.value.base = address(&write_metadata.value);
    require(test_borrowed_packets(&write_metadata.value, &read_metadata.value, active) == 0,
            "write aliases its own metadata");

    view = (Borrow){0, 0};
    slice = (Borrow){0, 0};
    require(test_borrowed_packets(&view, &slice, 0) == 0, "empty range has no packets");
    entered_packets = 0;
    test_borrowed_update(&view, &slice, 0);
    require(entered_packets == 0, "empty range enters no packets");
}
