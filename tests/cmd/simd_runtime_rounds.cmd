An ordinary helper keeps its loop count scalar and carries numerical state
in vectors across every runtime iteration. Zero rounds and the odd array
tail preserve the original bits.

  $ linea dump-mlir --scope=all "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin" > rounds.mlir
  $ awk -v source=transform -v expected=2 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" rounds.mlir
  $ grep -Eq 'scf.for .*iter_args.*-> \(vector<' rounds.mlir
  $ grep -q unsignedCmp rounds.mlir

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin"

A helper with a different round count in each lane requires divergent control.

  $ sed -e 's/\[Float32; 5\], rounds: UInt64)/[Float32; 5], _rounds: UInt64)/' -e 's/compute(values\[index\], rounds)/compute(values[index], index)/' "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin" > varying.lin
  $ linea dump-mlir --scope=all varying.lin > varying.mlir 2> varying.err
  [1]
  $ grep -q varying_loop_control varying.err
