#define _GNU_SOURCE
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#if WORD_BITS == 32
typedef uint32_t Word;
#define SIGN UINT32_C(0x80000000)
#define SNAN_A UINT32_C(0x7f812345)
#define SNAN_B UINT32_C(0xff812346)
#else
typedef uint64_t Word;
#define SIGN UINT64_C(0x8000000000000000)
#define SNAN_A UINT64_C(0x7ff0000000001234)
#define SNAN_B UINT64_C(0xfff0000000001235)
#endif

/* Test-only pointer wrappers call the production internal aggregate ABI. */
extern void test_eq(void *, const void *, const void *, const void *);
extern void test_lt(void *, const void *, const void *, const void *);
extern void test_le(void *, const void *, const void *, const void *);
extern void test_select(void *, const void *, const void *, const void *);

typedef struct {
    void *mapping;
    unsigned char *data;
    size_t page;
} Region;

static Region guarded(size_t bytes) {
    long page = sysconf(_SC_PAGESIZE);
    if (page <= 0 || bytes >= (size_t)page) exit(90);
    void *mapping = mmap(NULL, (size_t)page * 2, PROT_READ | PROT_WRITE,
                         MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (mapping == MAP_FAILED) exit(91);
    if (mprotect((unsigned char *)mapping + page, (size_t)page, PROT_NONE)) exit(92);
    Region result = {mapping, (unsigned char *)mapping + page - bytes, (size_t)page};
    return result;
}

static int check_guard(void) {
    Region left = guarded(LANES * sizeof(Word));
    Region right = guarded(LANES * sizeof(Word));
    Region mask = guarded(LANES);
    Region compared = guarded(LANES);
    Region selected = guarded(LANES * sizeof(Word));
    const Word a[] = {SNAN_A, SIGN, 0};
    const Word b[] = {SNAN_B, 0, SIGN};
    if ((uintptr_t)left.data % sizeof(Word) || !((uintptr_t)left.data % 16)) return 1;
    for (size_t lane = 0; lane < LANES; ++lane) {
        memcpy(left.data + lane * sizeof(Word), &a[lane % 3], sizeof(Word));
        memcpy(right.data + lane * sizeof(Word), &b[lane % 3], sizeof(Word));
        mask.data[lane] = 0;
    }
    void (*comparisons[])(void *, const void *, const void *, const void *) = {test_eq,test_lt,test_le};
    for (size_t op = 0; op < 3; ++op) {
        memset(compared.data, 0x55, LANES);
        comparisons[op](compared.data, left.data, right.data, mask.data);
        for (size_t lane = 0; lane < LANES; ++lane) {
            unsigned char expected = (unsigned char)(op != 1 && lane % 3 != 0);
            if (compared.data[lane] != expected) return 2;
        }
    }
    const unsigned char true_bytes[] = {128, 2, 255};
    for (size_t phase = 0; phase < 2; ++phase) {
        for (size_t lane = 0; lane < LANES; ++lane)
            mask.data[lane] = ((lane % 3 != 1) != (phase != 0)) ? true_bytes[lane % 3] : 0;
        test_select(selected.data, left.data, right.data, mask.data);
        for (size_t lane = 0; lane < LANES; ++lane) {
            Word got;
            memcpy(&got, selected.data + lane * sizeof(Word), sizeof(Word));
            Word expected = mask.data[lane] ? a[lane % 3] : b[lane % 3];
            if (got != expected) return 3;
        }
    }
    for (size_t lane = 0; lane < LANES; ++lane) {
        Word got_left, got_right;
        memcpy(&got_left, left.data + lane * sizeof(Word), sizeof(Word));
        memcpy(&got_right, right.data + lane * sizeof(Word), sizeof(Word));
        if (got_left != a[lane % 3] || got_right != b[lane % 3]) return 4;
    }
    /* The returned aggregate is independent until every input has been read.
     * Pointer-only test wrappers permit exact and shifted output overlap. */
    Region overlap = guarded((LANES + 1) * sizeof(Word));
    for (size_t direction = 0; direction < 3; ++direction) {
        size_t read_start = direction == 2 ? 1 : 0;
        size_t write_start = direction == 1 ? 1 : 0;
        for (size_t lane = 0; lane < LANES; ++lane) {
            memcpy(overlap.data + (read_start + lane) * sizeof(Word), &a[lane % 3], sizeof(Word));
            mask.data[lane] = lane % 2 ? true_bytes[lane % 3] : 0;
        }
        test_select(overlap.data + write_start * sizeof(Word),
                    overlap.data + read_start * sizeof(Word), right.data, mask.data);
        for (size_t lane = 0; lane < LANES; ++lane) {
            Word got;
            memcpy(&got, overlap.data + (write_start + lane) * sizeof(Word), sizeof(Word));
            Word expected = mask.data[lane] ? a[lane % 3] : b[lane % 3];
            if (got != expected) return 6;
        }
    }
    /* Overwriting the mask bytes early can change later selections too. */
    Region mask_alias = guarded(LANES * sizeof(Word));
    for (size_t lane = 0; lane < LANES; ++lane)
        mask_alias.data[lane] = lane % 2 ? true_bytes[lane % 3] : 0;
    test_select(mask_alias.data, left.data, right.data, mask_alias.data);
    for (size_t lane = 0; lane < LANES; ++lane) {
        Word got;
        memcpy(&got, mask_alias.data + lane * sizeof(Word), sizeof(Word));
        Word expected = lane % 2 ? a[lane % 3] : b[lane % 3];
        if (got != expected) return 7;
    }
    Region regions[] = {left,right,mask,compared,selected,overlap,mask_alias};
    for (size_t i = 0; i < sizeof(regions) / sizeof(regions[0]); ++i)
        if (munmap(regions[i].mapping, regions[i].page * 2)) return 5;
    return 0;
}

__attribute__((constructor)) static void check_masks(void) {
    int status = check_guard();
    if (status) exit(status);
}
