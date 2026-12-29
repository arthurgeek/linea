UInt32 word operations compose with exact Float32 bit conversions on device.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_bits.lin"
  $ linea dump-mlir --target=gpu --stage=image --gpu-profile=software --function=transform_bits "$fixture" > words.dis
  $ grep -q 'OpBitwiseAnd .* %uint_2147483647$' words.dis
  $ grep -q 'OpBitwiseOr .* %uint_1$' words.dis
  $ grep -q 'OpBitwiseXor .* %uint_2$' words.dis
