Two divergent calls share the packet budget. Check the native step count,
commit and scalar restart when both calls complete, complete exactly at zero
remaining budget, or require replay. The oracle rejects bypassing the budget,
publishing an exhausted packet, and restarting after the first uncommitted lane.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea emit-mlir "$fixtures/divergent_replay.lin" > packet.mlir
  $ for mutation in baseline budget commit resume; do
  >     awk -v mutation="$mutation" -f "$fixtures/divergent_replay.awk" packet.mlir > observed.mlir || exit 1
  >     mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm || exit 1
  >     mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll || exit 1
  >     expected=91; test "$mutation" != baseline || expected=0
  >     for opt in 0 3; do
  >         cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/divergent_replay.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >         status=0; ./observed || status=$?
  >         test "$status" = "$expected" || { echo "$mutation -O$opt exited $status, expected $expected"; exit 1; }
  >     done
  > done

Lane zero finishes its loop and fails division. Subtracting one from the
second lane's Float32 value rounds to the original value, so its loop cannot
finish. The packed traversal must report lane zero's failure in scalar order.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ cp "$fixtures/divergent_nonprogress.lin" packed.lin
  $ sed 's/@simd //g' packed.lin > ordinary.lin
  $ for opt in 0 3; do
  >     for mode in ordinary packed; do
  >         PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage "-O$opt" "$mode.lin" -o "$mode" || exit 1
  >         status=0
  >         sh -c 'timeout -k 2 10 "./$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >         test "$status" = 134 || { echo "$mode -O$opt exited $status, expected division failure"; exit 1; }
  >     done
  >     grep -q 'linea: division by zero at ' packed.err || exit 1
  >     sed 's/packed[.]lin/ordinary.lin/g' packed.err > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done

Removing the budget condition leaves the second lane executing indefinitely.

  $ linea emit-mlir packed.lin > nonprogress.mlir
  $ awk -v mutation=budget -f "$fixtures/divergent_replay.awk" nonprogress.mlir > observed.mlir
  $ mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm
  $ mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll
  $ cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} -O3 -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/divergent_replay.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o late-mutant > build.log 2>&1 || { cat build.log; exit 1; }
  $ status=0; timeout -k 2 5 ./late-mutant || status=$?; test "$status" = 124

The divergent helper finishes in a later packet and leaves less budget than
the counted helper needs. Earlier packets remain committed. Resetting the
budget or publishing the exhausted packet must fail the oracle.

  $ linea emit-mlir "$fixtures/divergent_later_packet.lin" > later.mlir
  $ for mutation in baseline reset commit resume; do
  >     awk -v mutation="$mutation" -f "$fixtures/divergent_replay.awk" later.mlir > observed.mlir || exit 1
  >     mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm || exit 1
  >     mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll || exit 1
  >     expected=91; test "$mutation" != baseline || expected=0
  >     for opt in 0 3; do
  >         cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -DTEST_LATER_PACKET -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/divergent_replay.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >         status=0; ./observed || status=$?
  >         test "$status" = "$expected" || { echo "later packet $mutation -O$opt exited $status, expected $expected"; exit 1; }
  >     done
  > done

Checked integer arithmetic inside a divergent loop respects inactive lanes
and the scalar tail. A later lane's overflow can occur before the earlier
lane reaches its division in the vector schedule.

  $ source="$fixtures/divergent_checked.lin"
  $ linea emit-mlir "$source" > checked.mlir
  $ grep -Eq '%div_result:[0-9]+ = scf.while' checked.mlir
  $ grep -Eq 'arith.divsi .*vector<[0-9]+xi64>' checked.mlir
  $ for opt in 0 3; do
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage "-O$opt" "$source" || exit 1
  >     for failure in inactive competing; do
  >         if test "$failure" = inactive; then
  >             sed 's/Int32(0), 4, 5, 6, 0, 7, 8/Int32(0), 0, 5, 6, 0, 7, 8/' "$source" > packed.lin
  >         else
  >             sed -e 's/Int32(0), 2, 3, 1, 0, 2, 1/Int32(2), 3, 3, 1, 0, 2, 1/' -e 's/Int32(0), 4, 5, 6, 0, 7, 8/Int32(0), 2147483647, 5, 6, 0, 7, 8/' "$source" > packed.lin
  >         fi
  >         sed 's/@simd //g' packed.lin > ordinary.lin
  >         for mode in ordinary packed; do
  >             PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage "-O$opt" "$mode.lin" -o "$mode" || exit 1
  >             status=0
  >             sh -c 'timeout -k 2 10 "./$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >             test "$status" = 134 || exit 1
  >         done
  >         grep -q 'linea: division by zero at ' packed.err || exit 1
  >         sed 's/packed[.]lin/ordinary.lin/g' packed.err > normalized.err
  >         cmp ordinary.err normalized.err || exit 1
  >     done
  > done
