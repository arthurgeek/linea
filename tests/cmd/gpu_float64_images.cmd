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
  $ test "$(grep -c 'OpDecorate .* NoContraction' separate.dis)" -eq 2
