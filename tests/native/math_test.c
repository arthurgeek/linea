/* Test checks and environment setup execute in every optimization mode. */
#undef NDEBUG
#include <assert.h>
#include <errno.h>
#include <fenv.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

#pragma STDC FENV_ACCESS ON

#include "math_runtime.h"


static uint64_t bits(double value) {
    uint64_t result;
    memcpy(&result, &value, sizeof result);
    return result;
}

static double value(uint64_t encoding) {
    double result;
    memcpy(&result, &encoding, sizeof result);
    return result;
}

static void exact(double (*operation)(double), uint64_t input, uint64_t expected) {
    uint64_t actual = bits(operation(value(input)));
    if (actual != expected) {
        fprintf(stderr, "input=%016llx expected=%016llx actual=%016llx\n",
                (unsigned long long)input, (unsigned long long)expected,
                (unsigned long long)actual);
        assert(actual == expected);
    }
}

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
#error "native math requires a verified floating environment"
#endif
}

static void set_control(uint64_t setting) {
#if defined(__aarch64__)
    __asm__ volatile("msr fpcr, %0" : : "r"(setting));
#elif defined(__x86_64__)
    unsigned narrowed = (unsigned)setting;
    __asm__ volatile("ldmxcsr %0" : : "m"(narrowed));
#endif
}

static void special_values(void) {
    const uint64_t negative_zero = UINT64_C(0x8000000000000000);
    const uint64_t infinity = UINT64_C(0x7ff0000000000000);
    const uint64_t nan = UINT64_C(0x7ff8000000000000);
    double (*operations[])(double) = {
        linea_math_sqrt, linea_math_floor, linea_math_ceil, linea_math_trunc,
        linea_math_round, linea_math_sin, linea_math_cos, linea_math_ln,
        linea_math_exp,
    };
    for (unsigned i = 0; i < sizeof operations / sizeof operations[0]; ++i) {
        exact(operations[i], nan, nan);
        exact(operations[i], infinity | 1, nan);
    }
    exact(linea_math_sqrt, negative_zero, negative_zero);
    exact(linea_math_sqrt, infinity, infinity);
    exact(linea_math_sqrt, UINT64_C(0xbff0000000000000), nan);
    exact(linea_math_sqrt, infinity | negative_zero, nan);
    exact(linea_math_sin, negative_zero, negative_zero);
    exact(linea_math_cos, negative_zero, UINT64_C(0x3ff0000000000000));
    exact(linea_math_sin, infinity, nan);
    exact(linea_math_cos, infinity | negative_zero, nan);
    exact(linea_math_ln, negative_zero, infinity | negative_zero);
    exact(linea_math_ln, 0, infinity | negative_zero);
    exact(linea_math_ln, UINT64_C(0xbff0000000000000), nan);
    exact(linea_math_ln, UINT64_C(0x3ff0000000000000), 0);
    exact(linea_math_ln, infinity, infinity);
    exact(linea_math_exp, negative_zero, UINT64_C(0x3ff0000000000000));
    exact(linea_math_exp, infinity, infinity);
    exact(linea_math_exp, infinity | negative_zero, 0);
}

static void rounding(void) {
    const uint64_t negative_zero = UINT64_C(0x8000000000000000);
    exact(linea_math_floor, UINT64_C(0xbff4000000000000), UINT64_C(0xc000000000000000));
    exact(linea_math_ceil, UINT64_C(0xbff4000000000000), UINT64_C(0xbff0000000000000));
    exact(linea_math_trunc, UINT64_C(0xbff4000000000000), UINT64_C(0xbff0000000000000));
    exact(linea_math_round, UINT64_C(0x4004000000000000), UINT64_C(0x4000000000000000));
    exact(linea_math_round, UINT64_C(0x400c000000000000), UINT64_C(0x4010000000000000));
    exact(linea_math_round, UINT64_C(0xc004000000000000), UINT64_C(0xc000000000000000));
    exact(linea_math_round, UINT64_C(0xc00c000000000000), UINT64_C(0xc010000000000000));
    exact(linea_math_round, UINT64_C(0xbfe0000000000000), negative_zero);
    exact(linea_math_round, UINT64_C(0xbfe0000000000001), UINT64_C(0xbff0000000000000));
    exact(linea_math_ceil, negative_zero | 1, negative_zero);
    exact(linea_math_floor, negative_zero | 1, UINT64_C(0xbff0000000000000));
    exact(linea_math_trunc, negative_zero | 1, negative_zero);
    exact(linea_math_round, negative_zero | 1, negative_zero);
    exact(linea_math_ceil, 1, UINT64_C(0x3ff0000000000000));
    exact(linea_math_floor, 1, 0);
    exact(linea_math_round, UINT64_C(0x4330000000000001), UINT64_C(0x4330000000000001));
    exact(linea_math_floor, UINT64_C(0x7fefffffffffffff), UINT64_C(0x7fefffffffffffff));
}

static void sqrt_environment_vectors(uint64_t expected_control, int mode);

