#include "math_runtime.h"

#include <errno.h>
#include <fenv.h>
#include <float.h>
#include <math.h>
#include <stdint.h>
#include <stdlib.h>

#pragma STDC FENV_ACCESS ON

_Static_assert(sizeof(double) == sizeof(uint64_t), "binary64 storage required");
_Static_assert(FLT_RADIX == 2 && DBL_MANT_DIG == 53 && DBL_MAX_EXP == 1024 &&
               DBL_MIN_EXP == -1021 && FLT_EVAL_METHOD == 0,
               "binary64 evaluation required");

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

static double nearest(double (*operation)(double), double input) {
    const struct math_environment saved = enter();
    const double result = operation(input);
    leave(&saved);
    return result;
}

static double square_root(double input) { return __builtin_sqrt(input); }

double linea_math_sqrt(double value) {
    return nearest(square_root, value);
}

double linea_math_sin(double value) { return nearest(sin, value); }
double linea_math_cos(double value) { return nearest(cos, value); }
double linea_math_ln(double value) { return nearest(log, value); }
double linea_math_exp(double value) { return nearest(exp, value); }

double linea_math_pow(double value, double exponent) {
    const struct math_environment saved = enter();
    const double result = pow(value, exponent);
    leave(&saved);
    return result;
}
