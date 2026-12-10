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

The same update uses contiguous column packets over a split with a nonzero
origin and spare backing capacity.

  $ sed 's/rows: mem[.]Vec/rows: @soa mem.Vec/; /    for i in UInt64(0)\.\.22 {/i\
  >     \&rows.reserve(37).unwrap()
  > ' "$source" > columnar.lin
  $ linea dump-mlir --function=update columnar.lin > columnar.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" columnar.mlir
  $ grep -Eq '_stride[0-9]+ = arith[.]constant 4 : i64' columnar.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 columnar.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 columnar.lin
  $ sed 's/rows: mem[.]Vec/rows: @soa mem.Vec/' oversized.lin > columnar-oversized.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 columnar-oversized.lin > columnar-oversized.out 2> columnar-oversized.err; exit "$?"' 2>/dev/null; then echo 'accepted a row past the columnar view'; exit 1; fi
  $ sed 's/columnar-oversized[.]lin/ordinary.lin/g' columnar-oversized.err > normalized-columnar.err
  $ cmp ordinary.err normalized-columnar.err

Checked integer arithmetic forces packet replay support. Written values can
be forwarded within a column while a different column's loaded value stays
independent.

  $ awk '/        rows\[i\][.]signal = rows\[i\][.]signal/ { print "        rows[i].id += 1"; print "        rows[i].gain = rows[i].gain + 1.0" } { gsub(/[*] 2[.]0 [+] 0[.]5/, "* 2.0 + 1.5"); gsub(/rows\[i\][.]id != i/, "rows[i].id != i + 1"); gsub(/rows\[i\][.]gain != 0[.]5/, "rows[i].gain != 1.5"); print }' columnar.lin > staged.lin
  $ linea dump-mlir --function=update staged.lin > staged.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" staged.mlir
  $ grep -q 'scf.while' staged.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 staged.lin
