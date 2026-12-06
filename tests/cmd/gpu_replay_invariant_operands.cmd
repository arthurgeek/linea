Guarded GPU replay can qualify two loop-invariant additive operands once
and use native operations on that path while retaining the generic fallback.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=invariant "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_invariant_operands.lin" > invariant.dis
  $ grep -q 'OpFunctionCall.*%linea_replay_qualified' invariant.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_f32_(add|sub)/ { exit 1 }' invariant.dis
  $ grep -q 'OpFunctionCall.*%linea_replay_f32_add' invariant.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=varying "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_invariant_operands.lin" > varying.dis
  $ if grep -q 'linea_replay_qualified' varying.dis; then exit 1; fi
