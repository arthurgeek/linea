A UInt32-result body supports elementwise zip and Cartesian traversal of Float32 inputs.
Each arithmetic profile exposes both outer-map geometries without emitting reduction entries.
The same profiles can access a fixed word table through a proved index.

  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=loop_bits "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_words.lin" > "$profile.dis" || exit
  >   for entry in linea_zip linea_outer_words linea_outer_words_flat; do
  >     grep -q "OpEntryPoint GLCompute .* \"$entry\"" "$profile.dis" || exit
  >   done
  >   if grep -Eq 'OpEntryPoint GLCompute .* "linea_(reduce|uniform)"' "$profile.dis"; then exit 1; fi
  > done
  $ awk '$1 == "%linea_outer_words" && $3 == "OpFunction" { body = 1 } body && /OpUDiv|OpUMod/ { exit 1 } /OpFunctionEnd/ { body = 0 }' software.dis
  $ awk '$1 == "%linea_outer_words_flat" && $3 == "OpFunction" { body = 1 } body && /OpUDiv/ { divide = 1 } body && /OpUMod/ { remainder = 1 } /OpFunctionEnd/ { body = 0 } END { exit !(divide && remainder) }' software.dis
  $ grep -q 'OpName .* "linea_replayed_kernel"' guarded-fma.dis
  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=bucket "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_words.lin" > "table-$profile.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_zip"' "table-$profile.dis" || exit
  >   grep -q 'OpAccessChain .*' "table-$profile.dis" || exit
  > done
  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=classify "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_static_words.lin" > "static-$profile.dis" || exit
  >   test "$(grep -Ec 'OpName .* "linea_table[0-9]+"' "static-$profile.dis")" = 1 || exit
  >   grep -q 'OpVariable .* Private %' "static-$profile.dis" || exit
  >   grep -q 'OpSpecConstantComposite' "static-$profile.dis" || exit
  > done
