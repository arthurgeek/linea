A runtime offset selects a checked subrange of the destination view. The
paired kernel writes directly to it, leaving adjacent elements alone.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ source="$fixtures/shifted_output.lin"
  $ linea dump-mlir --function=lookup "$source" > paired.mlir
  $ grep -q 'llvm[.]intr[.]masked[.]gather' paired.mlir
  $ grep -Eq 'llvm[.]store .*vector<' paired.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ sed 's/UInt64(3)/UInt64(20)/' "$source" > range.lin
  $ sed 's/UInt64(3)/UInt64(18446744073709551615)/' "$source" > overflow.lin
  $ for opt in 0 3; do
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage "-O$opt" "$source" || exit 1
  >     for mode in range overflow; do
  >         sed 's/@simd //g' "$mode.lin" > scalar.lin
  >         for input in "$mode" scalar; do
  >             if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage "-O$1" "$2.lin" 2> "$2.err"' sh "$opt" "$input" 2>/dev/null; then exit 1; fi
  >         done
  >         sed "s/$mode[.]lin/scalar.lin/g" "$mode.err" > normalized.err
  >         cmp scalar.err normalized.err || exit 1
  >     done
  >     grep -q 'index out of bounds' range.err || exit 1
  >     grep -q 'overflow' overflow.err || exit 1
  > done
