Native callers place ordinary array ABI buffers at guard pages and deliberately
alias the return buffer with an input. An integer failure leaves the entire
return buffer untouched, even when earlier packets have completed successfully.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_array_arithmetic"
  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures"
  $ linea emit-mlir "$source" > lowered
  $ for shape in i8:17 i16:9 i32:5 i64:3 u8:17 u16:9 u32:5 u64:3 f32:5 f64:3; do
  >     element=${shape%:*}; extent=${shape#*:}; bits=${element#?}
  >     signed=0; floating=0
  >     case "$element" in i*) signed=1;; f*) floating=1;; esac
  >     awk -v element="$element" -v extent="$extent" -f "$fixtures/simd_arithmetic_guard.awk" lowered > "$element.mlir" || exit
  >     mlir-opt "$element.mlir" --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm \
  >         --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o "$element.llvm" || exit
  >     mlir-translate --mlir-to-llvmir "$element.llvm" -o "$element.ll" || exit
  >     for opt in 0 3; do
  >         cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -fno-vectorize -fno-slp-vectorize \
  >             -fno-fast-math -ffp-contract=off -Wno-override-module -std=c99 \
  >             "-DLANES=$extent" "-DWORD_BITS=$bits" "-DSIGNED_WORD=$signed" "-DFLOAT_WORD=$floating" \
  >             "$fixtures/simd_arithmetic_guard.c" -x ir "$element.ll" -x none "$LINEA_RUNTIME" \
  >             -lpthread -lm -o guarded > build.log 2>&1 || { cat build.log; exit 1; }
  >         ./guarded || { result=$?; echo "$element -O$opt failed with status $result"; exit "$result"; }
  >     done
  > done
