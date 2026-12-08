Range-proven comparisons preserve narrow signed and unsigned packet operands.
A final partial packet still follows scalar comparison semantics.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/narrow_comparisons.lin"
  $ linea emit-mlir "$source" > full.mlir
  $ awk '/^  func.func .*;unsigned_limits/ {scan=1} /^  }$/ {scan=0} scan && /arith[.]cmpi uge,.*vector<([4-9]|[0-9][0-9]+)xi8>/ {compare=1} scan && /arith[.]extui.*vector<[0-9]+xi8> to vector<[0-9]+xi64>/ {wide=1} END {exit !(compare && !wide)}' full.mlir
  $ awk '/^  func.func .*;signed_limits/ {scan=1} /^  }$/ {scan=0} scan && /arith[.]cmpi slt,.*vector<[0-9]+xi16>/ {compare=1} scan && /arith[.]extsi.*vector<[0-9]+xi16> to vector<[0-9]+xi64>/ {wide=1} END {exit !(compare && !wide)}' full.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
