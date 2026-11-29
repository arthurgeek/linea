Ordinary and requested arrays keep their original managed slot across an
unchanged inout call and its returned borrow. The source call roles, selected
scalar/vector operations and returned pointer are checked before optimisation.

  $ linea dump-mir --detail=full --function=main "$LINEA_ROOT"/tests/cmd/fixtures/simd_managed_borrows > managed.mir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_managed_borrows_mir.awk managed.mir
  both inout calls borrow checked managed array addresses directly
  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_managed_borrows > managed.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_managed_borrows_mlir.awk managed.mlir
  managed ordinary/requested calls retain one-pointer ABI and select scalar/vector addition
  both returned views are the original inout pointer
  $ mlir-opt managed.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_managed_borrows
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_managed_borrows
