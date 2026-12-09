An array literal supplies the alias's length and the alias requests vector execution.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/inferred_simd_alias.lin"
  $ linea emit-mlir "$source" > out.mlir
  $ grep -Eq 'arith.addf .*: vector<4xf32>' out.mlir
  $ linea run --check-storage -O3 "$source"
