Killing `linea test` with SIGKILL, which it cannot catch, still stops the test
binary it is running. The binary is found as this runner's child, so no other
run's test is mistaken for it, and one that survives is killed after it is
reported. An exited child waiting to be reaped is no longer running.

  $ process_running() { kill -0 "$1" 2>/dev/null || return 1; state=$(ps -p "$1" -o stat= 2>/dev/null) || { kill -0 "$1" 2>/dev/null; return; }; case "$state" in *Z*|*X*) return 1;; esac; kill -0 "$1" 2>/dev/null; }
  $ linea test "$LINEA_ROOT"/tests/cmd/fixtures/a_test_that_runs_until_it_is_stopped > out 2>&1 & runner=$!
  $ compiled() { ps -A -o ppid=,pid=,args= | awk -v p="$runner" '$1 == p && $3 ~ /(^|\/)linea-test-/ { print $2 }'; }
  $ running() { ps -A -o ppid=,pid=,args= | awk -v p="$runner" '$1 == p && $3 ~ /(^|\/)linea-test-/ && /counts until it is stopped/ { print $2 }'; }
  $ for i in $(seq 2400); do compiled_pid=$(compiled); [ -n "$compiled_pid" ] && break; kill -0 $runner 2>/dev/null || break; sleep 0.05; done; [ -n "$compiled_pid" ] || cat out
  $ test -n "$compiled_pid"
  $ test_pid=$(running); test -n "$test_pid"
  $ test "$test_pid" = "$compiled_pid"
  $ { kill -KILL $runner; wait $runner; } 2>/dev/null; echo "the run ended with status $?"
  the run ended with status 137
  $ for i in $(seq 600); do process_running "$test_pid" || break; sleep 0.05; done; if process_running "$test_pid"; then echo "the test is still running"; kill -KILL $test_pid; fi
