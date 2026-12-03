A static lookup in a lifted function guards its immutable data before gathering.
A bad active lane reports the same source failure as the scalar program.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/static_lookup.lin"
  $ linea dump-mlir --scope=all "$source" > lookup.mlir
  $ grep -q 'llvm[.]intr[.]masked[.]gather' lookup.mlir
  $ linea run --check-storage -O3 "$source"
  $ sed 's/2, 3, UInt32.max, 1/2, 9, UInt32.max, 1/' "$source" > invalid.lin
  $ sed 's/@simd //g' invalid.lin > scalar.lin
  $ for opt in 0 3; do
  >     for mode in invalid scalar; do
  >         if sh -c 'linea run --check-storage "-O$1" "$2.lin" 2> "$2.err"' sh "$opt" "$mode" 2>/dev/null; then exit 1; fi
  >     done
  >     grep -q 'index out of bounds' invalid.err || exit 1
  >     sed 's/invalid[.]lin/scalar.lin/g' invalid.err > normalized.err
  >     cmp scalar.err normalized.err || exit 1
  > done

A checked lookup after a bounded divergent loop still uses paired packets.
The target plans the work that remains after the proved conversion and check.

  $ paired="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/paired_static_lookup.lin"
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir cross-tools
  $ cat > cross-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target arm64-apple-macosx14.0.0 -mcpu=apple-m1 "$@"
  > WRAPPER
  $ chmod +x cross-tools/cc
  $ PATH="$PWD/cross-tools:$PATH" linea dump-mlir --function=shade_many "$paired" > paired.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]w8[.]p2\(' paired.mlir
  $ grep -q 'llvm[.]intr[.]masked[.]gather' paired.mlir
  $ ! grep -q 'arith.fptoui' paired.mlir
  $ linea run --check-storage -O3 "$paired"

A smaller table keeps the comparison when the exact count can exceed its bounds.

  $ sed -e 's/UInt32; 65/UInt32; 63/' -e 's/, 444, 451]/]/' "$paired" > small-table.lin
  $ PATH="$PWD/cross-tools:$PATH" linea dump-mlir --function=shade_many small-table.lin > small-table.mlir
  $ grep -Eq 'arith[.]cmpi ult, .* : vector<' small-table.mlir
  $ if sh -c 'linea run --check-storage -O3 small-table.lin 2> small-table.err' 2>/dev/null; then exit 1; fi
  $ grep -q 'index out of bounds' small-table.err
