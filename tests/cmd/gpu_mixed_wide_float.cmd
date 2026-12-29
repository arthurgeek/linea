Native Int64 storage does not require software Float32 arithmetic.
Every profile retains the checked integer representation and strict Float32
result semantics.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_mixed_wide_float.lin"
  $ for body in encode decode combine; do
  >   for profile in software guarded-fma preserve-fma; do
  >     linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function="$body" "$fixture" > "$body-$profile.dis" || exit
  >     grep -q 'OpCapability Int64' "$body-$profile.dis" || exit
  >     if grep -q 'OpCapability Float64' "$body-$profile.dis"; then exit 1; fi
  >   done
  >   grep -q 'OpFmaKHR' "$body-guarded-fma.dis" || exit
  >   grep -q 'OpExecutionMode .* RoundingModeRTE 32' "$body-guarded-fma.dis" || exit
  >   grep -q 'OpExecutionMode .* DenormPreserve 32' "$body-preserve-fma.dis" || exit
  > done

The mapped reduction keeps the wide accumulator and uses the same qualified
Float32 mapper.

  $ grep -q 'OpEntryPoint GLCompute .* "linea_reduce"' encode-guarded-fma.dis
  $ grep -q 'OpDecorate %_runtimearr_ulong ArrayStride 8' encode-guarded-fma.dis
