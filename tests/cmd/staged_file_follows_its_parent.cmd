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
