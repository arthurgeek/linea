Qualified callers construct vector entries for ordinary user-authored indexed
loops, including scalar temporaries and transitive helpers. Inspection occurs
before LLVM's automatic or forced vectorization preparation.

  $ linea dump-mlir --function=transform "$LINEA_ROOT/tests/codegen/simd_user_indexed_loop.lin" > indexed.mlir
  $ awk -v source=transform -v expected=2 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" indexed.mlir
  $ linea dump-mlir --function=rewritten "$LINEA_ROOT/tests/codegen/simd_user_indexed_loop.lin" > temporary.mlir
  $ awk -v source=rewritten -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" temporary.mlir

Opaque numerical helpers are source admission failures with a transitive site,
not compiler defects or silent scalar fallbacks.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_opaque" > refused.mlir 2> refused.stderr; status=$?; test "$status" = 1
  $ grep -q 'T-SimdExecution' refused.stderr
  $ grep -q 'observe(value)' refused.stderr

The same production compiler executes complete results with both LLVM automatic
vectorizers disabled, at development and production optimization levels.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_user_indexed_loop.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_user_indexed_loop.lin"
