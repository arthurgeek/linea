A narrowed growable column enters the borrowed-slice SIMD path directly.
The packed loop observes its runtime extent and leaves the inactive output
slots at their initial value. Partial stores write through the column loan
and preserve the inactive rows and neighboring fields.

  $ source="$LINEA_ROOT/examples/growable_soa.lin"
  $ linea dump-mlir --function=calibrate_prefix "$source" > projected.mlir
  $ awk -v source=calibrate_prefix -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" projected.mlir
  $ grep -q '_slice_fits' projected.mlir
  $ linea emit-mlir "$source" > full.mlir
  $ awk '/^  func.func .*std[.]simd;store_partial/{helper=1} /^  }$/{helper=0} helper && /llvm[.]store.*vector</{packed++} END{exit !packed}' full.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
