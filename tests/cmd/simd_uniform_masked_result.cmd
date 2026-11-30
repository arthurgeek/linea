A varying outer predicate leaves lane zero inactive. Uniform checked helpers
select the return and local join used by the active lanes. The branch that
would divide by zero stays inactive.

  $ source="$LINEA_ROOT/tests/codegen/simd_uniform_masked_result.lin"
  $ linea dump-mlir --function=transform "$source" > masked.mlir
  $ awk -v source=transform -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" masked.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
