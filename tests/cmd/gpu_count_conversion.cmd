A proved Float32 counter can index a constant device table after an ordinary call.
The portable and native profiles keep the checked conversion's exact result.
The replay profile retains the numerical loop and reads the table safely.

  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=weighted_count "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_count_conversion.lin" > "$profile.dis" || exit
  >   grep -q 'OpConvertFToU' "$profile.dis" || exit
  >   grep -q 'OpVariable .* Private %' "$profile.dis" || exit
  > done
  $ grep -q 'OpName .* "linea_replayed_kernel"' guarded-fma.dis
