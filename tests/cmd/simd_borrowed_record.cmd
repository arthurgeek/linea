A borrowed record view uses the record stride for packets over named fields.
An oversized iteration count goes through the original scalar checks.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/borrowed_record.lin"
  $ linea dump-mlir --function=update "$source" > packed.mlir
  $ grep -Eq 'scf[.]for %l[0-9]+_packet' packed.mlir
  $ grep -Eq 'arith[.]mulf .* : vector<[0-9]+xf32>' packed.mlir
  $ grep -Eq '_stride[0-9]+ = arith[.]constant 16 : i64' packed.mlir
  $ if grep -q '_lane_pointer' packed.mlir; then
  >     grep -q 'vector.insert' packed.mlir && grep -q 'vector.extract' packed.mlir
  > else
  >     grep -q 'llvm.intr.masked.gather.*vector<' packed.mlir && grep -q 'llvm.intr.masked.scatter.*vector<' packed.mlir
  > fi
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ awk '/    for i in UInt64\(0\)\.\.rows\.length\(\)/ { print "    let bound = rows.length() + 1"; sub(/rows\.length\(\)/, "bound") } { print }' "$source" > oversized.lin
  $ sed 's/@simd //g' oversized.lin > ordinary.lin
  $ for mode in oversized ordinary; do
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null; then
  >         echo "$mode accepted a row past the view"; exit 1
  >     fi
  > done
  $ grep -q 'index out of bounds' oversized.err
  $ sed 's/oversized[.]lin/ordinary.lin/g' oversized.err > normalized.err
  $ cmp ordinary.err normalized.err
