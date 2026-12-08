JSON parsing classifies full string blocks before the scalar escape and error
paths. Inspect the production classifier before LLVM automatic vectorization.

  $ source="$LINEA_ROOT/tests/json/string_scan_blocks.lin"
  $ linea dump-mlir --scope=all --function=std.json.string_block_is_plain "$source" > scan.mlir
  $ grep -Eq 'llvm[.]load .*vector<([2-9]|[1-9][0-9]+)xi8>' scan.mlir
  $ test "$(grep -Ec 'arith[.]cmpi eq, .*vector<([2-9]|[1-9][0-9]+)xi[0-9]+>' scan.mlir)" -eq 2
  $ grep -Eq 'arith[.]cmpi ult, .*vector<([2-9]|[1-9][0-9]+)xi[0-9]+>' scan.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
