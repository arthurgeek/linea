Known scalar callbacks flow through ordinary function parameters, intermediate
calls and both standard-library lending loops and user-authored indexed loops.
Both entries construct vectors before any LLVM automatic vectorization.

  $ linea dump-mlir --scope=all "$LINEA_ROOT/tests/codegen/simd_callable_loop.lin" > callable.mlir
  $ awk -v source=user_map -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" callable.mlir
  $ awk -v 'source=std.num.[.map' -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" callable.mlir

Complete results, including the fifth element in the scalar remainder, remain
correct with both LLVM vectorizers disabled at O0 and O3.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_callable_loop.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_callable_loop.lin"
