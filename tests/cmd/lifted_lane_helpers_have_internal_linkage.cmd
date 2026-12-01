Compiler-owned lane helpers have no callers outside their defining module.
Private MLIR visibility alone does not establish LLVM internal linkage.

  $ linea dump-llvm -O0 --scope=all --detail=full "$LINEA_ROOT/tests/codegen/simd_callable_loop.lin" > helpers.ll
  $ awk 'BEGIN { count = external = 0 } /^define .*@linea\.lanes\./ { count++; if ($0 !~ /^define internal /) external++ } END { if (count == 0 || external != 0) { print "lane helper linkage: " external " external bodies among " count > "/dev/stderr"; exit 1 } }' helpers.ll
