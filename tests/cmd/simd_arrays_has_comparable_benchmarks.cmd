The introductory SIMD example benchmarks its ordinary user-written transform
with and without caller qualification. Both benchmark names must execute.

  $ linea bench -O3 "$LINEA_ROOT/examples/simd_arrays.lin" > measurements
  $ grep -c '^bench CPU ordinary \.\.\. ' measurements
  1
  $ grep -c '^bench CPU @simd \.\.\. ' measurements
  1
  $ grep '^2 measured, 0 failed$' measurements
  2 measured, 0 failed
