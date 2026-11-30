Indexed, lending and counted loops preserve lane-local continue paths.
Each lane reaches one backedge, and stores after an early continue stay masked.

  $ source="$LINEA_ROOT/tests/codegen/simd_continue_loops.lin"
  $ linea emit-mlir "$source" > continued.mlir
  $ awk '/^  func.func.*lin[.];(indexed|lending|counted).*simd/{selected=1; bodies++} /^  }$/{selected=0} selected && /llvm[.]intr[.]masked[.]store/{stores++} END{exit !(bodies==3 && stores==6)}' continued.mlir
  $ mlir-opt continued.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

Every local-counter backedge must advance by exactly one.

  $ awk '!changed && /index = index \+ 1/{sub(/\+ 1/, "+ 2"); changed=1} {print}' "$source" > uneven.lin
  $ linea emit-mlir uneven.lin > uneven.mlir 2> uneven.err
  [1]
  $ grep -q 'error\[T-SimdExecution\]' uneven.err
