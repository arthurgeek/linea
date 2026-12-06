The exact Float32 product returns signed zero early when the operand
exponents prove the product is below the half-subnormal rounding boundary.

  $ for profile in software guarded-fma; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile="$profile" --function=bounded "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_entry_ranges.lin" > "$profile.dis" || exit
  >   awk '/^ *%linea_(soft_)?f32_mul = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpULessThanEqual .* %uint_102$/ { bound = 1 } body && /OpBranchConditional/ { branch = 1 } END { exit !(bound && branch) }' "$profile.dis" || exit
  > done
