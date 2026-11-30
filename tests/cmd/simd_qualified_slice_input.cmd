A caller-selected array request survives a checked borrow, a local binding,
and forwarding through an ordinary slice interface. The same kernel retains
a scalar entry for the ordinary caller.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/qualified_slice_input.lin"
  $ linea dump-mlir --function=collect "$source" > selected.mlir
  $ awk -v source=collect -v expected=2 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" selected.mlir
  $ test "$(grep -Ec '^  func[.]func private @source[.]collect[.]instance[0-9]+\(%sret: !llvm[.]ptr, %a0: !llvm[.]ptr, %a1: i64\) {' selected.mlir)" -eq 2
  $ grep -Eq 'llvm[.]load .*alignment = 1 : i64.*vector<' selected.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
