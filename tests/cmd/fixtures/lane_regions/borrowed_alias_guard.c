#include "../unoptimized_c.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The internal ABI receives a pointer to the descriptor's two words. */
typedef struct {
    uint64_t base;
    uint64_t length;
} Borrow;

extern uint64_t test_borrowed_shifted_packets(Borrow *, const Borrow *, uint64_t, uint64_t);
extern void test_borrowed_shifted_update(Borrow *, const Borrow *, uint64_t, uint64_t);

static uint64_t test_borrowed_packets(Borrow *view, const Borrow *slice, uint64_t count) {
    return test_borrowed_shifted_packets(view, slice, count, 0);
}

static void test_borrowed_update(Borrow *view, const Borrow *slice, uint64_t count) {
    test_borrowed_shifted_update(view, slice, count, 0);
}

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
                           unsigned first, int expect_packets) {
    float data[capacity], expected[capacity];
    for (unsigned index = 0; index < capacity; ++index)
        data[index] = expected[index] = (float)(index + 1);

    Borrow view = {address(data + destination), capacity - destination};
    const Borrow slice = {address(data + source), capacity - source};
    const uint64_t packets = test_borrowed_shifted_packets(&view, &slice, active, first);
    require((packets != 0) == expect_packets, name);

    /* Read expected after each store. A forward overlap depends on that
       traversal order, so an incorrectly packed execution differs here. */
    for (unsigned index = 0; index < active; ++index)
        expected[destination + first + index] = expected[source + index + 1] * 2.0f;
    entered_packets = 0;
    test_borrowed_shifted_update(&view, &slice, active, first);
    require(entered_packets == packets, name);
    require(memcmp(data, expected, sizeof data) == 0, name);
}

static void compare_small_ranges(void) {
    float data[capacity], expected[capacity];
    const Borrow separate_dst = {address(data), active};
    const Borrow separate_src = {address(data + active), active + 1};
    Borrow dst = separate_dst;
    unsigned width = 1;
    while (width <= active && test_borrowed_packets(&dst, &separate_src, width) == 0)
        ++width;
    require(width >= 2 && width <= active, "determine the compiled packet width");

    for (unsigned read = 0; read < 8; ++read)
        for (unsigned write = 0; write < 8; ++write)
            for (unsigned read_len = 0; read_len <= 9; ++read_len)
                for (unsigned write_len = 0; write_len <= 9; ++write_len)
                    for (unsigned count = 0; count <= 9; ++count) {
                        const Borrow src = {address(data + read), read_len};
                        dst = (Borrow){address(data + write), write_len};
                        const int fits = count == 0 || (count + 1 <= read_len && count <= write_len);
                        const int overlaps = write < read + 1 + count && read + 1 < write + count;
                        const uint64_t packets = fits && !overlaps ? count / width : 0;
                        require(test_borrowed_packets(&dst, &src, count) == packets,
                                "small-range guard disagrees with the interval oracle");
                        if (!fits)
                            continue;
                        for (unsigned i = 0; i < capacity; ++i)
                            data[i] = expected[i] = (float)(i + 1);
                        for (unsigned i = 0; i < count; ++i)
                            expected[write + i] = expected[read + i + 1] * 2.0f;
                        entered_packets = 0;
                        test_borrowed_update(&dst, &src, count);
                        require(entered_packets == packets, "small-range packet count");
                        require(memcmp(data, expected, sizeof data) == 0, "small-range backing storage");
                    }
}

__attribute__((constructor)) static void check_borrowed_guards(void) {
    compare_update("disjoint active ranges in one allocation", 22, 0, 0, 1);
    compare_update("adjacent destination after shifted source", 18, 0, 0, 1);
    compare_update("adjacent destination before shifted source", 0, 16, 0, 1);
    compare_update("identical active ranges", 1, 0, 0, 0);
    compare_update("forward overlap keeps scalar dependence", 2, 0, 0, 0);
    compare_update("reverse overlap stays scalar", 0, 0, 0, 0);

    compare_update("runtime shift makes adjacent intervals", 0, 0, 18, 1);
    compare_update("runtime shift introduces forward overlap", 0, 17, 19, 0);

    float from[active + 1] = {0}, to[active] = {0};
    Borrow view = {address(to), active};
    Borrow slice = {address(from), active + 1};
    require(test_borrowed_packets(&view, &slice, active) != 0, "separate buffers with exact extents");

    require(test_borrowed_shifted_packets(&view, &slice, active, 1) == 0,
            "runtime shift puts the end outside the destination");
    require(test_borrowed_shifted_packets(&view, &slice, active, UINT64_MAX) == 0,
            "runtime shift wraps the exclusive end");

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
    compare_small_ranges();
}
