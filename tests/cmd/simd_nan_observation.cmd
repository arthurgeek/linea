A lifted helper can omit the representation of computed NaNs when only
arithmetic and comparisons consume the result, even across a loop backedge.
Returning a negated computed NaN still requires its original exact bits.

  $ fixture="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/nan_observation.lin"
  $ linea dump-mlir --scope=all "$fixture" > lanes.mlir
  $ awk '/func.func private @linea[.]lanes[.]/ { body = 1; loop = divide = canonical = 0 } body && /scf[.]while/ { loop = 1 } body && /arith[.]divf/ { divide = 1 } body && /arith[.]cmpf uno/ { canonical = 1 } body && /^  }/ { if (loop && divide && !canonical) observed = 1; if (!loop && divide && canonical) returned = 1; body = 0 } END { exit !(observed && returned) }' lanes.mlir
  $ linea run -O0 --check-storage "$fixture"
  $ linea run -O3 --check-storage "$fixture"
