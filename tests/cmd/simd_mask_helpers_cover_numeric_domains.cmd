One source program checks all ten numeric domains, independent scalar lane
oracles, unchanged inputs, integer endpoints and floating selected raw bits.
The pre-LLVM gate follows actual source calls and checks exact predicate types,
Bool byte conversion, ordinary controls and exact logical extents.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_domains > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT/tests/cmd/fixtures/simd_mask_packets.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_domains.awk "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_domains/expected.tsv lowered
  numeric mask helper operation/type/count rows checked: 86
  plain source controls and packed predicates retain exact extents
  $ mask_checker="$LINEA_ROOT/tests/cmd/fixtures/simd_mask_domains.awk"; mask_shapes="$LINEA_ROOT/tests/cmd/fixtures/simd_mask_domains/expected.tsv"
  $ reject_mask() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT/tests/cmd/fixtures/simd_mask_packets.awk" -f "$mask_checker" "$mask_shapes" "$1" > actual 2>&1; then cat actual; echo "mask checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/^  func.func.*less\[Int8,17\].*simd/,/^  }$/s/arith.cmpi slt/arith.cmpi ult/' lowered > wrong-signed-mask
  $ reject_mask wrong-signed-mask wrong-signed-mask-predicate
  wrong-signed-mask-predicate rejected
  $ sed '/^  func.func.*equal\[Float32,5\].*simd/,/^  }$/ { s/_cleanup = arith.constant [0-9][0-9]*/_cleanup = arith.constant 0/; }' lowered > missing-mask-tail
  $ reject_mask missing-mask-tail wrong-scalar-tail-start
  wrong-scalar-tail-start rejected
  $ sed '/^  func.func.*equal\[Float32,5\].*simd/,/^  }$/s/arith.extui/arith.extsi/' lowered > wrong-mask-storage
  $ reject_mask wrong-mask-storage wrong-Bool-storage-width
  wrong-Bool-storage-width rejected
  $ sed '/^  func.func.*select\[Float64,3\].*simd/,/^  }$/s/ {loop_annotation = #llvm.loop_annotation<vectorize = <disable = false>>}//' lowered > tensor-mask-selection
  $ reject_mask tensor-mask-selection tensor-is-not-vector-selection
  tensor-is-not-vector-selection rejected
  $ sed -E '/func.call/s/equal\[Float32,5\]\$[0-9]+simd\[[01]*\][^"]*/equal[Float32,5]/' lowered > wrong-mask-target
  $ reject_mask wrong-mask-target wrong-mask-source-call-target
  wrong-mask-source-call-target rejected
  $ sed '/^  func.func.*equal\[Float32,5\].*simd/s/;equal/;unrelated_equal/' lowered > unrelated-mask
  $ reject_mask unrelated-mask missing-required-mask-source-body
  missing-required-mask-source-body rejected
  $ mlir-opt lowered -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_domains
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_mask_domains
