The same ordinary library wrappers accept plain and requested arrays. The gate
follows both direct call edges and requires predicates and selection in the
actual helper bodies before LLVM optimization.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_lowering > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT/tests/cmd/fixtures/simd_mask_packets.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_lowering.awk lowered
  ordinary mask helpers retain scalar bodies
  qualified mask calls select vector predicates and bit-preserving selection
  $ mlir-opt lowered -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_lowering
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_lowering
