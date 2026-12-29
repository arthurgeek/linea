The single Mandelbrot project can render its ASCII view without a display or a GPU.
The headless path renders one SIMD frame. The command line rejects the retired
mode and supersampling flags.

  $ linea build -O3 "$LINEA_ROOT/examples/mandelbrot" -o mandelbrot
  $ ./mandelbrot --ascii > actual.out
  $ cmp "$LINEA_ROOT/tests/cmd/fixtures/mandelbrot_ascii.txt" actual.out
  $ ./mandelbrot --headless
  $ for flag in --cpu --simd --supersample; do
  >     status=0
  >     ./mandelbrot --headless "$flag" > invalid.out 2> invalid.err || status=$?
  >     test "$status" = 2 && test ! -s invalid.out && grep -q '^usage: mandelbrot ' invalid.err || exit 1
  > done
  $ ./mandelbrot --help > help
  $ grep -q -- '--ascii' help && grep -q -- '--headless' help
  $ for args in '--ascii --bogus' '--ascii --once' '--once --ascii' '--headless --once'; do
  >     status=0
  >     ./mandelbrot $args > invalid.out 2> invalid.err || status=$?
  >     test "$status" = 2 && test ! -s invalid.out || exit 1
  > done
