Hex decoding classifies full blocks with explicit SIMD. A rejected block
reports its first bad digit before odd length or allocation.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/hex_digit_blocks.lin"
  $ linea emit-mlir "$source" > full.mlir
  $ awk '/^  func.func .*std[.]text;hex_block_is_valid/ {scan=1} /^  }$/ {scan=0} scan && /llvm[.]load.*vector<[0-9]+xi8>/ {load=1} scan && /arith[.]cmpi.*vector</ {compare=1} END {exit !(load && compare)}' full.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
