The compiler builds the strict matrix image before running resident convolution.
The program checks reversed windows, the empty output shape, and dot product
rounding and accumulation order on an available device.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/resident_convolution.lin"
  $ linea run -O0 "$fixture"
  $ linea run -O3 "$fixture"
