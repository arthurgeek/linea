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
