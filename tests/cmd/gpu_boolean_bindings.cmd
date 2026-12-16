A wide tensor kernel accepts a Boolean mask as a 32-bit storage binding
and decodes it to a logical Boolean before calling ordinary Linea code.

  $ cp "$LINEA_ROOT/tests/cmd/fixtures/gpu_bool_wide.fixture" mask.lin
  $ linea build -O3 --keep mask.lin -o mask
  $ set -- mask.gpu-*_zip.spv; test "$#" -eq 1 && test -f "$1"
  $ spirv-val --target-env vulkan1.1 "$1"
  $ spirv-dis "$1" > mask.dis
  $ grep -q 'OpCapability Int64' mask.dis
  $ grep -Eq 'OpINotEqual %bool .* %uint_0' mask.dis
  $ if grep -Eq 'OpCapability (Int8|StorageBuffer8BitAccess)' mask.dis; then exit 1; fi
