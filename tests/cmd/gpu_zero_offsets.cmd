Addition and subtraction with a literal zero preserve the original bits
except for canonicalizing NaNs and handling the result's exact zero sign.
The device bodies use bit operations in every emitted arithmetic profile.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_zero_offsets.lin" -o zero-offsets
  $ for image in zero-offsets.gpu-*.spv; do spirv-dis "$image" || exit; done > all.dis
  $ awk '/^[[:space:]]*%linea_dev[0-9]+ = OpFunction / { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' all.dis > bodies.dis
  $ grep -q 'OpUGreaterThan .* %uint_2139095040' bodies.dis
  $ grep -q 'OpBitwiseXor .* %uint_2147483648' bodies.dis
  $ grep -q 'OpIEqual .* %uint_2147483648' bodies.dis
  $ if grep -Eq 'OpFunctionCall .* %linea_.*f32_(add|sub)([ _]|$)' bodies.dis; then exit 1; fi
