A pure, repeated computation over a private destination can use a stage-major
schedule in an ordinary user-defined lending loop. The stages execute across
packed lanes before LLVM automatic vectorization and retain the source tail.

  $ linea dump-mlir --scope=all "$LINEA_ROOT/tests/codegen/simd_repeated_lending_loop.lin" > stages.mlir
  $ awk -v source=transform -v expected=1 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" stages.mlir
  $ grep -Eq 'scf.for %l[0-9]+_stage =' stages.mlir

The SIMD path returns the independent reference bits, including a NaN and
the last scalar element, at both optimization levels with LLVM vectorizers
disabled.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_repeated_lending_loop.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_repeated_lending_loop.lin"
