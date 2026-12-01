The single Mandelbrot project can render its ASCII view without a display or a GPU.
Its command line rejects the removed supersampling option.

  $ linea build -O3 "$LINEA_ROOT/examples/mandelbrot" -o mandelbrot
  $ ./mandelbrot --ascii > actual.out
  $ cmp "$LINEA_ROOT/tests/cmd/fixtures/mandelbrot_ascii.out" actual.out
  $ status=0; ./mandelbrot --simd --headless --supersample > invalid.out 2> invalid.err || status=$?; test "$status" = 2
  $ test ! -s invalid.out
  $ grep -q '^Usage: mandelbrot ' invalid.err
