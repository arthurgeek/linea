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
  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_map.lin" -o map
  $ for image in map.gpu-*.spv; do spirv-dis "$image" || exit; done > map.dis
  $ grep -Eq 'OpEntryPoint GLCompute .* "linea_map" .* %dispatch_groups' map.dis
