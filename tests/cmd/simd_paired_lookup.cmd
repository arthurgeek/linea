An independent pair of divergent packets can feed a checked table lookup.
An invalid lookup in a later group replays there and reports the scalar failure.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ source="$fixtures/paired_lookup.lin"
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir cross-tools
  $ cat > cross-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target aarch64-unknown-linux-gnu -mcpu=neoverse-n1 "$@"
  > WRAPPER
  $ chmod +x cross-tools/cc
  $ PATH="$PWD/cross-tools:$PATH" linea dump-mlir --function=lookup "$source" > pair.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' pair.mlir
  $ grep -Eq 'llvm[.]intr[.]masked[.]gather' pair.mlir
  $ grep -Eq 'llvm[.]store .*vector<' pair.mlir

  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ sed 's/UInt8; 65/UInt8; 63/g; s/UInt64(0)[.][.]65/UInt64(0)..63/' "$source" > invalid.lin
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
