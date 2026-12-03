Arithmetic that feeds only a comparison does not expose the computed NaN's
bits. Returning the raw bits, including through a local and negation, keeps
canonicalization before the observation.

  $ fixture="$LINEA_ROOT/tests/cmd/fixtures/scalar_float_observation.lin"
  $ linea dump-mlir --function=compare "$fixture" > compare.mlir
  $ grep -q 'arith.subf' compare.mlir
  $ ! grep -q 'arith.cmpf uno' compare.mlir
  $ linea dump-mlir --function=observed "$fixture" > observed.mlir
  $ grep -q 'arith.cmpf uno' observed.mlir
  $ linea run --check-storage -O0 "$fixture"
  $ linea run --check-storage -O3 "$fixture"
