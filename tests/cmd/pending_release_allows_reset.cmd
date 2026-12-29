Releasing a dependent GPU submission retires its arena observations before the
arena is reset. A new submission in the next epoch must still produce the
expected data on an available device.

  $ fixture="$LINEA_ROOT/tests/cmd/fixtures/pending_release_allows_reset.lin"
  $ linea run -O0 --check-storage "$fixture"
  $ linea run -O2 --check-storage "$fixture"
