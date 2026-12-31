#ifndef LINEA_MATH_RUNTIME_H
#define LINEA_MATH_RUNTIME_H

#include <stdint.h>

/* Internal binary64 ABI for checked scalar intrinsics. Each operation uses
   nearest-even arithmetic and gradual underflow, preserves the caller's
   floating environment and errno, and performs no allocation. */
/* Ordered compensated binary32 squares, returning 1 on publication, 0 for
   a nonfinite operand, or -1 when the ordered scalar path must be used. */
int linea_cpu_squared_sum_f32(unsigned long at, unsigned long count,
        unsigned long *total_bits, unsigned long *correction_bits);
double linea_math_sqrt(double value);
/* Compiler-proved binary64 ranges of count elements, disjoint or identical. */
void linea_math_sqrt_packet(const void *source, void *destination, unsigned long count);
double linea_math_floor(double value);
double linea_math_ceil(double value);
double linea_math_trunc(double value);
double linea_math_round(double value);
double linea_math_sin(double value);
double linea_math_cos(double value);
double linea_math_ln(double value);
double linea_math_exp(double value);
double linea_math_pow(double value, double exponent);

/* Complete disjoint binary32 packets. Refusal leaves the destination untouched. */
int linea_cpu_gelu_f32(unsigned long input, unsigned long output, unsigned long count);

/* Returns completed leading rows. The remainder is untouched. */
unsigned long linea_cpu_softmax_rows_f32(unsigned long input, unsigned long mask,
    unsigned long output, unsigned long count, unsigned long width, uint32_t factor_bits);

/* Optional full-Float32 matrix provider. A zero answer leaves the destination
   unchanged. Flags select a transposed left (1) or right (2) operand. */
unsigned long linea_cpu_matrix_admissions(void);
unsigned long linea_cpu_direct_row_admissions(void);
int linea_cpu_matrix_available(unsigned long batches, unsigned long rows,
    unsigned long inner, unsigned long columns, unsigned long flags);
int linea_cpu_matmul_f32(unsigned long left_at, unsigned long left_count,
    unsigned long right_at, unsigned long right_count, unsigned long output_at,
    unsigned long output_count, unsigned long batches, unsigned long rows,
    unsigned long inner, unsigned long columns, unsigned long flags);

#endif
