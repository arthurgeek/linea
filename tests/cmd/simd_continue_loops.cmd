Indexed, lending and counted loops preserve lane-local continue paths.
Each lane reaches one backedge. The conditional writes combine into one masked
store per body, and an early continue preserves the value written before it.

  $ source="$LINEA_ROOT/tests/codegen/simd_continue_loops.lin"
  $ linea emit-mlir "$source" > continued.mlir
  $ awk '/^  func.func.*lin[.];(indexed|lending|counted).*simd/{selected=1; stores=0; bodies++} selected && /llvm[.]intr[.]masked[.]store/{stores++} /^  }$/ && selected{if (stores != 1) wrong=1; selected=0} END{exit (bodies != 3 || wrong)}' continued.mlir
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
