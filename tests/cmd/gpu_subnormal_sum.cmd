Exact binary32 addition uses integer addition for two operands with
zero exponent fields. The general alignment and rounding path is separate.

  $ for profile in software guarded-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=add "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_shared.lin" > "$profile.dis" || exit
  >   awk '/^ *%linea_(soft_)?f32_add = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpULessThan .* %uint_8388608$/ { bound = 1 } body && /OpBranchConditional/ { branch = 1 } END { exit !(bound && branch) }' "$profile.dis" || exit
  > done
