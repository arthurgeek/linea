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

Both requests work independently of the automatic LLVM vectorizers.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O1 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -Oz "$source"

A checked failure in either layout reports the scalar update's overflow.

  $ sed 's/age = 9/age = UInt64.max/' "$source" > overflow-aos.lin
  $ sed -e 's/advance(\&ordinary)/advance(\&first_layout)/' -e 's/advance(\&columnar)/advance(\&ordinary)/' -e 's/advance(\&first_layout)/advance(\&columnar)/' overflow-aos.lin > overflow-soa.lin
  $ for mode in aos soa; do
  >     status=0
  >     PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O1 "overflow-$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >     test "$status" -eq 134 || exit 1
  >     grep -q 'linea: integer overflow' "$mode.err" || exit 1
  > done
