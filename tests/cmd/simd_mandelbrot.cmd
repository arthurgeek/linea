The ordinary escape function compiles to a masked vector loop. It stops
each lane at its original break and retains that lane's result. Check a
short row with a tail, a complete frame and the CPU SDL path.

  $ example="$LINEA_ROOT/examples/mandelbrot"
  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea dump-mlir --target=host --scope=all "$example" > frame.mlir
  $ grep -Eq '%(div|pair)_result:[0-9]+ = scf.while' frame.mlir
  $ grep -Eq 'vector[.]reduction <(or|maxui)>, %(div_test0|p0_t[0-9]+) : vector<[0-9]+xi32> into i32' frame.mlir
  $ grep -Eq 'scf.yield .*vector<[0-9]+xf32>' frame.mlir
  $ awk -v window=1 -f "$fixtures/mandelbrot_benchmarks.awk" frame.mlir
  $ sed 's/Float32/Float64/g' "$fixtures/divergent_updates.lin" > divergent_f64.lin
  $ linea dump-mlir --scope=all divergent_f64.lin > divergent_f64.mlir
  $ grep -Eq 'vector[.]reduction <or>, %div_test0 : vector<[0-9]+xi64> into i64' divergent_f64.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ export PATH="$PWD/no-vectorizers:$PATH"
  $ for opt in 0 3; do
  >     linea test "--filter=SIMD Mandelbrot lanes" "-O$opt" "$example/fractal" > row.log || { cat row.log; exit 1; }
  >     grep -q '1 passed, 0 failed' row.log || exit 1
  >     linea test "--filter=Mandelbrot CPU SIMD" "-O$opt" "$example" > frame.log || { cat frame.log; exit 1; }
  >     grep -q '1 passed, 0 failed' frame.log || exit 1
  >     linea run --check-storage "-O$opt" "$fixtures/divergent_updates.lin" || exit 1
  >     linea run --check-storage "-O$opt" divergent_f64.lin || exit 1
  > done
  $ linea run -O3 "$example" -- --simd --headless

Both ordinary contiguous benchmarks reach the scalar row. The corresponding
SIMD benchmarks reach the masked recurrence, including through the worker callback.

  $ linea dump-mlir --benchmarks --scope=all "$example" > bench.mlir
  $ awk -f "$fixtures/mandelbrot_benchmarks.awk" bench.mlir
  $ linea bench -O3 --filter 'Mandelbrot CPU' "$example" > bench.log
  $ grep -q '^bench Mandelbrot CPU SIMD \.\.\. ' bench.log
  $ grep -q '^bench Mandelbrot CPU contiguous ' bench.log
  $ grep -q '^bench Mandelbrot CPU four workers + SIMD ' bench.log
  $ grep -q '^bench Mandelbrot CPU four workers contiguous rows ' bench.log
  $ tail -n 1 bench.log
  6 measured, 0 failed
