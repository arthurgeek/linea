A later lane's counted work must yield to scalar replay when it would delay
an earlier scalar failure. This can happen across branches or across calls
in one block.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ fixture_dir="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ mkdir no-vectorizers; cp "$fixture_dir/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ for fixture in competing_counted_paths competing_counted_calls; do
  >     cp "$fixture_dir/$fixture.lin" packed.lin; sed 's/@simd //' packed.lin > ordinary.lin
  >     linea dump-mlir --function=transform packed.lin > packed.mlir || exit 1
  >     awk -v source=transform -v expected=1 -f "$fixture_dir/packed_entries.awk" packed.mlir || exit 1
  >     grep -q '%loop_over_budget = arith.cmpi ugt' packed.mlir || exit 1
  >     for opt in 0 3; do
  >         for mode in packed ordinary; do
  >             PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage "-O$opt" "$mode.lin" -o "$mode" || exit 1
  >             status=0
  >             sh -c 'timeout 10 "./$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >             test "$status" = 134 || exit 1
  >         done
  >         grep -q 'linea: division by zero at ' packed.err || exit 1
  >         sed 's/packed[.]lin/ordinary.lin/g' packed.err > normalized.err
  >         cmp ordinary.err normalized.err || exit 1
  >     done
  > done

Exhaustion itself is a request to replay, not a source failure. These calls
share the budget: they fit individually but exceed it together.

  $ sed 's/Float32(0[.]0), 2/Float32(1.0), 2/; s/9223372036854775807/8193/' packed.lin > replay-success.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 replay-success.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 replay-success.lin

Observe both reservations, the lack of a commit and the scalar restart
index in the executable. A fresh budget, an early commit or a skipped
packet must each fail the same oracle. Zero rounds and two exact
half-budget reservations can commit every complete packet. In the nested
case, the outer loop reserves two iterations before entering. Its first
inner call leaves 8,190 iterations, so the second one requests replay.

  $ for case in baseline budget commit resume zero exact nested carry; do
  >     nested=0
  >     case "$case" in
  >         zero)   rounds=0;    mutation=baseline ;;
  >         exact)  rounds=8192; mutation=baseline ;;
  >         nested) rounds=8192; mutation=baseline; nested=1 ;;
  >         carry)  rounds=8192; mutation=carry; nested=1 ;;
  >         *)      rounds=8193; mutation="$case" ;;
  >     esac
  >     if test "$nested" = 1; then
  >         cp "$fixture_dir/nested_counted_replay.lin" observed.lin
  >     else
  >         sed "s/8193/$rounds/" replay-success.lin > observed.lin
  >     fi
  >     linea emit-mlir observed.lin > replay.mlir || exit 1
  >     awk -v mutation="$mutation" -v nested="$nested" -f "$fixture_dir/counted_replay.awk" replay.mlir > observed.mlir || exit 1
  >     mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm || exit 1
  >     mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll || exit 1
  >     expected=91; test "$mutation" != baseline || expected=0
  >     for opt in 0 3; do
  >         cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -DTEST_ROUNDS="$rounds" -DTEST_NESTED="$nested" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixture_dir/counted_replay.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >         status=0; ./observed || status=$?
  >         test "$status" = "$expected" || exit 1
  >     done
  > done
