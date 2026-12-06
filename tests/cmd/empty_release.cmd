Releasing a vector whose selected element release is empty checks its highest
occupied slot once. The only loop left is the allocation and initialization
loop.

  $ linea build -O3 --keep "$LINEA_ROOT/tests/cmd/fixtures/empty_release" -o release
  $ ./release
  $ opt -S -passes='default<O3>' release.ll -o release-opt.ll
  $ opt -passes='print<loops>' -disable-output release-opt.ll > loops 2>&1
  $ test "$(grep -c '^Loop at depth ' loops)" -eq 1

Copyable elements may still perform effects when explicitly released. The
vector settles every such element in reverse order.

  $ linea run -O3 "$LINEA_ROOT/tests/cmd/fixtures/effectful_release.lin"
  2
  1
  0

A discarded observation still runs any check needed to find its place.

  $ { if linea run -O3 "$LINEA_ROOT/tests/cmd/fixtures/effectful_release.lin" -- check > check.out 2> check.err; then exit 1; fi; } 2> runner.err
  $ grep -q 'index out of bounds' check.err
