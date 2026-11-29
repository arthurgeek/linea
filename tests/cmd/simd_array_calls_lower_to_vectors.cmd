An unchanged ordinary array library body retains source-selected SIMD lowering.
The MLIR assertion runs before LLVM optimisation, and scopes both multiply
bodies and the two direct calls in the source entry point.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_lowering > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_lowering.awk lowered
  ordinary source call selects scalar multiplication
  qualified source call selects width-free logical-four multiplication
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_lowering
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_lowering
