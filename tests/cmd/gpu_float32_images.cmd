A compiled Float32 multiply embeds a portable fallback and capability-selected
native images. Every native entry requests its numerical controls, and the
two hardware profiles differ in their subnormal guarantee.

  $ linea build -O3 --keep "$LINEA_ROOT/tests/cmd/fixtures/inspection_half_device.lin" -o half
  $ for profile in guarded preserve; do
  >     set -- half.gpu-*."$profile".spv
  >     test "$#" -eq 1 && test -f "$1" || exit 1
  >     spirv-dis "$1" -o "$profile.dis" || exit 1
  >     grep -q 'OpFMul ' "$profile.dis" || exit 1
  >     grep -q 'OpExecutionMode .* RoundingModeRTE 32' "$profile.dis" || exit 1
  >     grep -q 'OpExecutionMode .* SignedZeroInfNanPreserve 32' "$profile.dis" || exit 1
  >     grep -q 'OpDecorate .* NoContraction' "$profile.dis" || exit 1
  >     grep -q 'OpExecutionMode %linea_map LocalSize 64 1 1' "$profile.dis" || exit 1
  >     grep -q 'OpExecutionMode %linea_map_32 LocalSize 32 1 1' "$profile.dis" || exit 1
  >     grep -q 'OpExecutionMode %linea_map_128 LocalSize 128 1 1' "$profile.dis" || exit 1
  >     for entry in linea_map linea_map_32 linea_map_128; do
  >         grep -q "OpExecutionMode %$entry RoundingModeRTE 32" "$profile.dis" || exit 1
  >         grep -q "OpExecutionMode %$entry SignedZeroInfNanPreserve 32" "$profile.dis" || exit 1
  >     done
  > done
  $ grep -q 'OpExecutionMode .* DenormPreserve 32' preserve.dis
  $ if grep -q 'OpExecutionMode .* DenormPreserve 32' guarded.dis; then exit 1; fi
