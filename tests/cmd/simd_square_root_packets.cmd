A proven contiguous square-root map uses one complete interval, including
an odd final element. The shifted subrange writes only its exact extent.
Incoming mutable destinations require a disjointness guard.
Predicated helper calls keep the general packet path.

  $ source="$LINEA_ROOT/tests/codegen/simd_float64_sqrt.lin"
  $ linea dump-llvm -O3 --scope=all "$source" > optimized.ll
  $ grep -q 'call void @linea_math_sqrt_packet(.*i64 17)' optimized.ll
  $ test "$(grep -c 'call void @linea_math_sqrt_packet(.*i64 12)' optimized.ll)" -ge 2
  $ grep -q 'ptrtoint ptr' optimized.ll
  $ grep 'call void @linea_math_sqrt_packet(' optimized.ll | grep -v 'i64 17)' | grep -vq 'i64 12)'
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"
