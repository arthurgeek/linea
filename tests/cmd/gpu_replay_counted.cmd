Exact Float32 loop counters use integer state in the guarded image. A
negative-zero initializer still uses floating-point state.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay_counted.lin" -o counted
  $ for image in counted.gpu-*.guarded-fma.spv; do spirv-dis "$image" || exit; done > all.dis
  $ awk '/^%linea_replay_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' all.dis > replay.dis
  $ grep -q 'OpULessThan .* %uint_64$' replay.dis
  $ grep -q 'OpULessThan .* %uint_16777216$' replay.dis
  $ if grep -q 'OpULessThan .* %uint_2$' replay.dis; then exit 1; fi
