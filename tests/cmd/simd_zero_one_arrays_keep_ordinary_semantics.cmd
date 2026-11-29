Zero-length ordinary/requested arrays may share contexts and stay on ordinary
helper paths. One lane may legalize to scalar native instructions; the source
mechanism still retains exact one-element operations and ordinary pointer ABI.
Both direct requests and managed extraction must reach the selected consumers.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_zero_one"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_zero_one.awk"
  $ linea emit-mlir "$source" > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" lowered
  zero fallback and direct/managed one-lane arithmetic/Bool requests preserve exact extents
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"

Additive native test wrappers call actual selected source bodies. All zero-byte
arguments and outputs point at an inaccessible page. One Float32 and one Bool
end directly at protected pages, including noncanonical true and selected NaN
payloads. The unmodified source main still executes afterward.

  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -v emit_wrappers=1 -f "$checker" lowered > guarded.mlir
  $ mlir-opt guarded.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o guarded.llvm
  $ mlir-translate --mlir-to-llvmir guarded.llvm -o guarded.ll
  $ cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} -O0 -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$LINEA_ROOT/tests/cmd/fixtures/simd_zero_one.c" -x ir guarded.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o guarded-O0 > build.log 2>&1 || { cat build.log; false; }
  $ ./guarded-O0
  selected zero helpers access no inactive storage; one-lane arithmetic and Bool helpers keep exact protected extents
  $ cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} -O3 -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$LINEA_ROOT/tests/cmd/fixtures/simd_zero_one.c" -x ir guarded.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o guarded-O3 > build.log 2>&1 || { cat build.log; false; }
  $ ./guarded-O3
  selected zero helpers access no inactive storage; one-lane arithmetic and Bool helpers keep exact protected extents

  $ reject_small() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" "$1" > actual 2>&1; then cat actual; echo "zero/one checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/_limit = arith.constant 1 : index/s/1 : index/2 : index/' lowered > rounded-one
  $ reject_small rounded-one rounded-one-lane-access
  rounded-one-lane-access rejected
  $ sed '/^  func.func.*equal\[Float32,1\].*simd/,/^  }$/s/arith.cmpf oeq/arith.cmpf olt/' lowered > wrong-comparison
  $ reject_small wrong-comparison wrong-one-lane-comparison
  wrong-one-lane-comparison rejected
