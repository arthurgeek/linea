A UInt32-result body can launch an elementwise zip with Float32 inputs.
Each arithmetic profile exposes the zip entry alone.

  $ for profile in software guarded-fma preserve-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=loop_bits "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_words.lin" > "$profile.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_zip"' "$profile.dis" || exit
  >   if grep -Eq 'OpEntryPoint GLCompute .* "linea_(reduce|uniform)"' "$profile.dis"; then exit 1; fi
  > done
  $ grep -q 'OpName .* "linea_replayed_kernel"' guarded-fma.dis
