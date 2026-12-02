The checked slot access combines the offset and end overflow checks. The
live-index and storage bounds checks still precede the memory access.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/scaled_slot_checks.lin"
  $ linea dump-mlir --detail=compact --function=at "$source" > access.mlir
  $ grep -q 'arith.constant 4611686018427387902 : i64' access.mlir
  $ if grep -Eq 'llvm.extractvalue %m[0-9]+\[1\]' access.mlir; then exit 1; fi
  $ grep -q 'arith.cmpi ult' access.mlir
  $ grep -q 'arith.cmpi ule' access.mlir
  $ mlir-opt access.mlir -o /dev/null
  $ linea build -O3 "$source" -o access
  $ ./access
  $ if sh -c './access past_end 2> failed.log; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'index out of bounds' failed.log
