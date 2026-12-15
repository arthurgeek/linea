An explicit mapped reduction compiles a separate image for each reached
pair. Its shader maps only loaded input values and retains the ordered
reduction tree and seed representation.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_map_reduce.lin" -o reduced
  $ set -- reduced.gpu-*_map_reduce_*.spv; test "$#" -ge 4
  $ for image in "$@"; do
  >   spirv-dis "$image" > "$image.dis" || exit
  >   test "$(grep -c 'OpEntryPoint GLCompute' "$image.dis")" -eq 1 || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_reduce"' "$image.dis" || exit
  >   test "$(grep -c 'OpControlBarrier' "$image.dis")" -eq 7 || exit
  >   awk '/OpAccessChain.* %output / { output = $1; pointers++ } /OpStore/ && $2 == output { writes++ } END { exit (pointers != 1 || writes != 1) }' "$image.dis" || exit
  > done
  $ set -- $(grep -l 'OpFConvert %double' reduced.gpu-*_map_reduce_*.spv.dis)
  $ test "$#" -eq 1
  $ grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$1"
  $ grep -q 'OpDecorate %_runtimearr_double ArrayStride 8' "$1"
  $ grep -q 'OpMemberDecorate .* 2 Offset 8' "$1"
  $ grep -q 'OpTypeStruct %uint %uint %double' "$1"
  $ if grep -q 'OpCapability Int64' "$1"; then exit 1; fi
  $ grep -q 'OpExecutionMode .* DenormPreserve 32' "$1"
  $ grep -q 'OpExecutionMode .* DenormPreserve 64' "$1"
  $ linea dump-mlir --target=gpu --stage=image --function=sum_wide "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_map_reduce.lin" > combination.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_reduce"' combination.dis

The eager adapter is the only caller that requests the shift/add pair.

  $ linea dump-mlir --target=gpu --stage=image --function=shift "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_map_reduce.lin" > eager.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_reduce"' eager.dis
