Columnar growth runs no row releaser. Truncating and clearing release each
removed live row once, last first, with the same backing capacity.

  $ linea emit-mlir --tests "$LINEA_ROOT/std/mem/slots.lin" > columnar.mlir
  $ mlir-opt columnar.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o columnar.llvm
  $ mlir-translate --mlir-to-llvmir columnar.llvm -o columnar.ll
  $ case "$(uname -s)" in
  >   Darwin) set -- -Wl,-dead_strip_dylibs -framework Security -framework CoreFoundation -liconv ;;
  >   Linux) set -- -lm -lpthread -Wl,--as-needed -lgcc_s -lutil -lrt -ldl -Wl,--no-as-needed ;;
  >   *) exit 1 ;;
  > esac
  > cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} -O3 -Wno-override-module -fno-fast-math -ffp-contract=off -x ir columnar.ll -x none "$LINEA_RUNTIME" "$@" -o columnar > build.log 2>&1 || { cat build.log; false; }
  $ ./columnar "columnar release order visits only live rows from last to first"
  45
  44
  43
  42
  41
  40
