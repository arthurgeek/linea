Generated maps and matrix products flatten their two-dimensional invocation
grid, so the runtime can keep one dispatch when a tensor exceeds the device's
X-axis workgroup limit.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_uniform.lin" -o uniform
  $ for image in uniform.gpu-*.spv; do spirv-dis "$image" || exit; done > uniform.dis
  $ grep -q 'BuiltIn NumWorkgroups' uniform.dis
  $ grep -Eq 'OpEntryPoint GLCompute .* "linea_zip" .* %dispatch_groups' uniform.dis
  $ grep -Eq 'OpEntryPoint GLCompute .* "linea_uniform" .* %dispatch_groups' uniform.dis
  $ grep -Eq 'OpEntryPoint GLCompute .* "linea_reduce" %global$' uniform.dis
  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_matmul.lin" -o matrix
  $ for image in matrix.gpu-*.spv; do spirv-dis "$image" || exit; done > matrix.dis
  $ grep -Eq 'OpEntryPoint GLCompute .* "linea_matmul" .* %dispatch_groups' matrix.dis
  $ found_batched=
  $ for image in matrix.gpu-*.spv; do
  >   case "$image" in *_matmul_map*|*.spv.*.spv) continue;; esac
  >   spirv-val --target-env vulkan1.1 "$image" || exit 1
  >   spirv-dis "$image" > matrix-entry.dis || exit 1
  >   grep -Eq 'OpEntryPoint GLCompute .* "linea_batched_matmul" .* %dispatch_groups' matrix-entry.dis || exit 1
  >   found_batched=1
  > done
  $ test "$found_batched" = 1
  $ for image in matrix.gpu-*.guarded-fma.spv; do
  >   spirv-dis "$image" > matrix-native.dis || exit 1
  >   awk '$1 == "%linea_matmul" && $3 == "OpFunction" { body = 1 } body { print } /OpFunctionEnd/ { body = 0 }' matrix-native.dis > matrix-entry.dis || exit 1
  >   grep -Eq 'OpVariable %_ptr_Function_float Function' matrix-entry.dis || exit 1
  >   grep -Eq 'OpFunctionCall %float %linea_guarded_f32_mul_unobserved ' matrix-entry.dis || exit 1
  >   awk '/^%linea_native_f32_mul_unobserved = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpBitwiseXor/ { bad = 1 } body && /OpFmaKHR/ { found = 1 } END { exit (bad || !found) }' matrix-native.dis || exit 1
  >   grep -Eq 'OpFunctionCall %float %linea_guarded_f32_add_unobserved ' matrix-entry.dis || exit 1
  >   test "$(grep -c 'OpIsNan ' matrix-entry.dis)" -eq 1 || exit 1
  > done
  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_map.lin" -o map
  $ for image in map.gpu-*.spv; do spirv-dis "$image" || exit; done > map.dis
  $ grep -Eq 'OpEntryPoint GLCompute .* "linea_map" .* %dispatch_groups' map.dis
