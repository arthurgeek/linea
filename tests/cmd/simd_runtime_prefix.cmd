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
  $ grep -Fq 'where requires(count <= N)' unchecked.stderr
