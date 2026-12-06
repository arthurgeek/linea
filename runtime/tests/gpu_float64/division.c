/* Compare the actual Int64 shader with independent strict binary64 CPU division. */
#include "../../gpu.h"
#include <fenv.h>
#include <float.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CAPACITY 425000u
#define GUARDS 64u
#define SIGN UINT64_C(0x8000000000000000)
#define INFINITY_BITS UINT64_C(0x7ff0000000000000)
#define CANONICAL_NAN UINT64_C(0x7ff8000000000000)
#define ONE_BITS UINT64_C(0x3ff0000000000000)
#define TWO_BITS UINT64_C(0x4000000000000000)
#define HALF_BITS UINT64_C(0x3fe0000000000000)
#define FRACTION UINT64_C(0x000fffffffffffff)

static uint64_t left[CAPACITY], right[CAPACITY], output[CAPACITY + GUARDS];
static uint32_t count;

static void append(uint64_t a, uint64_t b) {
    if (count == CAPACITY) abort();
    left[count] = a;
    right[count++] = b;
}

static uint64_t reference(uint64_t a, uint64_t b) {
    double x, y;
    memcpy(&x, &a, sizeof(x));
    memcpy(&y, &b, sizeof(y));
    volatile double lhs = x, rhs = y, quotient = lhs / rhs;
    double answer = quotient;
    uint64_t bits;
    memcpy(&bits, &answer, sizeof(bits));
    return (bits & ~SIGN) > INFINITY_BITS ? CANONICAL_NAN : bits;
}

static void checked(long status, const char *action) {
    if (status < 0) {
        fprintf(stderr, "%s failed: %ld\n", action, status);
        exit(1);
    }
}

static uint64_t random_word(uint64_t *state) {
    uint64_t x = *state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    *state = x;
    return x * UINT64_C(2685821657736338717);
}

static void fill_cases(void) {
    const struct { uint64_t a, b, expected; } fixed[] = {
        { 0, SIGN, CANONICAL_NAN },
        { ONE_BITS, SIGN, SIGN | INFINITY_BITS },
        { INFINITY_BITS, INFINITY_BITS, CANONICAL_NAN },
        { INFINITY_BITS, SIGN | TWO_BITS, SIGN | INFINITY_BITS },
        { ONE_BITS, SIGN | INFINITY_BITS, SIGN },
        { INFINITY_BITS | 1, ONE_BITS, CANONICAL_NAN },
        { ONE_BITS, SIGN | CANONICAL_NAN | 1, CANONICAL_NAN },
        { 1, TWO_BITS, 0 },
        { SIGN | 1, TWO_BITS, SIGN },
        { 3, TWO_BITS, 2 },
        { 5, TWO_BITS, 2 },
        { 7, TWO_BITS, 4 },
        { UINT64_C(0x001fffffffffffff), TWO_BITS, UINT64_C(0x0010000000000000) },
        { UINT64_C(0x0010000000000000), TWO_BITS, UINT64_C(0x0008000000000000) },
        { ONE_BITS, UINT64_C(0x4008000000000000), UINT64_C(0x3fd5555555555555) },
        { TWO_BITS, UINT64_C(0x4008000000000000), UINT64_C(0x3fe5555555555555) },
        { UINT64_C(0x7fefffffffffffff), HALF_BITS, INFINITY_BITS },
    };
    for (size_t i = 0; i < sizeof(fixed) / sizeof(*fixed); ++i) {
        if (reference(fixed[i].a, fixed[i].b) != fixed[i].expected) {
            fprintf(stderr, "CPU binary64 quotient disagreed with fixed case %zu\n", i);
            exit(1);
        }
        append(fixed[i].a, fixed[i].b);
    }
    const uint64_t special[] = {
        0, SIGN, 1, SIGN | 1, FRACTION, SIGN | FRACTION,
        FRACTION + 1, (FRACTION + 1) | SIGN, ONE_BITS, ONE_BITS | SIGN, ONE_BITS + 1,
        INFINITY_BITS - 1, SIGN | (INFINITY_BITS - 1),
        INFINITY_BITS, SIGN | INFINITY_BITS, INFINITY_BITS | 1, CANONICAL_NAN | 1,
    };
    for (size_t a = 0; a < sizeof(special) / sizeof(*special); ++a)
        for (size_t b = 0; b < sizeof(special) / sizeof(*special); ++b)
            append(special[a], special[b]);

    /* Cover every encoded exponent. Include differences around underflow,
     * normal/subnormal transition, overflow and normalized ratio 1. */
    const int gaps[] = {-1075, -1074, -1073, -1023, -1022, -1, 0, 1, 1023, 1024};
    const uint64_t edges[] = {0, 1, FRACTION / 2, FRACTION / 2 + 1, FRACTION - 1, FRACTION};
    for (int a = 0; a <= 2047; ++a)
        for (size_t g = 0; g < sizeof(gaps) / sizeof(*gaps); ++g) {
            const int b = a - gaps[g];
            if (b < 0 || b > 2047) continue;
            for (size_t e = 0; e < sizeof(edges) / sizeof(*edges); ++e) {
                const uint64_t x = ((uint64_t)a << 52) | edges[e];
                const uint64_t y = ((uint64_t)b << 52) | edges[5 - e];
                append(x, y);
                append(x, y | SIGN);
            }
        }
    uint64_t state = UINT64_C(0x179bd31b7664bf29);
    for (size_t i = 0; i < 262144; ++i) {
        const uint64_t a = random_word(&state);
        const uint64_t b = random_word(&state);
        append(a, b);
    }
    /* Always leave a partial final workgroup to exercise the output guard. */
    if (count % GUARDS == 0) append(ONE_BITS, TWO_BITS);
}

