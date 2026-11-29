A fixed-array map calls the same effectful scalar body for ordinary and
SIMD-requested arrays. The opaque C observer records each visit before checked
arithmetic. Neither request permits reordering, duplicating or running a later
callback after the first overflow. No packed-code shape is required here.

  $ source="$LINEA_ROOT/tests/simd/array_map_effect_order"; checker="$LINEA_ROOT/tests/cmd/fixtures/array_map_effect_order_compare.c"
  $ cc -std=c99 -Wall -Wextra -Werror -pedantic "$checker" -o compare-effects
  $ linea build --check-storage -O0 "$source" -o native-O0
  $ ./compare-effects "$PWD/native-O0" "$source/main.lin"
  ordinary/requested map: five ordered visits and complete results; first overflow retains only its three earlier visits
  wrong-order, extra-call and post-failure-visit controls rejected
  $ linea build --check-storage -O3 "$source" -o native-O3
  $ ./compare-effects "$PWD/native-O3" "$source/main.lin"
  ordinary/requested map: five ordered visits and complete results; first overflow retains only its three earlier visits
  wrong-order, extra-call and post-failure-visit controls rejected
