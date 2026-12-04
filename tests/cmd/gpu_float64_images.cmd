Float64 tensors emit a capability-qualified binary64 shader. Division
uses the exact Int64 implementation and multiplication keeps its rounding
boundary. The image also declares the rounding and denormal modes.

  $ linea dump-mlir --target=gpu --stage=image --function=quotient "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_wide.lin" > divide.dis
  $ grep -q 'OpCapability Float64' divide.dis
  $ grep -q 'OpCapability Int64' divide.dis
  $ grep -q 'OpExecutionMode .* RoundingModeRTE 64' divide.dis
  $ grep -q 'OpExecutionMode .* SignedZeroInfNanPreserve 64' divide.dis
  $ grep -q 'OpExecutionMode .* DenormPreserve 64' divide.dis
  $ grep -q 'OpFunctionCall .*%linea_f64_div ' divide.dis
  $ if grep -q 'OpFDiv ' divide.dis; then exit 1; fi
  $ linea dump-mlir --target=gpu --stage=image --function=half "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_wide.lin" > multiply.dis
  $ grep -q 'OpFMul %double' multiply.dis
  $ grep -q 'OpDecorate .* NoContraction' multiply.dis
  $ if grep -q 'OpCapability Int64' multiply.dis; then exit 1; fi

The native profile keeps binary64 comparisons, raw sign negation, and
aggregate storage at double precision. A product followed by subtraction
retains two individually rounded instructions.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_wide.lin"
  $ linea dump-mlir --target=gpu --stage=image --function=comparison_mask "$fixture" > compare.dis
  $ for op in FOrdEqual FUnordNotEqual FOrdLessThan FOrdLessThanEqual FOrdGreaterThan FOrdGreaterThanEqual; do
  >   grep -q "Op$op " compare.dis || exit
  > done
  $ linea dump-mlir --target=gpu --stage=image --function=negation "$fixture" > negate.dis
  $ grep -q 'OpBitwiseXor %ulong .*%ulong_9223372036854775808' negate.dis
  $ linea dump-mlir --target=gpu --stage=image --function=aggregate_arithmetic "$fixture" > aggregates.dis
  $ grep -q 'OpTypeArray %double %uint_2' aggregates.dis
  $ linea dump-mlir --target=gpu --stage=image --function=difference_of_product "$fixture" > separate.dis
  $ grep -q 'OpFMul %double' separate.dis
  $ grep -q 'OpFSub %double' separate.dis
  $ test "$(grep -c 'OpDecorate .* NoContraction' separate.dis)" -eq "$((2 * $(grep -c 'OpCapability Float64' separate.dis)))"

Homogeneous reductions and matrix products use native Float64 storage
when their callable requires no Int64 arithmetic.

  $ linea dump-mlir --target=gpu --stage=image --function=add "$fixture" > reduce.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_reduce"' reduce.dis
  $ grep -q 'OpMemberDecorate .* 2 Offset 8' reduce.dis
  $ if grep -q 'OpCapability Int64' reduce.dis; then exit 1; fi
  $ linea build -O3 --keep "$fixture" -o wide
  $ for image in wide.gpu-*.spv; do
  >   spirv-dis "$image" -o "$image.dis" || exit
  >   if grep -q 'OpEntryPoint GLCompute .* "linea_matmul"' "$image.dis"; then
  >     cp "$image.dis" matrix.dis || exit
  >     break
  >   fi
  > done
  $ grep -q 'OpFMul %double' matrix.dis
  $ grep -q 'OpFAdd %double' matrix.dis
  $ if grep -q 'OpCapability Int64' matrix.dis; then exit 1; fi
