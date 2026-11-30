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
