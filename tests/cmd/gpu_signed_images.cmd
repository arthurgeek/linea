Int32 tensors preserve the complete signed representation. Checked operations
need proofs for all independently possible operands, including signed division
and remainder where the minimum value and minus one would fail.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_signed.lin"
  $ linea dump-mlir --target=gpu --stage=image --function=bounded "$fixture" > signed.dis
  $ grep -q 'OpSDiv' signed.dis
  $ grep -q 'OpIMul' signed.dis
  $ grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' signed.dis
  $ if grep -Eq 'OpCapability Int64|OpSRem|OpSMod|SAbs' signed.dis; then exit 1; fi
  $ linea dump-mlir --target=gpu --stage=image --function=compare_and_add "$fixture" > compare.dis
  $ grep -q 'OpSLessThan' compare.dis
  $ linea dump-mlir --target=gpu --stage=image --function=narrow "$fixture" > narrow.dis
  $ grep -q 'OpUMod' narrow.dis
  $ for body in mixed extreme_divisor; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body.dis" || exit
  >   grep -q 'OpSDiv' "$body.dis" || exit
  >   grep -q 'OpIMul' "$body.dis" || exit
  >   grep -q 'OpISub' "$body.dis" || exit
  >   if grep -Eq 'OpSRem|OpSMod|SAbs' "$body.dis"; then exit 1; fi
  > done

Explicit integer conversions can narrow literal values of either sign. The
result and every following operation still require the same exact proof.

  $ for body in explicit_signed explicit_unsigned; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body.dis" || exit
  >   grep -q 'OpIAdd' "$body.dis" || exit
  >   if grep -q 'OpCapability Int64' "$body.dis"; then exit 1; fi
  > done

Int32 converts to Float32 with nearest-even rounding and to Float64 exactly.
The portable Float32 path converts the unsigned magnitude and restores the sign.

  $ linea dump-mlir --target=gpu --stage=image --function=signed_float "$fixture" > signed-float.dis
  $ grep -q 'OpFunctionCall .*%linea_u32_to_f32' signed-float.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded --function=signed_float "$fixture" > signed-native.dis
  $ grep -q 'OpConvertSToF %float' signed-native.dis
  $ linea dump-mlir --target=gpu --stage=image --function=signed_double "$fixture" > signed-double.dis
  $ grep -q 'OpConvertSToF %double' signed-double.dis
  $ if grep -q 'OpCapability Int64' signed-double.dis; then exit 1; fi

Failed floating-point replay must still hand checked signed arithmetic a
converted value inside its proof, before the table is indexed.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=replay_lookup "$fixture" > replay.dis
  $ awk '
  >   /^ *%linea_replay_dev[^ ]* = OpFunction / { body = 1 }
  >   /OpFunctionEnd/ { body = 0 }
  >   body && /OpFunctionCall .*%linea_replay_can_continue/ { mask = $1 }
  >   body && /OpSelect %float / && $5 == mask && $NF == "%float_3" { safe = $1 }
  >   body && /OpConvertFToU/ && safe != "" && $NF == safe { found = 1 }
  >   END { exit !found }
  > ' replay.dis

An unsafe checked operation refuses the complete callable even if its inputs
for one invocation would happen to satisfy the check.

  $ for body in may_overflow may_overflow_wide may_underflow may_overflow_product may_divide_by_zero may_overflow_division may_overflow_remainder may_overflow_negation may_overflow_conversion may_overflow_signed_conversion may_overflow_reassigned; do
  >   if linea dump-mlir --target=gpu --stage=lowered --function="$body" "$fixture" > refused 2>&1; then exit 1; else test "$?" -eq 64 || exit 1; fi
  >   grep -q 'no admitted GPU implementation matches the selected source functions' refused || exit 1
  >   if grep -q 'gpu.module' refused; then exit 1; fi
  > done
