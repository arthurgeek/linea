Known source calls specialize; opaque calls and C callbacks retain their
ordinary ABI. C checks the same context pointer returns through a nested
callback, and checked execution verifies every original array's result bits.
Both argument-count parities execute the opaque call's two possible targets.
The retained generic lambda additionally follows its real plain/requested/plain
source call chain and checks runtime input, signed zero, subnormal and NaN bits.

  $ linea dump-mir --scope=all --detail=full "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary > callback.mir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mir.awk callback.mir
  foreign callback and opaque call retain original managed-address roles
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary > callback.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mlir.awk callback.mlir
  known source calls select scalar/vector bodies with the same ordinary ABI
  opaque call retains its callable and original inout pointer
  fixed C callback retains ordinary body, context pointer and declared u32 ABI
  retained generic lambda preserves plain/requested/plain calls through the ordinary array ABI
  $ mlir-opt callback.mlir -o /dev/null
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=operation -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mutate.awk callback.mlir > wrong-operation.mlir
  $ mlir-opt wrong-operation.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mlir.awk wrong-operation.mlir > wrong-operation.log 2>&1; then exit 1; fi
  $ awk '/requested known callback lost packed addition/ { found = 1 } END { exit !found }' wrong-operation.log
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=target -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mutate.awk callback.mlir > wrong-target.mlir
  $ mlir-opt wrong-target.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mlir.awk wrong-target.mlir > wrong-target.log 2>&1; then exit 1; fi
  $ awk '/known callback plain\/requested instance isolation changed/ { found = 1 } END { exit !found }' wrong-target.log
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary -- extra
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary -- extra
