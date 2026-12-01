A nested generic call identifies the declaration whose length is missing and
explains how to supply it. Both suggested ways of supplying context run.

  $ linea check "$LINEA_ROOT/tests/cmd/fixtures/infer_length/main.lin" > out 2> diagnostic; status=$?; test "$status" = 1
  $ grep -q 'cannot infer length parameter `n` of `filled`' diagnostic
  $ grep -q 'length parameter declared here' diagnostic
  $ grep -q 'square-bracket arguments' diagnostic
  $ grep -q 'own typed binding' diagnostic
  $ linea run "$LINEA_ROOT/tests/cmd/fixtures/infer_length/explicit.lin"
  $ linea run "$LINEA_ROOT/tests/cmd/fixtures/infer_length/binding.lin"

A result annotation cannot settle a length absent from the result type, so
that call receives only the explicit-arguments suggestion.

  $ linea check "$LINEA_ROOT/tests/cmd/fixtures/infer_length/no_result_context.lin" > out 2> diagnostic; status=$?; test "$status" = 1
  $ grep -q 'cannot infer length parameter `n` of `marker`' diagnostic
  $ ! grep -q 'own typed binding' diagnostic
