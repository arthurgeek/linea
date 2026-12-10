The ordinary Float32 exponential compiles to validated Vulkan 1.1 images on
software and native arithmetic profiles without opening a device.

  $ for profile in software guarded preserve guarded-fma preserve-fma; do
  >   linea dump-mlir --tests --function=exponential --target=gpu --stage=image --gpu-profile="$profile" "$LINEA_ROOT/examples/float32_exp.lin" > "$profile.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute' "$profile.dis" || exit
  > done
