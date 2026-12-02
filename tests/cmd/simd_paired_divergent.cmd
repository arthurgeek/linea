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
  $ grep -Eq 'vector.reduction <or>.*vector<[0-9]+xi32>' pair.mlir
  $ mkdir arm-tools
  $ cat > arm-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target aarch64-unknown-linux-gnu -mcpu=neoverse-n1 "$@"
  > WRAPPER
  $ chmod +x arm-tools/cc
  $ PATH="$PWD/arm-tools:$PATH" linea emit-mlir "$fixtures/paired_bounded.lin" > arm-pair.mlir
  $ grep -Eq 'vector.reduction <maxui>.*vector<[0-9]+xi32>' arm-pair.mlir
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
  $ test "$(grep -Ec '%pair_counter_next = arith[.]addi .* : i32$' bounded.mlir)" -eq 1
  $ test "$(grep -Ec '%pair_counter_in_range = arith[.]cmpi ult, .* : i32$' bounded.mlir)" -eq 1
  $ test "$(grep -Ec '%p[01]_lane_rounds_next = arith[.]subi .* : vector<[0-9]+xi32>$' bounded.mlir)" -eq 2
  $ grep -Eq '%pair_counter_in_range = arith[.]cmpi ult, %div_test[0-9]+,' bounded.mlir

A proven even number of steps can check packet activity every second step.
Odd bounds retain a single step so a lane cannot pass the uniform limit.

  $ grep -Eq '%pair_counter_next_second = arith[.]addi %pair_counter_next, .* : i32$' bounded.mlir
  $ test "$(grep -Ec '%p[01]_lane_rounds_next_second = arith[.]subi %p[01]_lane_rounds_next,' bounded.mlir)" -eq 2
  $ sed 's/64[.]0/63.0/' "$fixtures/paired_bounded.lin" > odd-bound.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir odd-bound.lin > odd-bound.mlir
  $ ! grep -q '%pair_counter_next_second' odd-bound.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 odd-bound.lin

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
  $ ! grep -q '%pair_counter_next' half.mlir
  $ sed 's/var round = Float32(0\.0)/var round = Float32(65.0)/' "$fixtures/paired_bounded.lin" > empty.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir empty.lin > empty.mlir
  $ grep -Eq '%pair_counter_next = arith[.]addi .* : i32$' empty.mlir
  $ sed 's/^    round$/    round + 10.0/' "$fixtures/paired_bounded.lin" > expression.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir expression.lin > expression.mlir
  $ grep -Eq '%pair_counter_next = arith[.]addf .* : f32$' expression.mlir
  $ ! grep -q '_lane_rounds_next' expression.mlir
  $ grep -Eq '%pair_counter_in_range = arith[.]cmpf olt, %div_body[0-9]+,' expression.mlir
  $ sed -e 's/x += 1\.0/x += round + 1.0/' -e 's/var round = Float32(0\.0)/var round = Float32(8.0)/' "$fixtures/paired_bounded.lin" > observed.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir observed.lin > observed.mlir
  $ grep -Eq '%pair_counter_snapshot = arith[.]uitofp %div_body[0-9]+ : i32 to f32$' observed.mlir
  $ grep -Eq '%pair_counter_snapshot_second = arith[.]uitofp %pair_counter_next : i32 to f32$' observed.mlir
  $ sed 's/var round = Float32(0\.0)/var round = Float32(-0.0)/' "$fixtures/paired_bounded.lin" > signed-zero.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir signed-zero.lin > signed-zero.mlir
  $ ! grep -q '_lane_rounds_next' signed-zero.mlir
  $ sed 's/Float32/Float64/g' "$fixtures/paired_bounded.lin" > bounded-f64.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir bounded-f64.lin > bounded-f64.mlir
  $ test "$(grep -Ec '%p[01]_lane_rounds_next = arith[.]subi .* : vector<[0-9]+xi64>$' bounded-f64.mlir)" -eq 2
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$fixtures/paired_bounded.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$fixtures/paired_bounded.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 exact.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 over.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 empty.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 expression.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 observed.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 signed-zero.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 bounded-f64.lin

Each lane that enters a bounded step increments before either exit or
backedge. The false limit guard finishes lanes without another increment.
A helper that can exit on both sides of its increment retains general
floating-point result selection.

  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir "$fixtures/paired_post_step.lin" > post-step.mlir
  $ test "$(grep -Ec '%p[01]_lane_rounds_next = arith[.]subi [^,]+, %div_body[0-9]+ : vector<[0-9]+xi32>$' post-step.mlir)" -eq 2
  $ ! grep -q '%pair_remaining = arith.subi' post-step.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$fixtures/paired_post_step.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$fixtures/paired_post_step.lin"
  $ sed -e 's/values\[index\] = if index % 3 == 0 {/values[index] = if index < 8 { 20.0 } else if index % 3 == 0 {/' -e 's/packed\[0\] == 64.0/packed[0] == 1.0/' -e 's/packed\[1\] == 16.0/packed[1] == 1.0/' "$fixtures/paired_post_step.lin" > inactive-second-step.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 inactive-second-step.lin
  $ sed -e 's/^        x += 1.0$/        if x == 15.0 { return round }\
  >         x += 1.0/' -e 's/packed\[20\] == 1.0/packed[20] == 0.0/' "$fixtures/paired_post_step.lin" > mixed-step.lin
  $ PATH="$PWD/cross-tools:$PATH" linea emit-mlir mixed-step.lin > mixed-step.mlir
  $ ! grep -q '_lane_rounds_next' mixed-step.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 mixed-step.lin
