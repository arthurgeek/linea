SIMD square roots share the scalar contract across full vectors, odd tails,
shifted subranges, mutable destinations and predicated helper calls.

  $ source="$LINEA_ROOT/tests/codegen/simd_float64_sqrt.lin"
  $ linea dump-llvm -O3 --scope=all "$source" > optimized.ll
  $ grep -q 'call double @linea_math_sqrt(' optimized.ll
  $ grep -q 'extractelement <[0-9]* x double>' optimized.ll
  $ grep -q 'insertelement <[0-9]* x double>' optimized.ll
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"
