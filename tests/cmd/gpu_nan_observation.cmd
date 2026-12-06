Native device arithmetic keeps canonical NaNs for observed raw bits. Arithmetic
used only for numerical comparisons can omit that normalization and zero
sign repair. Division still observes a product's zero sign, even through a
local slot and a subtraction.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_nan_observation.lin" -o observe
  $ for image in observe.gpu-*.guarded-fma.spv; do spirv-dis "$image" -o "$image.dis" || exit; done
  $ set -- $(grep -l '"linea_native_f32_mul_unobserved"$' observe.gpu-*.guarded-fma.spv.dis)
  $ test "$#" -eq 1
  $ if grep -q OpIsNan "$1"; then exit 1; fi
  $ grep -q 'OpIsNan ' observe.gpu-*.guarded-fma.spv.dis
  $ sed -n '/^%linea_native_f32_mul_unobserved = OpFunction/,/OpFunctionEnd/p' "$1" > classification.dis
  $ grep -q 'OpFmaKHR ' classification.dis
  $ if grep -q 'OpBitwiseXor ' classification.dis; then exit 1; fi
  $ set -- $(grep -l '"linea_native_f32_mul_unobserved_nan"$' observe.gpu-*.guarded-fma.spv.dis)
  $ test "$#" -eq 1
  $ sed -n '/^%linea_native_f32_mul_unobserved_nan = OpFunction/,/OpFunctionEnd/p' "$1" > reciprocal.dis
  $ grep -q 'OpBitwiseXor ' reciprocal.dis
  $ if grep -q 'OpIsNan ' reciprocal.dis; then exit 1; fi
