Multiplying by either sign of one uses the exact bits of the operand. This
operation establishes no normal-magnitude fact for later replay guards.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_unit_scales.lin" -o unit-scale
  $ for image in unit-scale.gpu-*.spv; do spirv-dis "$image" || exit; done > all.dis
  $ awk '/^[[:space:]]*%linea_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' all.dis > bodies.dis
  $ grep -q 'OpUGreaterThan .* %uint_2139095040' bodies.dis
  $ grep -q 'OpBitwiseXor .* %uint_2147483648' bodies.dis
  $ set -- unit-scale.gpu-*.guarded-fma.spv; test "$#" -eq 1
  $ for image in unit-scale.gpu-*.guarded-fma.spv; do spirv-dis "$image" || exit; done > guarded.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' guarded.dis > replay.dis
  $ test "$(grep -Ec 'OpFunctionCall .* %linea_replay_f32_mul ' replay.dis)" -eq 1
  $ if grep -Eq 'OpFunctionCall .* %linea_replay_f32_mul_scale' replay.dis; then exit 1; fi
