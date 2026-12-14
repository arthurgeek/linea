The driver embeds the callable image for a pending map followed by ordered
scatter. The program compares its output with the eager result.

  $ source="$LINEA_ROOT/tests/tensor/scatter_add_rows.lin"
  $ linea run -O0 "$source" -- --pending
  $ linea run -O3 "$source" -- --pending
