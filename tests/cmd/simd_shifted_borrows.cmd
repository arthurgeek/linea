A constant displacement on a borrowed access keeps the same dense packet
shape. Bounds and alias guards must use the shifted interval.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/shifted_borrows.lin"; checker="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk"
  $ linea dump-mlir --function=collect "$source" > read.mlir
  $ awk -v source=collect -v expected=1 -v operation=arith.mulf -f "$checker" read.mlir
  $ grep -Eq '_displacement[0-9]+ = arith.constant 4 : i64' read.mlir
  $ linea dump-mlir --function=update "$source" > write.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.addf -f "$checker" write.mlir
  $ grep -Eq '_displacement[0-9]+ = arith.constant -8 : i64' write.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

Limits refer to the shifted endpoints. On short storage or unsafe index
arithmetic the source semantics must still hold.

  $ sed -e 's/count: 17/count: 15/' -e 's/UInt64(0)[.][.]17/UInt64(15)..16/' "$source" > short-read.lin
  $ sed -e 's/mem[.]Vec[.]filled(18,/mem.Vec.filled(13,/' -e 's/UInt64(0)[.][.]17/UInt64(15)..16/' "$source" > short-write.lin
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
  $ sed 's/destination\[i - 2\]/destination[i - 4]/' "$source" > underflow.lin
  $ linea dump-mlir --function=update underflow.lin > underflow.mlir 2> underflow.err; test "$?" -eq 1
  $ grep -Fq 'error[T-SimdExecution]' underflow.err
