A real bound-method call carries its accepted trait-argument requests into
both implementing and provided bodies. Inherited Self is read in its original
trait scope. The unchanged array library and all four call-chain stages keep
plain/requested/plain targets and the ordinary array ABI; every result lane is
checked independently by bits with runtime input, NaN, signed zero and subnormal.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_inherited_self > implementing.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_type_arguments.awk implementing.mlir
  bound method and inherited Self retain plain/requested/plain source call chains
  ordinary array ABI, result connections and strict requested Float32 addition retained
  $ mlir-opt implementing.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_inherited_self
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_inherited_self
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_provided_self > provided.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_type_arguments.awk provided.mlir
  bound method and inherited Self retain plain/requested/plain source call chains
  ordinary array ABI, result connections and strict requested Float32 addition retained
  $ mlir-opt provided.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_provided_self
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_provided_self
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=operation -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_type_arguments_mutate.awk implementing.mlir implementing.mlir > wrong-operation.mlir
  $ mlir-opt wrong-operation.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_type_arguments.awk wrong-operation.mlir > wrong-operation.log 2>&1; then exit 1; fi
  $ awk '/requested leaf lost strict requested addition/ { found = 1 } END { exit !found }' wrong-operation.log
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v mode=target -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_type_arguments_mutate.awk implementing.mlir implementing.mlir > wrong-target.mlir
  $ mlir-opt wrong-target.mlir -o /dev/null
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_method_type_arguments.awk wrong-target.mlir > wrong-target.log 2>&1; then exit 1; fi
  $ awk '/plain\/requested\/plain selected chain collapsed/ { found = 1 } END { exit !found }' wrong-target.log
