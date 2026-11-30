The first lane fails on a short branch. A later lane takes a very long
counted branch. When the failure is ready, report it in scalar order.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/competing_checked_paths.lin"
  $ cp "$source" packed.lin; sed 's/@simd //' packed.lin > ordinary.lin
  $ linea dump-mlir --function=transform packed.lin > packed.mlir
  $ awk -v source=transform -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" packed.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ for opt in 0 3; do
  >     for mode in packed ordinary; do
  >         PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage "-O$opt" "$mode.lin" -o "$mode" || exit 1
  >         status=0
  >         sh -c 'timeout 10 "./$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >         test "$status" = 134 || exit 1
  >     done
  >     grep -q 'linea: division by zero at ' packed.err || exit 1
  >     sed 's/packed[.]lin/ordinary.lin/g' packed.err > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done

The first lane can also enter the counted branch and fail there on its second
round. A short-branch failure in a later lane must replay the earlier call.

  $ sed 's/Int64(0), 1, 1/Int64(-9223372036854775808), 0, 1/' packed.lin > counted-first.lin
  $ sed 's/@simd //' counted-first.lin > ordinary.lin
  $ for mode in counted-first ordinary; do
  >     PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage -O3 "$mode.lin" -o "$mode" || exit 1
  >     status=0
  >     sh -c 'timeout 10 "./$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >     test "$status" = 134 || exit 1
  > done
  $ grep -q 'linea: division by zero at .*:7:' counted-first.err
  $ sed 's/counted-first[.]lin/ordinary.lin/g' counted-first.err > normalized.err
  $ cmp ordinary.err normalized.err
