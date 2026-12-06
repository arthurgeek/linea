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

The replay flag can change between conversions. A conversion before failure
keeps its exact result, and a conversion after failure uses its interval's
minimum. The independent bounds cover the subtraction, positive divisor,
and both dimensions of the immutable table.

  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function=nested_after_failure "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_count_conversion.lin" > nested.dis
  $ awk '
  >   /^ *%linea_replay_dev[^ ]* = OpFunction / { body = 1; count = failed = 0; mask = safe = diff = quotient = row = column = offset = "" }
  >   /OpFunctionEnd/ { body = 0 }
  >   body && /OpFunctionCall .*%linea_replay_can_continue/ { mask = $1 }
  >   body && /OpSelect %float / && $5 == mask && $NF == (count == 0 ? "%float_3" : "%float_1") { safe = $1 }
  >   body && /OpConvertFToU/ && $NF == safe { converted[++count] = $1; mask = safe = "" }
  >   body && count == 1 && /OpFunctionCall .*%linea_replay_f32_mul/ { failed = 1 }
  >   body && failed && count == 2 && /OpISub/ && $5 == converted[1] && $6 == converted[2] { diff = $1 }
  >   body && count == 3 && /OpUDiv/ && $5 == diff && $6 == converted[3] { quotient = $1 }
  >   body && /OpIMul/ && $5 == quotient { row = $1 }
  >   body && count == 4 && /OpISub/ && $5 == converted[4] && $6 == "%uint_1" { column = $1 }
  >   body && row != "" && /OpUDiv/ && $5 == row { row = $1 }
  >   body && column != "" && (/OpIMul/ || /OpUDiv/) && $5 == column { column = $1 }
  >   body && row != "" && column != "" && /OpIAdd/ && $5 == row && $6 == column { offset = $1 }
  >   body && offset != "" && /OpAccessChain .*Private/ && $NF == offset { found = 1 }
  >   END { exit !found }
  > ' nested.dis

A source branch may imply a relationship between independently converted
values. Admission still requires each subtraction and denominator to be
safe over the independent intervals.

  $ for function in order_dependent branch_nonzero; do
  >   if linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function="$function" "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_count_conversion.lin" > rejected.dis 2> rejected.err; then
  >     exit 1
  >   else
  >     test "$?" -eq 64 && test ! -s rejected.dis && grep -q 'no production guarded-fma GPU image' rejected.err || exit 1
  >   fi
  > done
