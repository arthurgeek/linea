#include "math_runtime.h"

#include <errno.h>
#include <fenv.h>
#include <float.h>
#include <math.h>
#include <limits.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#if defined(__aarch64__)
#include <arm_neon.h>
#elif defined(__x86_64__)
#include <emmintrin.h>
#endif

#if defined(__APPLE__) && defined(__aarch64__)
#include <dlfcn.h>
#include <pthread.h>
#endif

#pragma STDC FENV_ACCESS ON

_Static_assert(sizeof(double) == sizeof(uint64_t), "binary64 storage required");
_Static_assert(FLT_RADIX == 2 && DBL_MANT_DIG == 53 && DBL_MAX_EXP == 1024 &&
               DBL_MIN_EXP == -1021 && FLT_EVAL_METHOD == 0,
               "binary64 evaluation required");

#define SIGN UINT64_C(0x8000000000000000)
#define MAGNITUDE UINT64_C(0x7fffffffffffffff)
#define INFINITY_BITS UINT64_C(0x7ff0000000000000)
#define NAN_BITS UINT64_C(0x7ff8000000000000)
#define ONE_BITS UINT64_C(0x3ff0000000000000)

static uint64_t encoding(double value) {
    uint64_t result;
    memcpy(&result, &value, sizeof result);
    return result;
}

static double number(uint64_t bits) {
    double result;
    memcpy(&result, &bits, sizeof result);
    return result;
}

/* fenv saves exception masks/status and rounding. Save the architecture's
   control word too: gradual underflow must not depend on incoming FTZ/DAZ. */
static uint64_t control(void) {
#if defined(__aarch64__)
    uint64_t result;
    __asm__ volatile("mrs %0, fpcr" : "=r"(result));
    return result;
#elif defined(__x86_64__)
    unsigned result;
    __asm__ volatile("stmxcsr %0" : "=m"(result));
    return result;
#else
#error "Linea math needs a verified floating environment on this target"
#endif
}

static void set_control(uint64_t setting) {
#if defined(__aarch64__)
    __asm__ volatile("msr fpcr, %0" : : "r"(setting) : "memory");
#elif defined(__x86_64__)
    unsigned narrowed = (unsigned)setting;
    __asm__ volatile("ldmxcsr %0" : : "m"(narrowed) : "memory");
#endif
}

struct math_environment {
    int error;
    uint64_t control;
    fenv_t environment;
};

static struct math_environment enter(void) {
    struct math_environment saved;
    saved.error = errno;
    saved.control = control();
    if (fegetenv(&saved.environment) != 0 || fesetenv(FE_DFL_ENV) != 0) abort();
    uint64_t current = control();
#if defined(__aarch64__)
    /* FPCR: rounding 23:22, FZ24, DN25, FZ16=19, optional FIZ0/AH1. */
    current &= ~((UINT64_C(3) << 22) | (UINT64_C(3) << 24) |
                 (UINT64_C(1) << 19) | UINT64_C(3));
#elif defined(__x86_64__)
    /* MXCSR: rounding 14:13, FTZ15, DAZ6. */
    current &= ~UINT64_C(0xe040);
#endif
    set_control(current);
    return saved;
}

static void leave(const struct math_environment *saved) {
    if (fesetenv(&saved->environment) != 0) abort();
    set_control(saved->control);
    errno = saved->error;
}

/* Ordered compensated squares in binary64. The caller owns the typed
 * input slice and two disjoint state words. Publish only after the entire
 * slice has passed. A nonfinite intermediate retains the scalar fallback's
 * canonical NaN semantics by declining the native result. */
int linea_cpu_squared_sum_f32(unsigned long at, unsigned long count,
        unsigned long *total_bits, unsigned long *correction_bits) {
    _Static_assert(sizeof(float) == sizeof(uint32_t) && FLT_MANT_DIG == 24 &&
        FLT_MAX_EXP == 128 && FLT_MIN_EXP == -125, "binary32 storage required");
    if (count == 0) return 1;
    if (!at || count > (UINTPTR_MAX - at) / sizeof(float)) return -1;
    if ((*total_bits & MAGNITUDE) >= INFINITY_BITS ||
        (*correction_bits & MAGNITUDE) >= INFINITY_BITS) return -1;
    double total = number(*total_bits), correction = number(*correction_bits);
    const float *values = (const float *)(uintptr_t)at;
    const struct math_environment saved = enter();
    for (unsigned long i = 0; i < count; ++i) {
        uint32_t bits;
        memcpy(&bits, values + i, sizeof bits);
        if ((bits & UINT32_C(0x7f800000)) == UINT32_C(0x7f800000)) {
            leave(&saved);
            return 0;
        }
        const double x = values[i];
        const double adjusted = x * x - correction;
        const double next = total + adjusted;
        correction = (next - total) - adjusted;
        total = next;
    }
    const int completed = isfinite(total) && isfinite(correction);
    leave(&saved);
    if (!completed) return -1;
    *total_bits = encoding(total);
    *correction_bits = encoding(correction);
    return 1;
}

