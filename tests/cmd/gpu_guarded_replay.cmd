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

Ordinary device functions retain Float32 parameters, results and locals in
native images. The compatibility entry and the software arithmetic still
exchange the unchanged raw storage bits.

  $ grep -Eq '%linea_replay_dev[0-9]+ = OpFunction %float ' guarded-fma.dis
  $ grep -Eq 'OpFunctionParameter %float' guarded-fma.dis
  $ grep -Eq 'OpTypeArray %float ' guarded-fma.dis
  $ grep -q '%linea_replayed_kernel = OpFunction %uint ' guarded-fma.dis

Private aggregate buffers also retain their Float32 element type in native
images. The wide aggregate fixture moves NaNs and subnormals through calls.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_values.lin" -o arrays
  $ for image in arrays.gpu-*.guarded.spv; do spirv-dis "$image"; done > arrays.dis
  $ grep -Eq 'OpTypeArray %float %uint_17' arrays.dis
