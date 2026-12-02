Native device arithmetic keeps canonical NaNs for observed raw bits. Arithmetic
used only for numerical comparisons can omit that normalization.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_nan_observation.lin" -o observe
  $ for image in observe.gpu-*.guarded-fma.spv; do spirv-dis "$image" -o "$image.dis" || exit; done
  $ set -- $(grep -l 'linea_native_f32_mul_unobserved' observe.gpu-*.guarded-fma.spv.dis)
  $ test "$#" -eq 1
  $ if grep -q OpIsNan "$1"; then exit 1; fi
  $ grep -q 'OpIsNan ' observe.gpu-*.guarded-fma.spv.dis
