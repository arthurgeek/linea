An ordinary helper keeps its loop count scalar and carries numerical state
in vectors across every runtime iteration. Zero rounds and the odd array
tail preserve the original bits. A four-iteration range also crosses the
signed boundary without changing the unsigned iteration order.

  $ linea dump-mlir --scope=all "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin" > rounds.mlir
  $ awk -v source=transform -v expected=2 -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" rounds.mlir
  $ grep -Eq 'scf.while .*-> \(i64, vector<' rounds.mlir
  $ mlir-opt --convert-scf-to-cf rounds.mlir -o rounds-cf.mlir
  $ awk '/^  func.func private @linea[.]lanes[.]/{helper=1} /^  }$/{helper=0} helper && /arith[.]cmpi ult, .* : i64/{unsigned++} helper && /arith[.]cmpi slt, .* : i64/{signed++} END{exit !(unsigned && !signed)}' rounds-cf.mlir

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin"

A helper with a different round count in each lane requires divergent control.

  $ sed -e 's/\[Float32; 5\], rounds: UInt64)/[Float32; 5], _rounds: UInt64)/' -e 's/compute(values\[index\], rounds)/compute(values[index], index)/' "$LINEA_ROOT/tests/codegen/simd_runtime_rounds.lin" > varying.lin
  $ linea dump-mlir --scope=all varying.lin > varying.mlir 2> varying.err
  [1]
  $ grep -Fq "this inner loop's bound can differ by lane" varying.err
