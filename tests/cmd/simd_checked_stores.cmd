Checked vector packets stage array stores and forward them to subsequent
loads. A guarded store supplies only the lanes that took its branch.

  $ source="$LINEA_ROOT/tests/codegen/simd_checked_stores.lin"
  $ linea emit-mlir "$source" > staged.mlir
  $ grep -q 'arith.divsi.*vector<' staged.mlir
  $ grep -q 'llvm.intr.masked.store.*vector<' staged.mlir
  $ mlir-opt staged.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

If the packet commits its first store before replay, the divisor in the
failing lane changes from zero to two, masking the original failure.

  $ sed 's/Int32(0), 7/Int32(0), 2/' "$source" > failing.lin
  $ sed 's/@simd //' failing.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 failing.lin > packed.out 2> packed.err; exit "$?"' 2>/dev/null; then echo 'packed division by zero was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'ordinary division by zero was accepted'; exit 1; fi
  $ grep -q 'linea: division by zero' packed.err
  $ sed 's/failing[.]lin/ordinary.lin/g' packed.err > normalized.err
  $ cmp ordinary.err normalized.err
