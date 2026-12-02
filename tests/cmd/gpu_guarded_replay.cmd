An admitted scalar loop can use native arithmetic with a guarded replay.
The entry runs both the speculative body and the exact fallback.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_replay.lin" -o replay
  $ set -- replay.gpu-*.guarded.spv
  $ test "$#" -eq 1 && test -f "$1"
  $ spirv-dis "$1" -o guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_replayed_kernel ' guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_replay_f32_mul ' guarded.dis
  $ grep -q 'OpFunctionCall .* %linea_f32_mul ' guarded.dis

A device supporting strict explicit FMA can run the same guarded kernel with
each written arithmetic operation still rounded separately.

  $ set -- replay.gpu-*.guarded-fma.spv
  $ test "$#" -eq 1 && test -f "$1"
  $ spirv-dis "$1" -o guarded-fma.dis
  $ grep -q 'OpExecutionModeId .* FPFastMathDefault ' guarded-fma.dis
  $ grep -q 'OpFmaKHR ' guarded-fma.dis
  $ grep -q 'OpFunctionCall .* %linea_replayed_kernel ' guarded-fma.dis
  $ grep -q 'OpFunctionCall .* %linea_f32_mul ' guarded-fma.dis
  $ if grep -Eq 'NoContraction|SignedZeroInfNanPreserve' guarded-fma.dis; then exit 1; fi
  $ set -- replay.gpu-*.preserve-fma.spv
  $ test "$#" -eq 1 && test -f "$1"
  $ spirv-dis "$1" -o preserve-fma.dis
  $ grep -q 'OpExecutionMode .* DenormPreserve 32' preserve-fma.dis
  $ grep -q 'OpFmaKHR ' preserve-fma.dis
