A runtime scalar parameter and a scalar derived before the loop stay uniform.
The caller can request SIMD through the ordinary array argument. The lifted
helper receives a vector argument and a scalar argument.

  $ linea dump-mlir --scope=all --function=scale "$LINEA_ROOT/tests/codegen/simd_uniform_scalar.lin" > scale.mlir
  $ awk -v source=scale -v expected=2 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" scale.mlir
  $ grep -Eq 'func.call @linea\.lanes\..* : \(vector<[0-9]+xf32>, f32\) -> vector<[0-9]+xf32>' scale.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_uniform_scalar.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_uniform_scalar.lin"
