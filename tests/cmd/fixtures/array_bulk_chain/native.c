#define _GNU_SOURCE
#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#ifndef MAP_ANONYMOUS
#define MAP_ANONYMOUS MAP_ANON
#endif

typedef void (*Kernel)(float *, const float *);
extern void bulk_fast0(float *, const float *);
extern void bulk_fast1(float *, const float *);
extern void bulk_original0(float *, const float *);
extern void bulk_original1(float *, const float *);
typedef float (*Callback)(float);
typedef void (*GuardedKernel)(float *, const float *, Callback);
extern void bulk_guarded0(float *, const float *, Callback);
extern void bulk_guarded1(float *, const float *, Callback);

enum { lanes = 17 };
static const uint32_t input[lanes] = {
    0, 2147483648u, 1, 2147483649u, 8388607, 8388608, 1056964608,
    3204448256u, 1065353216, 3212836864u, 1073741824, 3221225472u,
    2139095040, 4286578688u, 2143363909u, 2139095041, 1065353215
};
/* Independent, rounded operation-by-operation IEEE words, shared with the
 * authored source oracle. No optimized callback computes this expectation. */
static const uint32_t expected[lanes] = {
    0, 0, 1, 2147483649u, 3538943, 3538944, 1048818161, 3191019626u,
    1059223560, 3197499120u, 1073741824, 3201761280u, 2139095040,
    2143289344u, 2143289344u, 2143289344u, 1059223559
};

static size_t callback_count;
static int callback_order;

/* This callback is not the pure recurrence selected for lifting. The runtime
 * guard must preserve every call, its input snapshot and its source order. */
static float observed_identity(float value) {
    uint32_t word;
    memcpy(&word, &value, sizeof word);
    if (callback_count >= lanes || word != input[callback_count])
        callback_order = 0;
    ++callback_count;
    return value;
}

static int unknown_callback(GuardedKernel kernel, int shift) {
    float actual[lanes + 2];
    unsigned char model[sizeof actual];
    memset(actual, 0xa5, sizeof actual);
    memcpy(actual + 1, input, sizeof input);
    memcpy(model, actual, sizeof actual);
    memcpy(model + (size_t)(1 + shift) * sizeof(float), input, sizeof input);
    callback_count = 0;
    callback_order = 1;
    kernel(actual + 1 + shift, actual + 1, observed_identity);
    return callback_count == lanes && callback_order &&
           memcmp(actual, model, sizeof actual) == 0;
}

/* A helper that ignores the callback must fail the same witness. */
static void forced_stages(float *out, const float *in, Callback callback) {
    (void)callback;
    bulk_fast0(out, in);
}

static int overlap(Kernel kernel, int shift) {
    float actual[lanes + 2];
    unsigned char model[sizeof actual];
    memset(actual, 0xa5, sizeof actual);
    memcpy(actual + 1, input, sizeof input);
    memcpy(model, actual, sizeof actual);
    memcpy(model + (size_t)(1 + shift) * sizeof(float), expected, sizeof expected);
    kernel(actual + 1 + shift, actual + 1);
    return memcmp(actual, model, sizeof actual) == 0;
}

static int guarded(Kernel kernel, size_t page) {
    unsigned char *source = mmap(NULL, page * 2, PROT_READ | PROT_WRITE,
                                MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    unsigned char *result = mmap(NULL, page * 2, PROT_READ | PROT_WRITE,
                                MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (source == MAP_FAILED || result == MAP_FAILED) return 0;
    if (mprotect(source + page, page, PROT_NONE) ||
        mprotect(result + page, page, PROT_NONE)) return 0;
    unsigned char *in = source + page - sizeof input;
    unsigned char *out = result + page - sizeof expected;
    memset(in - 16, 0xa5, 16);
    memset(out - 16, 0x5a, 16);
    memcpy(in, input, sizeof input);
    if ((uintptr_t)in % sizeof(float) || (uintptr_t)out % sizeof(float) ||
        (uintptr_t)in % 16 == 0 || (uintptr_t)out % 16 == 0) return 0;
    kernel((float *)(void *)out, (const float *)(const void *)in);
    int valid = memcmp(out, expected, sizeof expected) == 0 &&
                memcmp(in, input, sizeof input) == 0;
    for (size_t i = 0; i < 16; ++i)
        valid = valid && in[-16 + (ptrdiff_t)i] == 0xa5 &&
                         out[-16 + (ptrdiff_t)i] == 0x5a;
    valid = valid && munmap(source, page * 2) == 0;
    valid = valid && munmap(result, page * 2) == 0;
    return valid;
}

static float canonical(float value) {
    uint32_t word;
    memcpy(&word, &value, sizeof word);
    if ((word & 0x7fffffffu) > 0x7f800000u) word = 0x7fc00000u;
    memcpy(&value, &word, sizeof value);
    return value;
}

/* A valid streaming implementation preserves disjoint/inplace/left results
 * but loses the original input under right overlap. This negative control
 * proves that the snapshot witness is not just an arithmetic comparison. */
static void streaming(float *out, const float *in) {
    for (size_t i = 0; i < lanes; ++i) {
        float value = in[i];
        for (unsigned stage = 0; stage < 3; ++stage) {
            volatile float first = canonical(value * 0.75f);
            volatile float square = canonical(value * value);
            volatile float second = canonical(square * 0.125f);
            value = canonical(first + second);
        }
        out[i] = value;
    }
}

int main(void) {
    typedef char float_must_have_ieee32_storage[sizeof(float) == 4 ? 1 : -1];
    (void)sizeof(float_must_have_ieee32_storage);
    long queried = sysconf(_SC_PAGESIZE);
    if (queried <= 0 || (size_t)queried <= sizeof input + 16) return 2;
    const Kernel kernels[] = { bulk_fast0, bulk_fast1,
                               bulk_original0, bulk_original1 };
    for (size_t k = 0; k < sizeof kernels / sizeof kernels[0]; ++k) {
        for (int shift = -1; shift <= 1; ++shift) {
            if (!overlap(kernels[k], shift)) {
                fprintf(stderr, "bulk snapshot mismatch kernel=%zu shift=%d\n", k, shift);
                return 1;
            }
        }
        if (!guarded(kernels[k], (size_t)queried)) {
            fprintf(stderr, "bulk protected-tail mismatch kernel=%zu\n", k);
            return 1;
        }
    }
    const GuardedKernel wrappers[] = { bulk_guarded0, bulk_guarded1 };
    for (size_t k = 0; k < sizeof wrappers / sizeof wrappers[0]; ++k) {
        for (int shift = -1; shift <= 1; ++shift) {
            if (!unknown_callback(wrappers[k], shift)) {
                fprintf(stderr, "bulk unknown callback mismatch kernel=%zu shift=%d\n", k, shift);
                return 1;
            }
        }
    }
    if (unknown_callback(forced_stages, 0)) {
        fputs("unknown callback witness accepted unconditional stage lifting\n", stderr);
        return 3;
    }
    if (!overlap(streaming, 0) || !overlap(streaming, -1) || overlap(streaming, 1)) {
        fputs("streaming overlap negative control was not distinguished\n", stderr);
        return 3;
    }
    return 0;
}
