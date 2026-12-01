The installed helper receives the compilation target probed through CC.
The same source uses the vector width returned for each target before LLVM
runs any automatic vectorization. Both targets also legalize a requested
divergent loop with checked integer arithmetic to assembly.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ LINEA_REAL_TARGET_PLAN=$(command -v linea-target-plan); export LINEA_REAL_TARGET_PLAN
  $ mkdir cross-tools
  $ cat > cross-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target "$LINEA_TEST_TRIPLE" "$LINEA_TEST_CPU" -fno-vectorize -fno-slp-vectorize "$@"
  > WRAPPER
  $ cat > cross-tools/linea-target-plan <<'WRAPPER'
  > #!/bin/sh
  > "$LINEA_REAL_TARGET_PLAN" > "$LINEA_TEST_REPLY" || exit
  > cat "$LINEA_TEST_REPLY"
  > WRAPPER
  $ chmod +x cross-tools/cc cross-tools/linea-target-plan
  $ source="$LINEA_ROOT/examples/simd_arrays.lin"
  $ divergent="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/divergent_checked.lin"
  $ for variant in arm x86; do
  >     case "$variant" in
  >         arm) triple=aarch64-unknown-linux-gnu; cpu=-mcpu=generic; feature=+neon;;
  >         x86) triple=x86_64-unknown-linux-gnu; cpu=-march=haswell; feature=+avx2;;
  >     esac
  >     LINEA_TEST_TRIPLE="$triple" LINEA_TEST_CPU="$cpu" LINEA_TEST_REPLY="$PWD/$variant.json" PATH="$PWD/cross-tools:$PATH" \
  >         linea dump-mlir --benchmarks --function=transform "$source" > "$variant.mlir" || exit 1
  >     grep -Fq "\"triple\":\"$triple\"" "$variant.json" || exit 1
  >     grep -Fq "$feature" "$variant.json" || exit 1
  >     width=$(awk -F '"minimum_lanes":' 'NF == 2 { sub(/[^0-9].*$/, "", $2); print $2 }' "$variant.json")
  >     test "$width" -ge 2 || exit 1
  >     grep -E "arith[.]mulf .*vector<${width}xf32>" "$variant.mlir" > /dev/null || exit 1
  >     awk -F '"target_identity":"' 'NF == 2 { split($2, fields, "\""); print fields[1] }' "$variant.json" > "$variant.identity"
  >     test -s "$variant.identity" || exit 1
  >     LINEA_TEST_TRIPLE="$triple" LINEA_TEST_CPU="$cpu" LINEA_TEST_REPLY="$PWD/$variant.divergent.json" PATH="$PWD/cross-tools:$PATH" \
  >         linea dump-asm -O3 --scope=all --detail=full "$divergent" > "$variant-divergent.s" || exit 1
  >     grep -Fq "\"triple\":\"$triple\"" "$variant.divergent.json" || exit 1
  >     test -s "$variant-divergent.s" || exit 1
  > done
  $ ! cmp -s arm.identity x86.identity
