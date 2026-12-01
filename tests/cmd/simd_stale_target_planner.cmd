An older planner can parse the request but decline a required floating
operation. Report which tool to refresh without blaming a standard-library
loop or asking the caller to change a valid program.

  $ LINEA_REAL_TARGET_PLAN=$(command -v linea-target-plan); export LINEA_REAL_TARGET_PLAN
  $ mkdir stale-planner; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/stale_target_plan.sh" stale-planner/linea-target-plan; chmod +x stale-planner/linea-target-plan
  $ PATH="$PWD/stale-planner:$PATH" linea dump-mlir --benchmarks "$LINEA_ROOT/examples/benchmark_execution/main.lin" > output.mlir 2> planner.stderr; test "$?" -eq 74
  $ grep -Fq 'error: linea-target-plan does not recognize the SIMD operation `uno`' planner.stderr
  $ grep -Fq '= help: refresh the toolchain with `nix develop -c zig build` from the current checkout' planner.stderr
  $ ! grep -q 'std/num/array.lin' planner.stderr

An incompatible wire protocol is a toolchain error with the same refresh remedy.

  $ LINEA_TEST_STALE_PROTOCOL=1 PATH="$PWD/stale-planner:$PATH" linea dump-mlir --benchmarks "$LINEA_ROOT/examples/benchmark_execution/main.lin" > incompatible.mlir 2> incompatible.stderr; test "$?" -eq 74
  $ grep -Fq 'error: SIMD target planner failed: invalid target planner response' incompatible.stderr
  $ grep -Fq '= help: refresh the toolchain with `nix develop -c zig build` from the current checkout' incompatible.stderr

An ordinary program remains compilable with the incompatible helper on PATH.

  $ LINEA_TEST_STALE_PROTOCOL=1 PATH="$PWD/stale-planner:$PATH" linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/inspection_abi.lin" > ordinary.mlir