static void environment(void) {
    const int modes[] = {FE_TONEAREST, FE_DOWNWARD, FE_UPWARD, FE_TOWARDZERO};
    fenv_t saved;
    assert(fegetenv(&saved) == 0);
    const uint64_t original_control = control();
    const uint64_t cos_one = bits(linea_math_cos(1.0));
    const uint64_t ln_two = bits(linea_math_ln(2.0));
    const uint64_t exp_one = bits(linea_math_exp(1.0));
    const uint64_t pow_half = bits(linea_math_pow(2.0, 0.5));
    for (unsigned i = 0; i < sizeof modes / sizeof modes[0]; ++i) {
        assert(fesetround(modes[i]) == 0);
        assert(feclearexcept(FE_ALL_EXCEPT) == 0);
        assert(feraiseexcept(FE_DIVBYZERO) == 0);
        uint64_t hostile = control();
#if defined(__aarch64__)
        hostile |= UINT64_C(1) << 24; /* Flush subnormal results. */
#elif defined(__x86_64__)
        /* DAZ is optional; FXSAVE reports writable MXCSR bits at byte 28. */
        _Alignas(16) unsigned char state[512];
        __asm__ volatile("fxsave %0" : "=m"(state));
        uint32_t mask;
        memcpy(&mask, state + 28, sizeof mask);
        if (mask == 0) mask = UINT32_C(0xffbf);
        hostile |= UINT64_C(0x8040) & mask; /* Available FTZ and DAZ. */
#endif
        set_control(hostile);
        /* Emulators may ignore optional controls even when their mask lists them. */
        hostile = control();
        errno = ERANGE;
        exact(linea_math_sqrt, UINT64_C(0x4000000000000000), UINT64_C(0x3ff6a09e667f3bcd));
        exact(linea_math_sqrt, 1, UINT64_C(0x1e60000000000000));
        sqrt_environment_vectors(hostile, modes[i]);
        exact(linea_math_sin, 1, 1);
        exact(linea_math_cos, 0, UINT64_C(0x3ff0000000000000));
        exact(linea_math_ln, UINT64_C(0x3ff0000000000000), 0);
        exact(linea_math_exp, 0, UINT64_C(0x3ff0000000000000));
        exact(linea_math_cos, UINT64_C(0x3ff0000000000000), cos_one);
        exact(linea_math_ln, UINT64_C(0x4000000000000000), ln_two);
        exact(linea_math_exp, UINT64_C(0x3ff0000000000000), exp_one);
        assert(bits(linea_math_pow(2.0, 0.5)) == pow_half);
        assert(bits(linea_math_pow(value(1), 1.0)) == 1);
        rounding();
        special_values();
        assert(errno == ERANGE);
        assert(fegetround() == modes[i]);
        assert(fetestexcept(FE_ALL_EXCEPT) == FE_DIVBYZERO);
        assert(control() == hostile);
    }
    // Exercise the default-control path with both clear and already-set
    // exception flags. An inexact result must preserve the original flags.
    assert(fesetenv(FE_DFL_ENV) == 0);
#if defined(__aarch64__)
    set_control(0);
#endif
    assert(feclearexcept(FE_ALL_EXCEPT) == 0);
    sqrt_environment_vectors(control(), FE_TONEAREST);
    assert(feraiseexcept(FE_INEXACT | FE_DIVBYZERO) == 0);
    sqrt_environment_vectors(control(), FE_TONEAREST);
    assert(fesetenv(&saved) == 0);
    set_control(original_control);
}

struct math_vector {
    unsigned operation;
    uint64_t input;
    uint64_t exponent;
    uint64_t expected;
};

#include "math_vectors.h"

/* Check the state at each individual square-root boundary, including input
 * representations for which the instruction would set an exception flag. */
static void sqrt_environment_vectors(uint64_t expected_control, int mode) {
    /* Feed consecutive reference inputs to packets of varying lengths. The
       final packet and fixed three-lane fixture exercise the scalar tail. */
    for (unsigned width = 1; width <= 8; ++width) {
        double lanes[8];
        uint64_t expected[8];
        unsigned count = 0;
        for (unsigned i = 0; i < sizeof math_vectors / sizeof math_vectors[0]; ++i) {
            const struct math_vector *sample = &math_vectors[i];
            if (sample->operation != 0) continue;
            lanes[count] = value(sample->input);
            expected[count++] = sample->expected;
            if (count != width) continue;
            const int flags = fetestexcept(FE_ALL_EXCEPT);
#if defined(__aarch64__)
            uint64_t status, after;
            __asm__ volatile("mrs %0, fpsr" : "=r"(status));
#endif
            errno = EDOM;
            linea_math_sqrt_packet(lanes, lanes, count);
            assert(errno == EDOM);
#if defined(__aarch64__)
            __asm__ volatile("mrs %0, fpsr" : "=r"(after));
            assert(after == status);
#endif
            assert(control() == expected_control && fegetround() == mode);
            assert(fetestexcept(FE_ALL_EXCEPT) == flags);
            for (unsigned j = 0; j < count; ++j) assert(bits(lanes[j]) == expected[j]);
            count = 0;
        }
        if (count != 0) {
            linea_math_sqrt_packet(lanes, lanes, count);
            for (unsigned j = 0; j < count; ++j) assert(bits(lanes[j]) == expected[j]);
        }
    }
    for (unsigned i = 0; i < sizeof math_vectors / sizeof math_vectors[0]; ++i) {
        const struct math_vector *sample = &math_vectors[i];
        if (sample->operation != 0) continue;
        const int flags = fetestexcept(FE_ALL_EXCEPT);
#if defined(__aarch64__)
        uint64_t status, after;
        __asm__ volatile("mrs %0, fpsr" : "=r"(status));
#endif
        errno = EDOM;
        exact(linea_math_sqrt, sample->input, sample->expected);
        assert(errno == EDOM);
#if defined(__aarch64__)
        __asm__ volatile("mrs %0, fpsr" : "=r"(after));
        assert(after == status);
#endif
        assert(control() == expected_control);
        assert(fegetround() == mode);
        assert(fetestexcept(FE_ALL_EXCEPT) == flags);
    }
    double source[] = {2.0, value(1), value(UINT64_C(0x8000000000000000))};
    double destination[3] = {0};
    const int flags = fetestexcept(FE_ALL_EXCEPT);
    linea_math_sqrt_packet(source, destination, 3);
    assert(bits(source[0]) == UINT64_C(0x4000000000000000));
    assert(bits(source[1]) == 1);
    assert(bits(source[2]) == UINT64_C(0x8000000000000000));
    assert(bits(destination[0]) == UINT64_C(0x3ff6a09e667f3bcd));
    assert(bits(destination[1]) == UINT64_C(0x1e60000000000000));
    assert(bits(destination[2]) == UINT64_C(0x8000000000000000));
    assert(control() == expected_control && fegetround() == mode);
    assert(fetestexcept(FE_ALL_EXCEPT) == flags);
    errno = ERANGE;
}

