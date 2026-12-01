Aggregate return storage preserves snapshots for ordinary and requested arrays.
Native callers alias complete inputs and overlap either input by one element.
Guard pages protect exact extents, and independent separately rounded references
check every result bit, including signaling NaNs, zeros and subnormals.

  $ linea emit-mlir "$LINEA_ROOT/tests/cmd/fixtures/simd_single_return.lin" > single.mlir
  $ linea emit-mlir "$LINEA_ROOT/tests/cmd/fixtures/simd_array_arithmetic" > chains.mlir
  $ extract="$LINEA_ROOT/tests/cmd/fixtures/simd_return_snapshots.awk"
  $ awk -f "$extract" single.mlir chains.mlir > snapshots.mlir
  $ mlir-opt snapshots.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o snapshots.llvm
  $ mlir-translate --mlir-to-llvmir snapshots.llvm -o snapshots.ll
  $ cc -O0 -Wno-override-module -fno-fast-math -ffp-contract=off -std=c99 "$LINEA_ROOT/tests/cmd/fixtures/simd_return_snapshots.c" -x ir snapshots.ll -o native-O0 > build.log 2>&1 || { cat build.log; false; }
  $ ./native-O0
  6 source return bodies preserve snapshots, exact tails and raw floating bits
  $ cc -O3 -Wno-override-module -fno-fast-math -ffp-contract=off -std=c99 "$LINEA_ROOT/tests/cmd/fixtures/simd_return_snapshots.c" -x ir snapshots.ll -o native-O3 > build.log 2>&1 || { cat build.log; false; }
  $ ./native-O3
  6 source return bodies preserve snapshots, exact tails and raw floating bits
  $ awk -v stream=1 -f "$extract" single.mlir chains.mlir > streamed.mlir
  $ mlir-opt streamed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o streamed.llvm
  $ mlir-translate --mlir-to-llvmir streamed.llvm -o streamed.ll
  $ cc -O3 -Wno-override-module -fno-fast-math -ffp-contract=off -std=c99 "$LINEA_ROOT/tests/cmd/fixtures/simd_return_snapshots.c" -x ir streamed.ll -o streamed > build.log 2>&1 || { cat build.log; false; }
  $ ./streamed > out 2> failure; result=$?; test "$result" = 1; grep -q 'f64 snapshot mismatch:' failure && echo 'unproven streaming destination rejected'
  unproven streaming destination rejected