int main(int argc, char **argv) {
    const int optional = argc == 3 && strcmp(argv[2], "--if-supported") == 0;
    if ((argc != 2 && !optional) || sizeof(double) != sizeof(uint64_t) || FLT_RADIX != 2 ||
        DBL_MANT_DIG != 53 || DBL_MAX_EXP != 1024 || FLT_EVAL_METHOD != 0 || fesetround(FE_TONEAREST)) {
        fputs("expected a SPIR-V image and strict binary64 CPU arithmetic\n", stderr);
        return 2;
    }
    const long device = linea_gpu_open();
    checked(device, "open GPU");
    if (!linea_gpu_supports_int64(device)) {
        linea_gpu_close(device);
        if (optional) {
            puts("SKIP Int64 binary64 divide: selected device lacks shaderInt64");
            return 0;
        }
        fputs("Int64 binary64 divide requires shaderInt64 on the selected device\n", stderr);
        return 1;
    }
    fill_cases();
    FILE *file = fopen(argv[1], "rb");
    if (!file || fseek(file, 0, SEEK_END)) return 2;
    long bytes = ftell(file);
    if (bytes < 20 || bytes % 4 || fseek(file, 0, SEEK_SET)) return 2;
    void *image = malloc((size_t)bytes);
    if (!image || fread(image, 1, (size_t)bytes, file) != (size_t)bytes || fclose(file)) return 2;
    const struct linea_gpu_kernel kernel = {image, (unsigned long)bytes, 1ul | LINEA_GPU_KERNEL_I64};
    const unsigned long input_bytes = count * sizeof(uint64_t);
    const unsigned long output_bytes = (count + GUARDS) * sizeof(uint64_t);
    const long a = linea_gpu_buffer_new(device, input_bytes);
    const long b = linea_gpu_buffer_new(device, input_bytes);
    const long result = linea_gpu_buffer_new(device, output_bytes);
    checked(a, "allocate left input");
    checked(b, "allocate right input");
    checked(result, "allocate output");
    checked(linea_gpu_buffer_write(a, left, input_bytes), "write left input");
    checked(linea_gpu_buffer_write(b, right, input_bytes), "write right input");
    memset(output, 0xa5, output_bytes);
    checked(linea_gpu_buffer_write(result, output, output_bytes), "initialize output guards");
    const long job = linea_gpu_zip(a, b, result, (unsigned long)(uintptr_t)&kernel, count);
    checked(job, "submit Int64 binary64 quotient");
    checked(linea_gpu_wait(job), "wait for quotient");
    linea_gpu_submission_drop(job);
    checked(linea_gpu_buffer_read(result, output, output_bytes), "download quotient");
    unsigned mismatches = 0;
    for (uint32_t i = 0; i < count; ++i) {
        const uint64_t expected = reference(left[i], right[i]);
        if (output[i] == expected) continue;
        if (mismatches < 12)
            fprintf(stderr, "[%" PRIu32 "] %016" PRIx64 " / %016" PRIx64 " gave %016" PRIx64 ", expected %016" PRIx64 "\n",
                    i, left[i], right[i], output[i], expected);
        ++mismatches;
    }
    unsigned guard_writes = 0;
    for (uint32_t i = count; i < count + GUARDS; ++i)
        if (output[i] != UINT64_C(0xa5a5a5a5a5a5a5a5)) ++guard_writes;
    printf("Int64 binary64 divide: %" PRIu32 " pairs, %u mismatches, %u output guard writes\n", count, mismatches, guard_writes);
    linea_gpu_buffer_drop(result);
    linea_gpu_buffer_drop(b);
    linea_gpu_buffer_drop(a);
    linea_gpu_close(device);
    free(image);
    return mismatches || guard_writes ? 1 : 0;
}
