Qualified loops can read slices and write views over a subrange, preserving
elements outside it. Borrow bounds use the exclusive end and packets use
the length of the subrange.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/borrowed_subrange.lin"; checker="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk"
  $ linea dump-mlir --function=collect "$source" > read.mlir
  $ awk -v source=collect -v expected=1 -v operation=arith.mulf -f "$checker" read.mlir
  $ grep -Eq 'llvm[.]load .*alignment = 1 : i64.*vector<' read.mlir
  $ linea dump-mlir --function=update "$source" > write.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.addf -f "$checker" write.mlir
  $ grep -Eq 'llvm[.]store .*alignment = 1 : i64.*vector<' write.mlir
  $ grep -Eq 'arith.subi %a[0-9]+, %l[0-9]+_first : i64' write.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ sed -e 's/UInt64(3)[.][.]end/UInt64(3)..12/' -e 's/UInt64(0)[.][.]18/UInt64(12)..13/' "$source" > fixed.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 fixed.lin

A borrowed object can be shorter than the end even when its length is at
least the subrange length. The first original bounds failure must be reported.

  $ sed -e 's/count: 17/count: 10/' -e 's/UInt64(0)[.][.]18/UInt64(12)..13/' "$source" > short-read.lin
  $ sed -e 's/mem[.]Vec[.]filled(18,/mem.Vec.filled(11,/' -e 's/UInt64(0)[.][.]18/UInt64(12)..13/' "$source" > short-write.lin
  $ for mode in short-read short-write; do
  >     sed 's/@simd //g' "$mode.lin" > ordinary.lin
  >     for variant in "$mode" ordinary; do
  >         if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$variant" 2>/dev/null; then
  >             echo "$variant accepted a short borrow"; exit 1
  >         fi
  >     done
  >     grep -q 'index out of bounds' "$mode.err" || exit 1
  >     sed "s/$mode[.]lin/ordinary.lin/g" "$mode.err" > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done
