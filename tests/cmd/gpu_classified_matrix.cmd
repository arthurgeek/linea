A guarded matrix image carries an input classifier and a native tiled
entry. The portable image carries the ordinary and batched matrix entries.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_matmul.lin" -o product
  $ for image in product.gpu-*.guarded-fma.spv; do
  >   spirv-dis "$image" > guarded.dis || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul_classify"' guarded.dis || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled"' guarded.dis || exit 1
  >   awk '/^%linea_matmul_classify = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpAtomicExchange/ { writes++ } END { exit (writes != 2) }' guarded.dis || exit 1
  >   test "$(grep -c 'OpControlBarrier ' guarded.dis)" -eq 2 || exit 1
  >   awk '/^%linea_matmul_tiled = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_native_f32_mul_unobserved / { products++ } body && /OpFunctionCall .*%linea_guarded/ { bad = 1 } END { exit (bad || products != 4) }' guarded.dis || exit 1
  > done
  $ for image in product.gpu-*.spv; do case "$image" in *.guarded*.spv|*.preserve*.spv) continue;; esac; spirv-dis "$image" || exit; done > software.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_matmul"' software.dis
  $ if grep -q 'linea_matmul_classify\|linea_matmul_tiled' software.dis; then exit 1; fi
