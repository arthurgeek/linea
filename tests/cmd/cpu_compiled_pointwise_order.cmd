The first element reaches the second callable before the next element
reaches the first. The compiled chain and a composed eager map trap in
the same place.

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
  > fn main() -> UInt8 {
  >     defer let source = tensor.from_slice_typed([UInt64(0), UInt64.max].as_slice(), [UInt64(2)]).unwrap()
  >     let outcome = if env.args().at(1) == .Some("chain") {
  >         tensor.compile_pointwise_chain[UInt64, UInt64, UInt64](increment, quotient).run(source)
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
  >     for mode in chain eager; do
  >         status=0
  >         sh -c './ordered "$1" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >         test "$status" = 134 && grep -q '^linea: division by zero at ' "$mode.err" || { cat "$mode.err"; exit 1; }
  >     done
  >     cmp eager.err chain.err || exit 1
  > done
