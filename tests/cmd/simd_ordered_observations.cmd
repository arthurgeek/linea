Reading a qualified array to decide which iteration returns first is an
ordered observation. An early return in a loop that writes element results
does not waive the SIMD request.

  $ linea test -O0 "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_scan.lin" > test.log
  $ grep -q '3 passed, 0 failed' test.log
  $ linea test -O3 "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_scan.lin" > test.log
  $ grep -q '3 passed, 0 failed' test.log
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

An aggregate return can carry the observed field through ordinary functions.
Its predicate still requires a proof of all its transitive effects.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_effectful_aggregate.lin" > aggregate.mlir 2> aggregate.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' aggregate.stderr
  $ grep -Fq 'classify(values[index])' aggregate.stderr
  $ grep -Fq 'report(value)' aggregate.stderr
  $ grep -Fq 'cannot prove this ordered observation helper is free of external effects' aggregate.stderr

Writes through an incoming address also prevent the ordered exception,
even when the write is in a deeper helper.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_writing_aggregate.lin" > writing.mlir 2> writing.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' writing.stderr
  $ grep -Fq 'classify(&seen, values[index])' writing.stderr
  $ grep -Fq 'record(&seen)' writing.stderr
  $ grep -Fq 'seen = 7' writing.stderr

Consuming a local ticket does not hide the effects of its release.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_releasing_aggregate.lin" > release.mlir 2> release.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' release.stderr
  $ grep -Fq 'classify(values[index])' release.stderr
  $ grep -Fq 'consume_ticket(Ticket.Open)' release.stderr
  $ grep -Fq 'ticket.release()' release.stderr
