A caller can request the same checked record update for either storage layout.
The AoS version uses the target’s strided access plan. The SoA version
emits contiguous vector loads and stores. Both keep checked packet replay.

  $ source="$LINEA_ROOT/tests/arrays/columnar/simd_over_record_fields.lin"
  $ linea dump-mlir --function=advance "$source" > advance.mlir
  $ if grep -q '_lane_pointer' advance.mlir; then
  >     grep -q 'vector.insert' advance.mlir && grep -q 'vector.extract' advance.mlir &&
  >     ! grep -Eq 'masked[.](gather|scatter)' advance.mlir
  > else
  >     grep -q 'llvm.intr.masked.gather.*vector<' advance.mlir &&
  >     grep -q 'llvm.intr.masked.scatter.*vector<' advance.mlir
  > fi
  $ grep -q 'llvm.load.*vector<.*xf32>' advance.mlir
  $ grep -q 'llvm.store.*vector<.*xf32>' advance.mlir
  $ grep -c 'scf.while' advance.mlir
  2

The position packets canonicalize each stored sum. The intermediate
products flow only into additions and need no NaN bit repair.

  $ linea dump-mlir --benchmarks --function=integrate_position "$LINEA_ROOT/examples/soa_particles.lin" > position.mlir
  $ grep -Ec 'arith[.]cmpf uno.* : vector<[0-9]+xf32>' position.mlir
  6

The contiguous temperature loop can use the target's packet interleave.
The strided record loop and checked replay keep their original packet loops.

  $ LINEA_REAL_TARGET_PLAN=$(command -v linea-target-plan); export LINEA_REAL_TARGET_PLAN
  $ mkdir packet-planner
  $ cat > packet-planner/linea-target-plan <<'SH'
  > #!/bin/sh
  > tee target-request.json | "$LINEA_REAL_TARGET_PLAN" | sed -E "s/\"max_interleave\":[0-9]+/\"max_interleave\":$LINEA_TEST_INTERLEAVE/g; s/\"scalar_affine\":false/\"scalar_affine\":true/g"
  > SH
  $ chmod +x packet-planner/linea-target-plan
  $ LINEA_TEST_INTERLEAVE=1 PATH="$PWD/packet-planner:$PATH" linea dump-mlir --benchmarks --function=cool "$LINEA_ROOT/examples/soa_particles.lin" > single-packet.mlir
  $ ! grep -q 'loop_annotation.*unroll' single-packet.mlir
  $ LINEA_TEST_INTERLEAVE=2; export LINEA_TEST_INTERLEAVE
  $ PATH="$PWD/packet-planner:$PATH" linea dump-mlir --benchmarks --function=integrate_position "$LINEA_ROOT/examples/soa_particles.lin" > grouped.mlir
  $ grep -q '"op":"affine_store_pair"' target-request.json
  $ grep -q 'vector.shuffle' grouped.mlir
  $ grep -q 'llvm.store.*_lane_pointer.* : vector<2xf32>' grouped.mlir
  $ PATH="$PWD/packet-planner:$PATH" linea dump-mlir --benchmarks --function=cool "$LINEA_ROOT/examples/soa_particles.lin" > temperature.mlir
  $ grep -c 'loop_annotation = #llvm.loop_annotation<unroll = <count = 2 : i32>>' temperature.mlir
  1
  $ PATH="$PWD/packet-planner:$PATH" linea dump-mlir --function=advance "$source" > checked.mlir
  $ ! grep -q '"op":"affine_store_pair"' target-request.json
  $ ! grep -q 'loop_annotation.*unroll' checked.mlir

Both requests work independently of the automatic LLVM vectorizers.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ no-vectorizers/cc -### -O3 -S -x ir /dev/null > vectorizer-options.log 2>&1
  $ grep -q '"-cc1"' vectorizer-options.log
  $ ! grep -Eq '"-vectorize-(loops|slp)"' vectorizer-options.log
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O1 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -Oz "$source"

Grouped stores preserve a read of the earlier write and leave neighbouring
fields alone even when the fields are assigned in reverse layout order.

  $ grouped_source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/adjacent_record_stores.lin"
  $ PATH="$PWD/packet-planner:$PATH" linea dump-mlir --function=update "$grouped_source" > grouped-values.mlir
  $ grep -q 'vector.shuffle' grouped-values.mlir
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$grouped_source"

