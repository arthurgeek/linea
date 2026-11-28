Known source calls specialize; opaque calls and C callbacks retain their
ordinary ABI. C checks the same context pointer returns through a nested
callback, and checked execution verifies every original array's result bits.
Both argument-count parities execute the opaque call's two possible targets.

  $ linea dump-mir "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary > callback.mir
  $ awk -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mir.awk callback.mir
  foreign callback and opaque call retain original managed-address roles
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary > callback.mlir
  $ awk -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary_mlir.awk callback.mlir
  known source calls select scalar/vector bodies with the same ordinary ABI
  opaque call retains its callable and original inout pointer
  fixed C callback retains ordinary body, context pointer and declared u32 ABI
  $ mlir-opt callback.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary -- extra
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_callback_boundary -- extra
