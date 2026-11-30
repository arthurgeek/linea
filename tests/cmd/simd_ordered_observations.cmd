Reading a qualified array to decide which iteration returns first is an
ordered observation. An early return in a loop that writes element results
does not waive the SIMD request.

  $ linea test -O0 "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_scan.lin" > test.log
  $ grep -q '2 passed, 0 failed' test.log
  $ linea test -O3 "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_scan.lin" > test.log
  $ grep -q '2 passed, 0 failed' test.log
  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/early_write.lin" > early.mlir 2> early.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' early.stderr

A helper that performs I/O is diagnosed even when its numerical result
determines which iteration returns first.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_effectful_predicate.lin" > effectful.mlir 2> effectful.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' effectful.stderr
  $ grep -Fq 'negative(values[index])' effectful.stderr
  $ grep -Fq 'observe(value)' effectful.stderr

A transported predicate with multiple possible targets is diagnosed at its call.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_unknown_predicate.lin" > unknown.mlir 2> unknown.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' unknown.stderr
  $ grep -Fq 'predicate(values[index])' unknown.stderr
  $ grep -Fq 'pass a known Linea function whose body is available' unknown.stderr
