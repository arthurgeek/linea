A callable can supply an eager map or a matrix epilogue in the same
program. An epilogue image writes directly to one output binding after
the dot product. Both map forms request Float64 without Int64 for native
addition and request Int64 for bit-preserving negation.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_matrix_epilogue.lin" -o product
  $ for image in product.gpu-*_matmul_map*.spv; do
  >   spirv-dis "$image" > "$image.dis" || exit
  >   test "$(grep -c 'OpEntryPoint GLCompute' "$image.dis")" -eq 1 || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul"' "$image.dis" || exit
  >   awk '/OpAccessChain.* %output / { output = $1; pointers++ } /OpStore/ && $2 == output { writes++ } END { exit (pointers != 1 || writes != 1) }' "$image.dis" || exit
  > done
  $ set -- product.gpu-*_matmul_map.spv.dis; test "$#" -ge 3
  $ test "$(grep -l 'OpCapability Float64' product.gpu-*_matmul_map.spv.dis | wc -l | tr -d ' ')" -eq 2
  $ test "$(grep -l 'OpCapability Int64' product.gpu-*_matmul_map.spv.dis | wc -l | tr -d ' ')" -eq 1
  $ set -- product.gpu-*_map.spv
  $ additions=0; negations=0; for image do
  >   legacy="${image%_map.spv}.spv"
  >   if test -f "$legacy"; then
  >     spirv-dis "$legacy" > legacy.dis || exit
  >     spirv-dis "$image" > typed.dis || exit
  >     if ! grep -q 'OpCapability Float64' typed.dis; then continue; fi
  >     grep -q 'OpCapability Float64' legacy.dis || exit
  >     if grep -q 'OpFAdd %double' typed.dis; then
  >       grep -q 'OpFAdd %double' legacy.dis || exit
  >       if grep -q 'OpCapability Int64' typed.dis legacy.dis; then exit 1; fi
  >       additions=$((additions + 1))
  >     else
  >       for shader in typed.dis legacy.dis; do
  >         grep -q 'OpCapability Int64' "$shader" || exit
  >         grep -q 'OpBitcast %ulong' "$shader" || exit
  >       done
  >       negations=$((negations + 1))
  >     fi
  >   fi
  > done; test "$additions" -eq 1 && test "$negations" -eq 1
