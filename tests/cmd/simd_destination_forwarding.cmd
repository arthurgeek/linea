A complete, nontrapping array producer uses its fresh return destination.
Empty, partial, fallible, and separately observed outputs keep the return copy.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/destination_forwarding.lin"
  $ linea dump-mlir --function=produce "$source" > full.mlir
  $ if grep -q 'llvm.intr.memcpy"(%sret' full.mlir; then exit 1; fi
  $ grep -q 'llvm.getelementptr %sret' full.mlir
  $ for name in no_updates partial checked observed; do
  >     linea dump-mlir --function="$name" "$source" > "$name.mlir" || exit 1
  >     grep -q 'llvm.intr.memcpy"(%sret' "$name.mlir" || exit 1
  > done
  $ linea run --check-storage -O3 "$source"
  $ sed 's/mem.filled(2.0)/mem.filled(-2.0)/' "$source" > failed-simd.lin
  $ sed 's/@simd //g' failed-simd.lin > failed-scalar.lin
  $ for mode in simd scalar; do
  >     if sh -c 'linea run --check-storage -O3 "failed-$1.lin" 2> "$1.err"' sh "$mode" 2>/dev/null; then exit 1; fi
  > done
  $ grep -q 'value out of range' simd.err
  $ sed 's/failed-simd[.]lin/failed-scalar.lin/g' simd.err > normalized.err
  $ cmp scalar.err normalized.err
