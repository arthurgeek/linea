Execution identity follows the loaded image independently of the spelling
of the process argument. Replacing the path after startup must retain the
original inode on Linux or refuse the changed image on Darwin.

  $ mkdir identity-src
  $ cp "$LINEA_ROOT/tests/cmd/fixtures/executable_identity/linea.json" identity-src/
  $ cp "$LINEA_ROOT/tests/cmd/fixtures/executable_identity/main.fixture" identity-src/main.lin
  $ linea build -O3 identity-src -o identity
  $ ./identity > relative
  $ "$PWD/identity" > absolute
  $ cmp relative absolute
  $ bin="$PWD"; (cd / && PATH="$bin:$PATH" identity) > path
  $ cmp relative path
  $ ln -s identity link; ./link > symlink
  $ cmp relative symlink
  $ grep -Eq '^[0-9a-f]{64}$' relative
  $ cp identity running; cp identity replacement; : > running.out
  $ (for i in $(seq 600); do if test -e gate; then printf x; exit 0; fi; sleep 0.05; done; exit 1) | ./running --wait > running.out & child=$!
  $ for i in $(seq 600); do grep -q '^ready$' running.out && break; kill -0 "$child" 2>/dev/null || break; sleep 0.05; done; grep -q '^ready$' running.out
  $ mv replacement running; : > gate
  $ status=0; wait "$child" || status=$?; if test "$(uname -s)" = Darwin; then test "$status" = 2 && test "$(cat running.out)" = ready; else test "$status" = 0 && tail -n 1 running.out > intact && cmp relative intact; fi

Darwin permits an in-place change to an executing file. That change must
also refuse identity rather than produce the digest of the modified bytes.

  $ if test "$(uname -s)" = Darwin; then cp identity writable; : > writable.out; (for i in $(seq 600); do if test -e write-gate; then printf x; exit 0; fi; sleep 0.05; done; exit 1) | ./writable --wait > writable.out & child=$!; for i in $(seq 600); do grep -q '^ready$' writable.out && break; kill -0 "$child" 2>/dev/null || break; sleep 0.05; done; grep -q '^ready$' writable.out || exit 1; changed=0; printf modified >> writable || changed=$?; : > write-gate; status=0; wait "$child" || status=$?; if test "$changed" = 0; then test "$status" = 2 && test "$(cat writable.out)" = ready; else test "$status" = 0 && tail -n 1 writable.out > intact && cmp relative intact; fi; fi
