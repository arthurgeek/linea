Exact GELU and its slope retain native guarded Float32 arithmetic when
their local unsigned operands have proved ranges. The guarded profile still
contains the portable arithmetic fallback for exceptional values.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_map.lin"
  $ for function in gelu gelu_slope; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function="$function" "$fixture" > "$function.dis" || exit
  >   grep -q 'OpFunctionCall .*%linea_guarded_f32_mul' "$function.dis" || exit
  >   if grep -q 'OpCapability Int64' "$function.dis"; then exit 1; fi
  > done
