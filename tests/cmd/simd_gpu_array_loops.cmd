An ordinary wide-array function is a valid device helper for both ordinary
and SIMD-qualified callers. The emitted device functions keep seventeen-word
storage and lower strict sign changes through the ordinary counted loop.

  $ source="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_values.lin"
  $ for caller in ordinary_wide requested_wide; do
  >     linea dump-mlir --target=gpu --stage=spirv "--function=$caller" "$source" > caller.mlir || exit 1
  >     mlir-opt caller.mlir -o /dev/null || exit 1
  >     grep -Eq "spirv.func @source[.]$caller[(].*[{]$" caller.mlir || exit 1
  >     grep -Eq 'spirv.FunctionCall @source[.]negate_wide.*17 x i32' caller.mlir || exit 1
  > done
  $ linea dump-mlir --target=gpu --stage=spirv --function=negate_wide "$source" > helper.mlir
  $ mlir-opt helper.mlir -o /dev/null
  $ grep -Eq 'spirv.func @source[.]negate_wide.*17 x i32.*[{]$' helper.mlir
  $ grep -Fq 'spirv.mlir.loop {' helper.mlir
  $ grep -Eq 'spirv.BitwiseXor .*2147483648' helper.mlir