static _Atomic unsigned long cpu_matrix_admitted;
static _Atomic unsigned long cpu_direct_row_admitted;

unsigned long linea_cpu_matrix_admissions(void) {
    return atomic_load_explicit(&cpu_matrix_admitted, memory_order_relaxed);
}

unsigned long linea_cpu_direct_row_admissions(void) {
    return atomic_load_explicit(&cpu_direct_row_admitted, memory_order_relaxed);
}

#if defined(__APPLE__) && defined(__aarch64__)
/* The Apple LP64 CBLAS ABI accepts signed 32-bit dimensions and full
 * binary32 operands. The optional system framework is loaded once, with
 * no SDK dependency on other targets. The retained loader reference keeps
 * the resolved entry valid for the lifetime of the process. */
enum cpu_blas_layout { cpu_blas_row_major = 101 };
enum cpu_blas_transpose { cpu_blas_no_transpose = 111, cpu_blas_transposed = 112 };
typedef void (*cpu_sgemm_fn)(enum cpu_blas_layout, enum cpu_blas_transpose,
    enum cpu_blas_transpose, int, int, int, float, const float *, int,
    const float *, int, float, float *, int);
static pthread_once_t cpu_matrix_once = PTHREAD_ONCE_INIT;
static cpu_sgemm_fn cpu_sgemm;

static cpu_sgemm_fn open_cpu_sgemm(const char *path) {
    void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!library) return NULL;
    void *symbol = dlsym(library, "cblas_sgemm");
    if (!symbol || sizeof(symbol) != sizeof(cpu_sgemm)) {
        dlclose(library);
        return NULL;
    }
    cpu_sgemm_fn result;
    memcpy(&result, &symbol, sizeof(result));
    return result;
}

static void load_cpu_matrix(void) {
    /* The system BLAS entry loads just the matrix provider. The umbrella
     * framework also loads unrelated components on the first product. */
    cpu_sgemm = open_cpu_sgemm("/usr/lib/libblas.dylib");
    if (!cpu_sgemm)
        cpu_sgemm = open_cpu_sgemm("/System/Library/Frameworks/Accelerate.framework/Accelerate");
}

struct cpu_matrix_words {
    unsigned long left, right, output;
};

static int cpu_matrix_geometry(unsigned long batches, unsigned long rows,
        unsigned long inner, unsigned long columns, unsigned long flags, struct cpu_matrix_words *words) {
    if (flags > 3 || !batches || !rows || !inner || !columns || rows > INT_MAX ||
        inner > (1ul << 20) || columns > INT_MAX) return 0;
    const unsigned long limit = SIZE_MAX / sizeof(float);
    if (rows > limit / inner || inner > limit / columns || rows > limit / columns)
        return 0;
    const unsigned long left = rows * inner, right = inner * columns, output = rows * columns;
    if (batches > limit / left || batches > limit / right || batches > limit / output)
        return 0;
    /* A transposed right operand would otherwise require a full transpose.
     * For a short unbatched projection, the cost of that copy depends on
     * the size of the right matrix even when the product is below the
     * general work threshold. Ordinary rows already have a blocked path. */
    const int wide_projection = batches == 1 && flags == 2 && right >= (1ul << 17);
    /* Independent planes amortize admission over the entire batch. Require
     * enough work per call as well as in aggregate because Accelerate runs
     * one product per plane. Compare quotients to avoid overflowing work. */
    const unsigned long plane_work = batches >= 4 ? 1ul << 14 : 1ul << 16;
    const unsigned long batch_work = batches >= 4 ? 1ul << 17 : 1ul << 20;
    const int batched_product = batches > 1 &&
        output >= (plane_work + inner - 1) / inner &&
        batches * output >= (batch_work + inner - 1) / inner;
    if (rows == 1 && (flags & 2)) {
        if (right < (1ul << 14)) return 0;
    } else if (!wide_projection && !batched_product &&
               (output < ((1ul << 18) + inner - 1) / inner ||
               batches * output < ((1ul << 24) + inner - 1) / inner)) return 0;
    *words = (struct cpu_matrix_words){ batches * left, batches * right, batches * output };
    return 1;
}

