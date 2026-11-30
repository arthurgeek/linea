A checked runtime end and a fixed nonzero start form an ascending or empty
range. Every packet and the scalar remainder must preserve elements outside it.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/runtime_subrange.lin"
  $ linea dump-mlir --function=scale "$source" > scale.mlir
  $ awk -v source=scale -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" scale.mlir
  $ grep -Eq 'arith.subi %a[0-9]+, %l[0-9]+_first : i64' scale.mlir
  $ linea dump-mlir --function=increment "$source" > checked.mlir
  $ grep -Eq 'arith.subi %a[0-9]+, %l[0-9]+_first : i64' checked.mlir
  $ grep -q 'scf.while' checked.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

Without a dominating lower bound the same source range can descend.

  $ sed '/if end < 3 { return output }/d' "$source" > descending.lin
  $ linea dump-mlir --function=scale descending.lin > descending.mlir 2> descending.err; test "$?" -eq 1
  $ grep -Fq 'error[T-SimdExecution]' descending.err

On packet failure, replay starts at the original subrange. A zero divisor
outside that range must not hide an overflow in its first element.

  $ sed -e 's/mem[.]filled\[Int32, 17\](3)/[Int32(0), 3, 3, 2147483647, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3]/' -e 's/UInt64(0)[.][.]19/UInt64(17)..18/' "$source" > requested.lin
  $ sed 's/@simd //g' requested.lin > ordinary.lin
  $ for mode in requested ordinary; do
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null; then
  >         echo "$mode accepted an overflowing iteration"; exit 1
  >     fi
  > done
  $ grep -q 'integer overflow' requested.err
  $ sed 's/requested[.]lin/ordinary.lin/g' requested.err > normalized.err
  $ cmp ordinary.err normalized.err
