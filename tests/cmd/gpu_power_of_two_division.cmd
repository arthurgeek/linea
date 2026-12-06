A normal power-of-two divisor with a normal exact reciprocal can use
strict native multiplication. General division retains its exact helper.
Both images normalize significands with an integer bit scan.

  $ for function in half grow; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function="$function" "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_power_of_two_division.lin" > "$function.dis" || exit
  >   grep -q 'OpFunctionCall .* %linea_f32_mul_scale' "$function.dis" || exit
  >   if grep -q 'OpFunctionCall .* %linea_f32_div ' "$function.dis"; then exit 1; fi
  > done
  $ linea dump-mlir --target=gpu --stage=image --function=third "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_power_of_two_division.lin" > general.dis
  $ grep -q 'OpFunctionCall .* %linea_f32_div ' general.dis
  $ grep -q 'OpExtInst .* FindUMsb ' general.dis
  $ grep -q 'OpExtInst .* FindUMsb ' half.dis
