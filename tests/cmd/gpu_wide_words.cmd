Wide device integers use full-width storage and signed or unsigned operations
without requiring Float64. Mixed maps and zip bind every operand at its own width.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_wide_words.lin"
  $ for body in half_signed half_unsigned smaller_signed larger_unsigned narrow_zip; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body.dis" || exit
  >   grep -q 'OpCapability Int64' "$body.dis" || exit
  >   grep -q 'OpDecorate %_runtimearr_ulong ArrayStride 8' "$body.dis" || exit
  >   if grep -Eq 'OpCapability Float64|OpBitcast.*double' "$body.dis"; then exit 1; fi
  > done
  $ grep -q 'OpSDiv %ulong' half_signed.dis
  $ grep -q 'OpUDiv %ulong' half_unsigned.dis
  $ grep -q 'OpSLessThan' smaller_signed.dis
  $ grep -q 'OpUGreaterThan' larger_unsigned.dis
  $ for body in larger_unsigned narrow_zip; do
  >   grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$body.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_zip"' "$body.dis" || exit
  > done

Wide mapped reductions reconstruct the two words of the seed and use the
same eight-byte element representation as maps and zip.

  $ for body in smaller_signed larger_word; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body-reduce.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_reduce"' "$body-reduce.dis" || exit
  >   grep -q 'OpShiftLeftLogical %ulong' "$body-reduce.dis" || exit
  >   if grep -q 'OpCapability Float64' "$body-reduce.dis"; then exit 1; fi
  > done

Full-width storage does not make a checked increment safe over all inputs.

  $ for body in overflow_signed overflow_unsigned; do
  >   if linea dump-mlir --target=gpu --stage=lowered --function="$body" "$fixture" > refused 2>&1; then exit 1; else test "$?" -eq 64 || exit 1; fi
  >   grep -q 'no admitted GPU implementation matches the selected source functions' refused || exit 1
  > done

The host registry preserves each input and output stride through dispatch.

  $ linea build -O3 --keep "$fixture" -o words
  $ flags=$((1024 | 256 | 128 | 16))
  $ map=$(((8 << 48) | (8 << 40) | (8 << 32) | flags))
  $ signed_zip=$((map | 3))
  $ wide_zip=$(((8 << 48) | (8 << 40) | (4 << 32) | flags | 3))
  $ narrow_zip=$(((4 << 48) | (4 << 40) | (8 << 32) | flags | 3))
  $ reduction=$((map & ~1024 | 1))
  $ test "$(grep -c "%kind = llvm.mlir.constant($map : i64)" words.mlir)" -ge 2
  $ test "$(grep -c "%kind = llvm.mlir.constant($reduction : i64)" words.mlir)" -ge 2
  $ for tag in "$signed_zip" "$wide_zip" "$narrow_zip"; do
  >   test "$(grep -c "%kind = llvm.mlir.constant($tag : i64)" words.mlir)" -eq 1 || exit
  > done
