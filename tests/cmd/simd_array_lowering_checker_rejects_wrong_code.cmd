These synthetic inputs test only the source-MLIR checker. They cannot establish
that a source program actually selects SIMD lowering.

  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_array_lowering.awk"; input="$LINEA_ROOT/tests/cmd/fixtures/simd_array_lowering_checker.mlir"
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" "$input"
  ordinary source call selects scalar multiplication
  qualified source call selects width-free logical-four multiplication
  $ reject() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/%vector_product =/d' "$input" > missing-operation
  $ reject missing-operation missing-vector-operation
  missing-vector-operation rejected
  $ sed '/%vector_product =/s/arith.mulf/arith.addf/' "$input" > wrong-operation
  $ reject wrong-operation replaced-vector-operation
  replaced-vector-operation rejected
  $ sed '/limit = arith.constant/s/4 : index/2 : index/' "$input" > wrong-shape
  $ reject wrong-shape wrong-vector-shape
  wrong-vector-shape rejected
  $ sed '/%vector_product =/s/: f32/: tensor<4xf32>/' "$input" > tensor-operation
  $ reject tensor-operation tensor-is-not-vector
  tensor-is-not-vector rejected
  $ sed '/%vector_product =/d' "$input" > unrelated-vector
  $ reject unrelated-vector unrelated-vector-cannot-substitute
  unrelated-vector-cannot-substitute rejected
  $ sed '/func.call.*simd/s/array_kernel;multiply/array_kernel;wrong/' "$input" > wrong-target
  $ reject wrong-target wrong-source-call-target
  wrong-source-call-target rejected
  $ sed '/^  func.func.*simd\[/,/^  }$/d' "$input" > missing-body
  $ reject missing-body missing-vector-body
  missing-vector-body rejected
  $ sed 's/multiply[$]21simd\[10\]/multiply_unrelated/g' "$input" > wrong-family
  $ reject wrong-family different-function-with-same-prefix
  different-function-with-same-prefix rejected
  $ sed '/%vector_product =/s@^@// @' "$input" > comment-spoof
  $ reject comment-spoof comment-cannot-supply-operation
  comment-cannot-supply-operation rejected

The arithmetic, exact input loads, canonical result and final copy must form
one live def-use chain. Both mutants below remain verifier-valid MLIR.

  $ sed 's/llvm.store %canonical,/llvm.store %quiet,/' "$input" > wrong-stored-value
  $ mlir-opt wrong-stored-value -o /dev/null
  $ reject wrong-stored-value wrong-stored-canonical-result
  wrong-stored-canonical-result rejected
  $ sed 's/arith.mulf %a, %b/arith.mulf %a, %a/' "$input" > wrong-input-value
  $ mlir-opt wrong-input-value -o /dev/null
  $ reject wrong-input-value unused-second-array-input
  unused-second-array-input rejected
  $ sed 's/%bytes = arith.constant 16/%bytes = arith.constant 8/' "$input" > truncated-snapshot
  $ mlir-opt truncated-snapshot -o /dev/null
  $ reject truncated-snapshot truncated-final-result-snapshot
  truncated-final-result-snapshot rejected

  $ sed 's/memcpy"(%out, %temporary/memcpy"(%left, %temporary/' "$input" > wrong-copy-destination
  $ mlir-opt wrong-copy-destination -o /dev/null
  $ reject wrong-copy-destination missing-canonical-result-publication
  missing-canonical-result-publication rejected
