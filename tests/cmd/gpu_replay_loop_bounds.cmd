An entry bound on unchanged inputs proves the magnitude of each value
stored to some loop-carried slots. A qualified body without mask writes
checks replay on entry. An unproved seed or checked call keeps polling.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=bounded "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > bounded.dis
  $ grep -q 'OpFunctionCall.*%linea_replay_qualified' bounded.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_f32_(mul|sub)/ { exit 1 }' bounded.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_can_continue/ { exit 1 }' bounded.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { entry = 1; polled = 0 } /OpFunctionEnd/ { entry = 0 } entry && /OpFunctionCall.*%linea_replay_can_continue/ { polled = 1 } entry && polled && /OpFunctionCall.*%linea_replay_qualified/ { found = 1 } END { exit !found }' bounded.dis
  $ grep -q 'OpFunctionCall.*%linea_replay_f32_mul' bounded.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=tiny_seed "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > tiny.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_f32_mul/ { found = 1 } END { exit !found }' tiny.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=calling_guard "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > call.dis
  $ awk '/^%linea_replay_qualified[0-9]+ = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall.*%linea_replay_can_continue/ { found = 1 } END { exit !found }' call.dis

A caller can fail a guard before calling an otherwise-qualified loop.
Its callee must test that pending replay before selecting the fast entry.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=failed_before_entry "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_loop_bounds.lin" > failed-entry.dis
  $ awk '/^ *%linea_replay_dev[^ ]* = OpFunction / { body = 1; failed = 0 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_replay_f32_mul/ { failed = 1 } body && failed && /OpFunctionCall .*%linea_replay_dev[0-9]+ / { called = 1 } END { exit !called }' failed-entry.dis
  $ awk '/^ *%linea_replay_dev[^ ]* = OpFunction / { body = 1; mask = ""; guard = "" } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_replay_can_continue/ { mask = $1 } body && /OpLogicalAnd/ && mask != "" && ($5 == mask || $6 == mask) { guard = $1 } body && /OpBranchConditional/ && guard != "" && $2 == guard { guarded = 1 } END { exit !guarded }' failed-entry.dis
