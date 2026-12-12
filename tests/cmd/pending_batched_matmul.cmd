Build the callable images for both producer maps and the final map. The
fixture checks the eager product, the two-input pending join, shape failure,
an empty output with a live producer, and a zero-width contraction.

  $ source="$LINEA_ROOT/runtime/tests/gpu_runtime/pending_batched_matmul.lin"
  $ linea run -O0 "$source"
  $ linea run -O3 "$source"
