A short native Matrix output tile gives LLVM a bounded unroll hint on
the floating-point contraction axis. Checked integer products and wider
tiles keep their existing scheduling. Optimized execution preserves
separately rounded products and the final output column.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/matrix_contraction_hint.lin"
  $ linea build --check-storage -O3 --keep "$source" -o matrix-hint
  $ grep -Fq '!"llvm.loop.unroll.count", i32 2' matrix-hint.ll
  $ grep -c '!llvm.loop !' matrix-hint.ll
  1
  $ ./matrix-hint
  $ linea run --check-storage -O0 "$source"
