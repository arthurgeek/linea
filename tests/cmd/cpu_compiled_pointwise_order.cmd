The first element reaches the second callable before the next element
reaches the first. Unary and binary compiled expressions trap at the same
source location as their corresponding composed eager operations. A separate
zip followed by a map reaches the competing overflow first.

  $ cat > ordered.lin <<'END'
  > import std.env
  > import std.tensor
  > fn increment(value: UInt64) -> UInt64 {
  >     value + 1
  > }
  > fn quotient(value: UInt64) -> UInt64 {
  >     4 / (value - 1)
  > }
  > fn composed(value: UInt64) -> UInt64 {
  >     quotient(increment(value))
  > }
  > fn add(left: UInt64, right: UInt64) -> UInt64 {
  >     left + right
  > }
  > fn composed_pair(left: UInt64, right: UInt64) -> UInt64 {
  >     quotient(add(left, right))
  > }
  > fn main() -> UInt8 {
  >     defer let source = tensor.from_slice_typed([UInt64(0), UInt64.max].as_slice(), [UInt64(2)]).unwrap()
  >     defer let ones = tensor.from_slice_typed([UInt64(1), 1].as_slice(), [UInt64(2)]).unwrap()
  >     let mode = env.args().at(1)
  >     let outcome = if mode == .Some("chain") {
  >         tensor.compile_pointwise_chain[UInt64, UInt64, UInt64](increment, quotient).run(source)
  >     } else if mode == .Some("zip") {
  >         tensor.compile_zip_map[UInt64, UInt64, UInt64, UInt64](add, quotient).run(source, ones)
  >     } else if mode == .Some("eager_zip") {
  >         source.zip_to(ones, composed_pair)
  >     } else if mode == .Some("split_zip") {
  >         defer let paired = source.zip_to(ones, add).unwrap()
  >         paired.map_to(quotient)
  >     } else {
  >         source.map_to(composed)
  >     }
  >     defer let result = outcome.unwrap()
  >     if result.values()[0] == 0 {
  >         0
  >     } else {
  >         1
  >     }
  > }
  > END
  $ for opt in 0 3; do
  >     linea build --check-storage "-O$opt" ordered.lin -o ordered || exit 1
  >     for mode in chain eager zip eager_zip; do
  >         status=0
  >         sh -c './ordered "$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >         test "$status" = 134 && grep -q '^linea: division by zero at ' "$mode.err" || { cat "$mode.err"; exit 1; }
  >     done
  >     cmp eager.err chain.err || exit 1
  >     cmp eager_zip.err zip.err || exit 1
  >     status=0
  >     sh -c './ordered split_zip > split_zip.out 2> split_zip.err; exit "$?"' 2>/dev/null || status=$?
  >     test "$status" = 134 && grep -q '^linea: integer overflow at ' split_zip.err || { cat split_zip.err; exit 1; }
  > done
