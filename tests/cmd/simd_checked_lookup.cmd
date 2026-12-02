A checked lookup gathers only active, in-bounds lanes. An invalid index
replays the packet from its original position and reports the scalar failure.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ source="$fixtures/checked_lookup.lin"
  $ linea dump-mlir --function=lookup "$source" > lookup.mlir
  $ grep -q 'llvm[.]intr[.]masked[.]gather' lookup.mlir
  $ grep -q 'llvm[.]store .*vector<' lookup.mlir
  $ linea dump-mlir --function=lookup_masked "$source" > masked.mlir
  $ grep -q 'llvm[.]intr[.]masked[.]gather .*vector<.*xf32>' masked.mlir
  $ grep -q 'llvm[.]intr[.]masked[.]store' masked.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ sed 's/2, 1, 0, 3, 1/2, 1, 0, 7, 1/' "$source" > invalid.lin
  $ sed 's/@simd //g' invalid.lin > scalar.lin
  $ for opt in 0 3; do
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage "-O$opt" "$source" || exit 1
  >     for mode in invalid scalar; do
  >         if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage "-O$1" "$2.lin" 2> "$2.err"' sh "$opt" "$mode" 2>/dev/null; then exit 1; fi
  >     done
  >     grep -q 'index out of bounds' invalid.err || exit 1
  >     sed 's/invalid[.]lin/scalar.lin/g' invalid.err > normalized.err
  >     cmp scalar.err normalized.err || exit 1
  > done
