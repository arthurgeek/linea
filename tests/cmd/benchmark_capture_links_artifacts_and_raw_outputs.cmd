The private capture tool preserves the child argument vector and byte-exact
output, records unsuccessful exits, refuses missing provenance and invalidates
captures whose identified inputs change during execution. These checks do not
run a timed workload or require a GPU device.

  $ if ! python3 "$LINEA_ROOT/bench/capture_test.py" > capture-tests.stdout 2> capture-tests.stderr; then cat capture-tests.stdout capture-tests.stderr; exit 1; fi
