One deferred source call runs with different reaching definitions at two exits.
Its actual selected bodies are checked before LLVM optimisation; both native
paths also compare every returned lane's bits against ordinary scalar arithmetic.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_defer_placements > deferred.mlir
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_defer_placements.awk deferred.mlir
  early and tail defer executions select independent scalar/vector bodies
  both calls retain the ordinary array ABI
  $ mlir-opt deferred.mlir -o /dev/null
  $ sed 's/arith.addf/arith.subf/g' deferred.mlir > wrong-operation
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT/tests/cmd/fixtures/simd_array_defer_placements.awk" wrong-operation > actual 2>&1; then cat actual; exit 1; fi
  $ sed '/_limit = arith.constant 4 : index/s/4 : index/3 : index/' deferred.mlir > wrong-width
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT/tests/cmd/fixtures/simd_array_defer_placements.awk" wrong-width > actual 2>&1; then cat actual; exit 1; fi
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_defer_placements
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_defer_placements
