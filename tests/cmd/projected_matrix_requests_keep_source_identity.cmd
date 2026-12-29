An ordinary Matrix projection can run in a routine with a separate qualified
array computation. Only that computation has an execution request.

  $ linea dump-mir "$LINEA_ROOT/tests/simd/projected_matrix_access_with_unrelated_simd.lin" > ordinary.mir
  $ grep -c '^@simd loop ' ordinary.mir
  1

The source projection's explicit SIMD request remains visible when its
implementation's synthetic path is lowered. Its unknown matrix access is
refused by the vector planner rather than panicking or silently executing a
scalar loop.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/projected_matrix_mixed_qualified_loop.lin"
  $ linea dump-mir "$source" > mixed.mir
  $ grep -q '^@simd loop ' mixed.mir
  $ linea emit-mlir "$source" > mixed.mlir 2> mixed.err; test "$?" = 1
  $ grep -Fq 'error[T-SimdExecution]' mixed.err

A qualified index evaluated through a projection slot is a source expression
and retains its own request, too.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/projected_matrix_qualified_index_operand.lin"
  $ linea dump-mir "$source" > index.mir
  $ grep -q '^@simd loop ' index.mir
  $ linea emit-mlir "$source" > index.mlir 2> index.err; test "$?" = 1
  $ grep -Fq 'error[T-SimdExecution]' index.err
