Skipped capabilities are counted separately, retain their reason and settle normally.

  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/test_skips" --filter 'capability' > out
  $ cat out
  SKIP  capability skips
          cleanup ran
          GPU capability unavailable: original reason
  
  0 passed, 0 failed, 1 skipped
  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/test_skips" --filter 'capability' --deny-skips > out
  [1]
  $ cat out
  SKIP  capability skips
          cleanup ran
          GPU capability unavailable: original reason
  
  0 passed, 0 failed, 1 skipped
  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/test_skips" --deny-skips --filter 'available passes'
  ok    available passes
  
  1 passed, 0 failed
  $ linea test "$LINEA_ROOT/tests/cmd/fixtures/test_skips" > out
  [1]
  $ cat out
  FAIL  assertion fails
          error: real assertion failure
  ok    available passes
  SKIP  capability skips
          cleanup ran
          GPU capability unavailable: original reason
  FAIL  custom unavailable fails
          error: GPU capability unavailable: original reason
  FAIL  trap cannot skip
          a trap test returned a skip
  
  1 passed, 3 failed, 1 skipped
  $ root="$LINEA_ROOT/tests/cmd/fixtures/test_skips"
  $ linea test "$root" --filter 'capability' --shard 1/3 --deny-skips > part
  [1]
  $ grep -c '^SKIP  capability skips$' part
  1
  $ grep -c '^0 passed, 0 failed, 1 skipped$' part
  1
  $ linea test "$root" --filter 'capability' --shard 2/3 --deny-skips > empty
  $ grep -c '^no tests found in ' empty
  1
  $ linea test "$root" --filter 'available passes' --shard 1/3 --deny-skips > pass
  $ grep -c '^1 passed, 0 failed$' pass
  1
Each shard contains a failing test. Check its exit status independently
before comparing the ordered results with the unsharded run.

  $ for part in 1 2 3; do
  >     status=0
  >     linea test "$root" --shard "$part/3" >> shards || status=$?
  >     test "$status" = 1 || exit 1
  > done
  $ grep -E '^(ok|FAIL|SKIP) ' out > full.names
  $ grep -E '^(ok|FAIL|SKIP) ' shards > shard.names
  $ cmp full.names shard.names