Two grouped writes to the same fields preserve the intermediate value in a
separate field. The bit oracle checks that arithmetic canonicalizes NaNs
and later copies preserve their original bits.

  $ staged_bits="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/staged_record_bits.lin"
  $ PATH="$PWD/packet-planner:$PATH" linea dump-mlir --function=update "$staged_bits" > staged-bits.mlir
  $ grep -q 'vector.shuffle' staged-bits.mlir
  $ grep -Eq 'arith[.]cmpf uno.* : vector<[0-9]+xf32>' staged-bits.mlir
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$staged_bits"
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$staged_bits"

A shifted write overlapping the following iteration cannot use that scheduling.

  $ sed -e 's/UInt64(0)[.][.]11/UInt64(0)..10/g' -e 's/samples\[i\][.]second = samples\[i\][.]first/samples[i + 1].second = samples[i].first/' "$staged_bits" > cross-row.lin
  $ if linea dump-mlir --function=update cross-row.lin > cross-row.mlir 2> cross-row.err; then exit 1; fi
  $ grep -q 'these iterations access storage independently' cross-row.err

The unrolled traversal preserves the packet remainder and the scalar tail.

  $ tail_source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/contiguous_packet_tail.lin"
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea dump-mlir --function=scale "$tail_source" > tail.mlir
  $ grep -q 'loop_annotation.*unroll.*count = 2' tail.mlir
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$tail_source"

Short contiguous multi-input loops delegate unrolling to LLVM. Long loops
retain the target's bounded packet count. Both preserve separately rounded
arithmetic, signed zero, canonical NaNs and the odd tail.

  $ affine_source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/contiguous_affine.lin"
  $ LINEA_TEST_INTERLEAVE=1 PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea build --check-storage -O3 --keep "$affine_source" -o affine-single
  $ ! grep -Eq 'llvm[.]loop[.]unroll[.](enable|count)' affine-single.ll
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea build --check-storage -O3 --keep "$affine_source" -o affine-short
  $ grep -Fq '!"llvm.loop.unroll.enable"' affine-short.ll
  $ ! grep -Fq '!"llvm.loop.unroll.count"' affine-short.ll
  $ ./affine-short
  $ sed 's/= 29$/= 2049/' "$affine_source" > affine-long.lin
  $ PATH="$PWD/packet-planner:$PWD/no-vectorizers:$PATH" linea build --check-storage -O3 --keep affine-long.lin -o affine-long
  $ grep -Fq '!"llvm.loop.unroll.count", i32 2' affine-long.ll
  $ ! grep -Fq '!"llvm.loop.unroll.enable"' affine-long.ll
  $ ./affine-long

A checked failure in either layout reports the scalar update's overflow.

  $ sed 's/age = 9/age = UInt64.max/' "$source" > overflow-aos.lin
  $ sed -e 's/advance(\&ordinary)/advance(\&first_layout)/' -e 's/advance(\&columnar)/advance(\&ordinary)/' -e 's/advance(\&first_layout)/advance(\&columnar)/' overflow-aos.lin > overflow-soa.lin
  $ for mode in aos soa; do
  >     status=0
  >     PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O1 "overflow-$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >     test "$status" -eq 134 || exit 1
  >     grep -q 'linea: integer overflow' "$mode.err" || exit 1
  > done

An overflow in a later lane reports the same source failure as the scalar
columnar loop. On targets that split a four-lane packet across two integer
vectors, this places the failure in the second integer vector.

  $ awk '{ sub(/age = UInt64[.]max/, "age = 9"); print; if (/seed\[1\][.]signal/) print "    seed[2].age = bench.black_box(UInt64.max)" }' overflow-soa.lin > later-lane.lin
  $ sed -e 's/@simd //g' later-lane.lin > scalar-lane.lin
  $ for mode in later-lane scalar-lane; do
  >     status=0
  >     PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >     test "$status" -eq 134 || exit 1
  >     grep -q 'linea: integer overflow' "$mode.err" || exit 1
  > done
  $ sed 's/later-lane[.]lin/scalar-lane.lin/g' later-lane.err > normalized.err
  $ cmp scalar-lane.err normalized.err

The same mixed-width planner applies to separate ordinary arrays. The
checked addition, float conversion and scalar tail preserve exact results.

  $ arrays="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/mixed_width_arrays.lin"
  $ linea dump-mlir --function=compute "$arrays" > arrays.mlir
  $ grep -Eq 'arith.uitofp.* : vector<[0-9]+xi64> to vector<[0-9]+xf32>' arrays.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$arrays"
