A speculative multiply may use earlier operand checks on the same path. A
branch merge still guards operands whose proof may be missing.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_guards.lin" -o guards
  $ for image in guards.gpu-*.guarded-fma.spv; do spirv-dis "$image"; done > guards.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' guards.dis > replay.dis
  $ test "$(grep -c 'OpFunctionCall .* %linea_native_f32_mul' replay.dis)" -eq 2
  $ test "$(grep -c 'OpFunctionCall .* %linea_replay_f32_mul' replay.dis)" -eq 6
  $ grep -Eq 'OpFunctionCall .* %linea_replay_f32_mul_scale.* %uint_536870912$' replay.dis
