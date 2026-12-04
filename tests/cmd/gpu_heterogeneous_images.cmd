Typed numerical images bind each tensor at its own element width. Native
precision conversion selects preserving modes for both operand widths and can
use Float64 storage directly without requiring Int64.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_heterogeneous.lin"
  $ check_mixed_modes() {
  >   awk '
  >     $1 == "OpEntryPoint" { entries[$3] = 1 }
  >     $1 == "OpExecutionMode" {
  >       if ($3 == "RoundingModeRTZ" || $3 == "DenormFlushToZero") bad = 1
  >       if ($4 == 32 || $4 == 64) modes[$2, $3, $4]++
  >     }
  >     END {
  >       for (entry in entries) {
  >         count++
  >         for (width = 32; width <= 64; width += 32)
  >           if (modes[entry, "RoundingModeRTE", width] != 1 ||
  >               modes[entry, "DenormPreserve", width] != 1 ||
  >               modes[entry, "SignedZeroInfNanPreserve", width] != 1) bad = 1
  >       }
  >       exit (bad || count == 0)
  >     }
  >   ' "$1"
  > }
  $ for body in widen narrow add_mixed; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body.dis" || exit
  >   grep -q 'OpCapability Float64' "$body.dis" || exit
  >   if grep -q 'OpCapability Int64' "$body.dis"; then exit 1; fi
  >   check_mixed_modes "$body.dis" || exit
  >   grep -q 'OpDecorate %_runtimearr_double ArrayStride 8' "$body.dis" || exit
  >   grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$body.dis" || exit
  > done
  $ grep -q 'OpFConvert %double' widen.dis
  $ grep -q 'OpFConvert %float' narrow.dis
  $ grep -q 'OpFAdd %double' add_mixed.dis
  $ grep -q 'OpDecorate .* NoContraction' add_mixed.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_zip"' add_mixed.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_outer_words"' add_mixed.dis
  $ linea dump-mlir --target=gpu --stage=image --function=add_wide "$fixture" > direct.dis
  $ grep -q 'OpFAdd %double' direct.dis
  $ grep -q 'OpExecutionMode .* DenormPreserve 64' direct.dis
  $ if grep -Eq 'OpCapability Int64|OpExecutionMode .* DenormPreserve 32' direct.dis; then exit 1; fi
  $ linea dump-mlir --target=gpu --stage=image --function=round_trip "$fixture" > round_trip.dis
  $ check_mixed_modes round_trip.dis
  $ grep -q 'OpFConvert %float' round_trip.dis
  $ grep -q 'OpFConvert %double' round_trip.dis
  $ if grep -q 'OpCapability Int64' round_trip.dis; then exit 1; fi

Checked UInt32 arithmetic is admitted only when its operations are valid for
the complete input range.

  $ linea dump-mlir --target=gpu --stage=image --function=bounded_arithmetic "$fixture" > integer.dis
  $ grep -q 'OpUMod %uint' integer.dis
  $ grep -q 'OpIMul %uint' integer.dis
  $ linea dump-mlir --target=gpu --stage=image --function=unsigned_float "$fixture" > unsigned-portable.dis
  $ grep -q 'OpFunctionCall .*%linea_u32_to_f32 ' unsigned-portable.dis
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded --function=unsigned_float "$fixture" > unsigned-native.dis
  $ grep -q 'OpConvertUToF %float' unsigned-native.dis
  $ linea dump-mlir --target=gpu --stage=image --function=unsigned_double "$fixture" > double.dis
  $ grep -q 'OpConvertUToF %double' double.dis
  $ if grep -q 'OpCapability Int64' double.dis; then exit 1; fi
  $ linea dump-mlir --target=gpu --stage=lowered --function=possibly_overflowing "$fixture" > refused.mlir
  error: no admitted GPU implementation matches the selected source functions
  [64]
  $ if grep -q 'gpu.module' refused.mlir; then exit 1; fi
