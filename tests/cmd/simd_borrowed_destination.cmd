A complete numerical producer can receive a guarded borrowed destination
through its ordinary result ABI. A checked prefix commits its exact byte
extent after the complete producer, including any failures in its tail.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/borrowed_destination.lin"
  $ linea dump-mlir --function=copy_full "$source" > full.mlir
  $ grep -Eq 'func[.]call @source[.]produce[^ (]*[(]%direct_target,' full.mlir
  $ grep -q 'cf[.]cond_br .*\^direct_result, \^private_result' full.mlir
  $ linea dump-mlir --function=copy_prefix "$source" > prefix.mlir
  $ grep -Eq 'llvm[.]intr[.]memcpy.*%copied_bytes' prefix.mlir
  $ if grep -q '%direct_target' prefix.mlir; then exit 1; fi
  $ linea dump-mlir --function=copy_observed "$source" > observed.mlir
  $ grep -Eq 'llvm[.]intr[.]memcpy.*%copied_bytes' observed.mlir
  $ if grep -q '%direct_target' observed.mlir; then exit 1; fi
  $ for function in copy_edited copy_after copy_intervening; do
  >   linea dump-mlir --function="$function" "$source" > private.mlir
  >   grep -Eq 'llvm[.]intr[.]memcpy.*%copied_bytes' private.mlir || exit 1
  >   if grep -q '%direct_target' private.mlir; then exit 1; fi
  > done
  $ linea dump-mlir --function=produce "$source" > producer.mlir
  $ if grep -Eq 'func[.]call @.*filled' producer.mlir; then exit 1; fi
  $ linea dump-mlir --function=joined "$source" > joined.mlir
  $ grep -Eq '%s[0-9]+ = llvm.getelementptr %s[0-9]+\[%z[0-9]+\]' joined.mlir
  $ cp "$source" borrowed-packed.lin
  $ sed 's/@simd //g' "$source" > borrowed-scalar.lin
  $ for mode in packed scalar; do
  >   linea build --check-storage -O3 "borrowed-$mode.lin" -o "$mode" || exit 1
  >   "./$mode" || exit 1
  > done
  $ for argument in short short-full far bad-tail bad-seed-before bad-seed-after bad-after bad-intervening; do
  >   for mode in packed scalar; do
  >     if sh -c '"./$1" "--$2" 2> "$1.err"' sh "$mode" "$argument" 2>/dev/null; then exit 1; fi
  >   done
  >   sed 's/borrowed-packed[.]lin/borrowed-scalar.lin/g' packed.err > normalized.err
  >   cmp scalar.err normalized.err || exit 1
  >   case "$argument" in
  >     short*|far) grep -q 'index out of bounds' packed.err || exit 1 ;;
  >     *) grep -q 'value out of range' packed.err || exit 1 ;;
  >   esac
  > done


A nested inline field stays inside its private frame slot. An initializer
which only reads and writes that slot can be omitted before a full write.

  $ cat > nested-initializer.lin <<'LIN'
  > struct Inner { value: Float32 }
  > struct Scratch { inner: Inner }
  > fn initialize(value: Float32) -> [Float32; 16] {
  >     var scratch = Scratch { inner = Inner { value = 0.0 } }
  >     scratch.inner.value = value
  >     [scratch.inner.value, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
  >      0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
  > }
  > fn overwrite(real: [Float32; 16], bias: Float32) -> [Float32; 16] {
  >     var results = initialize(bias)
  >     for ordinal in UInt64(0)..16 {
  >         results[ordinal] = real[ordinal] * real[ordinal] + bias
  >     }
  >     results
  > }
  > fn main() -> UInt8 {
  >     let axis: @simd [Float32; 16] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
  >                                      0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
  >     let result = overwrite(axis, 0.25)
  >     for ordinal in UInt64(0)..16 {
  >         if result[ordinal] != 0.25 { return 1 }
  >     }
  >     0
  > }
  > LIN
  $ linea dump-mlir --function=overwrite nested-initializer.lin > nested-initializer.mlir
  $ grep -q 'vector.broadcast' nested-initializer.mlir
  $ ! grep -q 'func.call @source.initialize' nested-initializer.mlir
  $ sed 's/@simd //g' nested-initializer.lin > nested-scalar.lin
  $ for mode in nested-initializer nested-scalar; do
  >   for opt in 0 3; do
  >     linea run "-O$opt" --check-storage "$mode.lin" || exit 1
  >   done
  > done

Native callers sweep byte offsets across both overlap boundaries, including
identical, adjacent, disjoint and unaligned ranges. Each call checks the
selected path and the whole backing allocation against a separately rounded
oracle for boundary and seeded Float32 bit patterns.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ for packed in 0 1; do
  >   mode=scalar; test "$packed" = 0 || mode=packed
  >   linea emit-mlir "borrowed-$mode.lin" > complete.mlir || exit 1
  >   awk -v packed="$packed" -f "$fixtures/borrowed_destination_guard.awk" complete.mlir > guarded.mlir || exit 1
  >   mlir-opt guarded.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o guarded.llvm || exit 1
  >   mlir-translate --mlir-to-llvmir guarded.llvm -o guarded.ll || exit 1
  >   for opt in 0 3; do
  >     cc ${LINEA_SANITIZE:+-fsanitize=$LINEA_SANITIZE} "-O$opt" -DPACKED="$packed" -fno-vectorize -fno-slp-vectorize -Wno-override-module -std=c99 -Wall -Wextra -Werror -pedantic "$fixtures/borrowed_destination_guard.c" -x ir guarded.ll -x none "$LINEA_RUNTIME" -lpthread -lm -o guarded > build.log 2>&1 || { cat build.log; exit 1; }
  >     ./guarded || exit 1
  >   done
  > done