/* Classify loaded words with integer vector instructions. Subtracting
 * one in a modular lane makes zero pass while rejecting every positive
 * subnormal magnitude below the smallest normal. */
struct cpu_magnitudes {
    uint32x4_t smallest_nonzero;
    uint32x4_t largest;
};

static inline struct cpu_magnitudes cpu_empty_magnitudes(void) {
    return (struct cpu_magnitudes){vdupq_n_u32(UINT32_MAX), vdupq_n_u32(0)};
}

static inline struct cpu_magnitudes cpu_magnitude_range(float32x4_t values) {
    const uint32x4_t magnitude = vandq_u32(vreinterpretq_u32_f32(values),
        vdupq_n_u32(UINT32_C(0x7fffffff)));
    return (struct cpu_magnitudes){vsubq_u32(magnitude, vdupq_n_u32(1)), magnitude};
}

static inline struct cpu_magnitudes cpu_merge_magnitudes(struct cpu_magnitudes a, struct cpu_magnitudes b) {
    return (struct cpu_magnitudes){
        vminq_u32(a.smallest_nonzero, b.smallest_nonzero), vmaxq_u32(a.largest, b.largest)
    };
}

// Reduce independent pairs before updating the running limits once per packet.
static inline struct cpu_magnitudes cpu_packet_range(float32x4x4_t values) {
    const struct cpu_magnitudes a = cpu_merge_magnitudes(
        cpu_magnitude_range(values.val[0]), cpu_magnitude_range(values.val[1]));
    const struct cpu_magnitudes b = cpu_merge_magnitudes(
        cpu_magnitude_range(values.val[2]), cpu_magnitude_range(values.val[3]));
    return cpu_merge_magnitudes(a, b);
}

static inline int cpu_magnitudes_admitted(struct cpu_magnitudes limits) {
    return vminvq_u32(limits.smallest_nonzero) >= UINT32_C(0x007fffff) &&
        vmaxvq_u32(limits.largest) <= UINT32_C(0x53800000);
}

static int cpu_operand_admitted(const float *values, unsigned long count) {
    struct cpu_magnitudes limits = cpu_empty_magnitudes();
    unsigned long i = 0;
    for (; count - i >= 16; i += 16) {
        const float32x4x4_t packet = vld1q_f32_x4(values + i);
        limits = cpu_merge_magnitudes(limits, cpu_packet_range(packet));
    }
    for (; count - i >= 4; i += 4)
        limits = cpu_merge_magnitudes(limits, cpu_magnitude_range(vld1q_f32(values + i)));
    uint32_t invalid = !cpu_magnitudes_admitted(limits);
    for (; i < count; ++i) {
        uint32_t word;
        memcpy(&word, values + i, sizeof(word));
        const uint32_t magnitude = word & UINT32_C(0x7fffffff);
        invalid |= magnitude != 0 && (magnitude < UINT32_C(0x00800000) || magnitude > UINT32_C(0x53800000));
    }
    return !invalid;
}

enum { cpu_row_limit = 2048 };

// Bound the private result to 8 KiB and only use full 16-word packets.
// Larger or irregular products keep the general Accelerate provider.
static int cpu_direct_row(unsigned long batches, unsigned long rows,
        unsigned long inner, unsigned long columns, unsigned long flags) {
    return batches == 1 && rows == 1 && flags == 2 &&
        inner % 16 == 0 && columns <= cpu_row_limit;
}

// A transposed single-row product reads each weight once. The full result
// stays private until the last weight has passed the same admission test
// as the general provider. Four independent accumulators cover 16 terms.
static int cpu_row_projection(const float *input, const float *weights, float *output,
        unsigned long inner, unsigned long columns) {
    if (!cpu_operand_admitted(input, inner)) return 0;
    float scratch[cpu_row_limit];
    const struct math_environment saved = enter();
    struct cpu_magnitudes limits = cpu_empty_magnitudes();
    for (unsigned long row = 0; row < columns; ++row) {
        // Keep all four sums in registers even in the checked size build.
        // The geometry check guarantees whole packets and a complete row.
        float32x4_t s0 = vdupq_n_f32(0), s1 = s0, s2 = s0, s3 = s0;
        const float *x = input;
        for (unsigned long remaining = inner; remaining; remaining -= 16) {
            const float32x4x4_t a = vld1q_f32_x4(x);
            const float32x4x4_t w = vld1q_f32_x4(weights);
            x += 16;
            weights += 16;
            limits = cpu_merge_magnitudes(limits, cpu_packet_range(w));
            s0 = vfmaq_f32(s0, a.val[0], w.val[0]);
            s1 = vfmaq_f32(s1, a.val[1], w.val[1]);
            s2 = vfmaq_f32(s2, a.val[2], w.val[2]);
            s3 = vfmaq_f32(s3, a.val[3], w.val[3]);
        }
        scratch[row] = vaddvq_f32(vaddq_f32(vaddq_f32(s0, s1), vaddq_f32(s2, s3)));
    }
    leave(&saved);
    if (!cpu_magnitudes_admitted(limits)) return 0;
    memcpy(output, scratch, columns * sizeof(float));
    return 1;
}

