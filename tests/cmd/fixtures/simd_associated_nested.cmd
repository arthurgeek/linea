Nested inherited and selected-implementation associated types normalize in
their logical lexical scopes. Aliases retain their own accepted arguments,
including array arguments whose result type does not reveal those arguments.
Each unchanged ordinary library body receives plain/requested/plain results.
Every runtime lane is checked by raw bits, including NaN, signed zero and a
subnormal; the structural oracle checks the actual result-to-consumer edges.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_inherited > inherited.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested.awk inherited.mlir
  associated and Self result provenance selects plain/requested/plain unchanged consumers
  ordinary ABI, requested Float32 addition and canonical per-lane NaNs retained
  $ mlir-opt inherited.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_inherited
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_inherited
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_impl > implementation.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested.awk implementation.mlir
  associated and Self result provenance selects plain/requested/plain unchanged consumers
  ordinary ABI, requested Float32 addition and canonical per-lane NaNs retained
  $ mlir-opt implementation.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_impl
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_impl
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_alias > alias.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested.awk alias.mlir
  associated and Self result provenance selects plain/requested/plain unchanged consumers
  ordinary ABI, requested Float32 addition and canonical per-lane NaNs retained
  $ mlir-opt alias.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_alias
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_alias
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_array_alias > array-alias.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested.awk array-alias.mlir
  associated and Self result provenance selects plain/requested/plain unchanged consumers
  ordinary ABI, requested Float32 addition and canonical per-lane NaNs retained
  $ mlir-opt array-alias.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_array_alias
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_array_alias
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=operation -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_mutate.awk inherited.mlir > wrong-operation.mlir
  $ mlir-opt wrong-operation.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested.awk wrong-operation.mlir > wrong-operation.log 2>&1; then exit 1; fi
  $ awk '/selected associated consumer lacks strict packed addition/ { found = 1 } END { exit !found }' wrong-operation.log
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=target -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested_mutate.awk inherited.mlir > wrong-target.mlir
  $ mlir-opt wrong-target.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_associated_nested.awk wrong-target.mlir > wrong-target.log 2>&1; then exit 1; fi
  $ awk '/associated request did not preserve plain\/requested\/plain selection/ { found = 1 } END { exit !found }' wrong-target.log
