A checked subspan narrows the borrow while retaining its source element
request. The ordinary Option wrapper and consumer interfaces carry that
request through returned slices and separate fields of one value. A generic
wrapper conditionally reassigns a descriptor and returns it in an Option.
The request survives the join and only the joined call selects a packed
consumer.
Reading a qualified array for the offset and a qualified slice for its
length does not qualify the ordinary field.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/qualified_slice_subspan.lin"
  $ linea dump-mlir --function=collect "$source" > selected.mlir
  $ awk -v source=collect -v expected=2 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" selected.mlir
  $ grep -Eq 'llvm[.]load .*alignment = 1 : i64.*vector<' selected.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ sed '/let requested: @simd/s/@simd //' "$source" > metadata.lin
  $ linea dump-mlir --function=collect metadata.lin > metadata.mlir
  $ grep -Fq '@source.collect(' metadata.mlir
  $ if grep -Fq 'vector<' metadata.mlir; then echo 'the subspan offset qualified ordinary storage'; exit 1; fi

The backing array still holds the element past the subspan. Both modes must
report the subspan's bounds failure.

  $ sed -e '/let slice =/s/count: 16/count: 15/' -e 's/UInt64(13)/UInt64(16)/' "$source" > short.lin
  $ sed 's/@simd //g' short.lin > ordinary.lin
  $ for mode in short ordinary; do
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null; then
  >         echo "$mode read past the subspan"; exit 1
  >     fi
  > done
  $ grep -q 'index out of bounds' short.err
  $ sed 's/short[.]lin/ordinary.lin/g' short.err > normalized.err
  $ cmp ordinary.err normalized.err
