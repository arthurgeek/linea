A guarded matrix image carries an input classifier and native tiled
entries. The 32-by-32 and 64-by-64 tiles cooperatively load complete contraction blocks
without changing the order of any output's strict arithmetic. Transposed
operands use their original storage and the same strict contraction.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_matmul.lin" -o product
  $ for image in product.gpu-*.guarded.spv product.gpu-*.guarded-fma.spv; do
  >   spirv-dis "$image" > guarded.dis || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul_classify"' guarded.dis || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled"' guarded.dis || exit 1
  >   awk '/^%linea_matmul_classify = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpAtomicExchange/ { writes++ } END { exit (writes != 2) }' guarded.dis || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled32"' guarded.dis || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled64"' guarded.dis || exit 1
  >   grep -q 'OpExecutionMode %linea_matmul_tiled64 LocalSize 128 1 1' guarded.dis || exit 1
  >   awk '/^%linea_matmul_classify = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpControlBarrier / { barriers++ } END { exit (barriers != 2) }' guarded.dis || exit 1
  >   awk '/^%linea_matmul_tiled = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_native_f32_mul_unobserved / { products++ } body && /OpFunctionCall .*%linea_guarded|OpFmaKHR/ { bad = 1 } END { exit (bad || products != 4) }' guarded.dis || exit 1
  >   awk '/^%linea_matmul_tiled32 = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_native_f32_mul_unobserved / { products++ } body && /OpControlBarrier / { barriers++ } body && /OpFunctionCall .*%linea_guarded|OpFmaKHR/ { bad = 1 } END { exit (bad || products != 16 || barriers != 2) }' guarded.dis || exit 1
  >   awk '/^%linea_matmul_tiled64 = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_native_f32_mul_unobserved / { products++ } body && /OpControlBarrier / { barriers++ } body && /OpFunctionCall .*%linea_guarded|OpFmaKHR/ { bad = 1 } END { exit (bad || products != 32 || barriers != 2) }' guarded.dis || exit 1
  >   if grep -q 'OpEntryPoint GLCompute .* "linea_batched_matmul"' guarded.dis; then
  >     grep -q 'OpEntryPoint GLCompute .* "linea_matmul_classify_accelerated"' guarded.dis || exit 1
  >     awk '/^%linea_matmul_admits_accelerated = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpUGreaterThanEqual/ { lower++ } body && /OpULessThanEqual/ { upper++ } END { exit (lower != 1 || upper != 1) }' guarded.dis || exit 1
  >     grep -q 'OpEntryPoint GLCompute .* "linea_batched_matmul_rhs_transposed"' guarded.dis || exit 1
  >     for layout in lhs both; do
  >       grep -q "OpEntryPoint GLCompute .* \"linea_batched_matmul_${layout}_transposed\"" guarded.dis || exit 1
  >       grep -q "OpEntryPoint GLCompute .* \"linea_matmul_tiled32_${layout}_transposed\"" guarded.dis || exit 1
  >       grep -q "OpExecutionMode %linea_matmul_tiled64_${layout}_transposed LocalSize 128 1 1" guarded.dis || exit 1
  >     done
  >     grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled32_rhs_transposed"' guarded.dis || exit 1
  >     grep -q 'OpExecutionMode %linea_matmul_tiled64_rhs_transposed LocalSize 128 1 1' guarded.dis || exit 1
  >     awk '/^%linea_matmul_tiled32_rhs_transposed = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_native_f32_mul_unobserved / { products++ } body && /OpControlBarrier / { barriers++ } body && /OpFunctionCall .*%linea_guarded|OpFmaKHR/ { bad = 1 } END { exit (bad || products != 16 || barriers != 2) }' guarded.dis || exit 1
  >   fi
  > done
  $ for image in product.gpu-*.spv; do case "$image" in *.guarded*.spv|*.preserve*.spv) continue;; esac; spirv-dis "$image" || exit; done > software.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_matmul"' software.dis
  $ if grep -q 'linea_matmul_classify\|linea_matmul_tiled' software.dis; then exit 1; fi
  $ grep -q 'OpEntryPoint GLCompute .* "linea_batched_matmul_rhs_transposed"' software.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_batched_matmul_lhs_transposed"' software.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_batched_matmul_both_transposed"' software.dis
