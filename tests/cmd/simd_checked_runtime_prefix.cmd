A runtime prefix can check and commit several vector packets before a failure.
Compare the first failure with scalar execution for a later packet, the scalar
remainder and the precondition. Disable both LLVM automatic vectorizers.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/checked_runtime_prefix.lin"
  $ linea dump-mlir --function=transform "$source" > checked-prefix.mlir
  $ awk -v source=transform -v expected=1 -v operation=arith.divsi -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" checked-prefix.mlir
  $ width=$(awk '/_width = arith.constant [0-9]+ : i64/{print $4; exit}' checked-prefix.mlir); test "$width" -ge 2 && test "$((2 * width))" -le 33
  $ grep -q 'scf.condition(%l.*keep_going)' checked-prefix.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

The first lane of the second packet divides by zero. The next lane overflows
at the earlier addition, so operation order and iteration order disagree.

  $ awk -v lane="$width" '/values\[UInt64\(0\)\] =/ { print "    values[UInt64(" lane ")] = bench.black_box(Int32(-1))"; print "    values[UInt64(" (lane + 1) ")] = bench.black_box(Int32(2147483647))"; next } { print }' "$source" > packet.lin
  $ sed 's/values\[UInt64(0)\] = bench.black_box(Int32(3))/values[UInt64(32)] = bench.black_box(Int32(-1))/' "$source" > tail.lin
  $ sed 's/black_box(UInt64(33))/black_box(UInt64(34))/' "$source" > precondition.lin
  $ for opt in 0 3; do
  >     for variant in packet tail precondition; do
  >         sed 's/@simd //' "$variant.lin" > ordinary.lin
  >         for mode in "$variant" ordinary; do
  >             if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage "$1" "$2.lin" > "$2.out" 2> "$2.err"; exit "$?"' sh "-O$opt" "$mode" 2>/dev/null; then
  >                 echo "$mode accepted an invalid input"; exit 1
  >             fi
  >         done
  >         sed "s/$variant[.]lin/ordinary.lin/g" "$variant.err" > normalized.err
  >         cmp ordinary.err normalized.err || exit 1
  >         case "$variant" in
  >             precondition) grep -q 'precondition failed' "$variant.err" || exit 1 ;;
  >             *) grep -q 'division by zero' "$variant.err" || exit 1 ;;
  >         esac
  >     done
  > done
