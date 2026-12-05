An array join after an unrelated loop can share storage. A joined array in
a loop can also share its initializer slot when all its observations are
confined to a private closure that is lent and used in the same block.
The execution checks compare both optimization levels with arithmetic
oracles over empty, odd and even trips and every nested exit position.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/aggregate_join_lifetimes.lin"
  $ alias_pattern='%s[0-9]+ = llvm.getelementptr %s[0-9]+\[%z[0-9]+\]'
  $ linea dump-mlir --function=joined_after_loop "$source" > joined.mlir
  $ grep -Eq "$alias_pattern" joined.mlir
  $ linea dump-mlir --function=repeated "$source" > repeated.mlir
  $ if grep -Eq "$alias_pattern" repeated.mlir; then exit 1; fi
  $ linea dump-mlir --function=repeated_closure "$source" > scoped.mlir
  $ grep -Eq "$alias_pattern" scoped.mlir
  $ linea dump-mlir --function=branch_closure "$source" > split.mlir
  $ if grep -Eq "$alias_pattern" split.mlir; then exit 1; fi
  $ linea dump-mlir --function=scoped_retention "$source" > retained.mlir
  $ grep -Eq "$alias_pattern" retained.mlir
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"