static int checked_cpu_range(unsigned long at, unsigned long words) {
    return at && words <= UINTPTR_MAX / sizeof(float) && at % sizeof(float) == 0 &&
        at <= UINTPTR_MAX - words * sizeof(float);
}

static int cpu_ranges_overlap(unsigned long a, unsigned long a_words,
        unsigned long b, unsigned long b_words) {
    return a < b + b_words * sizeof(float) && b < a + a_words * sizeof(float);
}

// The bounded exponential in std/scalar/float.lin, evaluated independently
// in four lanes. Each multiply and addition rounds separately.
static inline float32x4_t cpu_normal_exp(float32x4_t input) {
    const float32x4_t offset = vdupq_n_f32(12583168.0f);
    float32x4_t rounded = vaddq_f32(vmulq_f32(input, vdupq_n_f32(1.4426950408889634f)), offset);
    float32x4_t exponent = vsubq_f32(rounded, offset);
    float32x4_t r = vsubq_f32(input, vmulq_n_f32(exponent, 0.693145751953125f));
    r = vsubq_f32(r, vmulq_n_f32(exponent, 0.0000014286068203094172f));
    float32x4_t tail = vdupq_n_f32(0.0001984126984126984f);
    tail = vaddq_f32(vmulq_f32(tail, r), vdupq_n_f32(0.001388888888888889f));
    tail = vaddq_f32(vmulq_f32(tail, r), vdupq_n_f32(0.008333333333333333f));
    tail = vaddq_f32(vmulq_f32(tail, r), vdupq_n_f32(0.041666666666666664f));
    tail = vaddq_f32(vmulq_f32(tail, r), vdupq_n_f32(0.16666666666666667f));
    tail = vaddq_f32(vmulq_f32(tail, r), vdupq_n_f32(0.5f));
    float32x4_t p = vaddq_f32(vdupq_n_f32(1.0f), vaddq_f32(r, vmulq_f32(vmulq_f32(r, r), tail)));
    uint32x4_t bits = vaddq_u32(vreinterpretq_u32_f32(rounded), vdupq_n_u32(127));
    bits = vandq_u32(bits, vdupq_n_u32(255));
    return vmulq_f32(p, vreinterpretq_f32_u32(vshlq_n_u32(bits, 23)));
}

