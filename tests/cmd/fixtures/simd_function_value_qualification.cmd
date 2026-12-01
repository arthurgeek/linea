An explicitly qualified generic function value chooses its requested target before
an ordinary indirect invocation. The same logical callable and array ABI is
retained for plain/requested/plain choices, with strict per-lane raw-bit results.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification > function-values.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification.awk function-values.mlir
  explicit plain/requested/plain function values retain selected targets
  ordinary pointer ABI and strict per-lane vector arithmetic retained
  $ mlir-opt function-values.mlir -o /dev/null
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=operation -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification_mutate.awk function-values.mlir > wrong-operation.mlir
  $ mlir-opt wrong-operation.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification.awk wrong-operation.mlir > wrong-operation.log 2>&1; then exit 1; fi
  $ awk '/explicit target lacks strict requested addition/ { found = 1 } END { exit !found }' wrong-operation.log
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=target -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification_mutate.awk function-values.mlir > wrong-target.mlir
  $ mlir-opt wrong-target.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification.awk wrong-target.mlir > wrong-target.log 2>&1; then exit 1; fi
  $ awk '/explicit plain\/requested\/plain choices collapsed/ { found = 1 } END { exit !found }' wrong-target.log
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_function_value_qualification
