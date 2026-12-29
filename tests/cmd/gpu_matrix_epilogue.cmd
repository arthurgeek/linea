A callable can supply an eager map or a matrix epilogue in the same
program. Every matrix traversal applies the epilogue at the output binding
after the dot product. Both map forms request Float64 without Int64 for
native addition and request Int64 for bit-preserving negation.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_matrix_epilogue.lin" -o product
  $ for image in product.gpu-*_matmul_map*.spv; do
  >   spirv-dis "$image" > "$image.dis" || exit
  >   case "$image" in
  >     *.guarded.spv|*.guarded-fma.spv)
  >       entries=5; stores=53; epilogue="%linea_native_entry"
  >       grep -q 'OpEntryPoint GLCompute .* "linea_matmul_classify"' "$image.dis" || exit
  >       grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled"' "$image.dis" || exit
  >       grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled32"' "$image.dis" || exit
  >       grep -q 'OpEntryPoint GLCompute .* "linea_matmul_tiled64"' "$image.dis" || exit
  >       ;;
  >     *) entries=1; stores=1; epilogue="%(linea_f64_entry|linea_native_entry|linea_dev[0-9]+)" ;;
  >   esac
  >   test "$(grep -c 'OpEntryPoint GLCompute' "$image.dis")" -eq "$entries" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_matmul"' "$image.dis" || exit
  >   awk -v expected="$stores" -v epilogue="$epilogue" '
  >     $3 == "OpAccessChain" && $5 == "%output" { output[$1] = 1 }
  >     $3 == "OpFunctionCall" && $5 ~ ("^" epilogue "$") { mapped[$1] = 1 }
  >     $1 == "OpStore" && $2 in output { writes++; if ($3 in mapped) mapped_writes++ }
  >     END { exit (writes != expected || mapped_writes != expected) }
  >   ' "$image.dis" || exit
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
