The checked slot access uses one scaled storage bound. The failure path
distinguishes overflow from an offset outside storage.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/scaled_slot_checks.lin"
  $ linea dump-mlir --detail=compact --function=at "$source" > access.mlir
  $ grep -q 'arith.constant 4611686018427387902 : i64' access.mlir
  $ awk '/arith.shrui/ { scaled = NR } /cf.cond_br/ && scaled && !gate { gate = NR } /arith.cmpi ugt/ { overflow = NR } END { exit !(scaled && gate > scaled && overflow > gate) }' access.mlir
  $ if grep -Eq 'llvm.extractvalue %m[0-9]+\[1\]' access.mlir; then exit 1; fi
  $ grep -q 'arith.cmpi ult' access.mlir
  $ grep -q 'arith.cmpi ule' access.mlir
  $ mlir-opt access.mlir -o /dev/null
  $ linea build -O3 "$source" -o access
  $ ./access
  $ if sh -c './access past_end 2> failed.log; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'index out of bounds' failed.log
  $ if sh -c './access huge index 2> huge.log; exit "$?"' 2>/dev/null; then exit 1; fi
  $ cmp failed.log huge.log
