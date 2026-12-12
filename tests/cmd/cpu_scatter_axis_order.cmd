Checked integer scatter accumulates duplicates in input order. The exact
final sum is representable in both cases, but the overflowing prefix fails.

  $ cat > scatter.lin <<'END'
  > import std.env
  > import std.tensor
  > fn main() -> UInt8 {
  >     let updates = if env.args().at(1) == .Some("overflow") {
  >         [Int32.max, Int32(1), -1]
  >     } else {
  >         [Int32.max, Int32(-1), 1]
  >     }
  >     defer let input = tensor.from_slice_typed(updates.as_slice(), [UInt64(3)]).unwrap()
  >     defer let result = input.scatter_add_axis(0, [UInt32(0), 0, 0].as_slice(), 1).unwrap()
  >     if result.values()[0] == Int32.max { 0 } else { 1 }
  > }
  > END
  $ for level in 0 3; do
  >   linea build --check-storage "-O$level" scatter.lin -o scatter || exit 1
  >   ./scatter || exit 1
  >   status=0
  >   sh -c './scatter overflow > actual.out 2> actual.err; exit "$?"' 2>/dev/null || status=$?
  >   test "$status" = 134 && grep -q '^linea: integer overflow at ' actual.err || { cat actual.err; exit 1; }
  > done
