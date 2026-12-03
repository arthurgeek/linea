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