static uint64_t ordered(uint64_t bits) {
    const uint64_t sign = UINT64_C(0x8000000000000000);
    uint64_t magnitude = bits & ~sign;
    return (bits & sign) != 0 ? sign - magnitude : sign + magnitude;
}

/* This sample-quality threshold is not a language accuracy guarantee. */
static int reference_matches(const struct math_vector *sample, uint64_t actual) {
    const uint64_t actual_magnitude = actual & UINT64_C(0x7fffffffffffffff);
    const uint64_t expected_magnitude = sample->expected & UINT64_C(0x7fffffffffffffff);
    /* Power parity fixes the sign independently of finite magnitude accuracy. */
    if (sample->operation == 9 && actual_magnitude <= UINT64_C(0x7ff0000000000000) &&
        expected_magnitude <= UINT64_C(0x7ff0000000000000) &&
        ((actual ^ sample->expected) & UINT64_C(0x8000000000000000)) != 0)
        return 0;
    const uint64_t input_magnitude = sample->input & UINT64_C(0x7fffffffffffffff);
    const uint64_t exponent_magnitude = sample->exponent & UINT64_C(0x7fffffffffffffff);
    const int exact_power = sample->operation == 9 &&
        (input_magnitude == 0 || input_magnitude == UINT64_C(0x3ff0000000000000) ||
         input_magnitude >= UINT64_C(0x7ff0000000000000) || exponent_magnitude == 0 ||
         exponent_magnitude >= UINT64_C(0x7ff0000000000000));
    if (sample->operation < 5 || exact_power ||
        expected_magnitude > UINT64_C(0x7ff0000000000000) ||
        actual_magnitude > UINT64_C(0x7ff0000000000000))
        return actual == sample->expected;
    const uint64_t sample_tolerance = 64;
    uint64_t a = ordered(actual), e = ordered(sample->expected);
    return (a > e ? a - e : e - a) <= sample_tolerance;
}

static void reference_comparison(void) {
    const struct math_vector odd_subnormal = {
        9, UINT64_C(0x8000000000000001), UINT64_C(0x3ff0000000000000),
        UINT64_C(0x8000000000000001),
    };
    assert(reference_matches(&odd_subnormal, UINT64_C(0x8000000000000001)));
    assert(!reference_matches(&odd_subnormal, UINT64_C(0x0000000000000001)));
    assert(reference_matches(&odd_subnormal, UINT64_C(0x8000000000000000)));
    assert(!reference_matches(&odd_subnormal, UINT64_C(0x0000000000000000)));
}

static void reference_vectors(void) {
    uint64_t maximum_steps[10] = {0};
    double (*operations[])(double) = {
        linea_math_sqrt, linea_math_floor, linea_math_ceil, linea_math_trunc,
        linea_math_round, linea_math_sin, linea_math_cos, linea_math_ln,
        linea_math_exp,
    };
    for (unsigned i = 0; i < sizeof math_vectors / sizeof math_vectors[0]; ++i) {
        const struct math_vector *sample = &math_vectors[i];
        uint64_t actual = bits(sample->operation == 9
            ? linea_math_pow(value(sample->input), value(sample->exponent))
            : operations[sample->operation](value(sample->input)));
        if (!reference_matches(sample, actual)) {
            fprintf(stderr, "reference operation %u vector %u expected %016llx actual %016llx\n",
                    sample->operation, i, (unsigned long long)sample->expected,
                    (unsigned long long)actual);
            assert(reference_matches(sample, actual));
        }
        if (sample->operation >= 5 &&
            (actual & UINT64_C(0x7fffffffffffffff)) <= UINT64_C(0x7ff0000000000000) &&
            (sample->expected & UINT64_C(0x7fffffffffffffff)) <= UINT64_C(0x7ff0000000000000)) {
            uint64_t a = ordered(actual), e = ordered(sample->expected);
            uint64_t distance = a > e ? a - e : e - a;
            if (distance > maximum_steps[sample->operation])
                maximum_steps[sample->operation] = distance;
        }
    }
    printf("reference maximum steps: sin=%llu cos=%llu ln=%llu exp=%llu pow=%llu\n",
           (unsigned long long)maximum_steps[5], (unsigned long long)maximum_steps[6],
           (unsigned long long)maximum_steps[7], (unsigned long long)maximum_steps[8],
           (unsigned long long)maximum_steps[9]);
}

