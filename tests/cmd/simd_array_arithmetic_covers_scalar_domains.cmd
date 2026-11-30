Ordinary source functions provide the same array ABI for all ten numeric scalar
types. Qualified calls compute explicit vector packets with exact extents and
scalar alignment. Runtime arguments seed inputs checked against scalar references.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_array_arithmetic"
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_array_arithmetic.awk"
  $ linea emit-mlir "$source" > lowered
  $ awk -f "$checker" "$source/expected.tsv" lowered
  116 arithmetic shapes and eight float chains select distinct scalar and vector bodies
  packet extents, scalar alignment, strict NaNs, checked commits and result snapshots verified
  $ mlir-opt lowered -o /dev/null
  $ reject() { if awk -f "$checker" "$source/expected.tsv" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/s/arith.addf/arith.subf/' lowered > wrong-operation
  $ reject wrong-operation wrong-source-opcode
  wrong-source-opcode rejected
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/ { /llvm.load.*vector</s/alignment = 4/alignment = 16/; }' lowered > wrong-alignment
  $ reject wrong-alignment overstated-vector-alignment
  overstated-vector-alignment rejected
  $ sed '/^  func.func.*add_f32\[4\].*simd/,/^  }$/s/arith.cmpf uno/arith.cmpf oeq/' lowered > wrong-nan
  $ reject wrong-nan missing-unordered-nan-check
  missing-unordered-nan-check rejected
  $ sed '/^  func.func.*mul_f32\[5\].*simd/,/^  }$/ { /_packets = arith.constant/s/constant [0-9][0-9]*/constant 999999/; }' lowered > wrong-extent
  $ reject wrong-extent out-of-range-packet
  out-of-range-packet rejected
  $ sed '/^  func.func.*add_i8\[16\].*simd/,/^  }$/s/vector.reduction <or>/vector.reduction <and>/' lowered > wrong-reduction
  $ reject wrong-reduction missing-any-lane-failure-reduction
  missing-any-lane-failure-reduction rejected
  $ sed '/^  func.func.*add_i8\[16\].*simd/,/^  }$/s/scf.if %l1_valid/scf.if %l1_true/' lowered > bypassed-guard
  $ mlir-opt bypassed-guard -o /dev/null
  $ reject bypassed-guard unconditional-packet-commit
  unconditional-packet-commit rejected
  $ sed '/^  func.func.*chain_f32\[33\].*simd/,/^  }$/s/arith.mulf/arith.subf/' lowered > broken-chain
  $ reject broken-chain missing-source-chain-multiply
  missing-source-chain-multiply rejected
  $ sed '/^  func.func.*chain_f32\[33\].*simd/,/^  }$/ { /llvm.intr.memcpy.*%sret/d; }' lowered > broken-snapshot
  $ reject broken-snapshot missing-return-snapshot
  missing-return-snapshot rejected
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
