The compiled reduction folds the first lane before mapping the second
lane. With no competing fold failure, its mapper reports the same
overflow as the eager mapper.

  $ cat > ordered.lin <<'END'
  > import std.env
  > import std.mem
  > import std.tensor
  > fn shifted(value: UInt64) -> UInt64 {
  >     if value == 0 {
  >         0
  >     } else {
  >         value + 1
  >     }
  > }
  > fn divide(left: UInt64, right: UInt64) -> UInt64 {
  >     left / right
  > }
  > fn main() -> UInt8 {
  >     var values: [UInt64; 65] = mem.filled(1)
  >     values[1] = UInt64.max
  >     if env.args().at(2) == .Some("competing") {
  >         values[64] = 0
  >     }
  >     defer let source = tensor.from_slice_typed(values.as_slice(), [UInt64(65)]).unwrap()
  >     defer let result = if env.args().at(1) == .Some("compiled") {
  >         tensor.compile_map_reduce[UInt64, UInt64](shifted, divide).run(source, 1).unwrap()
  >     } else {
  >         defer let mapped = source.map_to(shifted).unwrap()
  >         mapped.reduce(1, divide).unwrap()
  >     }
  >     UInt8(result.values()[0])
  > }
  > END
  $ for opt in 0 3; do
  >     linea build --check-storage "-O$opt" ordered.lin -o ordered || exit 1
  >     for mode in compiled eager; do
  >         status=0
  >         sh -c './ordered "$1" mapper > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null || status=$?
  >         test "$status" = 134 && grep -q '^linea: integer overflow at ' "$mode.err" || { cat "$mode.err"; exit 1; }
  >     done
  >     cmp eager.err compiled.err || exit 1
  >     status=0
  >     sh -c './ordered compiled competing > competing.out 2> competing.err; exit "$?"' sh 2>/dev/null || status=$?
  >     test "$status" = 134 && grep -q '^linea: division by zero at ' competing.err || { cat competing.err; exit 1; }
  > done
