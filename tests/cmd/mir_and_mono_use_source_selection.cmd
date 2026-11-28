MIR and monomorphized source use the same retained declaration selection as
native inspection, retaining every selected concrete instance.

  $ root="$LINEA_ROOT/tests/cmd/fixtures/native_inspection"
  $ linea dump-mir --function=work.identity "$root" > selected.mir
  $ grep -c '^function source.work.identity' selected.mir
  2
  $ grep -c '^function ' selected.mir
  2
  $ linea dump-mir --scope=all --detail=full "$root" > all.mir
  $ test "$(grep -c '^function ' all.mir)" -gt 1
  $ linea dump-mono --function=work.identity "$root" > selected.mono
  $ grep -Ec '^(pub |export )?fn source.work.identity' selected.mono
  2
  $ grep -Ec '^(pub |export )?fn ' selected.mono
  2
  $ linea dump-mono --scope=all --detail=full "$root" > all.mono
  $ test "$(grep -Ec '^(pub |export )?fn ' all.mono)" -gt 1

Case-only roots use the existing production benchmark discovery rather than
materializing an empty program. Both path forms select the same helper body.

  $ root="$LINEA_ROOT/tests/cmd/fixtures/inspection_cases"
  $ linea dump-mir --function=work.twice "$root" > directory.mir
  $ linea dump-mir --function=work.twice "$root/main.lin" > file.mir
  $ cmp -s directory.mir file.mir
  $ grep -c '^function ' directory.mir
  1
  $ linea dump-mono --function=work.twice "$root" > directory.mono
  $ linea dump-mono --function=work.twice "$root/main.lin" > file.mono
  $ cmp -s directory.mono file.mono
  $ grep -Ec '^(pub |export )?fn ' directory.mono
  1
