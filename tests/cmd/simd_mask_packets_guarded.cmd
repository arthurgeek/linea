The selected ordinary mask bodies operate on exactly nine elements ending
at protected pages. The native caller checks noncanonical Bool bytes, raw
floating bits, the scalar tail, and overlapping result and input buffers.

  $ linea emit-mlir "$LINEA_ROOT/tests/cmd/fixtures/simd_mask_domains" > masks.mlir
  $ for bits in 32 64; do awk -v bits="$bits" -f "$LINEA_ROOT/tests/cmd/fixtures/simd_mask_guard.awk" masks.mlir > guarded.mlir || exit; mlir-opt guarded.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o guarded.llvm || exit; mlir-translate --mlir-to-llvmir guarded.llvm -o "guarded-$bits.ll" || exit; done
  $ for bits in 32 64; do for opt in 0 3; do cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -DLANES=9 "-DWORD_BITS=$bits" "$LINEA_ROOT/tests/cmd/fixtures/simd_mask_guard.c" -x ir "guarded-$bits.ll" -x none "$LINEA_RUNTIME" -lpthread -lm -o guarded > build.log 2>&1 || { cat build.log; exit 1; }; ./guarded || exit; done; done
