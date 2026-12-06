Exact Float32 loop counters use integer state in the guarded image. A
negative-zero initializer still uses floating-point state. A loop whose
continue can bypass the increment retains the replay check at its header.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_counted.lin" -o counted
  $ for image in counted.gpu-*.guarded-fma.spv; do spirv-dis "$image" || exit; done > all.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' all.dis > replay.dis
  $ grep -q 'OpULessThan .* %uint_64$' replay.dis
  $ grep -q 'OpULessThan .* %uint_16777216$' replay.dis
  $ if grep -q 'OpULessThan .* %uint_2$' replay.dis; then exit 1; fi
  $ awk '/^%linea_replayed_kernel = OpFunction / { wrapper = 1 } /OpFunctionEnd/ { wrapper = 0 } wrapper && /OpFunctionCall %bool %linea_replay_can_continue/ { found = 1 } END { exit !found }' all.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { limit = guard = 0 } /OpULessThan .* %uint_11$/ { limit = 1 } /OpFunctionCall %bool %linea_replay_can_continue/ { guard = 1 } /OpFunctionEnd/ && limit && guard { found = 1 } END { exit !found }' replay.dis
