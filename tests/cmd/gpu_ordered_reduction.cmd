The native reduction loads four values before folding them in order.
The partial tree derives lane presence from the input prefix.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_irregular.lin" -o reduce
  $ for image in reduce.gpu-*.guarded-fma.spv; do spirv-dis "$image" || exit; done > native.dis
  $ awk '$1=="%linea_reduce" && $3=="OpFunction" { body=1 } body { print } /OpFunctionEnd/ { body=0 }' native.dis > entry.dis
  $ test "$(grep -c 'OpFunctionCall %uint %linea_native_entry ' entry.dis)" -eq 12
  $ grep -q 'OpCompositeConstruct %v4uint ' entry.dis
  $ test "$(grep -c 'OpControlBarrier ' entry.dis)" -eq 7
  $ awk '/OpLabel/ { loads=0; calls=0 } /OpLoad %uint/ { loads++ } /OpFunctionCall %uint %linea_native_entry / { if (calls==0 && loads>=4) packet=1; calls++ } END { exit !packet }' entry.dis
  $ if grep -q '"present"' native.dis; then exit 1; fi
