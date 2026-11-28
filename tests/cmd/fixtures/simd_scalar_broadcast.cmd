Ordinary array signatures retain scalar broadcasts in both operand positions.
Noncommutative operations check ordering, and five elements require an exact tail.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_scalar_broadcast > broadcast.mlir
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_scalar_broadcast.awk"
  $ awk -f "$checker" broadcast.mlir
  scalar/array division broadcasts the left operand with an exact tail
  array/scalar subtraction broadcasts the right operand with an exact tail
  $ mlir-opt broadcast.mlir -o /dev/null
  $ reject() { if awk -f "$checker" "$1" > actual 2>&1; then cat actual; return 1; fi; echo "$2 rejected"; }
  $ sed -E 's/(arith.divf )([^,]+), ([^ ]+) : vector/\1\3, \2 : vector/' broadcast.mlir > reversed-division
  $ reject reversed-division reversed-scalar-division
  reversed-scalar-division rejected
  $ sed -E 's/(arith.subf )([^,]+), ([^ ]+) : vector/\1\3, \2 : vector/' broadcast.mlir > reversed-subtraction
  $ reject reversed-subtraction reversed-scalar-subtraction
  reversed-scalar-subtraction rejected
  $ sed 's/vector<1xf32>/vector<4xf32>/g' broadcast.mlir > rounded-tail
  $ reject rounded-tail rounded-up-tail
  rounded-up-tail rejected
  $ sed '/: f32/s/arith.divf/arith.subf/' broadcast.mlir > wrong-scalar-operation
  $ reject wrong-scalar-operation wrong-scalar-operation
  wrong-scalar-operation rejected
  $ awk '/ = vector[.]broadcast / { split($0, fields, / = /); name = fields[1]; sub(/^[ \t]*%/, "", name); print "    %unrelated_" name " = arith.constant 0.000000e+00 : f32"; sub(/vector[.]broadcast %[[:alnum:]_.]+ /, "vector.broadcast %unrelated_" name " ") } { print }' broadcast.mlir > wrong-broadcast
  $ mlir-opt wrong-broadcast -o /dev/null
  $ reject wrong-broadcast unrelated-broadcast-source
  unrelated-broadcast-source rejected
  $ sed 's/%a1: !llvm[.]ptr)/%a1: !llvm.ptr, %mode: i1)/' broadcast.mlir > hidden-mode-parameter
  $ reject hidden-mode-parameter hidden-mode-parameter
  hidden-mode-parameter rejected
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_scalar_broadcast
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_scalar_broadcast
