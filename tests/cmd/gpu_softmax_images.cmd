Softmax selects the compensated weight sum. An ordinary sum still selects the ordered reducer.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_softmax.lin"
  $ linea dump-llvm -O3 --scope=all --detail=full "$fixture" > host.ll
  $ grep -q 'call .*@linea_gpu_sum_softmax_weights(' host.ll
  $ grep -q 'call .*@linea_gpu_reduce_axes(' host.ll
  $ linea dump-mlir --target=gpu --stage=image --scope=all --function=std.tensor.add_elements "$fixture" > weights.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_axis_reduce"' weights.dis
  $ linea build -O3 --keep "$fixture" -o resident-softmax
  $ set -- resident-softmax.gpu-*.spv; test -f "$1"
  $ for image in "$@"; do spirv-val --target-env vulkan1.1 "$image" || exit 1; done
