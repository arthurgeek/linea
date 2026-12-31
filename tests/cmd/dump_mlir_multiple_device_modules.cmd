The half, negate, rounded-product, GELU and GELU slope kernels each keep
their own module and symbol scope at both inspection stages.

  $ linea dump-mlir --target=gpu "$LINEA_ROOT"/runtime/tests/gpu_runtime/numerical_map.lin > lowered
  $ grep -c 'gpu.module' lowered
  5
  $ mlir-opt lowered -o /dev/null
  $ linea dump-mlir --target=gpu --stage=spirv "$LINEA_ROOT"/runtime/tests/gpu_runtime/numerical_map.lin > structured
  $ grep -c 'spirv.module' structured
  5
  $ mlir-opt structured -o /dev/null
