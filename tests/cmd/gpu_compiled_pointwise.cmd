A compiled pointwise expression has one input binding and one output binding.
The entry points are launch-width alternatives for the same expression.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_compiled_pointwise.lin"
  $ linea dump-mlir --target=gpu --stage=image --function=expression "$fixture" > expression.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_map"' expression.dis
  $ awk '
  >   $1 == "OpDecorate" && $3 == "Binding" { bindings[$4]++ }
  >   END { exit !(length(bindings) == 2 && bindings[0] == 1 && bindings[1] == 1) }
  > ' expression.dis
  $ grep -q 'OpFunctionCall .*%linea_f32_mul ' expression.dis
  $ grep -q 'OpStore .* %uint_7$' expression.dis

The binary chain binds its two inputs and final output. Its intermediate is
a scalar argument to the epilogue.

  $ linea build -O3 --keep "$fixture" -o expression
  $ set -- expression.gpu-*_zip_map_????????.spv; test "$#" -eq 2
  $ for image in "$@"; do
  >   spirv-dis "$image" > "$image.dis" || exit
  >   grep -q 'OpEntryPoint GLCompute .* "linea_zip"' "$image.dis" || exit
  >   grep -q 'OpFunctionCall .*%linea_chain_first ' "$image.dis" || exit
  >   grep -q 'OpFunctionCall .*%linea_chain_second ' "$image.dis" || exit
  >   awk '$1 == "OpDecorate" && $3 == "Binding" { bindings[$4]++ } END { exit !(length(bindings) == 3 && bindings[0] == 1 && bindings[1] == 1 && bindings[2] == 1) }' "$image.dis" || exit
  > done
  $ set -- $(grep -l 'OpCapability Int64' expression.gpu-*_zip_map_????????.spv.dis); test "$#" -eq 1
  $ grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$1"
  $ grep -q 'OpDecorate %_runtimearr_ulong ArrayStride 8' "$1"
