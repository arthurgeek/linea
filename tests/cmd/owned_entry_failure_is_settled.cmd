A linear failure is rendered and released on each generated reporting edge.

  $ linea build "$LINEA_ROOT"/tests/cmd/fixtures/owned_entry_failure.lin -o owned
  $ ./owned
  deferred
  error: owned failure
  released: owned failure
  [1]
  $ ./owned try
  deferred
  error: owned failure
  released: owned failure
  [1]
  $ ./owned return
  deferred
  error: owned failure
  released: owned failure
  [1]
  $ linea test "$LINEA_ROOT"/tests/cmd/fixtures/owned_entry_failure.lin > out
  [1]
  $ cat out
  FAIL  returns an owned failure
          error: test failure
          released: test failure
  
  0 passed, 1 failed
