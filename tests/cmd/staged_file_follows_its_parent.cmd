Keep the original directory alive across a rename. A different writer at
the old spelling must survive replacement and publication of the staged file.

  $ mkdir original
  $ cp "$LINEA_ROOT/tests/cmd/fixtures/staged_directory.fixture" staged.lin
  $ linea build staged.lin -o staged
  $ : > ready; (for i in $(seq 600); do if test -e gate; then printf x; exit 0; fi; sleep 0.05; done; exit 1) | ./staged > ready & child=$!
  $ for i in $(seq 600); do grep -q '^ready$' ready && break; kill -0 "$child" 2>/dev/null || break; sleep 0.05; done; grep -q '^ready$' ready
  $ mv original moved; mkdir original; printf competing > original/checkpoint; : > gate
  $ wait "$child"
  $ test "$(cat original/checkpoint)" = competing
  $ test "$(cat moved/checkpoint)" = second
  $ test "$(ls -A moved)" = checkpoint

Two writers stage independent versions before either can publish. Exactly
one must install its bytes and the other must retain its own complete file.

  $ rm gate original/checkpoint
  $ for writer in left right; do
  >     (for i in $(seq 600); do if test -e gate; then printf x; exit 0; fi; sleep 0.05; done; exit 1) | ./staged "$writer" > "$writer.ready" &
  >     echo "$!" > "$writer.pid"
  > done
  $ for i in $(seq 600); do grep -q '^ready$' left.ready && grep -q '^ready$' right.ready && break; sleep 0.05; done; grep -q '^ready$' left.ready && grep -q '^ready$' right.ready
  $ : > gate
  $ for writer in left right; do
  >     status=0
  >     wait "$(cat "$writer.pid")" || status=$?
  >     echo "$status" > "$writer.status"
  > done
  $ test "$(sort left.status right.status | tr -d '\n')" = 03
  $ for writer in left right; do
  >     private="original/$(head -1 "$writer.ready")"
  >     if test "$(cat "$writer.status")" = 0; then
  >         test "$(cat original/checkpoint)" = "$writer" && test ! -e "$private" || exit 1
  >     else
  >         test "$(cat "$private")" = "$writer" || exit 1
  >     fi
  > done
