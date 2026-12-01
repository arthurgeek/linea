Masks produced by library and user-defined comparisons request the same
downstream selection. The ordinary call remains a separate specialization.

  $ linea emit-mlir "$LINEA_ROOT/tests/codegen/simd_result_flow.lin" > masks.mlir
  $ awk '/^  func.func.*lin[.];main"/{main=1} /^  }$/{main=0} main && /func.call.*lin[.]std[.]simd;select\[Float32,4\]/{calls++; name=$2; sub(/[(].*$/, "", name); if (/[$][0-9]+simd\[/) {packed[name]++; qualified++}} END{for (name in packed) if (packed[name]==2) shared++; exit !(calls==3 && qualified==2 && shared==1)}' masks.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O0 "$LINEA_ROOT/tests/codegen/simd_result_flow.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run -O3 "$LINEA_ROOT/tests/codegen/simd_result_flow.lin"
