A qualified Boolean array drives conditional memory operations through
ordinary source loops. The library selection and nested user loop use the
same explicit masks and preserve unselected elements and chosen raw bits.
The nested branches update one cell with one masked commit per packet.

  $ linea emit-mlir "$LINEA_ROOT/tests/codegen/simd_conditional_update.lin" > update.mlir
  $ awk '/^  func.func.*lin[.]std[.]simd;select.*simd/{selected=1} /^  }$/{selected=0} selected && /llvm[.]intr[.]masked[.]store/{stores++} END{exit stores!=1}' update.mlir
  $ awk '/^  func.func.*lin[.];update.*simd/{selected=1} /^  }$/{selected=0} selected && /llvm[.]intr[.]masked[.]load/{loads++} selected && /llvm[.]intr[.]masked[.]store/{stores++} END{exit !(loads>=2 && stores==1)}' update.mlir
  $ mlir-opt update.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$LINEA_ROOT/tests/codegen/simd_conditional_update.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$LINEA_ROOT/tests/codegen/simd_conditional_update.lin"

A branch predicate alone does not certify the bounds of an array access.

  $ sed 's/if replacement\[index\] !=/if replacement[index + 1] !=/' "$LINEA_ROOT/tests/codegen/simd_conditional_update.lin" > unproved.lin
  $ linea emit-mlir unproved.lin > unproved.mlir 2> unproved.err
  [1]
  $ grep -q 'error\[T-SimdExecution\]' unproved.err
