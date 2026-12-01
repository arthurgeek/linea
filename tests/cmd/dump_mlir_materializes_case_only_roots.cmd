Readable inspection selects existing case roots when the source has no main.
It projects authored benchmark/test implementations and their helpers rather
than only a generated dispatcher. Existing manifest/module discovery finds
unimported case modules from both spellings of this library root.

  $ root="$LINEA_ROOT/tests/cmd/fixtures/inspection_cases"
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/inspection_cases.awk"
  $ linea dump-mlir "$root" > directory
  $ awk -v kind=directory -f "$checker" directory
  directory inspection contains authored bodies and helpers without the harness
  $ mlir-opt directory -o /dev/null
  $ linea dump-mlir "$root/main.lin" > file
  $ awk -v kind=file -f "$checker" file
  file inspection contains authored bodies and helpers without the harness
  $ mlir-opt file -o /dev/null
  $ cmp -s directory file
  $ linea dump-mlir --function work.twice "$root/main.lin" > helper
  $ grep -c 'func.func.* {$' helper
  1
  $ grep -q 'llvm.intr.umul.with.overflow' helper
  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/inspection_tests" > tests
  $ awk -v kind=test -f "$checker" tests
  test inspection contains authored bodies and helpers without the harness
  $ mlir-opt tests -o /dev/null
  $ sed '/^  func.func.*visible workload/s/visible workload/hidden body/' directory > missing-body
  $ if awk -v kind=directory -f "$checker" missing-body > actual 2>&1; then cat actual; exit 1; fi
  $ linea emit-mlir "$root" > exact
  $ if grep -q 'func.func.* {$' exact; then cat exact; exit 1; fi
  $ linea dump-mlir "$LINEA_ROOT/examples/hello.lin" > main
  $ grep -c 'func.func.* {$' main
  2
