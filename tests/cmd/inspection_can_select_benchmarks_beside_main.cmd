A file with both main and benchmark declarations can inspect the benchmark
executable without editing or duplicating its source.

  $ linea dump-llvm -O3 --scope=all --detail=full "$LINEA_ROOT/tests/cmd/fixtures/inspection_modes/main.lin" > program.ll
  $ ! grep -q 'selected benchmark' program.ll
  $ linea dump-llvm --benchmarks -O3 --scope=all --detail=full "$LINEA_ROOT/tests/cmd/fixtures/inspection_modes/main.lin" > bench.ll
  $ grep -q 'selected benchmark' bench.ll
  $ grep -q 'linea_clock_read' bench.ll
  $ linea dump-asm --benchmarks -O3 --scope=all --detail=full "$LINEA_ROOT/tests/cmd/fixtures/inspection_modes/main.lin" > bench.s
  $ grep -q 'linea_clock_read' bench.s
  $ linea dump-llvm --tests --benchmarks missing.lin 2> conflict; status=$?; test "$status" = 64
  $ grep -q 'choose either --tests or --benchmarks' conflict
