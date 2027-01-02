The common axis fold receives its arithmetic flags from Linea. Both softmax and ordinary reductions use the generic dispatch.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_softmax.lin"
  $ linea dump-llvm -O3 --scope=all --detail=full "$fixture" > host.ll
  $ if grep -q '@linea_gpu_sum_.*softmax' host.ll; then exit 1; fi
  $ grep -q 'call .*@linea_gpu_reduce_axes(' host.ll
  $ linea dump-mlir --target=gpu --stage=image --scope=all --function=std.tensor.add_elements "$fixture" > weights.dis
  $ grep -q 'OpEntryPoint GLCompute .* "linea_axis_reduce"' weights.dis
  $ linea build -O3 --keep "$fixture" -o resident-softmax
  $ set -- resident-softmax.gpu-*.spv; test -f "$1"
  $ for image in "$@"; do spirv-val --target-env vulkan1.1 "$image" || exit 1; done
