#define _GNU_SOURCE
#include "unoptimized_c.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
extern void test_zero_twice1(void *, const void *);
extern void test_zero_twice2(void *, const void *);
extern void test_zero_equal1(void *, const void *, const void *);
extern void test_zero_equal2(void *, const void *, const void *);
extern void test_zero_select1(void *, const void *, const void *, const void *);
extern void test_zero_select2(void *, const void *, const void *, const void *);
extern void test_one_twice(void *, const void *);
extern void test_one_equal(void *, const void *, const void *);
extern void test_one_select(void *, const void *, const void *, const void *);
static unsigned char *guard(size_t page) {
    void *memory = mmap(NULL, page * 2, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (memory == MAP_FAILED || mprotect(memory, page, PROT_READ | PROT_WRITE) != 0) abort();
    return (unsigned char *)memory;
}
/* This executes actual selected source bodies through additive test wrappers.
 * The source main still runs afterward; no production code/ABI is replaced. */
__attribute__((constructor)) static void check_guards(void) {
    long measured = sysconf(_SC_PAGESIZE);
    if (measured <= 0) abort();
    size_t page = (size_t)measured;
    unsigned char *a = guard(page), *b = guard(page), *out = guard(page), *mask = guard(page);
    void *inactive = a + page;
    test_zero_twice1(inactive, inactive); test_zero_twice2(inactive, inactive);
    test_zero_equal1(inactive, inactive, inactive); test_zero_equal2(inactive, inactive, inactive);
    test_zero_select1(inactive, inactive, inactive, inactive); test_zero_select2(inactive, inactive, inactive, inactive);
    uint32_t word = 1, actual = 0;
    memcpy(a + page - 4, &word, 4);
    test_one_twice(out + page - 4, a + page - 4);
    memcpy(&actual, out + page - 4, 4);
    if (actual != 2) abort();
    test_one_equal(mask + page - 1, a + page - 4, a + page - 4);
    if (mask[page - 1] != 1) abort();
    word = UINT32_C(0x7f800001); memcpy(a + page - 4, &word, 4);
    uint32_t other = UINT32_C(0x80000000); memcpy(b + page - 4, &other, 4);
    mask[page - 1] = 255;
    test_one_select(out + page - 4, mask + page - 1, a + page - 4, b + page - 4);
    memcpy(&actual, out + page - 4, 4); if (actual != word) abort();
    mask[page - 1] = 0;
    test_one_select(out + page - 4, mask + page - 1, a + page - 4, b + page - 4);
    memcpy(&actual, out + page - 4, 4); if (actual != other) abort();
    if (munmap(a, page * 2) || munmap(b, page * 2) || munmap(out, page * 2) || munmap(mask, page * 2)) abort();
    puts("selected zero helpers access no inactive storage; one-lane arithmetic and Bool helpers keep exact protected extents");
}
