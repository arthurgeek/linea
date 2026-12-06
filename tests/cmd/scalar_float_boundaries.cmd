Aggregate fields, aliased stores, branch joins and C calls preserve the
canonical representation of computed NaNs before a raw bit observation.

  $ fixture="$LINEA_ROOT/tests/cmd/fixtures/scalar_float_boundaries"
  $ for body in aggregate_field store_indirect call_foreign; do
  >   linea dump-mlir --function="$body" "$fixture" > "$body.mlir" || exit
  >   grep -q 'arith.cmpf uno' "$body.mlir" || exit
  > done
  $ linea dump-mlir --function=branch_join "$fixture" > branch_join.mlir
  $ test "$(grep -c 'arith.cmpf uno' branch_join.mlir)" -eq 2
  $ linea run --check-storage -O0 "$fixture"
  $ linea run --check-storage -O3 "$fixture"
