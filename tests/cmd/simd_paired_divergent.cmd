Independent full packets can share a divergent loop on a target that
supports interleaving. The wrapper's early-return condition selects lanes
independently for each packet. Each recurrence still has its own vector state.
The two packets may finish at different times or exhaust the speculation
budget. The original scalar traversal handles replay and the final tail.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir cross-tools
  $ cat > cross-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target x86_64-unknown-linux-gnu -march=haswell "$@"
  > WRAPPER
  $ chmod +x cross-tools/cc
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir "$fixtures/paired_divergent.lin" > pair.mlir
  $ test "$(grep -Ec 'func.call @linea[.]lanes[.].*[.]p2\(' pair.mlir)" -eq 2
  $ grep -Eq '%pair_result:[0-9]+ = scf[.]while' pair.mlir
  $ grep -Eq '%p0_v[0-9]+ = arith[.]subf .* : vector<[0-9]+xf32>' pair.mlir
  $ grep -Eq '%p1_v[0-9]+ = arith[.]subf .* : vector<[0-9]+xf32>' pair.mlir
  $ grep -q '%pair_remaining = arith.subi' pair.mlir
  $ mlir-opt pair.mlir --convert-scf-to-cf --convert-vector-to-llvm --convert-arith-to-llvm --convert-cf-to-llvm --convert-func-to-llvm --reconcile-unrealized-casts -o pair.llvm

  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir "$fixtures/divergent_later_packet.lin" > nested.mlir
  $ ! grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' nested.mlir

  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$fixtures/paired_divergent.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$fixtures/paired_divergent.lin"

An exact floating-point induction can retire all lanes within the fixed
speculation limit. Include the iteration that observes the false guard.

  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir "$fixtures/paired_bounded.lin" > bounded.mlir
  $ grep -Eq '%pair_result:[0-9]+ = scf[.]while' bounded.mlir
  $ ! grep -q '%pair_remaining = arith.subi' bounded.mlir
  $ sed 's/64\.0/16383.0/' "$fixtures/paired_bounded.lin" > exact.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir exact.lin > exact.mlir
  $ grep -Eq '%pair_result:[0-9]+ = scf[.]while' exact.mlir
  $ ! grep -q '%pair_remaining = arith.subi' exact.mlir
  $ sed 's/64\.0/16384.0/' "$fixtures/paired_bounded.lin" > over.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir over.lin > over.mlir
  $ grep -q '%pair_remaining = arith.subi' over.mlir
  $ sed -e 's/64\.0/8192.0/' -e 's/round += 1\.0/round += 0.5/' "$fixtures/paired_bounded.lin" > half.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir half.lin > half.mlir
  $ grep -q '%pair_remaining = arith.subi' half.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$fixtures/paired_bounded.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$fixtures/paired_bounded.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 exact.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 over.lin
