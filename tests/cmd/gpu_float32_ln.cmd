The ordinary Float32 logarithm compiles to validated Vulkan 1.1 images on
software and native arithmetic profiles without opening a device.

  $ for profile in software guarded preserve guarded-fma preserve-fma; do
  >   linea dump-mlir --tests --function=logarithm_element --target=gpu --stage=image --gpu-profile="$profile" "$LINEA_ROOT/std/gpu" > "$profile.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute' "$profile.dis" || exit
  > done
