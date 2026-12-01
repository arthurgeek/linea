/* Independent strict IEEE reference for the authored general scalar DAG fixture.
 * Each operation rounds separately. No emitted scalar clone computes expected
 * values, and pinned answers validate the host reference before differential use. */
#include <fenv.h>
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#pragma STDC FP_CONTRACT OFF

static float from32(uint32_t bits) { float x; memcpy(&x, &bits, 4); return x; }
static double from64(uint64_t bits) { double x; memcpy(&x, &bits, 8); return x; }
static uint32_t word32(float x) { uint32_t bits; memcpy(&bits, &x, 4); return bits; }
static uint64_t word64(double x) { uint64_t bits; memcpy(&bits, &x, 8); return bits; }
static float rounded32(float input) {
    uint32_t bits = word32(input);
    if ((bits & UINT32_C(0x7fffffff)) > UINT32_C(0x7f800000)) bits = UINT32_C(0x7fc00000);
    return from32(bits);
}
static double rounded64(double input) {
    uint64_t bits = word64(input);
    if ((bits & UINT64_C(0x7fffffffffffffff)) > UINT64_C(0x7ff0000000000000)) bits = UINT64_C(0x7ff8000000000000);
    return from64(bits);
}
static float op32(unsigned operation, float first, float second) {
    volatile float a = first, b = second, result;
    switch (operation) {
    case 0: result = a + b; break;
    case 1: result = a - b; break;
    default: result = a * b; break;
    }
    return rounded32(result);
}
static double op64(unsigned operation, double first, double second) {
    volatile double a = first, b = second, result;
    switch (operation) {
    case 0: result = a + b; break;
    case 1: result = a - b; break;
    default: result = a * b; break;
    }
    return rounded64(result);
}
static uint32_t reference32(unsigned kind, uint32_t input, uint32_t factor_bits) {
    float x = from32(input), factor = from32(factor_bits);
    if (kind == 3) return word32(x < 0.0f ? 1.0f : 2.0f);
    if (kind == 4) return word32(op32(0, op32(2, op32(0, x, from32(UINT32_C(0xc0400000))), factor), from32(UINT32_C(0x5f800000))));
    float square = op32(2, x, x);
    float scale = op32(2, x, factor);
    float bias = op32(2, factor, factor);
    float sum = op32(0, square, scale);
    return word32(sum < bias ? op32(0, sum, bias) : op32(1, sum, bias));
}
static uint64_t reference64(uint64_t input, uint64_t factor_bits) {
    double x = from64(input), factor = from64(factor_bits);
    double square = op64(2, x, x);
    double scale = op64(2, x, factor);
    double sum = op64(0, square, scale);
    if (factor < 0.0) return word64(sum) ^ UINT64_C(0x8000000000000000);
    return word64(op64(0, sum, factor));
}
static uint32_t reference_mixed(uint64_t input, uint32_t factor_bits) {
    volatile double x = from64(input);
    volatile float factor = from32(factor_bits), narrowed;
    if (factor == 0.0f) narrowed = (float)x;
    else {
        double widened = rounded64((double)factor);
        volatile double sum = op64(0, x, widened);
        narrowed = (float)sum;
    }
    return word32(rounded32(narrowed));
}
#define DECL32(kind, width) extern void lane_native_k##kind##_w##width(const uint32_t *, uint32_t, uint32_t *)
#define DECL64(width) extern void lane_native_k2_w##width(const uint64_t *, uint64_t, uint64_t *)
#define DECL_MIXED(width) extern void lane_native_k5_w##width(const uint64_t *, uint32_t, uint32_t *)
#define DECL_WIDTH(width) DECL32(0, width); DECL32(1, width); DECL32(3, width); DECL32(4, width); DECL64(width); DECL_MIXED(width)
DECL_WIDTH(2); DECL_WIDTH(4); DECL_WIDTH(8);
typedef void (*Kernel32)(const uint32_t *, uint32_t, uint32_t *);
typedef void (*Kernel64)(const uint64_t *, uint64_t, uint64_t *);
static const struct { Kernel32 kernel; unsigned kind, width; } cases32[] = {
#define CASE32(width) {lane_native_k0_w##width, 0, width}, {lane_native_k1_w##width, 1, width}, {lane_native_k3_w##width, 3, width}, {lane_native_k4_w##width, 4, width}
    CASE32(2), CASE32(4), CASE32(8)
};
static const struct { Kernel64 kernel; unsigned width; } cases64[] = {
    {lane_native_k2_w2, 2}, {lane_native_k2_w4, 4}, {lane_native_k2_w8, 8}
};
typedef void (*KernelMixed)(const uint64_t *, uint32_t, uint32_t *);
static const struct { KernelMixed kernel; unsigned width; } cases_mixed[] = {
    {lane_native_k5_w2, 2}, {lane_native_k5_w4, 4}, {lane_native_k5_w8, 8}
};
static const uint32_t words32[] = {
    0, UINT32_C(0x80000000), 1, UINT32_C(0x80000001), UINT32_C(0x007fffff), UINT32_C(0x00800000),
    UINT32_C(0x3f800000), UINT32_C(0x3f800001), UINT32_C(0xbf800001), UINT32_C(0x40000000),
    UINT32_C(0xc0000000), UINT32_C(0x3f000000), UINT32_C(0x1a800000), UINT32_C(0x7f7fffff),
    UINT32_C(0x7f800000), UINT32_C(0xff800000), UINT32_C(0x7fc12345), UINT32_C(0xffc12345),
    UINT32_C(0x7f800001), UINT32_C(0xff800001)
};
static const uint64_t words64[] = {
    0, UINT64_C(0x8000000000000000), 1, UINT64_C(0x8000000000000001),
    UINT64_C(0x000fffffffffffff), UINT64_C(0x0010000000000000), UINT64_C(0x3ff0000000000000),
    UINT64_C(0x3ff0000000000001), UINT64_C(0xbff0000000000001), UINT64_C(0x4000000000000000),
    UINT64_C(0xc000000000000000), UINT64_C(0x3fe0000000000000), UINT64_C(0x1e60000000000000),
    UINT64_C(0x7fefffffffffffff), UINT64_C(0x7ff0000000000000), UINT64_C(0xfff0000000000000),
    UINT64_C(0x36a0000000000000), UINT64_C(0x3ff0000010000000), UINT64_C(0x3ff0000030000000),
    UINT64_C(0x7ff8123456789abc), UINT64_C(0xfff8123456789abc), UINT64_C(0x7ff0000000000001), UINT64_C(0xfff0000000000001)
};
int main(void) {
    if (fesetround(FE_TONEAREST)) return 2;
    if (reference32(0, UINT32_C(0x1a800000), 0) != 2 ||
        reference32(0, UINT32_C(0x7f800001), 0) != UINT32_C(0x7fc00000) ||
        reference64(UINT64_C(0x1e60000000000000), 0) != 1 ||
        reference64(UINT64_C(0x3ff0000000000001), UINT64_C(0xbff0000000000001)) != UINT64_C(0x8000000000000000) ||
        reference64(UINT64_C(0x7ff0000000000001), UINT64_C(0xbff0000000000000)) != UINT64_C(0xfff8000000000000)) {
        fprintf(stderr, "independent IEEE reference failed a pinned answer\n"); return 3;
    }
    if (reference32(4, UINT32_C(0x40000000), UINT32_C(0x7f800000)) != UINT32_C(0xff800000) ||
        reference32(4, UINT32_C(0x40000000), 0) != UINT32_C(0x5f800000) ||
        reference_mixed(UINT64_C(0x36a0000000000000), 0) != 1 ||
        reference_mixed(UINT64_C(0x8000000000000000), 0) != UINT32_C(0x80000000) ||
        reference_mixed(UINT64_C(0x7ff0000000000001), 0) != UINT32_C(0x7fc00000) ||
        reference_mixed(UINT64_C(0x3ff0000010000000), 0) != UINT32_C(0x3f800000) ||
        reference_mixed(UINT64_C(0x3ff0000030000000), 0) != UINT32_C(0x3f800002)) return 3;
    for (size_t c = 0; c < sizeof cases32 / sizeof *cases32; ++c)
        for (size_t f = 0; f < sizeof words32 / sizeof *words32; ++f)
            for (size_t start = 0; start < sizeof words32 / sizeof *words32; ++start) {
                uint32_t input[8], output[10];
                memset(output, 0xa5, sizeof output);
                for (unsigned lane = 0; lane < cases32[c].width; ++lane) input[lane] = words32[(start + lane) % (sizeof words32 / sizeof *words32)];
                cases32[c].kernel(input, words32[f], output + 1);
                if (output[0] != UINT32_C(0xa5a5a5a5) || output[cases32[c].width + 1] != UINT32_C(0xa5a5a5a5)) return 4;
                for (unsigned lane = 0; lane < cases32[c].width; ++lane) {
                    uint32_t expected = reference32(cases32[c].kind, input[lane], words32[f]);
                    if (output[lane + 1] != expected) {
                        fprintf(stderr, "f32 kind%u width%u lane%u x=%08" PRIx32 " factor=%08" PRIx32 " expected=%08" PRIx32 " actual=%08" PRIx32 "\n", cases32[c].kind, cases32[c].width, lane, input[lane], words32[f], expected, output[lane + 1]); return 1;
                    }
                }
            }
    for (size_t c = 0; c < sizeof cases64 / sizeof *cases64; ++c)
        for (size_t f = 0; f < sizeof words64 / sizeof *words64; ++f)
            for (size_t start = 0; start < sizeof words64 / sizeof *words64; ++start) {
                uint64_t input[8], output[10];
                memset(output, 0xa5, sizeof output);
                for (unsigned lane = 0; lane < cases64[c].width; ++lane) input[lane] = words64[(start + lane) % (sizeof words64 / sizeof *words64)];
                cases64[c].kernel(input, words64[f], output + 1);
                if (output[0] != UINT64_C(0xa5a5a5a5a5a5a5a5) || output[cases64[c].width + 1] != UINT64_C(0xa5a5a5a5a5a5a5a5)) return 4;
                for (unsigned lane = 0; lane < cases64[c].width; ++lane) {
                    uint64_t expected = reference64(input[lane], words64[f]);
                    if (output[lane + 1] != expected) {
                        fprintf(stderr, "f64 width%u lane%u x=%016" PRIx64 " factor=%016" PRIx64 " expected=%016" PRIx64 " actual=%016" PRIx64 "\n", cases64[c].width, lane, input[lane], words64[f], expected, output[lane + 1]); return 1;
                    }
                }
            }
    for (size_t c = 0; c < sizeof cases_mixed / sizeof *cases_mixed; ++c)
        for (size_t f = 0; f < sizeof words32 / sizeof *words32; ++f)
            for (size_t start = 0; start < sizeof words64 / sizeof *words64; ++start) {
                uint64_t input[8];
                uint32_t output[10];
                memset(output, 0xa5, sizeof output);
                for (unsigned lane = 0; lane < cases_mixed[c].width; ++lane) input[lane] = words64[(start + lane) % (sizeof words64 / sizeof *words64)];
                cases_mixed[c].kernel(input, words32[f], output + 1);
                if (output[0] != UINT32_C(0xa5a5a5a5) || output[cases_mixed[c].width + 1] != UINT32_C(0xa5a5a5a5)) return 4;
                for (unsigned lane = 0; lane < cases_mixed[c].width; ++lane) {
                    uint32_t expected = reference_mixed(input[lane], words32[f]);
                    if (output[lane + 1] != expected) {
                        fprintf(stderr, "mixed width%u lane%u x=%016" PRIx64 " factor=%08" PRIx32 " expected=%08" PRIx32 " actual=%08" PRIx32 "\n", cases_mixed[c].width, lane, input[lane], words32[f], expected, output[lane + 1]); return 1;
                    }
                }
            }
    return 0;
}
