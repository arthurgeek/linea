An unchanged array library preserves source-selected requests through control
flow and projections. Both ordinary calls and the calls with one requested input
must execute with identical values; only the selected lowering differs.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_control_flow > lowered
  $ awk -v packed_op=mulf -f "$LINEA_ROOT/tests/cmd/fixtures/simd_packed_float_stores.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_control_flow.awk lowered
  ordinary calls retain scalar operations
  requested calls retain independent flow and component modes
  strong overwrite clears the previous request
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_control_flow
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_control_flow