// Parallel form of gaussian_tail_factor and gelu_finish in std/tensor/activation.lin.
static inline float32x4_t cpu_gelu_packet(float32x4_t x) {
    // Keep NaN and limiting lanes out of the normal exponential domain.
    float32x4_t a = vabsq_f32(x);
    const uint32x4_t limit = vcgeq_f32(a, vdupq_n_f32(16.0f));
    const uint32x4_t zero = vceqq_f32(a, vdupq_n_f32(0.0f));
    const uint32x4_t nan = vmvnq_u32(vceqq_f32(x, x));
    a = vbslq_f32(vorrq_u32(limit, nan), vdupq_n_f32(0.0f), a);
    // Split the exponential above 12 to retain the negative subnormal tail.
    const uint32x4_t large = vcgtq_f32(a, vdupq_n_f32(12.0f));
    float32x4_t scale = vbslq_f32(large, vdupq_n_f32(-0.25f), vdupq_n_f32(-0.5f));
    const float32x4_t exp = cpu_normal_exp(vmulq_f32(vmulq_f32(scale, a), a));
    float32x4_t denom = vaddq_f32(a, vdupq_n_f32(2.0f));
    float32x4_t t = vdivq_f32(vsubq_f32(a, vdupq_n_f32(2.0f)), denom);
    float32x4_t p = vdupq_n_f32(0.000014659116097f);
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(-0.000054636409580f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(-0.00018689324633f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(0.00010549088877f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(0.00087074961821f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(0.00084725754396f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(-0.0019652340572f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(-0.0067430825325f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(-0.00046737593666f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(0.036720627884f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(0.028797227494f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(-0.33140452305f));
    p = vaddq_f32(vmulq_f32(p, t), vdupq_n_f32(0.67240800620f));
    float32x4_t factor = vdivq_f32(p, denom);
    float32x4_t term = vmulq_f32(vmulq_f32(vnegq_f32(a), factor), exp);
    float32x4_t tail = vbslq_f32(large, vmulq_f32(term, exp), term);
    const uint32x4_t neg = vcltq_f32(x, vdupq_n_f32(0.0f));
    float32x4_t result = vbslq_f32(neg, tail, vaddq_f32(x, tail));
    float32x4_t end = vbslq_f32(neg, vdupq_n_f32(-0.0f), x);
    const float32x4_t canonical = vreinterpretq_f32_u32(vdupq_n_u32(0x7fc00000));
    result = vbslq_f32(vorrq_u32(limit, zero), end, result);
    return vbslq_f32(nan, canonical, result);
}

// The mask consists of a zero prefix followed by excluded lanes. Check
// its entire suffix before publishing anything, including for empty rows.
static unsigned long cpu_active_prefix(const float *mask, unsigned long width) {
    const float32x4_t zero = vdupq_n_f32(0.0f);
    unsigned long i = 0;
    for (; i < width; i += 4) {
        uint32x4_t active = vceqq_f32(vld1q_f32(mask + i), zero);
        if (!vminvq_u32(active)) break;
    }
    if (i == width) return width;
    unsigned long count = i;
    while (count < i + 4 && mask[count] == 0.0f) ++count;
    for (unsigned long j = count; j < i + 4; ++j)
        if (mask[j] == 0.0f) return width + 1;
    for (i += 4; i < width; i += 4)
        if (vmaxvq_u32(vceqq_f32(vld1q_f32(mask + i), zero))) return width + 1;
    return count;
}

static int cpu_softmax_row(const float *values, const float *mask, float *output,
        unsigned long width, float factor) {
    const unsigned long count = cpu_active_prefix(mask, width);
    if (count > width) return 0;
    if (!count) {
        memset(output, 0, width * sizeof(float));
        return 1;
    }
    const unsigned long packets = count - count % 4;
    // Round the broadcast product before selecting the maximum or centering.
    float32x4_t high = vdupq_n_f32(values[0] * factor), low = high;
    for (unsigned long i = 0; i < packets; i += 4) {
        const float32x4_t v = vmulq_n_f32(vld1q_f32(values + i), factor);
        high = vmaxq_f32(high, v);
        low = vminq_f32(low, v);
    }
    float maximum = vmaxvq_f32(high), minimum = vminvq_f32(low);
    for (unsigned long i = packets; i < count; ++i) {
        float x = values[i] * factor;
        if (isnan(x) || x > maximum) maximum = x;
        if (x < minimum) minimum = x;
    }
    // The range check also rejects infinities, NaNs and overflow. Zero
    // ties can select either sign since exp(+0) and exp(-0) are both one.
    if (!(maximum - minimum <= 72.0f)) return 0;
    const float32x4_t peak = vdupq_n_f32(maximum);
    for (unsigned long i = 0; i < packets; i += 4) {
        float32x4_t centered = vsubq_f32(vmulq_n_f32(vld1q_f32(values + i), factor), peak);
        vst1q_f32(output + i, cpu_normal_exp(centered));
    }
    if (packets != count) {
        const uint32x4_t active = vceqzq_f32(vld1q_f32(mask + packets));
        const float32x4_t v = vbslq_f32(active, vmulq_n_f32(vld1q_f32(values + packets), factor), peak);
        vst1q_f32(output + packets, cpu_normal_exp(vsubq_f32(v, peak)));
    }
    // Preserve compensated_add's source order and every rounding point.
    float total = 0.0f, correction = 0.0f;
    for (unsigned long i = 0; i < count; ++i) {
        float adjusted = output[i] - correction;
        float next = total + adjusted;
        correction = (next - total) - adjusted;
        total = next;
    }
    const float32x4_t scale = vdupq_n_f32(total);
    for (unsigned long i = 0; i < packets; i += 4)
        vst1q_f32(output + i, vdivq_f32(vld1q_f32(output + i), scale));
    for (unsigned long i = packets; i < count; ++i) output[i] /= total;
    memset(output + count, 0, (width - count) * sizeof(float));
    return 1;
}
#endif

unsigned long linea_cpu_softmax_rows_f32(unsigned long input, unsigned long mask,
        unsigned long output, unsigned long count, unsigned long width, uint32_t factor_bits) {
#if defined(__APPLE__) && defined(__aarch64__)
    if (!count || width < 16 || width % 4 || count % width ||
        !checked_cpu_range(input, count) || !checked_cpu_range(mask, count) ||
        !checked_cpu_range(output, count) || cpu_ranges_overlap(input, count, output, count) ||
        cpu_ranges_overlap(mask, count, output, count)) return 0;
    const float *values = (const float *)(uintptr_t)input;
    const float *excluded = (const float *)(uintptr_t)mask;
    float *destination = (float *)(uintptr_t)output;
    float factor;
    memcpy(&factor, &factor_bits, sizeof factor);
    const struct math_environment saved = enter();
    unsigned long first = 0;
    while (first < count && cpu_softmax_row(values + first, excluded + first,
            destination + first, width, factor)) first += width;
    leave(&saved);
    return first / width;
#else
    (void)input;
    (void)mask;
    (void)output;
    (void)count;
    (void)width;
    (void)factor_bits;
    return 0;
#endif
}

int linea_cpu_gelu_f32(unsigned long input, unsigned long output, unsigned long count) {
#if defined(__APPLE__) && defined(__aarch64__)
    if (!count || count % 4 || !checked_cpu_range(input, count) ||
        !checked_cpu_range(output, count) || cpu_ranges_overlap(input, count, output, count))
        return 0;
    const float *source = (const float *)(uintptr_t)input;
    float *destination = (float *)(uintptr_t)output;
    const struct math_environment saved = enter();
    for (unsigned long i = 0; i < count; i += 4)
        vst1q_f32(destination + i, cpu_gelu_packet(vld1q_f32(source + i)));
    leave(&saved);
    return 1;
#else
    (void)input;
    (void)output;
    (void)count;
    return 0;
#endif
}

int linea_cpu_matrix_available(unsigned long batches, unsigned long rows,
        unsigned long inner, unsigned long columns, unsigned long flags) {
#if defined(__APPLE__) && defined(__aarch64__)
    struct cpu_matrix_words words;
    if (!cpu_matrix_geometry(batches, rows, inner, columns, flags, &words)) return 0;
    if (cpu_direct_row(batches, rows, inner, columns, flags)) return 1;
    const int saved_errno = errno;
    const int initialized = pthread_once(&cpu_matrix_once, load_cpu_matrix) == 0;
    errno = saved_errno;
    return initialized && cpu_sgemm != NULL;
#else
    (void)batches;
    (void)rows;
    (void)inner;
    (void)columns;
    (void)flags;
    return 0;
#endif
}

int linea_cpu_matmul_f32(unsigned long left_at, unsigned long left_count,
        unsigned long right_at, unsigned long right_count, unsigned long output_at,
        unsigned long output_count, unsigned long batches, unsigned long rows,
        unsigned long inner, unsigned long columns, unsigned long flags) {
#if defined(__APPLE__) && defined(__aarch64__)
    _Static_assert(sizeof(float) == sizeof(uint32_t) && FLT_MANT_DIG == 24 &&
        FLT_MAX_EXP == 128 && FLT_MIN_EXP == -125, "binary32 storage required");
    struct cpu_matrix_words words;
    if (!cpu_matrix_geometry(batches, rows, inner, columns, flags, &words) ||
        left_count != words.left || right_count != words.right || output_count != words.output ||
        !checked_cpu_range(left_at, left_count) || !checked_cpu_range(right_at, right_count) ||
        !checked_cpu_range(output_at, output_count) ||
        cpu_ranges_overlap(left_at, left_count, output_at, output_count) ||
        cpu_ranges_overlap(right_at, right_count, output_at, output_count) ||
        !linea_cpu_matrix_available(batches, rows, inner, columns, flags)) return 0;
    const float *a = (const float *)(uintptr_t)left_at, *b = (const float *)(uintptr_t)right_at;
    float *c = (float *)(uintptr_t)output_at;
    if (cpu_direct_row(batches, rows, inner, columns, flags)) {
        if (!cpu_row_projection(a, b, c, inner, columns)) return 0;
        atomic_fetch_add_explicit(&cpu_direct_row_admitted, 1, memory_order_relaxed);
        atomic_fetch_add_explicit(&cpu_matrix_admitted, 1, memory_order_relaxed);
        return 1;
    }
    /* Classify every operand before writing any plane. A refused operation
     * can therefore use the existing strict algorithm without partial state. */
    if (!cpu_operand_admitted(a, left_count) || !cpu_operand_admitted(b, right_count))
        return 0;
    const struct math_environment saved = enter();
    const enum cpu_blas_transpose ta = flags & 1 ? cpu_blas_transposed : cpu_blas_no_transpose;
    const enum cpu_blas_transpose tb = flags & 2 ? cpu_blas_transposed : cpu_blas_no_transpose;
    for (unsigned long batch = 0; batch < batches; ++batch)
        cpu_sgemm(cpu_blas_row_major, ta, tb, (int)rows, (int)columns, (int)inner,
            1.0f, a + batch * rows * inner, (int)(flags & 1 ? rows : inner),
            b + batch * inner * columns, (int)(flags & 2 ? inner : columns),
            0.0f, c + batch * rows * columns, (int)columns);
    leave(&saved);
    atomic_fetch_add_explicit(&cpu_matrix_admitted, 1, memory_order_relaxed);
    return 1;
#else
    (void)left_at; (void)left_count; (void)right_at; (void)right_count; (void)output_at;
    (void)output_count; (void)batches; (void)rows; (void)inner; (void)columns; (void)flags;
    return 0;
#endif
}

static double nearest(double (*operation)(double), double input) {
    const struct math_environment saved = enter();
    const double result = operation(input);
    leave(&saved);
    return result;
}

enum rounding { DOWN, UP, ZERO, EVEN };

/* Clear fractional significand bits and, when required, add one integral unit.
   This also preserves signed zero without doing floating-point arithmetic. */
static double integral(double input, enum rounding mode) {
    uint64_t bits = encoding(input);
    uint64_t magnitude = bits & MAGNITUDE;
    uint64_t sign = bits & SIGN;
    if (magnitude > INFINITY_BITS) return number(NAN_BITS);
    int exponent = (int)(magnitude >> 52) - 1023;
    if (exponent >= 52 || magnitude == 0) return input;
    if (exponent < 0) {
        int increment = (mode == DOWN && sign != 0) || (mode == UP && sign == 0) ||
                        (mode == EVEN && magnitude > UINT64_C(0x3fe0000000000000));
        return number(sign | (increment ? ONE_BITS : 0));
    }
    const unsigned fractional_bits = (unsigned)(52 - exponent);
    const uint64_t unit = UINT64_C(1) << fractional_bits;
    const uint64_t mask = unit - 1;
    const uint64_t fraction = magnitude & mask;
    if (fraction == 0) return input;
    magnitude &= ~mask;
    int increment = (mode == DOWN && sign != 0) || (mode == UP && sign == 0);
    if (mode == EVEN) {
        const uint64_t half = unit >> 1;
        increment = fraction > half || (fraction == half && (magnitude & unit) != 0);
    }
    if (increment) magnitude += unit;
    return number(sign | magnitude);
}

double linea_math_floor(double value) { return integral(value, DOWN); }
double linea_math_ceil(double value) { return integral(value, UP); }
double linea_math_trunc(double value) { return integral(value, ZERO); }
double linea_math_round(double value) { return integral(value, EVEN); }

static double square_root(double input) { return __builtin_sqrt(input); }

double linea_math_sqrt(double value) {
    uint64_t bits = encoding(value);
    uint64_t magnitude = bits & MAGNITUDE;
    if (magnitude > INFINITY_BITS || ((bits & SIGN) != 0 && magnitude != 0))
        return number(NAN_BITS);
    if (magnitude == 0 || magnitude == INFINITY_BITS) return value;
#if defined(__aarch64__)
    /* FPCR zero selects the required IEEE rounding, gradual underflow and
       masked traps. FSQRT can change FPSR, so save and restore that register
       with the instruction in one ordered block. The ordinary positive
       finite path does not call libc or change errno. A nondefault control
       word still uses the complete environment boundary below. */
    if (control() == 0) {
        uint64_t status;
        double result;
        __asm__ volatile("mrs %0, fpsr\n\tfsqrt %d1, %d2\n\tmsr fpsr, %0"
                         : "=&r"(status), "=w"(result)
                         : "w"(value) : "memory");
        return result;
    }
#endif
    return nearest(square_root, value);
}

/* The compiler lends one complete, naturally aligned packet as doubles.
   Source and destination are disjoint or the same range.
   Every lane has defined scalar square-root semantics, including inactive
   helper lanes. Exception flags from any lane remain private to this call. */
static void square_root_packet(const double *source, double *destination, unsigned long count) {
    unsigned long i = 0;
#if defined(__aarch64__)
    const float64x2_t nan = vdupq_n_f64(number(NAN_BITS));
    for (; count - i >= 2; i += 2) {
        const float64x2_t roots = vsqrtq_f64(vld1q_f64(source + i));
        vst1q_f64(destination + i, vbslq_f64(vceqq_f64(roots, roots), roots, nan));
    }
#elif defined(__x86_64__)
    const __m128d nan = _mm_set1_pd(number(NAN_BITS));
    for (; count - i >= 2; i += 2) {
        const __m128d roots = _mm_sqrt_pd(_mm_loadu_pd(source + i));
        const __m128d mask = _mm_cmpunord_pd(roots, roots);
        _mm_storeu_pd(destination + i, _mm_or_pd(_mm_and_pd(mask, nan), _mm_andnot_pd(mask, roots)));
    }
#endif
    if (i < count) destination[i] = linea_math_sqrt(source[i]);
}

void linea_math_sqrt_packet(const void *source, void *destination, unsigned long count) {
#if defined(__aarch64__)
    if (control() == 0) {
        uint64_t status;
        __asm__ volatile("mrs %0, fpsr" : "=r"(status) : : "memory");
        square_root_packet(source, destination, count);
        __asm__ volatile("msr fpsr, %0" : : "r"(status) : "memory");
        return;
    }
#endif
    const struct math_environment saved = enter();
    square_root_packet(source, destination, count);
    leave(&saved);
}

double linea_math_sin(double value) {
    uint64_t magnitude = encoding(value) & MAGNITUDE;
    if (magnitude >= INFINITY_BITS) return number(NAN_BITS);
    if (magnitude == 0) return value;
    return nearest(sin, value);
}

double linea_math_cos(double value) {
    uint64_t magnitude = encoding(value) & MAGNITUDE;
    if (magnitude >= INFINITY_BITS) return number(NAN_BITS);
    if (magnitude == 0) return number(ONE_BITS);
    return nearest(cos, value);
}

double linea_math_ln(double value) {
    uint64_t bits = encoding(value);
    uint64_t magnitude = bits & MAGNITUDE;
    if (magnitude == 0) return number(SIGN | INFINITY_BITS);
    if ((bits & SIGN) != 0 || magnitude > INFINITY_BITS) return number(NAN_BITS);
    if (magnitude == ONE_BITS) return number(0);
    if (magnitude == INFINITY_BITS) return value;
    return nearest(log, value);
}

double linea_math_exp(double value) {
    uint64_t bits = encoding(value);
    uint64_t magnitude = bits & MAGNITUDE;
    if (magnitude > INFINITY_BITS) return number(NAN_BITS);
    if (magnitude == INFINITY_BITS) return (bits & SIGN) != 0 ? number(0) : value;
    if (magnitude == 0) return number(ONE_BITS);
    return nearest(exp, value);
}

/* An exponent is fractional, even, or odd based on its binary64 encoding.
   All representable integers with magnitude >= 2^53 are even. */
enum exponent_kind { FRACTIONAL, EVEN_INTEGER, ODD_INTEGER };

static enum exponent_kind classify_exponent(uint64_t magnitude) {
    int exponent = (int)(magnitude >> 52) - 1023;
    if (exponent < 0) return FRACTIONAL;
    if (exponent > 52) return EVEN_INTEGER;
    unsigned fraction = (unsigned)(52 - exponent);
    if ((magnitude & ((UINT64_C(1) << fraction) - 1)) != 0) return FRACTIONAL;
    return ((magnitude >> fraction) & 1) != 0 ? ODD_INTEGER : EVEN_INTEGER;
}

double linea_math_pow(double value, double exponent) {
    const uint64_t base = encoding(value);
    const uint64_t power = encoding(exponent);
    const uint64_t magnitude = base & MAGNITUDE;
    const uint64_t exponent_magnitude = power & MAGNITUDE;
    /* Identities precede NaN propagation, including signaling NaNs. */
    if (exponent_magnitude == 0 || base == ONE_BITS) return number(ONE_BITS);
    if (magnitude == ONE_BITS && exponent_magnitude == INFINITY_BITS)
        return number(ONE_BITS);
    if (magnitude > INFINITY_BITS || exponent_magnitude > INFINITY_BITS)
        return number(NAN_BITS);
    if (exponent_magnitude == INFINITY_BITS) {
        int grows = magnitude > ONE_BITS;
        if ((power & SIGN) != 0) grows = !grows;
        return number(grows ? INFINITY_BITS : 0);
    }
    const enum exponent_kind kind = classify_exponent(exponent_magnitude);
    const uint64_t sign = (base & SIGN) != 0 && kind == ODD_INTEGER ? SIGN : 0;
    if (magnitude == 0 || magnitude == INFINITY_BITS) {
        int infinite = magnitude == INFINITY_BITS;
        if ((power & SIGN) != 0) infinite = !infinite;
        return number(sign | (infinite ? INFINITY_BITS : 0));
    }
    if ((base & SIGN) != 0 && kind == FRACTIONAL) return number(NAN_BITS);
    if (magnitude == ONE_BITS) return number(sign | ONE_BITS);
    const struct math_environment saved = enter();
    const double result = pow(number(magnitude), exponent);
    leave(&saved);
    return number(encoding(result) | sign);
}
