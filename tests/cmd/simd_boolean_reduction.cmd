Qualified Boolean reductions consume packed byte storage and normalize each
lane before reducing it. An equivalent user loop qualifies as well. A loop
that tests a fixed lane keeps that behavior.

  $ linea emit-mlir "$LINEA_ROOT/tests/codegen/simd_boolean_reduction.lin" > boolean-reduction.mlir
  $ grep -Eq 'vector[.]reduction <and>, .*vector<5xi1> into i1' boolean-reduction.mlir
  $ grep -Eq 'vector[.]reduction <or>, .*vector<5xi1> into i1' boolean-reduction.mlir
  $ grep -Eq 'llvm[.]load .*vector<5xi8>' boolean-reduction.mlir
  $ awk '/^  func.func .*lin[.];every/{scan=1} /^  }$/{scan=0} scan && /vector[.]reduction <and>/{found=1} END{exit !found}' boolean-reduction.mlir
  $ awk '/^  func.func .*lin[.];any/{scan=1} /^  }$/{scan=0} scan && /vector[.]reduction/{exit 1}' boolean-reduction.mlir
  $ mlir-opt boolean-reduction.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$LINEA_ROOT/tests/codegen/simd_boolean_reduction.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$LINEA_ROOT/tests/codegen/simd_boolean_reduction.lin"
