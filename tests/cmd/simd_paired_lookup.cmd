An independent pair of divergent packets can feed a checked table lookup.
A proven table bound admits every lane. An invalid lookup in a later group
replays there and reports the scalar failure.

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
  $ awk '/= arith[.]constant dense<true>/ { full[$1] = 1 } /llvm[.]intr[.]masked[.]gather/ { sub(/,$/, "", $5); if (full[$5]) proven = 1 } END { exit !proven }' pair.mlir
  $ grep -Eq 'llvm[.]getelementptr .*[,:] vector<[0-9]+xi32>.*vector<[0-9]+x!llvm.ptr>' pair.mlir
  $ grep -Eq 'llvm[.]store .*vector<' pair.mlir

  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ sed 's/UInt8; 65/UInt8; 63/g; s/UInt64(0)[.][.]65/UInt64(0)..63/' "$source" > invalid.lin
  $ PATH="$PWD/cross-tools:$PATH" linea dump-mlir --function=lookup invalid.lin > invalid.mlir
  $ grep -Eq 'arith[.]cmpi ult, .* : vector<' invalid.mlir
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

The exact count proof also applies when the final block has room for one
more packet but cannot fit a pair. The unpaired conversion stays narrow.

  $ sed 's/33/38/g; s/UInt64(35)/UInt64(40)/; s/output\[34\]/output[39]/' "$source" > single.lin
  $ PATH="$PWD/cross-tools:$PATH" linea dump-mlir --function=lookup single.lin > single.mlir
  $ ! grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' single.mlir
  $ grep -Eq 'arith[.]fptoui .* : vector<[0-9]+xf32> to vector<[0-9]+xi32>' single.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 single.lin
