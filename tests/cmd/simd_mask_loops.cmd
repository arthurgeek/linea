Ordinary loops materialize lane predicates as byte-sized Bool elements.
Packed comparisons preserve ordered floating predicates and signed integer
ordering. Boolean inputs and outputs retain their ordinary storage.

  $ linea dump-mlir --function=compare "$LINEA_ROOT/tests/codegen/simd_mask_loops.lin" > masks.mlir
  $ grep -Eq 'arith.cmpf olt, .* : vector<[0-9]+xf32>' masks.mlir
  $ grep -Eq 'arith.cmpi ne, .* : vector<[0-9]+xi8>' masks.mlir
  $ grep -Eq 'arith.extui .*vector<[0-9]+xi1> to vector<[0-9]+xi8>' masks.mlir
  $ grep -Eq 'llvm.store .*alignment = 1 .*vector<[0-9]+xi8>' masks.mlir
  $ linea dump-mlir --function=compare_integer "$LINEA_ROOT/tests/codegen/simd_mask_loops.lin" > signed.mlir
  $ grep -Eq 'arith.extsi .*vector<[0-9]+xi8> to vector<[0-9]+xi64>' signed.mlir
  $ grep -Eq 'arith.cmpi slt, .* : vector<[0-9]+xi64>' signed.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_mask_loops.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_mask_loops.lin"
