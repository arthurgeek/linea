The single Mandelbrot project can render its ASCII view without a display or a GPU.

  $ linea run -O3 "$LINEA_ROOT/examples/mandelbrot" -- --ascii > actual.out
  $ cmp "$LINEA_ROOT/tests/cmd/fixtures/mandelbrot_ascii.out" actual.out
