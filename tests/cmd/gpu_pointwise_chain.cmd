Each reached pair has its own map image. Every image binds the original input
and final output. The intermediate is passed between scalar functions.

  $ linea build -O3 --keep "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_pointwise_chain.lin" -o chain
  $ set -- chain.gpu-*_map_chain_????????.spv; test "$#" -eq 4
  $ for image in "$@"; do
  >   spirv-dis "$image" > "$image.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_map"' "$image.dis" || exit
  >   grep -q 'OpFunctionCall .*%linea_chain_first ' "$image.dis" || exit
  >   grep -q 'OpFunctionCall .*%linea_chain_second ' "$image.dis" || exit
  >   awk '$1 == "OpDecorate" && $3 == "Binding" { bindings[$4]++ } END { exit !(length(bindings) == 2 && bindings[0] == 1 && bindings[1] == 1) }' "$image.dis" || exit
  > done
  $ set -- $(grep -l 'OpCapability Int64' chain.gpu-*_map_chain_????????.spv.dis); test "$#" -eq 1
  $ grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$1"
  $ grep -q 'OpDecorate %_runtimearr_ulong ArrayStride 8' "$1"
