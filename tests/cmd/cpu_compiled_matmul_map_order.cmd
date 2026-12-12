The fused epilogue consumes the first rounded cell before the next cell's
contraction, even across a batch boundary. The standalone eager map reports
the same epilogue failure when all contractions complete.

  $ cat > ordered.lin <<'END'
  > import std.env
  > import std.tensor
  > fn reciprocal(value: UInt64) -> UInt64 {
  >     1 / value
  > }
  > fn main() -> UInt8 {
  >     let multiplier = if env.args().at(2) == .Some("competing") {
  >         UInt64(2)
  >     } else {
  >         UInt64(1)
  >     }
  >     if env.args().at(1) == .Some("batched") {
  >         let compiled = tensor.compile_matmul_map[UInt64, UInt64](reciprocal)
  >         defer let left = tensor.from_slice_typed([UInt64(0), UInt64.max].as_slice(), [UInt64(2), 1, 1]).unwrap()
  >         defer let right = tensor.from_slice_typed([multiplier, multiplier].as_slice(), [UInt64(2), 1, 1]).unwrap()
  >         defer let result = compiled.run_batched(left, right).unwrap()
  >         return UInt8(result.values()[0])
  >     }
  >     defer let left = tensor.from_slice_typed([UInt64(0), UInt64.max].as_slice(), [UInt64(2), 1]).unwrap()
  >     defer let right = tensor.from_slice_typed([multiplier].as_slice(), [UInt64(1), 1]).unwrap()
  >     defer let result = if env.args().at(1) == .Some("compiled") {
  >         tensor.compile_matmul_map[UInt64, UInt64](reciprocal).run(left, right).unwrap()
  >     } else {
  >         defer let product = left.matmul(right).unwrap()
  >         product.map_to(reciprocal).unwrap()
  >     }
  >     UInt8(result.values()[0])
  > }
  > END
  $ for opt in 0 3; do
  >     linea build --check-storage "-O$opt" ordered.lin -o ordered || exit 1
  >     for mode in compiled eager; do
  >         status=0
  >         sh -c './ordered "$1" mapper > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >         test "$status" = 134 && grep -q '^linea: division by zero at ' "$mode.err" || { cat "$mode.err"; exit 1; }
  >     done
  >     cmp eager.err compiled.err || exit 1
  >     status=0
  >     sh -c './ordered compiled competing > competing.out 2> competing.err; exit "$?"' sh 2>/dev/null || status=$?
  >     test "$status" = 134 && cmp compiled.err competing.err || { cat competing.err; exit 1; }
  >     status=0
  >     sh -c './ordered batched competing > batched.out 2> batched.err; exit "$?"' sh 2>/dev/null || status=$?
  >     test "$status" = 134 && cmp compiled.err batched.err || { cat batched.err; exit 1; }
  >     status=0
  >     sh -c './ordered eager competing > eager-competing.out 2> eager-competing.err; exit "$?"' sh 2>/dev/null || status=$?
  >     test "$status" = 134 && grep -q '^linea: integer overflow at ' eager-competing.err || { cat eager-competing.err; exit 1; }
  > done
