The advanced execution-policy benchmark lives under bench/, outside the example
test walk. Run its four CPU tests through the checked test runtime at O3. The
GPU test is qualified separately and is not selected by this portable gate.

  $ linea test "$LINEA_ROOT/bench/execution_policies" -O3 --deny-skips --filter CPU
  ok    CPU SIMD full and chunk policies retain inputs order and every raw result bit
  ok    CPU chunk policies preserve inputs order and every result bit
  ok    CPU map retains every raw result bit
  ok    CPU ordinary and SIMD arrays match independent rounded reference words
  
  4 passed, 0 failed
