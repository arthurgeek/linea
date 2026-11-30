The ordinary escape function compiles to a masked vector loop. It stops
each lane at its original break and retains that lane's result. Check a
short row with a tail, a complete frame and the CPU SDL path.

  $ example="$LINEA_ROOT/examples/mandelbrot"
  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea emit-mlir "$example" > frame.mlir
  $ grep -Eq '%div_result:[0-9]+ = scf.while' frame.mlir
  $ grep -Eq 'vector[.]reduction <or>, %div_test0 : vector<[0-9]+xi1>' frame.mlir
  $ grep -Eq 'scf.yield .*vector<[0-9]+xf32>' frame.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ export PATH="$PWD/no-vectorizers:$PATH"
  $ for opt in 0 3; do
  >     linea test "--filter=SIMD Mandelbrot lanes" "-O$opt" "$example/fractal" > row.log || { cat row.log; exit 1; }
  >     grep -q '1 passed, 0 failed' row.log || exit 1
  >     linea test "--filter=Mandelbrot CPU SIMD" "-O$opt" "$example" > frame.log || { cat frame.log; exit 1; }
  >     grep -q '1 passed, 0 failed' frame.log || exit 1
  >     linea run --check-storage "-O$opt" "$fixtures/divergent_updates.lin" || exit 1
  > done
  $ linea run -O3 "$example" -- --simd --headless

The benchmark measures the full escape-count frame. Its CPU SIMD entry
uses the same masked recurrence.

  $ linea dump-mlir --benchmarks "$example" > bench.mlir
  $ grep -Eq '%div_result:[0-9]+ = scf.while' bench.mlir
  $ linea bench -O3 --filter 'Mandelbrot CPU SIMD' "$example" > bench.log
  $ grep -q '^bench Mandelbrot CPU SIMD \.\.\. ' bench.log
  $ tail -n 1 bench.log
  1 measured, 0 failed
