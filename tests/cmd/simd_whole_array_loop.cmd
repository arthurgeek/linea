Whole-array expressions use checked vector packets through ordinary MIR
loops, including a runtime scalar operand and a computed array operand.

  $ source="$LINEA_ROOT/tests/codegen/simd_whole_array_loop.lin"
  $ linea emit-mlir "$source" > array.mlir
  $ grep -q 'arith.muli.*vector<' array.mlir
  $ grep -q 'arith.subi.*vector<' array.mlir
  $ mlir-opt array.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

A whole-array multiplication must finish before negation begins. The first
lane produces Int32.min, but multiplication overflows on the second lane.

  $ sed 's/Int32(1), 2/Int32(-1073741824), 1073741824/' "$source" > failing.lin
  $ sed 's/@simd //' failing.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 failing.lin > packed.out 2> packed.err; exit "$?"' 2>/dev/null; then echo 'packed overflow was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'ordinary overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' packed.err
  $ sed 's/failing[.]lin/ordinary.lin/g' packed.err > normalized.err
  $ cmp ordinary.err normalized.err
