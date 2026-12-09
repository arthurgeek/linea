Qualified bitwise expressions execute with LLVM's automatic vectorizers
disabled. An OR fold takes native-width packets from its input, reduces the
packet accumulator once, and enters the original scalar tail.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers
  $ cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc
  $ chmod +x no-vectorizers/cc
  $ export PATH="$PWD/no-vectorizers:$PATH"
  $ fold="$LINEA_ROOT/tests/simd/unsigned_or_fold.lin"
  $ lanes="$LINEA_ROOT/tests/simd/unsigned_bitwise_lanes.lin"
  $ linea emit-mlir "$fold" > fold.mlir
  $ grep -Eq 'llvm.load .*vector<[0-9]+xi8>' fold.mlir
  $ grep -Eq 'vector.reduction <or>.*vector<[0-9]+xi8> into i8' fold.mlir
  $ grep -Eq 'vector.reduction <or>.*vector<[0-9]+xi16> into i16' fold.mlir
  $ linea emit-mlir "$lanes" > lanes.mlir
  $ grep -Eq 'arith.xori .*vector<[0-9]+xi64>' lanes.mlir
  $ grep -Eq 'arith.shli .*vector<[0-9]+xi64>' lanes.mlir
  $ grep -Eq 'arith.shrui .*vector<[0-9]+xi64>' lanes.mlir
  $ linea run --check-storage -O0 "$fold"
  $ linea run --check-storage -O3 "$fold"
  $ linea run --check-storage -O0 "$lanes"
  $ linea run --check-storage -O3 "$lanes"

An extra read of the accumulator prevents an independently computed packet.

  $ sed 's/bits = bits | bytes\[index\]/bits = (bits | bytes[index]) | bits/' "$fold" > observed.lin
  $ status=0; linea emit-mlir observed.lin > observed.out 2> observed.err || status=$?; test "$status" = 1 && grep -q 'T-SimdExecution' observed.err
