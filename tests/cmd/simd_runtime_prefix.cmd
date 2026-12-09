A checked runtime extent bounds ordinary array indexing. A qualified caller
executes full packets across the prefix and preserves the untouched suffix.

  $ source="$LINEA_ROOT/tests/codegen/simd_runtime_prefix.lin"
  $ linea dump-mlir --function=transform "$source" > prefix.mlir
  $ awk -v source=transform -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" prefix.mlir
  $ grep -Eq 'arith.divui %a[0-9]+, .*: i64' prefix.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ sed '/where requires/s/where requires(active <= 17) //' "$source" > unchecked.lin
  $ linea dump-mlir unchecked.lin > unchecked.mlir 2> unchecked.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' unchecked.stderr
  $ grep -Fq 'cannot prove this memory access stays within independent array elements' unchecked.stderr

An ordinary branch can establish the same bound on the path to the loop.

  $ awk '/^where requires/ { print "{"; print "    if 17 < active { panic(\"invalid prefix\") }"; next } { print }' "$source" > guarded.lin
  $ linea dump-mlir --function=transform guarded.lin > guarded.mlir
  $ awk -v source=transform -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" guarded.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 guarded.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 guarded.lin
  $ awk '/^where requires/ { print "{"; print "    if active >= 18 { return copy(values) }"; next } { print }' "$source" > early-return.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 early-return.lin
  $ sed 's/panic("invalid prefix")/let _ = bench.black_box(active)/' guarded.lin > rejoined.lin
  $ linea dump-mlir rejoined.lin > rejoined.mlir 2> rejoined.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' rejoined.stderr
  $ grep -Fq 'cannot prove this memory access stays within independent array elements' rejoined.stderr

Packet counters are 64-bit even when the verified extent exceeds Int32.max.
Inspect this fixture without allocating its large input array.

  $ wide="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/wide_runtime_prefix.lin"
  $ linea dump-mlir --function=copy_prefix "$wide" > wide.mlir
  $ grep -Eq 'arith.constant 2147483653 : i64' wide.mlir
  $ grep -Eq 'scf.for %l[0-9]+_packet = .* : i64' wide.mlir
  $ grep -Eq 'llvm[.]load .*vector<[0-9]+xi8>' wide.mlir
  $ grep -Eq 'llvm[.]store .*vector<[0-9]+xi8>' wide.mlir
  $ if grep -Eq 'arith.index_cast.*%l[0-9]+_packet' wide.mlir; then echo 'packet counter depends on index width'; exit 1; fi
  $ mlir-opt --convert-scf-to-cf wide.mlir -o wide.cf
  $ awk '$3=="arith.divui" && $NF=="i64" { bound[$1]=1 } $3=="arith.cmpi" && $4=="slt," && bound[$6] && $NF=="i64" { wide=1 } END { exit !wide }' wide.cf
