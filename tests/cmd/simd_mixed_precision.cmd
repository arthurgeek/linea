An indexed loop can widen and narrow its values through ordinary conversions.
Packed loads and stores use the array's scalar alignment and preserve the
same bits as scalar execution, including the final element.

  $ linea dump-mlir --function=transform "$LINEA_ROOT/tests/codegen/simd_mixed_precision.lin" > precision.mlir
  $ awk -v source=transform -v expected=2 -v operation=arith.extf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" precision.mlir
  $ grep -Eq 'arith.extf .*vector<[0-9]+xf32> to vector<[0-9]+xf64>' precision.mlir
  $ grep -Eq 'arith.truncf .*vector<[0-9]+xf64> to vector<[0-9]+xf32>' precision.mlir
  $ grep -Eq 'arith.uitofp .*vector<[0-9]+xi64> to vector<[0-9]+xf64>' precision.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_mixed_precision.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_mixed_precision.lin"
