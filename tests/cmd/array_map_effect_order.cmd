An opaque observer inside explicitly requested array computation is refused
with the transitive source path. Removing only the qualifier keeps the ordinary
callback's visit order and first-overflow behavior at both optimisation levels.
The independent C oracle still rejects reordered, extra and post-failure visits.

  $ source="$LINEA_ROOT/tests/simd/array_map_effect_order"; checker="$LINEA_ROOT/tests/cmd/fixtures/array_map_effect_order_compare.c"
  $ for level in 0 3; do if linea build --check-storage -O$level "$source" -o requested > requested.out 2> requested.err; then echo 'opaque SIMD callback was accepted'; exit 1; fi; grep -q 'error\[T-SimdExecution\]' requested.err || exit 1; grep -q 'observe_visit(value)' requested.err || exit 1; grep -q 'input.map(observed)' requested.err || exit 1; done
  $ printf 'opaque requested observer refused at O0/O3 with transitive source provenance\n'
  opaque requested observer refused at O0/O3 with transitive source provenance
  $ mkdir ordinary; cp "$source/linea.json" "$source/observer.c" ordinary/
  $ sed 's/let input: @simd /let input: /' "$source/main.lin" > ordinary/main.lin
  $ cc -std=c99 -Wall -Wextra -Werror -pedantic "$checker" -o compare-effects
  $ linea build --check-storage -O0 ordinary -o native-O0
  $ ./compare-effects "$PWD/native-O0" ordinary/main.lin
  ordinary map source paths: five ordered visits and complete results; first overflow retains only its three earlier visits
  wrong-order, extra-call and post-failure-visit controls rejected
  $ linea build --check-storage -O3 ordinary -o native-O3
  $ ./compare-effects "$PWD/native-O3" ordinary/main.lin
  ordinary map source paths: five ordered visits and complete results; first overflow retains only its three earlier visits
  wrong-order, extra-call and post-failure-visit controls rejected
