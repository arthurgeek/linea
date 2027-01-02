Filtering selects compilation roots before discovery and device preparation.
The excluded body is valid source but calls an unavailable native symbol;
it must not become a dependency of the selected test binary.

  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/filtered_test_roots" --filter "kept case"
  ok    kept case
  
  1 passed, 0 failed
  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/filtered_test_roots" --shard 2/2 > shard
  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/filtered_test_roots" --shard 1/2 --filter kept > filtered
  $ cmp shard filtered
  $ grep '^ok ' shard
  ok    kept case
  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/filtered_test_roots" --shard 0/2
  error: --shard expects index/count with 1 <= index <= count
  [64]
