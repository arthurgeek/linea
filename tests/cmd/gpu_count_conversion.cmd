A proved Float32 counter can index a constant device table after an ordinary call.
The portable and native profiles keep the checked conversion's exact result.
The replay profile retains the numerical loop and reads the table safely.

  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=weighted_count "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_count_conversion.lin" > "$profile.dis" || exit
  >   grep -q 'OpConvertFToU' "$profile.dis" || exit
  >   grep -q 'OpVariable .* Private %' "$profile.dis" || exit
  > done
  $ grep -q 'OpName .* "linea_replayed_kernel"' guarded-fma.dis

A failed replay uses an exact value inside the proved interval before converting
or addressing the table. Here the lower bound is three, and zero would
underflow the following subtraction.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=indexed_after_failure "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_count_conversion.lin" > failed.dis
  $ awk '/^ *%linea_replay_dev[^ ]* = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_replay_can_continue/ { mask = $1 } body && /OpSelect %float / && $5 == mask && $NF == "%float_3" { safe = $1 } body && /OpConvertFToU/ && safe != "" && $NF == safe { output = 1 } END { exit !output }' failed.dis
