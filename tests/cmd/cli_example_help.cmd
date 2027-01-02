Exclusive transcript.
The examples use the command schema to answer help without opening a file,
fetching a page or requiring operands.

  $ linea build "$LINEA_ROOT/examples/link-checker" -o links
  $ ./links --help > help
  $ grep -q -- '--jobs' help
  $ ./links -h > short-help
  $ cmp help short-help
  $ linea build "$LINEA_ROOT/examples/github-issues" -o issues
  $ ./issues --help > help
  $ grep -q -- '--pages' help
  $ grep -q -- '--trust-api' help
  $ GITHUB_TOKEN=fixture-token ./issues owner/repo --api HTTP://127.0.0.1:1 --trust-api > out 2> err
  [1]
  $ test ! -s out && grep -q 'requires an HTTPS API' err
  $ GITHUB_TOKEN=fixture-token ./issues owner/repo --api https://127.0.0.1:1 > out 2> err
  [1]
  $ test ! -s out && grep -q 'use --trust-api' err
  $ GITHUB_TOKEN=fixture-token ./issues owner/repo --api HTTPS://API.GITHUB.COM:443 --pages 0
  0 open in owner/repo, 0 pages
  $ ./issues -h > short-help
  $ cmp help short-help
  $ linea build "$LINEA_ROOT/examples/wait_for_service.lin" -o wait_for_service
  $ ./wait_for_service --help > help
  $ grep -q 'SECONDS' help
  $ ./wait_for_service 5432 1 extra > out 2> err
  [64]
  $ test ! -s out && grep -q 'unexpected argument' err
  $ ./wait_for_service 5432 18446744074 > out 2> err
  [64]
  $ test ! -s out && grep -q 'representable duration' err
  $ ./wait_for_service 5432 invalid > out 2> err
  [64]
  $ test ! -s out && grep -q 'invalid value' err
  $ ./wait_for_service 5432 "$(printf '\377')" > out 2> err
  [64]
  $ test ! -s out && grep -q 'argument 2 is not valid UTF-8' err

The server examples admit precisely one port argument before they open a
listener or prepare a database. Invalid bytes and excess arguments are
refused; the ordinary settings example retains its argument-free sample.

  $ for name in hello_http word_count_server welcome_back guest-book; do
  >     source="$LINEA_ROOT/examples/$name.lin"; test "$name" != guest-book || source="$LINEA_ROOT/examples/guest-book"
  >     linea build "$source" -o server || exit 1
  >     ./server --help > help || exit 1
  >     grep -q '<port>' help || exit 1
  >     status=0; timeout 5 ./server > out 2> err || status=$?
  >     test "$status" = 64 && test ! -s out && grep -q 'missing required argument' err || exit 1
  >     status=0; timeout 5 ./server 0 extra > out 2> err || status=$?
  >     test "$status" = 64 && test ! -s out && grep -q 'unexpected argument' err || exit 1
  >     status=0; timeout 5 ./server 65536 > out 2> err || status=$?
  >     test "$status" = 64 && test ! -s out && grep -q 'invalid value' err || exit 1
  >     status=0; timeout 5 ./server "$(printf '\377')" > out 2> err || status=$?
  >     test "$status" = 64 && test ! -s out && grep -q 'argument 1 is not valid UTF-8' err || exit 1
  >     : > server.log; GUEST_BOOK_DATABASE=arity.db ./server 0 > server.log 2>&1 & server=$!
  >     for i in $(seq 2400); do grep -q listening server.log && break; kill -0 "$server" 2>/dev/null || break; sleep 0.05; done
  >     status=0; grep -q listening server.log || status=1
  >     if test "$status" = 0 && test "$name" != guest-book; then
  >         port=$(sed -n 's/^listening on http:\/\/127\.0\.0\.1:\([0-9][0-9]*\)$/\1/p' server.log | head -n 1)
  >         if test -z "$port"; then status=1; else
  >             duplicate=0; timeout 15 ./server "$port" > duplicate.out 2> duplicate.err || duplicate=$?
  >             test "$duplicate" = 1 && test ! -s duplicate.out && test -s duplicate.err && ! grep -q '^error: ' duplicate.err || status=1
  >         fi
  >     fi
  >     kill -TERM "$server" 2>/dev/null || true; wait "$server" || status=1
  >     test "$status" = 0 || { cat server.log; exit 1; }
  > done
  $ linea build "$LINEA_ROOT/examples/server_settings.lin" -o settings
  $ ./settings
  listening on 127.0.0.1:8080 with 4 workers
  $ ./settings --help > help
  $ grep -q 'settings_file' help
  $ ./settings missing.settings extra > out 2> err
  [2]
  $ test ! -s out && grep -q 'unexpected argument' err
