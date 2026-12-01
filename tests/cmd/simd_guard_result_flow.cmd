A qualified condition contributes to indexed writes in ordinary selection
loops. Library and user-defined selection request the same downstream
computation, while the ordinary call keeps its own specialization.

  $ linea emit-mlir "$LINEA_ROOT/tests/codegen/simd_guard_result_flow.lin" > guards.mlir
  $ awk '/^  func.func.*lin[.];main"/{main=1} /^  }$/{main=0} main && /func.call.*lin[.];double/{calls++; name=$2; sub(/[(].*$/, "", name); if (/[$][0-9]+simd\[/) {qualified++; packed[name]++}} END{for (name in packed) if (packed[name]==2) shared++; exit !(calls==3 && qualified==2 && shared==1)}' guards.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_guard_result_flow.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_guard_result_flow.lin"
