A checked packet writes twice to the same shifted view cell. The division
uses the staged first store, and the packet commits both stores together.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/checked_borrowed_view.lin"; commit_checker="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/checked_borrowed_commit.awk"
  $ linea dump-mlir --function=update "$source" > checked.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.divsi -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" checked.mlir
  $ awk -f "$commit_checker" checked.mlir
  $ grep -Eq '_cleanup = arith.addi %l[0-9]+_processed, %l[0-9]+_first : i64' checked.mlir
  $ sed -E '/scf.if %l[0-9]+_valid/s/_valid/_true/' checked.mlir > early.mlir
  $ mlir-opt early.mlir -o /dev/null
  $ if awk -f "$commit_checker" early.mlir >/dev/null 2>&1; then echo 'accepted unguarded packet publication'; exit 1; fi
  $ awk '$3=="llvm.load" && /vector</ { raw=$1 } $3=="arith.trunci" && /vector</ && !staged { staged=$1 } $3=="arith.extsi" && $4==staged && raw { $4=raw; changed=1 } { print } END { if (!changed) exit 1 }' checked.mlir > stale.mlir
  $ mlir-opt stale.mlir -o /dev/null
  $ if awk -f "$commit_checker" stale.mlir >/dev/null 2>&1; then echo 'accepted a divisor unrelated to the staged store'; exit 1; fi
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

A later packet divides by zero in its first element. An overflow in the
next lane belongs to a later scalar iteration and must not be reported first.

  $ width=$(awk '/_width = arith.constant [0-9]+ : i64/{print $4; exit}' checked.mlir); test "$width" -ge 2 && test "$((3 + 2 * width))" -le 32
  $ awk -v lane="$((3 + width))" '{ print } /var values =/ { print "    values[UInt64(" lane ")] = bench.black_box(Int32(-1))"; print "    values[UInt64(" (lane + 1) ")] = bench.black_box(Int32(2147483647))" }' "$source" > requested.lin
  $ sed 's/@simd //g' requested.lin > ordinary.lin
  $ for opt in 0 3; do
  >     for mode in requested ordinary; do
  >         if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage "$1" "$2.lin" > "$2.out" 2> "$2.err"; exit "$?"' sh "-O$opt" "$mode" 2>/dev/null; then
  >             echo "$mode accepted competing failures"; exit 1
  >         fi
  >     done
  >     grep -q 'division by zero' requested.err || exit 1
  >     sed 's/requested[.]lin/ordinary.lin/g' requested.err > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done

Observe the shared destination after a checked failure in the second
packet. The first packet and earlier scalar stores survive, including the
first store of the failing iteration. Mutants that publish early or skip
the failed packet must fail the native oracle.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea emit-mlir "$source" > full.mlir
  $ for mutation in baseline commit resume; do
  >     awk -v mutation="$mutation" -f "$fixtures/checked_borrowed_state.awk" full.mlir > observed.mlir || exit 1
  >     mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm || exit 1
  >     mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll || exit 1
  >     expected=91; test "$mutation" != baseline || expected=0
  >     for opt in 0 3; do
  >         cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/checked_borrowed_state.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >         status=0; ./observed 2> observed.err || status=$?
  >         test "$status" = "$expected" || { cat observed.err; exit 1; }
  >     done
  > done
