Typed numerical images bind each tensor at its own element width. Native
precision conversion selects preserving modes for both operand widths and can
use Float64 storage directly without requiring Int64.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_heterogeneous.lin"
  $ for body in widen narrow add_mixed; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body.dis" || exit
  >   grep -q 'OpCapability Float64' "$body.dis" || exit
  >   if grep -q 'OpCapability Int64' "$body.dis"; then exit 1; fi
  >   for width in 32 64; do
  >     for mode in DenormPreserve RoundingModeRTE SignedZeroInfNanPreserve; do
  >       grep -q "OpExecutionMode .* $mode $width" "$body.dis" || exit
  >     done
  >   done
  >   grep -q 'OpDecorate %_runtimearr_double ArrayStride 8' "$body.dis" || exit
  >   grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$body.dis" || exit
  > done
  $ grep -q 'OpFConvert %double' widen.dis
  $ grep -q 'OpFConvert %float' narrow.dis
  $ grep -q 'OpFAdd %double' add_mixed.dis
  $ grep -q 'OpDecorate .* NoContraction' add_mixed.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_zip"' add_mixed.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_outer_words"' add_mixed.dis

Checked UInt32 arithmetic is admitted only when its operations are valid for
the complete input range.

  $ linea dump-mlir --target=gpu --stage=image --function=bounded_arithmetic "$fixture" > integer.dis
  $ grep -q 'OpUMod %uint' integer.dis
  $ grep -q 'OpIMul %uint' integer.dis
  $ linea dump-mlir --target=gpu --stage=lowered --function=possibly_overflowing "$fixture" > refused.mlir
  error: no admitted GPU implementation matches the selected source functions
  [64]
  $ if grep -q 'gpu.module' refused.mlir; then exit 1; fi
