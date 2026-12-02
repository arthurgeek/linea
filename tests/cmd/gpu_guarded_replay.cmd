An admitted scalar loop can use native arithmetic with a guarded replay.
The entry runs both the speculative body and the exact fallback.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay.lin" -o replay
  $ set -- replay.gpu-*.guarded.spv
  $ test "$#" -eq 1 && test -f "$1"
  $ spirv-dis "$1" -o guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_replayed_kernel ' guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_replay_f32_mul ' guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_f32_mul ' guarded.dis