static void power(void) {
    const uint64_t sign = UINT64_C(0x8000000000000000);
    const uint64_t inf = UINT64_C(0x7ff0000000000000);
    const uint64_t nan = UINT64_C(0x7ff8000000000000);
    const uint64_t snan = inf | 1;
    assert(bits(linea_math_pow(value(snan), 0.0)) == UINT64_C(0x3ff0000000000000));
    assert(bits(linea_math_pow(1.0, value(snan))) == UINT64_C(0x3ff0000000000000));
    assert(bits(linea_math_pow(-1.0, value(inf))) == UINT64_C(0x3ff0000000000000));
    assert(bits(linea_math_pow(value(nan), 2.0)) == nan);
    assert(bits(linea_math_pow(-2.0, 0.5)) == nan);
    assert(linea_math_pow(-2.0, 3.0) == -8.0);
    assert(linea_math_pow(-2.0, 4.0) == 16.0);
    assert(bits(linea_math_pow(value(sign), 3.0)) == sign);
    assert(bits(linea_math_pow(value(sign), -3.0)) == (sign | inf));
    assert(bits(linea_math_pow(value(sign), 0.5)) == 0);
    assert(bits(linea_math_pow(value(sign | inf), -3.0)) == sign);
    assert(bits(linea_math_pow(value(sign | inf), 0.5)) == inf);
    assert(bits(linea_math_pow(-1.0, 0x1p53)) == UINT64_C(0x3ff0000000000000));
    assert(bits(linea_math_pow(-1.0, 0x1.fffffffffffffp52)) == UINT64_C(0xbff0000000000000));
    assert(bits(linea_math_pow(0.5, value(inf))) == 0);
    assert(bits(linea_math_pow(2.0, value(inf | sign))) == 0);
}

static float float_word(uint32_t word) {
    float result;
    memcpy(&result, &word, sizeof result);
    return result;
}

static uint32_t float_bits(float value) {
    uint32_t result;
    memcpy(&result, &value, sizeof result);
    return result;
}

