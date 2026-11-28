Heap-backed SIMD arrays retain exact byte extents at a guard page. Inspection
asserts actual vector operations; native executions exercise both unoptimized
and optimized loads against the checked allocator's protected boundary.

  $ linea emit-mlir "$LINEA_ROOT"/tests/simd/vector_odd_width_guard_ending.lin > lowered
  $ awk -f "$LINEA_ROOT"/tests/cmd/fixtures/simd_array_guard_width.awk lowered
  Float32 uses exactly three elements with scalar alignment
  Float64 uses exactly two plus one elements with scalar alignment
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/simd/vector_odd_width_guard_ending.lin
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/simd/vector_odd_width_guard_ending.lin
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_array_guard_width.awk"
  $ reject() { if awk -f "$checker" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed 's/vector<3xf32>/vector<4xf32>/g' lowered > rounded-width
  $ reject rounded-width rounded-read-width
  rounded-read-width rejected
  $ sed '/arith.addf/s/arith.addf/arith.mulf/' lowered > wrong-operation
  $ reject wrong-operation replaced-addition
  replaced-addition rejected
  $ sed 's/alignment = 4 : i64/alignment = 16 : i64/g' lowered > wrong-alignment
  $ reject wrong-alignment hardware-alignment-on-scalar-storage
  hardware-alignment-on-scalar-storage rejected
