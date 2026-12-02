The successful float-to-integer conversion uses one ordered range gate. The
failure block classifies NaNs separately from numeric range failures.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/checked_float_conversion.lin"
  $ linea dump-mlir --detail=compact --function=convert "$source" > conversion.mlir
  $ awk '/arith.cmpf olt/ { upper = NR } /arith.cmpf ogt/ { lower = NR } /cf.cond_br/ && !gate { gate = NR } /arith.cmpf uno/ { nan = NR } END { exit !(upper && lower && gate > upper && gate > lower && nan > gate) }' conversion.mlir
  $ linea build -O3 "$source" -o conversion
  $ ./conversion
  $ ./conversion a b c d
  $ if sh -c './conversion nan > nan.log 2>&1; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'not a number' nan.log
  $ if sh -c './conversion positive infinity > infinity.log 2>&1; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'value out of range for its type' infinity.log
  $ if sh -c './conversion exactly minus one > negative.log 2>&1; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'value out of range for its type' negative.log