static void cpu_matrix_provider(void) {
    enum { width = 512, words = width * width, batches = 2 };
    static float left[batches * words], right[batches * words], output[batches * words];
    const unsigned long a = (uintptr_t)left, b = (uintptr_t)right, c = (uintptr_t)output;
    assert(!linea_cpu_matrix_available(1, 1, 1, 1, 0));
    assert(!linea_cpu_matrix_available(1, 512, 0, 512, 0));
    assert(!linea_cpu_matrix_available(1, 512, (1ul << 20) + 1, 512, 0));
#if defined(__APPLE__) && defined(__aarch64__)
    assert(linea_cpu_matrix_available(batches, width, width, width, 0));
#else
    assert(!linea_cpu_matrix_available(batches, width, width, width, 0));
    assert(!linea_cpu_matmul_f32(a, batches * words, b, batches * words, c,
        batches * words, batches, width, width, width, 0));
    return;
#endif
    for (unsigned i = 0; i < batches * words; ++i) {
        uint32_t word = UINT32_C(0x3f800001) + i % 31;
        if (i % 16 == 0) word = UINT32_C(0x00800000);
        if (i % 16 == 1) word = UINT32_C(0x53800000);
        if (i & 1) word |= UINT32_C(0x80000000);
        left[i] = float_word(word);
    }
    for (unsigned batch = 0; batch < batches; ++batch)
        for (unsigned i = 0; i < width; ++i)
            right[batch * words + i * width + i] = 1.0f;

    fenv_t original;
    assert(fegetenv(&original) == 0);
    const uint64_t saved_control = control();
    const int saved_errno = errno;
    assert(fesetround(FE_DOWNWARD) == 0);
    assert(feraiseexcept(FE_INVALID) == 0);
    const int exceptions = fetestexcept(FE_ALL_EXCEPT);
    const uint64_t incoming_control = control();
    errno = EINTR;
    assert(linea_cpu_matmul_f32(a, batches * words, b, batches * words, c,
        batches * words, batches, width, width, width, 0));
    assert(errno == EINTR && fegetround() == FE_DOWNWARD &&
        fetestexcept(FE_ALL_EXCEPT) == exceptions && control() == incoming_control);
    assert(fesetenv(&original) == 0);
    set_control(saved_control);
    errno = saved_errno;
    for (unsigned i = 0; i < batches * words; ++i)
        assert(float_bits(output[i]) == float_bits(left[i]));

    assert(linea_cpu_matmul_f32(a, batches * words, b, batches * words, c,
        batches * words, batches, width, width, width, 1));
    for (unsigned batch = 0; batch < batches; ++batch)
        for (unsigned row = 0; row < width; ++row)
            for (unsigned col = 0; col < width; ++col)
                assert(float_bits(output[batch * words + row * width + col]) ==
                    float_bits(left[batch * words + col * width + row]));
    assert(linea_cpu_matmul_f32(b, batches * words, a, batches * words, c,
        batches * words, batches, width, width, width, 2));
    for (unsigned batch = 0; batch < batches; ++batch)
        for (unsigned row = 0; row < width; ++row)
            for (unsigned col = 0; col < width; ++col)
                assert(float_bits(output[batch * words + row * width + col]) ==
                    float_bits(left[batch * words + col * width + row]));

    assert(linea_cpu_matrix_admissions() == 3);
    const float saved = output[0];
    assert(!linea_cpu_matmul_f32(a, batches * words - 1, b, batches * words, c,
        batches * words, batches, width, width, width, 0));
    assert(!linea_cpu_matmul_f32(a, batches * words, b, batches * words, a,
        batches * words, batches, width, width, width, 0));
    assert(!linea_cpu_matmul_f32(a, batches * words, b, batches * words, c,
        batches * words, batches, width, width, width, 4));
    fenv_t refusal_environment;
    assert(fegetenv(&refusal_environment) == 0);
    const uint64_t refusal_control = control();
    const int refusal_errno = errno;
    assert(feclearexcept(FE_ALL_EXCEPT) == 0);
    errno = EINTR;
    const uint32_t outside[] = {1, UINT32_C(0x80000001), UINT32_C(0x7f800000),
        UINT32_C(0x53800001), UINT32_C(0x7f800001), UINT32_C(0xffc00000)};
    for (unsigned i = 0; i < sizeof(outside) / sizeof(outside[0]); ++i) {
        left[words] = float_word(outside[i]);
        assert(!linea_cpu_matmul_f32(a, batches * words, b, batches * words, c,
            batches * words, batches, width, width, width, 0));
        assert(float_bits(output[0]) == float_bits(saved));
        assert(errno == EINTR && fetestexcept(FE_ALL_EXCEPT) == 0 && control() == refusal_control);
    }
    assert(fesetenv(&refusal_environment) == 0);
    set_control(refusal_control);
    errno = refusal_errno;
    assert(linea_cpu_matrix_admissions() == 3);

    /* An irregular contraction leaves a scalar classification tail. Both
       operands must be checked all the way through their last element. */
    enum { tail_width = 257, tail_words = tail_width * tail_width };
    assert(linea_cpu_matrix_available(1, tail_width, tail_width, tail_width, 0));
    for (unsigned i = 0; i < tail_words; ++i) {
        left[i] = float_word(UINT32_C(0x3f800001) + i % 31);
        right[i] = i / tail_width == i % tail_width ? 1.0f : 0.0f;
    }
    assert(linea_cpu_matmul_f32(a, tail_words, b, tail_words, c, tail_words,
        1, tail_width, tail_width, tail_width, 0));
    for (unsigned i = 0; i < tail_words; ++i)
        assert(float_bits(output[i]) == float_bits(left[i]));
    const uint32_t last = float_bits(output[tail_words - 1]);
    left[tail_words - 1] = float_word(UINT32_C(1));
    assert(!linea_cpu_matmul_f32(a, tail_words, b, tail_words, c, tail_words,
        1, tail_width, tail_width, tail_width, 0));
    left[tail_words - 1] = float_word(last);
    right[tail_words - 1] = float_word(UINT32_C(0x7fc00000));
    assert(!linea_cpu_matmul_f32(a, tail_words, b, tail_words, c, tail_words,
        1, tail_width, tail_width, tail_width, 0));
    assert(float_bits(output[tail_words - 1]) == last);
    assert(linea_cpu_matrix_admissions() == 4);

    // One-row products use the same guarded provider for full-width
    // projections. Check the size boundary, both layouts, plane offsets
    // and refusal of a bad final word before any output becomes visible.
    enum { inner = 128, columns = 128, plane = inner * columns };
    assert(!linea_cpu_matrix_available(1, 1, 1, plane - 1, 2));
    assert(!linea_cpu_matrix_available(1, 1, inner, columns, 0));
    assert(!linea_cpu_matrix_available(1, 1, inner, columns, 1));
    assert(!linea_cpu_matrix_available(1, 1, inner, columns, 4));
    assert(linea_cpu_matrix_available(1, 1, inner, columns, 2));
    assert(!linea_cpu_matrix_available(1, 2, inner, columns, 2));
    for (unsigned i = 0; i < batches * inner; ++i)
        left[i] = float_word(UINT32_C(0x3f800001) + i);
    for (unsigned p = 0; p < batches; ++p) {
        for (unsigned i = 0; i < plane; ++i)
            right[p * plane + i] = (i / columns + p + 1) % inner == i % columns ? 1.0f : 0.0f;
    }
    for (unsigned flags = 2; flags <= 3; ++flags) {
        assert(linea_cpu_matmul_f32(a, batches * inner, b, batches * plane, c,
            batches * columns, batches, 1, inner, columns, flags));
        for (unsigned p = 0; p < batches; ++p)
            for (unsigned j = 0; j < columns; ++j)
                assert(float_bits(output[p * columns + j]) ==
                    float_bits(left[p * inner + (j + p + 1) % inner]));
    }
    right[batches * plane - 1] = float_word(UINT32_C(1));
    for (unsigned i = 0; i < batches * columns; ++i) output[i] = -1.0f;
    assert(!linea_cpu_matmul_f32(a, batches * inner, b, batches * plane, c,
        batches * columns, batches, 1, inner, columns, 2));
    for (unsigned i = 0; i < batches * columns; ++i) assert(output[i] == -1.0f);
    assert(linea_cpu_matrix_admissions() == 6);
}

