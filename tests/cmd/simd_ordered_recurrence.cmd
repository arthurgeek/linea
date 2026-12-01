A loop whose next result consumes the preceding iteration's stored value
preserves its scalar order. Overlapping accesses whose direction does not
prove a recurrence still need a vector plan or a diagnostic.

  $ linea run -O0 "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_recurrence.lin"
  $ linea run -O3 "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_recurrence.lin"
  $ linea dump-mlir --function=decay "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_recurrence.lin" > recurrence.mlir
  $ ! grep -E 'vector<|loop_annotation.*vectorize' recurrence.mlir
  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/forward_overlap.lin" > forward.mlir 2> forward.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' forward.stderr
  $ sed -e 's/let previous =/let _previous =/' -e 's/= previous \* 0\.5/= 0.5/' "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/ordered_recurrence.lin" > unused.lin
  $ linea dump-mlir unused.lin > unused.mlir 2> unused.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' unused.stderr

A read used only by a checked operation cannot witness a stored recurrence.

  $ linea dump-mlir "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/effect_only_recurrence.lin" > effect.mlir 2> effect.stderr; test "$?" -eq 1
  $ grep -q 'T-SimdExecution' effect.stderr
  $ grep -q 'access storage independently' effect.stderr
