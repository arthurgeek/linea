The same checked record loop runs over AoS and SoA arrays. The native
observer checks every byte and the number of committed packets after
success or an unrepresentable signed or unsigned result. A conditional
variant leaves an otherwise overflowing lane inactive in the first packet.
An unconditional variant also observes the canonical NaN written before
the failing operation in the scalar replay.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ lower() {
  >     awk -v mutation="$1" -f "$fixtures/checked_record_arithmetic.awk" full.mlir > observed.mlir &&
  >     mlir-opt observed.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o observed.llvm &&
  >     mlir-translate --mlir-to-llvmir observed.llvm -o observed.ll
  > }
  $ for integer in UInt64 Int64; do
  >     signed=
  >     if test "$integer" = Int64; then signed=-DSIGNED_ARITHMETIC; fi
  >     for operation in 0 1 2; do
  >         case "$operation" in 0) symbol=+ ;; 1) symbol=- ;; 2) symbol='*' ;; esac
  >         sed -e "s/quantity: UInt64/quantity: $integer/" -e "s/quantity += 3/quantity ${symbol}= 3/" "$fixtures/checked_record_arithmetic.lin" > unmasked.lin || exit 1
  >         awk '/readings\[i\][.]quantity [-+*]=/ { print "        if readings[i].before == 6.0 {"; print "    " $0; print "        }"; next } { print }' unmasked.lin > masked.lin || exit 1
  >         for mode in unmasked masked; do
  >             flags=; levels='0 1 3 z'; diagnostics=10
  >             if test "$mode" = masked; then flags=-DMASKED_ARITHMETIC; levels='1 z'; diagnostics=8; fi
  >             linea emit-mlir "$mode.lin" > full.mlir || exit 1
  >             lower baseline || exit 1
  >             for opt in $levels; do
  >                 cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -D"ARITHMETIC=$operation" $signed $flags -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c11 -Wall -Wextra -Werror -pedantic "$fixtures/checked_record_arithmetic.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >                 ./observed 2> observed.err && test "$(grep -c '^linea: integer overflow at ' observed.err)" = "$diagnostics" || { cat observed.err; exit 1; }
  >             done
  >         done
  >     done
  > done

On Linux x86-64, qualify the signed multiplication replay at each available
AVX target. The target probe and native compilation use the same ISA flag.

  $ if test "$(uname -s):$(uname -m)" = Linux:x86_64; then
  >     export REAL_CC="$(command -v cc)"
  >     mkdir native-isa
  >     cat > native-isa/cc <<'SH'
  > #!/bin/sh
  > exec "$REAL_CC" "$NATIVE_ISA" "$@"
  > SH
  >     chmod +x native-isa/cc
  >     for isa in avx2 avx512f; do
  >         grep -Eq '^flags[[:space:]]*:.*[[:space:]]'"$isa"'([[:space:]]|$)' /proc/cpuinfo || continue
  >         export NATIVE_ISA="-m$isa"
  >         PATH="$PWD/native-isa:$PATH" linea emit-mlir unmasked.lin > full.mlir || exit 1
  >         lower baseline || exit 1
  >         PATH="$PWD/native-isa:$PATH" cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} -O1 -DSIGNED_ARITHMETIC -DARITHMETIC=2 -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c11 -Wall -Wextra -Werror -pedantic "$fixtures/checked_record_arithmetic.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o observed > build.log 2>&1 || { cat build.log; exit 1; }
  >         ./observed 2> observed.err && test "$(grep -c '^linea: integer overflow at ' observed.err)" = 10 || { cat observed.err; exit 1; }
  >     done
  > fi

The observer rejects writes from a failed packet and a cursor that skips
the scalar iterations of that packet.

  $ linea emit-mlir "$fixtures/checked_record_arithmetic.lin" > full.mlir
  $ for mutation in commit resume; do
  >     lower "$mutation" || exit 1
  >     cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} -O3 -DARITHMETIC=0 -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c11 -Wall -Wextra -Werror -pedantic "$fixtures/checked_record_arithmetic.c" -x ir observed.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o mutant > build.log 2>&1 || { cat build.log; exit 1; }
  >     status=0; ./mutant 2> mutant.err || status=$?
  >     test "$status" = 91 || { echo "$mutation exited $status, expected the observer to reject it"; cat mutant.err; exit 1; }
  > done
