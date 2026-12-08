Hex decoding delegates full blocks to the runtime byte classifier. A rejected
block still reports its first bad digit before odd length or allocation.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/hex_digit_blocks.lin"
  $ linea emit-mlir "$source" > full.mlir
  $ awk '/^  func.func .*std[.]mem;hex_digit_prefix/ {prefix=1} /^  }$/ {prefix=0} prefix && /func.call.*linea_hex_digit_prefix/ {calls=1} END {exit !calls}' full.mlir
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"
