An independently bounded helper still uses paired SIMD when writing through
a checked borrowed view. A short view takes the original scalar path.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ source="$fixtures/paired_borrowed.lin"
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir cross-tools
  $ cat > cross-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target aarch64-unknown-linux-gnu -mcpu=neoverse-n1 "$@"
  > WRAPPER
  $ chmod +x cross-tools/cc
  $ PATH="$PWD/cross-tools:$PATH" linea dump-mlir --function=write "$source" > pair.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' pair.mlir
  $ grep -Eq 'llvm[.]store .*vector<' pair.mlir

  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ sed 's/UInt64(35)/UInt64(30)/' "$source" > short.lin
  $ sed 's/@simd //g' short.lin > scalar.lin
  $ for opt in 0 3; do
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage "-O$opt" "$source" || exit 1
  >     for mode in short scalar; do
  >         if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage "-O$1" "$2.lin" 2> "$2.err"' sh "$opt" "$mode" 2>/dev/null; then exit 1; fi
  >     done
  >     grep -q 'index out of bounds' short.err || exit 1
  >     sed 's/short[.]lin/scalar.lin/g' short.err > normalized.err
  >     cmp scalar.err normalized.err || exit 1
  > done
