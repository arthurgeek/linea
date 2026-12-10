A checked numerical loop over a split row range enters the same ordered
replay in both layouts. A failed second packet leaves the first packet and
the scalar prefix committed. The failing row stores its zero divisor and
leaves its later field untouched. The oracle also checks the parent prefix,
untouched columns, and spare backing rows.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ cp "$fixtures/checked_growable_record.lin" ordinary.lin
  $ sed 's/@simd mem.Vec/@simd @soa mem.Vec/' ordinary.lin > columnar.lin
  $ for layout in ordinary columnar; do
  >     columns=0; test "$layout" != columnar || columns=1
  >     linea emit-mlir "$layout.lin" > full.mlir || exit 1
  >     for mutation in baseline commit resume; do
  >         awk -v record=1 -v mutation="$mutation" -f "$fixtures/checked_borrowed_state.awk" full.mlir > observed.mlir || exit 1
  >         mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm || exit 1
  >         mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll || exit 1
  >         expected=91; test "$mutation" != baseline || expected=0
  >         for opt in 0 3; do
  >             cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -DTEST_COLUMNAR="$columns" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/checked_growable_record_state.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >             status=0; ./observed 2> observed.err || status=$?
  >             test "$status" = "$expected" || { echo "$layout $mutation O$opt exited $status, expected $expected"; cat observed.err; exit 1; }
  >         done
  >     done
  > done
