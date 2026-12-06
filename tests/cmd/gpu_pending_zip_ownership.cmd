A dependent zip keeps the right arena observed through a later type-changing map.
Waiting leaves the completed tensor tied to its left allocation domain.

  $ source="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_pending_zip.lin"
  $ linea check "$source"
  $ awk '/let complete = converted.wait/ { print "    &right_arena.reset().unwrap()"; print; next } /&right_arena.reset/ { next } { print }' "$source" > live.lin
  $ if linea check live.lin > live.err 2>&1; then exit 1; fi
  $ grep -q 'error\[O-Borrow\]' live.err
  $ grep -q 'right_arena.reset' live.err
  $ test "$(grep -c '^error\[' live.err)" = 1
