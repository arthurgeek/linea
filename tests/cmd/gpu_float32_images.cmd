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
  > done
  $ grep -q 'OpExecutionMode .* DenormPreserve 32' preserve.dis
  $ if grep -q 'OpExecutionMode .* DenormPreserve 32' guarded.dis; then exit 1; fi
