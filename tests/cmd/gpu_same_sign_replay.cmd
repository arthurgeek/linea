Spectulative arithmetic can reuse normal-or-zero and sign facts. The
subtraction that can cancel still qualifies its result through the guard.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_same_sign_replay.lin" -o same-sign
  $ for image in same-sign.gpu-*.guarded-fma.spv; do spirv-dis "$image" || exit; done > all.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' all.dis > replay.dis
  $ test "$(grep -c 'OpFunctionCall .* %linea_native_f32_add' replay.dis)" -eq 2
  $ test "$(grep -c 'OpFunctionCall .* %linea_native_f32_lt' replay.dis)" -eq 2
  $ grep -q 'OpFunctionCall .* %linea_native_f32_sub' replay.dis
  $ grep -q 'OpFunctionCall .* %linea_replay_f32_sub' replay.dis
