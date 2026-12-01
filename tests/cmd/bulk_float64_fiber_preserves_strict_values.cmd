The shared fixed-array map schedule preserves independent Float64 reference
words for empty, singleton and odd-tail lengths, then runs the same ordinary
and qualified function on a real fiber with an explicit stack budget.
The ordinary corpus checks its default execution; this gate also checks -O3.
Inputs include signed zeros, subnormals, exponent extremes, infinities and NaNs.

  $ linea run --check-storage -O3 "$LINEA_ROOT/tests/simd/bulk_float64_fiber.lin"
