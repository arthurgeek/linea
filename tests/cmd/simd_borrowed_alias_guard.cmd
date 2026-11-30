The compiled guard admits disjoint active intervals, including adjacent
intervals whose descriptors cover overlapping storage. It refuses overlapping
data and metadata and byte arithmetic that would wrap. The native caller also
checks that the real loop keeps scalar dependence order on a forward overlap.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea emit-mlir "$fixtures/borrowed_alias_guard.lin" > borrowed.mlir
  $ awk -f "$fixtures/borrowed_alias_guard.awk" borrowed.mlir > observed.mlir
  $ mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm
  $ mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll
  $ for opt in 0 3; do
  >     cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/borrowed_alias_guard.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >     ./observed || exit 1
  > done
