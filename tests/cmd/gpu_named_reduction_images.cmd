Named Float32 sum and max each emit a Vulkan axis-reduction image.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_named_reductions.lin"
  $ for body in add_elements max_elements; do
  >   linea dump-mlir --target=gpu --stage=image --scope=all --function="std.tensor.$body" "$fixture" > "$body.dis" || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_axis_reduce"' "$body.dis" || exit 1
  >   grep -q 'OpEntryPoint GLCompute .* "linea_axis_reduce_regular"' "$body.dis" || exit 1
  >   sed -n '/^%linea_axis_reduce_regular = OpFunction/,/OpFunctionEnd/p' "$body.dis" > "$body.regular"
  >   grep -q 'OpIMul' "$body.regular" || exit 1
  >   if grep -q 'OpFunctionCall .*%linea_axis_offset' "$body.regular"; then exit 1; fi
  > done
  $ linea build -O3 --keep "$fixture" -o named-reductions
  $ set -- named-reductions.gpu-*.spv; test "$#" -ge 2 && test -f "$1"
  $ for image in "$@"; do spirv-val --target-env vulkan1.1 "$image" || exit 1; done
