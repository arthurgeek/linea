Columnar growth runs no row releaser. Truncation preserves backing capacity.
Truncation and final release settle each live row once, last first. Empty
rows still run their releaser, without an allocation. Relayout, including an
allocation refusal, preserves settlement for the final owner.

  $ linea emit-mlir --tests "$LINEA_ROOT/std/mem/slots.lin" > columnar.mlir
  $ mlir-opt columnar.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o columnar.llvm
  $ mlir-translate --mlir-to-llvmir columnar.llvm -o columnar.ll
  $ case "$(uname -s)" in
  >   Darwin) set -- -Wl,-dead_strip_dylibs -framework Security -framework CoreFoundation -liconv ;;
  >   Linux) set -- -lm -lpthread -Wl,--as-needed -lgcc_s -lutil -lrt -ldl -Wl,--no-as-needed ;;
  >   *) exit 1 ;;
  > esac
  > for level in 0 3; do
  >   cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$level" -Wno-override-module -fno-fast-math -ffp-contract=off -x ir columnar.ll -x none "$LINEA_RUNTIME" "$@" -o columnar > build.log 2>&1 || { cat build.log; exit 1; }
  >   ./columnar "columnar release order visits only live rows from last to first" || exit 1
  >   ./columnar "columnar relayout settles only when the final owner releases live rows" || exit 1
  > done
  45
  44
  43
  42
  41
  40
  marker
  marker
  settling the converted owner
  72
  71
  45
  44
  43
  42
  41
  40
  marker
  marker
  settling the converted owner
  72
  71
