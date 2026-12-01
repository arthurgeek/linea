Uniform scalar controls keep the ordinary integer and Boolean ABI in a lifted
function. Runtime signed, unsigned, and Boolean values choose the correct
computation for every packed lane and the final element.

  $ linea dump-mlir --function=transform "$LINEA_ROOT/tests/codegen/simd_uniform_controls.lin" > controls.mlir
  $ awk -v source=transform -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" controls.mlir
  $ grep -Eq 'func.call @linea\.lanes\..* : \(vector<[0-9]+xf32>, i64, i64, i64, i1\) -> vector<[0-9]+xf32>' controls.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_uniform_controls.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_uniform_controls.lin"
