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
  $ linea dump-mlir --function=produce "$source" > producer.mlir
  $ if grep -Eq 'func[.]call @.*filled' producer.mlir; then exit 1; fi
  $ linea dump-mlir --function=joined "$source" > joined.mlir
  $ grep -Eq '%s[0-9]+ = llvm.getelementptr %s[0-9]+\[%z[0-9]+\]' joined.mlir
  $ linea run --check-storage -O3 "$source"
  $ cp "$source" borrowed-packed.lin
  $ sed 's/@simd //g' "$source" > borrowed-scalar.lin
  $ for argument in short bad-tail; do
  >   for mode in packed scalar; do
  >     if sh -c 'linea run --check-storage -O3 "borrowed-$1.lin" -- "--$2" 2> "$1.err"' sh "$mode" "$argument" 2>/dev/null; then exit 1; fi
  >   done
  >   sed 's/borrowed-packed[.]lin/borrowed-scalar.lin/g' packed.err > normalized.err
  >   cmp scalar.err normalized.err || exit 1
  >   if test "$argument" = short; then
  >     grep -q 'index out of bounds' packed.err || exit 1
  >   else
  >     grep -q 'value out of range' packed.err || exit 1
  >   fi
  > done
