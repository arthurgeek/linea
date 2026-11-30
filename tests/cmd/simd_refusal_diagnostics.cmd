The caller can change a map invocation even when the blocking operation is in
a callback reached through the library. The report keeps both source sites.

  $ fixture="$LINEA_ROOT/tests/cmd/fixtures/lane_opaque"
  $ cp "$fixture/linea.json" "$fixture/observe.h" .
  $ awk 'NR==1 {print "import std.num\n\nuse num.Mappable\n"} /var output = copy/ {print "    values.map(compute)"; skip=1; next} skip {if ($0=="    output") skip=0; next} {print}' "$fixture/main.lin" > main.lin
  $ linea emit-mlir . > opaque.mlir 2> opaque.err; test "$?" = 1
  $ grep -Fq 'error[T-SimdExecution]' opaque.err
  $ sed -n '/^  --> /{p;q;}' opaque.err | grep -q 'main.lin:'
  $ grep -Fq 'values.map(compute)' opaque.err
  $ grep -Fq 'observe(value)' opaque.err
  $ grep -Fq '= help: pass a known Linea function whose body is available' opaque.err
  $ sed 's/@simd //' main.lin > ordinary.lin; mv ordinary.lin main.lin
  $ linea emit-mlir . > ordinary.mlir

A target without a legal fixed width and a planner without estimates report
different remedies at the requesting benchmark call.

  $ LINEA_REAL_TARGET_PLAN=$(command -v linea-target-plan); export LINEA_REAL_TARGET_PLAN
  $ mkdir refusing-planner; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/refuse_target_plan.sh" refusing-planner/linea-target-plan; chmod +x refusing-planner/linea-target-plan
  $ benchmark="$LINEA_ROOT/examples/benchmark_execution/main.lin"
  $ LINEA_TEST_VECTOR_REFUSAL=unsupported_width PATH="$PWD/refusing-planner:$PATH" linea dump-mlir --benchmarks "$benchmark" > width.mlir 2> width.err; test "$?" = 1
  $ sed -n '/^  --> /{p;q;}' width.err | grep -q 'examples/benchmark_execution/main.lin:'
  $ grep -Fq '= help: select a target with fixed-width vectors' width.err
  $ LINEA_TEST_VECTOR_REFUSAL=missing_costs PATH="$PWD/refusing-planner:$PATH" linea dump-mlir --benchmarks "$benchmark" > cost.mlir 2> cost.err; test "$?" = 74
  $ grep -Fq 'error: SIMD target planner could not estimate a vector shape' cost.err
  $ sed -n '/^  --> /{p;q;}' cost.err | grep -q 'examples/benchmark_execution/main.lin:'
  $ grep -Fq '= help: try a different compilation target or report the planner failure' cost.err
  $ ! grep -Fq '[T-SimdExecution]' cost.err
