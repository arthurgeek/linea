A counted loop with borrowed inputs and outputs can guard its runtime extent
at packet entry. No static upper bound is required for the borrowed storage.
A failed extent guard preserves the original scalar failure.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/unbounded_borrowed.lin"
  $ linea dump-mlir --function=update "$source" > unbounded.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" unbounded.mlir
  $ grep -q '_slice_fits' unbounded.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ sed 's/bench.black_box(UInt64(17))/bench.black_box(UInt64(22))/' "$source" > short.lin
  $ sed 's/@simd //g' short.lin > ordinary.lin
  $ for mode in short ordinary; do
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null; then
  >         echo "$mode accepted a short slice"; exit 1
  >     fi
  > done
  $ grep -q 'index out of bounds' short.err
  $ sed 's/short[.]lin/ordinary.lin/g' short.err > normalized.err
  $ cmp ordinary.err normalized.err
  $ sed 's/bench.black_box(UInt64(17))/bench.black_box(UInt64.max)/' "$source" > huge.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh huge 2>/dev/null; then exit 1; fi
  $ sed 's/huge[.]lin/ordinary.lin/g' huge.err > huge-normalized.err
  $ cmp ordinary.err huge-normalized.err

The iteration count can come directly from a borrowed descriptor. The packed
loop uses the same preheader result as the scalar iterator.

  $ sed 's/, active: UInt64)/)/;s/\.\.active {/..destination.length() {/;s/bench.black_box(UInt64(17))/bench.black_box(UInt64(21))/;s/values, scale, active/values, scale/;s/scale, active)/scale)/' "$source" > descriptor.lin
  $ linea dump-mlir --function=update descriptor.lin > descriptor.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" descriptor.mlir
  $ bound=$(sed -nE 's/^ *%v([0-9]+) = func\.call @source\.std\.mem\.View\.length\..*/%v\1/p' descriptor.mlir); test -n "$bound" && grep -Eq "arith[.]select %l[0-9]+_t[0-9]+, $bound, %l[0-9]+_t[0-9]+ : i64" descriptor.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 descriptor.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 descriptor.lin

  $ awk '/    for i in UInt64\(0\)\.\.destination\.length\(\)/ { print "    let bound = destination.length()"; sub(/destination\.length\(\)/, "bound") } { print }' descriptor.lin > saved-bound.lin
  $ linea dump-mlir --function=update saved-bound.lin > saved-bound.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" saved-bound.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 saved-bound.lin
