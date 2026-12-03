A UInt32-result body can launch an elementwise zip with Float32 inputs.
Each arithmetic profile exposes the zip entry alone.
The same profiles can access a fixed word table through a proved index.

  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=loop_bits "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_words.lin" > "$profile.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_zip"' "$profile.dis" || exit
  >   if grep -Eq 'OpEntryPoint GLCompute .* "linea_(reduce|uniform)"' "$profile.dis"; then exit 1; fi
  > done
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
