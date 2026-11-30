Ordinary loops use checked negation and integer conversion in SIMD packets.

  $ source="$LINEA_ROOT/tests/codegen/simd_integer_conversion.lin"
  $ linea emit-mlir "$source" > conversion.mlir
  $ grep -q 'arith.subi.*vector<' conversion.mlir
  $ grep -q 'llvm.intr.ssub.with.overflow.*vector<' conversion.mlir
  $ grep -q 'arith.cmpi ugt.*vector<' conversion.mlir
  $ mlir-opt conversion.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

An earlier conversion failure takes precedence over a later lane's
negation overflow. A wide unsigned input must also fit its signed target.

  $ sed 's/Int32(-1), -2,/Int32(-256), -2147483648,/' "$source" > narrow.lin
  $ sed 's/UInt64(0), 3,/UInt64(0), 18446744073709551615,/' "$source" > wide.lin
  $ for name in narrow wide; do
  >     sed 's/@simd //' "$name.lin" > ordinary.lin
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1" > packed.out 2> packed.err; exit "$?"' sh "$name.lin" 2>/dev/null; then
  >         echo 'packed conversion was accepted'; exit 1
  >     fi
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then
  >         echo 'ordinary conversion was accepted'; exit 1
  >     fi
  >     grep -q 'linea: value out of range for its type' packed.err || exit 1
  >     sed "s/$name[.]lin/ordinary.lin/g" packed.err > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done

A signed widening helper preserves negative values in the packed path.

  $ widen="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/widen_integer_helper.lin"
  $ linea dump-mlir --scope=all "$widen" > widen.mlir
  $ awk -v source=transform -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" widen.mlir
  $ ! grep -E '_has_packet|%lane_active' widen.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$widen"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$widen"