static void cpu_row_projection(void) {
#if defined(__APPLE__) && defined(__aarch64__)
    enum { inner = 384, columns = 2048, words = inner * columns };
    static float input[inner], weight[words], output[columns];
    const uintptr_t a = (uintptr_t)input, b = (uintptr_t)weight, c = (uintptr_t)output;
    for (unsigned i = 0; i < inner; ++i) input[i] = (float)(i % 17) / 11.0f - 0.5f;
    for (unsigned i = 0; i < words; ++i) weight[i] = (float)(i % 29) / 13.0f - 1.0f;
    input[0] = float_word(UINT32_C(0x00800000));
    weight[0] = float_word(UINT32_C(0x53800000));
    weight[1] = float_word(UINT32_C(0x80000000));
    weight[2] = float_word(UINT32_C(0x80800000));
    weight[3] = float_word(UINT32_C(0xd3800000));
    const unsigned long before = linea_cpu_matrix_admissions();
    const unsigned long direct = linea_cpu_direct_row_admissions();
    assert(linea_cpu_matmul_f32(a, inner, b, words, c, columns, 1, 1, inner, columns, 2));
    assert(linea_cpu_matrix_admissions() == before + 1);
    assert(linea_cpu_direct_row_admissions() == direct + 1);
    const double ku = 2.0 * (double)inner * 0x1p-24;
    for (unsigned j = 0; j < columns; ++j) {
        double dot = 0, magnitude = 0;
        for (unsigned i = 0; i < inner; ++i) {
            const double term = (double)input[i] * weight[j * inner + i];
            dot += term;
            magnitude += fabs(term);
        }
        const double bound = (ku * magnitude + 6.0 * (double)inner * 0x1p-126) / (1.0 - ku);
        assert(fabs((double)output[j] - dot) <= bound);
        output[j] = -77.0f;
    }
    const uint32_t invalid[] = {1, 0x80000001, 0x007fffff, 0x807fffff, 0x53800001,
        0xd3800001, 0x7f800000, 0xff800000, 0x7f800001};
    const int raised = fetestexcept(FE_ALL_EXCEPT);
    for (unsigned i = 0; i < sizeof invalid / sizeof invalid[0]; ++i) {
        weight[words - 1] = float_word(invalid[i]);
        assert(!linea_cpu_matmul_f32(a, inner, b, words, c, columns, 1, 1, inner, columns, 2));
        assert(fetestexcept(FE_ALL_EXCEPT) == raised);
        for (unsigned j = 0; j < columns; ++j) assert(output[j] == -77.0f);
    }
    weight[words - 1] = 1.0f;
    input[inner - 1] = float_word(1);
    assert(!linea_cpu_matmul_f32(a, inner, b, words, c, columns, 1, 1, inner, columns, 2));
    assert(linea_cpu_matrix_admissions() == before + 1);
    assert(linea_cpu_direct_row_admissions() == direct + 1);
    for (unsigned j = 0; j < columns; ++j) assert(output[j] == -77.0f);
#endif
}

static void cpu_wide_projection(void) {
#if defined(__APPLE__) && defined(__aarch64__)
    enum { rows = 3, inner = 256, columns = 512, words = inner * columns };
    static float input[rows * inner], weight[words], output[rows * columns];
    const uintptr_t a = (uintptr_t)input, b = (uintptr_t)weight, c = (uintptr_t)output;
    assert(!linea_cpu_matrix_available(1, rows, inner, columns - 1, 2));
    assert(!linea_cpu_matrix_available(1, rows, inner, columns, 0));
    assert(!linea_cpu_matrix_available(2, rows, inner, columns, 2));
    assert(linea_cpu_matrix_available(1, rows, inner, columns, 2));
    for (unsigned i = 0; i < rows * inner; ++i) input[i] = (float)(i % 17) - 8.0f;
    for (unsigned i = 0; i < words; ++i) weight[i] = (float)(i % 11) - 5.0f;
    const unsigned long before = linea_cpu_matrix_admissions();
    const unsigned long direct = linea_cpu_direct_row_admissions();
    assert(linea_cpu_matmul_f32(a, rows * inner, b, words, c, rows * columns, 1, rows, inner, columns, 2));
    for (unsigned row = 0; row < rows; ++row) {
        for (unsigned col = 0; col < columns; ++col) {
            // Integer inputs keep every intermediate exactly representable.
            float expected = 0;
            for (unsigned i = 0; i < inner; ++i)
                expected += input[row * inner + i] * weight[col * inner + i];
            assert(output[row * columns + col] == expected);
            output[row * columns + col] = -77.0f;
        }
    }
    weight[words - 1] = float_word(1);
    assert(!linea_cpu_matmul_f32(a, rows * inner, b, words, c, rows * columns, 1, rows, inner, columns, 2));
    for (unsigned i = 0; i < rows * columns; ++i) assert(output[i] == -77.0f);
    assert(linea_cpu_matrix_admissions() == before + 1);
    assert(linea_cpu_direct_row_admissions() == direct);
#endif
}

