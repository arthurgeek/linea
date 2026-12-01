#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

extern void single_plain(float *, const float *);
extern void single_requested(float *, const float *);
extern void chain32_plain(float *, const float *, const float *);
extern void chain32_requested(float *, const float *, const float *);
extern void chain64_plain(double *, const double *, const double *);
extern void chain64_requested(double *, const double *, const double *);

typedef void (*Function32)(float *, const float *, const float *);
typedef void (*Function64)(double *, const double *, const double *);
struct Guard { void *base; size_t size; unsigned char *data; };

static struct Guard guarded(size_t bytes) {
    const long page_size = sysconf(_SC_PAGESIZE);
    if (page_size <= 0) abort();
    const size_t page = (size_t)page_size;
    const size_t body = (bytes + page - 1) / page * page;
    void *base = mmap(NULL, body + 2 * page, PROT_NONE,
                      MAP_PRIVATE | MAP_ANON, -1, 0);
    if (base == MAP_FAILED || mprotect((char *)base + page, body,
                                       PROT_READ | PROT_WRITE) != 0) abort();
    return (struct Guard){base, body + 2 * page,
                          (unsigned char *)base + page + body - bytes};
}
static void release(struct Guard allocation) {
    if (munmap(allocation.base, allocation.size) != 0) abort();
}
static float from32(uint32_t bits) { float v; memcpy(&v, &bits, 4); return v; }
static uint32_t bits32(float v) { uint32_t bits; memcpy(&bits, &v, 4); return bits; }
static double from64(uint64_t bits) { double v; memcpy(&v, &bits, 8); return v; }
static uint64_t bits64(double v) { uint64_t bits; memcpy(&bits, &v, 8); return bits; }
static float canonical32(float v) {
    return (bits32(v) & UINT32_C(0x7fffffff)) > UINT32_C(0x7f800000)
        ? from32(UINT32_C(0x7fc00000)) : v;
}
static double canonical64(double v) {
    return (bits64(v) & UINT64_C(0x7fffffffffffffff)) > UINT64_C(0x7ff0000000000000)
        ? from64(UINT64_C(0x7ff8000000000000)) : v;
}
static uint32_t reference32(float left, float right, int chain) {
    volatile float product = left * (chain ? right : 2.0f);
    float value = canonical32(product);
    if (chain) { volatile float sum = value + left; value = canonical32(sum); }
    return bits32(value);
}
static uint64_t reference64(double left, double right) {
    volatile double product = left * right;
    double value = canonical64(product);
    volatile double sum = value + left;
    return bits64(canonical64(sum));
}
static void single0(float *out, const float *left, const float *right) {
    (void)right; single_plain(out, left);
}
static void single1(float *out, const float *left, const float *right) {
    (void)right; single_requested(out, left);
}

static int check32(Function32 function, size_t count, int chain) {
    const uint32_t edges[] = {UINT32_C(0x7f800001), UINT32_C(0xff800001),
        UINT32_C(0x80000000), 0, 1, UINT32_C(0x80000001),
        UINT32_C(0x3f800001), UINT32_C(0xbf800001), UINT32_C(0x7f7fffff)};
    for (size_t batch = 0; batch < 9; batch++) for (size_t mode = 0; mode < 5; mode++) {
        const size_t extra = mode == 2 || mode == 4;
        struct Guard a = guarded((count + extra) * 4);
        struct Guard b = guarded((count + extra) * 4);
        struct Guard result = guarded(count * 4);
        float *left = (float *)a.data, *right = (float *)b.data;
        uint32_t before_left[33], before_right[33];
        for (size_t i = 0; i < count; i++) {
            before_left[i] = edges[(i + batch) % 9];
            before_right[i] = edges[(i + batch + 1) % 9];
            left[i] = from32(before_left[i]); right[i] = from32(before_right[i]);
        }
        float *out = mode == 0 ? (float *)result.data :
                     mode == 1 ? left : mode == 2 ? left + 1 :
                     mode == 3 ? right : right + 1;
        function(out, left, right);
        for (size_t i = 0; i < count; i++) {
            if (bits32(out[i]) != reference32(from32(before_left[i]), from32(before_right[i]), chain) ||
                (mode == 0 && (bits32(left[i]) != before_left[i] || bits32(right[i]) != before_right[i]))) {
                fprintf(stderr, "f32 snapshot mismatch: length=%zu mode=%zu lane=%zu\n", count, mode, i);
                return 1;
            }
        }
        release(a); release(b); release(result);
    }
    return 0;
}
static int check64(Function64 function) {
    const uint64_t edges[] = {UINT64_C(0x7ff0000000000001), UINT64_C(0xfff0000000000001),
        UINT64_C(0x8000000000000000), 0, 1, UINT64_C(0x8000000000000001),
        UINT64_C(0x3ff0000000000001), UINT64_C(0xbff0000000000001), UINT64_C(0x7fefffffffffffff)};
    for (size_t batch = 0; batch < 9; batch++) for (size_t mode = 0; mode < 5; mode++) {
        const size_t extra = mode == 2 || mode == 4;
        struct Guard a = guarded((17 + extra) * 8), b = guarded((17 + extra) * 8);
        struct Guard result = guarded(17 * 8);
        double *left = (double *)a.data, *right = (double *)b.data;
        uint64_t before_left[17], before_right[17];
        for (size_t i = 0; i < 17; i++) {
            before_left[i] = edges[(i + batch) % 9]; before_right[i] = edges[(i + batch + 1) % 9];
            left[i] = from64(before_left[i]); right[i] = from64(before_right[i]);
        }
        double *out = mode == 0 ? (double *)result.data :
                      mode == 1 ? left : mode == 2 ? left + 1 :
                      mode == 3 ? right : right + 1;
        function(out, left, right);
        for (size_t i = 0; i < 17; i++) {
            if (bits64(out[i]) != reference64(from64(before_left[i]), from64(before_right[i])) ||
                (mode == 0 && (bits64(left[i]) != before_left[i] || bits64(right[i]) != before_right[i]))) {
                fprintf(stderr, "f64 snapshot mismatch: mode=%zu lane=%zu\n", mode, i);
                return 1;
            }
        }
        release(a); release(b); release(result);
    }
    return 0;
}
int main(void) {
    if (check32(single0, 4, 0) || check32(single1, 4, 0) ||
        check32(chain32_plain, 33, 1) || check32(chain32_requested, 33, 1) ||
        check64(chain64_plain) || check64(chain64_requested)) return 1;
    puts("6 source return bodies preserve snapshots, exact tails and raw floating bits");
    return 0;
}
