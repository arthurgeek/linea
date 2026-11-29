An unchanged source library uses the same ordinary array operations for all ten
numeric scalar types. Source qualification selects width-free scalar semantic loops before
LLVM optimisation, retaining exact logical extents. Inputs come from the
runtime argument count; each lane is compared against independent scalar work.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_arithmetic > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_arithmetic.awk "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_arithmetic/expected.tsv lowered
  116 source arithmetic shapes select ordinary/plain and width-free requested bodies
  logical extents, scalar alignment, strict NaNs and ordered integer guard IR verified
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_float_recipes.awk lowered
  8 source float chains retain strict scalar SSA, logical extents and final snapshots
  $ recipe_checker="$LINEA_ROOT/tests/cmd/fixtures/simd_float_recipes.awk"
  $ reject_recipe() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$recipe_checker" "$1" > actual 2>&1; then cat actual; echo "recipe checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/^  func.func.*chain_f32\[33\].*simd/,/^  }$/s/arith.mulf/arith.subf/' lowered > broken-chain
  $ reject_recipe broken-chain missing-source-chain-multiply
  missing-source-chain-multiply rejected
  $ sed '/^  func.func.*chain_f64\[17\].*simd/,/^  }$/s/ {loop_annotation = #llvm.loop_annotation<vectorize = <disable = false>>}//' lowered > tensor-chain
  $ reject_recipe tensor-chain tensor-is-not-a-vector-chain
  tensor-is-not-a-vector-chain rejected
  $ sed '/^  func.func.*chain_f32\[33\].*simd/,/^  }$/ { /llvm.intr.memcpy.*%sret/d; }' lowered > streaming-chain
  $ reject_recipe streaming-chain missing-return-snapshot
  missing-return-snapshot rejected
  $ sed '/^  func.func.*wide_f32\[33\]/,/^  }$/s/chain_f32\[33\]\$21simd\[10\]/chain_f32[33]/' lowered > wrong-chain-target
  $ reject_recipe wrong-chain-target wrong-source-chain-call-target
  wrong-source-chain-call-target rejected
  $ sed '/^  func.func.*chain_f32\[33\].*simd/s/chain_f32/unrelated_chain_f32/' lowered > unrelated-chain
  $ reject_recipe unrelated-chain missing-required-source-chain-body
  missing-required-source-chain-body rejected
  $ sed '/^  func.func.*chain_f64\[17\].*simd/,/^  }$/ { /llvm.store.*: f64,/d; }' lowered > truncated-chain
  $ reject_recipe truncated-chain missing-source-chain-tail-store
  missing-source-chain-tail-store rejected
  $ mlir-opt lowered -o /dev/null
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_array_arithmetic.awk"; shapes="$LINEA_ROOT/tests/cmd/fixtures/simd_array_arithmetic/expected.tsv"
  $ reject() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" "$shapes" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/s/arith.addf/arith.subf/' lowered > wrong-operation
  $ reject wrong-operation wrong-source-opcode
  wrong-source-opcode rejected
  $ sed '/^  func.func.*add_i8\[16\].*simd/,/^  }$/ { /arith.addi/s/: i16/: i8/; }' lowered > wrong-widening
  $ reject wrong-widening wrong-integer-compute-width
  wrong-integer-compute-width rejected
  $ sed '/^  func.func.*mul_f32\[5\].*simd/,/^  }$/ { /llvm.store.*: f32,/d; }' lowered > missing-tail
  $ reject missing-tail missing-exact-tail-store
  missing-exact-tail-store rejected
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/ { /llvm.load/s/alignment = 4/alignment = 16/; }' lowered > wrong-alignment
  $ reject wrong-alignment overstated-vector-alignment
  overstated-vector-alignment rejected
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/s/arith.cmpf uno/arith.cmpf oeq/' lowered > wrong-nan
  $ reject wrong-nan missing-unordered-nan-check
  missing-unordered-nan-check rejected
  $ sed '/^  func.func.*div_i8\[16\].*simd/,/^  }$/ { /arith.andi.*: i1/d; }' lowered > missing-and
  $ reject missing-and missing-vector-overflow-mask
  missing-vector-overflow-mask rejected
  $ sed '/^  func.func.*div_i8\[16\].*simd/,/^  }$/s/arith.minui/arith.maxui/' lowered > wrong-first-lane
  $ reject wrong-first-lane wrong-first-invalid-lane-reduction
  wrong-first-invalid-lane-reduction rejected
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/ { /arith.addf/s/: f32/: tensor<4xf32>/; }' lowered > wrong-type-form
  $ reject wrong-type-form tensor-is-not-vector-arithmetic
  tensor-is-not-vector-arithmetic rejected
  $ sed '/^  func.func.*add_i8\[16\].*simd/,/^  }$/s/cf.cond_br %k1, \^t1, \^c1/cf.br ^c1/' lowered > bypassed-guard
  $ mlir-opt bypassed-guard -o /dev/null
  $ reject bypassed-guard bypassed-complete-validation-guard
  bypassed-complete-validation-guard rejected
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_arithmetic
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_arithmetic