static void cpu_batched_products(void) {
#if defined(__APPLE__) && defined(__aarch64__)
    enum { batches = 8, width = 32, words = batches * width * width };
    static float left[words], right[words], result[words];
    const uintptr_t a = (uintptr_t)left, b = (uintptr_t)right, c = (uintptr_t)result;
    assert(!linea_cpu_matrix_available(batches - 1, width, 16, width, 2));
    assert(!linea_cpu_matrix_available(batches, width, 16, width - 1, 0));
    assert(linea_cpu_matrix_available(batches, width, 16, width, 0));
    assert(!linea_cpu_matrix_available(32, 32, 64, 7, 2));
    assert(!linea_cpu_matrix_available(3, width, 64, width, 2));
    assert(linea_cpu_matrix_available(4, width, 64, width, 2));
    assert(!linea_cpu_matrix_available(2, 64, 64, 127, 2));
    assert(linea_cpu_matrix_available(2, 64, 64, 128, 2));
    const unsigned long before = linea_cpu_matrix_admissions();
    const unsigned long direct = linea_cpu_direct_row_admissions();
    for (unsigned i = 0; i < words; ++i) {
        left[i] = (float)(i % 13) - 6.0f;
        right[i] = (float)(i % 19) - 9.0f;
    }
    for (unsigned flags = 0; flags <= 2; flags += 2) {
        assert(linea_cpu_matrix_available(batches, width, width, width, flags));
        assert(linea_cpu_matmul_f32(a, words, b, words, c, words, batches, width, width, width, flags));
        for (unsigned plane = 0; plane < batches; ++plane) {
            const unsigned base = plane * width * width;
            for (unsigned row = 0; row < width; ++row) {
                for (unsigned col = 0; col < width; ++col) {
                    float expected = 0;
                    for (unsigned k = 0; k < width; ++k) {
                        const unsigned index = flags ? col * width + k : k * width + col;
                        expected += left[base + row * width + k] * right[base + index];
                    }
                    assert(result[base + row * width + col] == expected);
                    result[base + row * width + col] = -1.0f;
                }
            }
        }
        const float tail = right[words - 1];
        right[words - 1] = float_word(UINT32_C(0x7fc00000));
        assert(!linea_cpu_matmul_f32(a, words, b, words, c, words, batches, width, width, width, flags));
        for (unsigned i = 0; i < words; ++i) assert(result[i] == -1.0f);
        right[words - 1] = tail;
    }
    assert(linea_cpu_matrix_admissions() == before + 2);
    assert(linea_cpu_direct_row_admissions() == direct);
#endif
}

static void cpu_gelu_packets(void) {
    const float input[] = {0.0f, -0.0f, INFINITY, -INFINITY, -16.0f, 16.0f,
        float_word(UINT32_C(0x7f800001)), 1.0f};
    float output[8] = {0};
    const uintptr_t src = (uintptr_t)input, dst = (uintptr_t)output;
    assert(!linea_cpu_gelu_f32(src, dst, 7));
    assert(!linea_cpu_gelu_f32(src, src, 8));
    assert(!linea_cpu_gelu_f32(src, src + sizeof(float), 4));
    assert(!linea_cpu_gelu_f32(src, dst + 1, 8));
    assert(!linea_cpu_gelu_f32(src, UINTPTR_MAX - 3, 8));
    for (unsigned i = 0; i < 8; ++i) assert(float_bits(output[i]) == 0);
#if defined(__APPLE__) && defined(__aarch64__)
    const int raised = fetestexcept(FE_ALL_EXCEPT);
    const uint64_t saved = control();
    assert(linea_cpu_gelu_f32(src, dst, 8));
    assert(control() == saved && fetestexcept(FE_ALL_EXCEPT) == raised);
    assert(float_bits(output[0]) == 0 && float_bits(output[1]) == 0x80000000);
    assert(output[2] == INFINITY && float_bits(output[3]) == 0x80000000);
    assert(float_bits(output[4]) == 0x80000000 && output[5] == 16.0f);
    assert(float_bits(output[6]) == 0x7fc00000);
    assert(output[7] > 0.84134f && output[7] < 0.84135f);
#else
    assert(!linea_cpu_gelu_f32(src, dst, 8));
#endif
}

