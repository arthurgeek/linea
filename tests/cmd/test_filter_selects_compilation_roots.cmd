Filtering selects compilation roots before discovery and device preparation.
The excluded body is valid source but calls an unavailable native symbol;
it must not become a dependency of the selected test binary.

  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/filtered_test_roots" --filter "kept case"
  ok    kept case
  
  1 passed, 0 failed
