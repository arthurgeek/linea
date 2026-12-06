Float32 observation crosses direct calls inside a whole device image.
An observed return used at any call site retains its raw representation.
A reciprocal observes the sign of zero, while an ordered comparison does not.

  $ for function in classify join_calls inverse separate; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function="$function" "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_composition.lin" > "$function.dis" || exit
  > done
  $ grep -q '"linea_native_f32_mul_unobserved"$' classify.dis
  $ if grep -q OpIsNan classify.dis; then exit 1; fi
  $ grep -q 'OpIsNan ' join_calls.dis
  $ if grep -q 'linea_native_f32_mul_unobserved' join_calls.dis; then exit 1; fi
  $ grep -q '"linea_native_f32_mul_unobserved_nan"$' inverse.dis
  $ grep -q '"linea_native_f32_mul_unobserved_nan"$' separate.dis