static void cpu_softmax_rows(void) {
    enum { width = 16, count = 4 * width };
    float input[count] = {0}, mask[count] = {0}, output[count];
    const uintptr_t src = (uintptr_t)input, excluded = (uintptr_t)mask, dst = (uintptr_t)output;
    for (unsigned i = 0; i < count; ++i) output[i] = -1.0f;
    assert(!linea_cpu_softmax_rows_f32(src, excluded, dst, count, 0, float_bits(1.0f)));
    assert(!linea_cpu_softmax_rows_f32(src, excluded, dst, count - 1, width, float_bits(1.0f)));
    assert(!linea_cpu_softmax_rows_f32(src, excluded, excluded, count, width, float_bits(1.0f)));
    assert(!linea_cpu_softmax_rows_f32(src, excluded, src + sizeof(float), count, width, float_bits(1.0f)));
    assert(!linea_cpu_softmax_rows_f32(src, excluded, dst, UINTPTR_MAX / 4 + 1, width, float_bits(1.0f)));
    for (unsigned i = 0; i < count; ++i) assert(output[i] == -1.0f);
    for (unsigned i = 0; i < width; ++i) {
        mask[i] = 1.0f;
        mask[width + i] = i > 2 ? 1.0f : -0.0f;
    }
    input[width + 3] = NAN;
    mask[2 * width + 3] = 1.0f;
#if defined(__APPLE__) && defined(__aarch64__)
    const int raised = fetestexcept(FE_ALL_EXCEPT);
    const uint64_t saved = control();
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(1.0f)) == 2);
    assert(control() == saved && fetestexcept(FE_ALL_EXCEPT) == raised);
    for (unsigned i = 0; i < width; ++i) {
        assert(float_bits(output[i]) == 0);
        assert(float_bits(output[width + i]) == (i < 3 ? UINT32_C(0x3eaaaaab) : 0));
    }
    mask[2 * width + 3] = 0.0f;
    input[2 * width] = NAN;
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(1.0f)) == 2);
    input[2 * width] = INFINITY;
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(1.0f)) == 2);
    input[2 * width] = -73.0f;
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(1.0f)) == 2);
    for (unsigned i = 2 * width; i < count; ++i) assert(output[i] == -1.0f);
    input[2 * width] = -72.0f;
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(1.0f)) == 4);
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(2.0f)) == 2);
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(-0.5f)) == 4);
    assert(output[2 * width] > 0.99999f);
    assert(linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(0.0f)) == 4);
    assert(output[2 * width] == 1.0f / (float)width);
#else
    assert(!linea_cpu_softmax_rows_f32(src, excluded, dst, count, width, float_bits(1.0f)));
    for (unsigned i = 0; i < count; ++i) assert(output[i] == -1.0f);
#endif
}

static void cpu_squared_sum(void) {
    fenv_t saved;
    assert(fegetenv(&saved) == 0);
    const uint64_t saved_control = control();
    const int saved_errno = errno;
    assert(fesetround(FE_UPWARD) == 0);
#if defined(__aarch64__)
    set_control(control() | (UINT64_C(1) << 24));
#elif defined(__x86_64__)
    set_control(control() | UINT64_C(0x8040));
#endif
    assert(feclearexcept(FE_ALL_EXCEPT) == 0);
    assert(feraiseexcept(FE_DIVBYZERO) == 0);
    /* On x86 the control word also holds the raised exception flags. */
    const uint64_t hostile = control();
    errno = EDOM;
    const float tiny = float_word(UINT32_C(1));
    unsigned long total = 0, correction = 0;
    assert(linea_cpu_squared_sum_f32((unsigned long)(uintptr_t)&tiny, 1,
        &total, &correction) == 1);
    assert(total == bits(0x1p-298) && correction == 0);
    float ones[16];
    for (unsigned i = 0; i < 16; ++i) ones[i] = 1.0f;
    total = bits(0x1p54);
    assert(linea_cpu_squared_sum_f32((unsigned long)(uintptr_t)ones, 16,
        &total, &correction) == 1);
    assert(total == bits(0x1.0000000000004p54) && correction == 0);
    const unsigned long before = total;
    const float bad[] = { 2.0f, float_word(UINT32_C(0x7f800001)) };
    assert(linea_cpu_squared_sum_f32((unsigned long)(uintptr_t)bad, 2,
        &total, &correction) == 0);
    assert(total == before && correction == 0);
    total = UINT64_C(0x7ff0000000000001);
    assert(linea_cpu_squared_sum_f32((unsigned long)(uintptr_t)ones, 16,
        &total, &correction) == -1);
    assert(total == UINT64_C(0x7ff0000000000001) && correction == 0);
    total = UINT64_C(0x7fefffffffffffff);
    correction = UINT64_C(0xffefffffffffffff);
    assert(linea_cpu_squared_sum_f32((unsigned long)(uintptr_t)ones, 16,
        &total, &correction) == -1);
    assert(total == UINT64_C(0x7fefffffffffffff) &&
        correction == UINT64_C(0xffefffffffffffff));
    assert(control() == hostile && fegetround() == FE_UPWARD);
    assert(fetestexcept(FE_ALL_EXCEPT) == FE_DIVBYZERO && errno == EDOM);
    assert(fesetenv(&saved) == 0);
    set_control(saved_control);
    errno = saved_errno;
}

int main(void) {
    reference_comparison();
    special_values();
    rounding();
    environment();
    reference_vectors();
    power();
    cpu_matrix_provider();
    cpu_row_projection();
    cpu_wide_projection();
    cpu_batched_products();
    cpu_gelu_packets();
    cpu_softmax_rows();
    cpu_squared_sum();
    return 0;
}
