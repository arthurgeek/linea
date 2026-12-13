CPU tensor matrix products trap on both multiplication and accumulation
overflow. Both paths retain checked arithmetic under optimization.

  $ cat > multiply.lin <<'END'
  > import std.tensor
  > fn main() -> UInt8 {
  >     defer let left = tensor.from_slice_typed([UInt64.max, 0].as_slice(), [UInt64(1), 2]).unwrap()
  >     defer let right = tensor.from_slice_typed([UInt64(2), 1].as_slice(), [UInt64(2), 1]).unwrap()
  >     defer let product = left.matmul(right).unwrap()
  >     if product.values()[0] == 0 { 0 } else { 1 }
  > }
  > END
  $ sed 's/UInt64.max, 0/UInt64.max, 1/; s/UInt64(2), 1/UInt64(1), 1/' multiply.lin > addition.lin
  $ grep -Fq "[UInt64.max, 1].as_slice()" addition.lin && grep -Fq "[UInt64(1), 1].as_slice()" addition.lin
  $ for opt in 0 3; do
  >     for stage in multiply addition; do
  >         linea build --check-storage "-O$opt" "$stage.lin" -o "$stage" || exit
  >         status=0
  >         sh -c './"$1" > result.out 2> result.err; exit "$?"' sh "$stage" 2>/dev/null || status=$?
  >         test "$status" = 134 && grep -q '^linea: integer overflow at ' result.err || { cat result.err; exit 1; }
  >     done
  > done
