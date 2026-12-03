An entry bound on unchanged inputs proves the magnitude of each value
stored to some loop-carried slots. An unproved seed keeps its checks.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=bounded "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > bounded.dis
  $ grep -q 'OpFunctionCall.*%linea_replay_qualified' bounded.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_f32_(mul|sub)/ { exit 1 }' bounded.dis
  $ grep -q 'OpFunctionCall.*%linea_replay_f32_mul' bounded.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=tiny_seed "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > tiny.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_f32_mul/ { found = 1 } END { exit !found }' tiny.dis
