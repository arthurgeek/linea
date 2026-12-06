Native Float32 multiplication can repair a proven sign, including zero,
with a positive-zero FMA addend or a fixed sign bit. Products of unknown
sign still compute the sign from their operands.

  $ for profile in guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=scaled_square "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > signed.dis || exit
  >   grep -q 'OpFunctionCall .* %linea_.*f32_mul.*_positive' signed.dis || exit
  >   grep -q 'OpFunctionCall .* %linea_.*f32_mul.*_negative' signed.dis || exit
  >   awk '/^ *%linea_native_f32_mul[^ ]*_(positive|negative) = OpFunction / { body = 1; found++ } /OpFunctionEnd/ { body = 0 } body && /OpBitwiseXor/ { bad = 1 } END { exit (bad || found < 2) }' signed.dis || exit
  >   awk '/OpConstant %float 0$/ { zero[$1] = 1 } /^ *%linea_native_f32_mul[^ ]*_positive = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFmaKHR/ && zero[$NF] { found = 1 } END { exit !found }' signed.dis || exit
  > done
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=unknown_product "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > unknown.dis
  $ awk '/^ *%linea_native_f32_mul = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpBitwiseXor/ { found = 1 } END { exit !found }' unknown.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded --function=scaled_square "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > legacy.dis
  $ grep -q 'OpFunctionCall .* %linea_f32_positive_product ' legacy.dis
  $ awk '/^ *%linea_f32_positive_product = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpBitwiseAnd/ { found = 1 } END { exit !found }' legacy.dis
