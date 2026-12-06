An admitted scalar loop can use native arithmetic with a guarded replay.
The entry runs both the speculative body and the exact fallback.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay.lin" -o replay
  $ for image in replay.gpu-*.guarded.spv; do spirv-dis "$image" || exit; done > guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_replayed_kernel ' guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_replay_f32_mul ' guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_guarded_f32_mul ' guarded.dis

Both unary and uniform maps use guarded replay for eligible scalar loops.
The tree reduction keeps its ordinary strict binary callback.

  $ for entry in linea_map linea_uniform linea_zip; do awk -v entry="$entry" '$1 == "%" entry && $3 == "OpFunction" { body = 1 } body && /OpFunctionCall .* %linea_replayed_kernel / { found = 1 } /OpFunctionEnd/ { body = 0 } END { exit !found }' guarded.dis || exit; done
  $ awk '$1 == "%linea_reduce" && $3 == "OpFunction" { body = 1; found = 1 } body && /OpFunctionCall .* %linea_replayed_kernel / { replay = 1 } /OpFunctionEnd/ { body = 0 } END { exit !found || replay }' guarded.dis

A device supporting strict explicit FMA can run the same guarded kernel with
each written arithmetic operation still rounded separately.

  $ for image in replay.gpu-*.guarded-fma.spv; do spirv-dis "$image" || exit; done > guarded-fma.dis
  $ grep -q 'OpExecutionModeId .* FPFastMathDefault ' guarded-fma.dis
  $ grep -q 'OpFmaKHR ' guarded-fma.dis
  $ grep -q 'OpFunctionCall .* %linea_replayed_kernel ' guarded-fma.dis
  $ grep -q 'OpFunctionCall .* %linea_guarded_f32_mul ' guarded-fma.dis
  $ if grep -Eq 'NoContraction|SignedZeroInfNanPreserve' guarded-fma.dis; then exit 1; fi
  $ for image in replay.gpu-*.preserve-fma.spv; do spirv-dis "$image" || exit; done > preserve-fma.dis
  $ grep -q 'OpExecutionMode .* DenormPreserve 32' preserve-fma.dis
  $ grep -q 'OpFmaKHR ' preserve-fma.dis

Ordinary device functions retain Float32 parameters, results and locals in
native images. The compatibility entry and the software arithmetic still
exchange the unchanged raw storage bits.

  $ grep -Eq '%linea_replay_dev[0-9]+ = OpFunction %float ' guarded-fma.dis
  $ grep -Eq 'OpFunctionParameter %float' guarded-fma.dis
  $ grep -Eq 'OpTypeArray %float ' guarded-fma.dis
  $ grep -q '%linea_replayed_kernel = OpFunction %uint ' guarded-fma.dis

Private aggregate buffers also retain their Float32 element type in native
images. The wide aggregate fixture moves NaNs and subnormals through calls.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_values.lin" -o arrays
  $ for image in arrays.gpu-*.guarded.spv; do spirv-dis "$image"; done > arrays.dis
  $ grep -Eq 'OpTypeArray %float %uint_17' arrays.dis

A constant power-of-two multiplier checks only the other operand against a
threshold for that scale. Both replay and exact fallback retain that proof.

  $ grep -Eq 'OpFunctionCall .* %linea_replay_f32_mul_scale ' guarded.dis
  $ grep -Eq 'OpFunctionCall .* %linea_f32_mul_scale ' guarded.dis

The speculative and individually guarded helpers carry Float32 between source
arithmetic operations. Their exact software fallback still takes raw words.

  $ grep -Eq '%linea_replay_f32_mul = OpFunction %float ' guarded-fma.dis
  $ grep -Eq '%linea_guarded_f32_mul = OpFunction %float ' guarded-fma.dis
  $ grep -Eq '%linea_replay_f32_mul_scale = OpFunction %float ' guarded-fma.dis
  $ grep -Eq '%linea_soft_f32_mul = OpFunction %uint ' guarded-fma.dis

Guard results accumulate in an invocation-local integer failure mask. The
shader tests that mask at loop headers and before publishing the result.

  $ grep -Eq '%linea_replay_failures = OpVariable %_ptr_Private_uint Private' guarded-fma.dis
  $ awk '/^%linea_replay_f32_mul = OpFunction / { body = 1 } body && /OpBitwiseOr %uint/ { sticky = 1 } /OpFunctionEnd/ { body = 0 } END { exit !sticky }' guarded-fma.dis
  $ awk '/^%linea_replay_can_continue = OpFunction / { body = 1 } body && /OpIEqual %bool/ { checked = 1 } /OpFunctionEnd/ { body = 0 } END { exit !checked }' guarded-fma.dis
