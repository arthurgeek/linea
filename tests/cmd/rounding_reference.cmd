Run every MPFR rounding record through the compiled Linea scalar operations.
Each operation must match 562 bit patterns, including signed zero and NaN.

  $ cp "$LINEA_ROOT/tests/cmd/fixtures/rounding_vectors.fixture" rounding_vectors.lin
  $ vectors="$LINEA_ROOT/tests/native/math_vectors.h"
  $ linea run --check-storage -O0 rounding_vectors.lin -- "$vectors"
  $ linea run --check-storage -O3 rounding_vectors.lin -- "$vectors"
