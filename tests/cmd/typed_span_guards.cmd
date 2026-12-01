Typed span indexing checks the element index and the byte extent. Those
guards already bound the scaled offset and the end of the element.

  $ cat > indexed.lin <<'LIN'
  > import std.env
  > import std.mem
  > fn pick(values: mem.Slice[[UInt8; 4]], index: UInt64) -> [UInt8; 4] {
  >     copy(values[index])
  > }
  > fn write(inout values: mem.View[UInt32], index: UInt64) {
  >     values[index] = 9
  > }
  > fn main() -> UInt8 {
  >     let pixels: [[UInt8; 4]; 2] = [[1, 2, 3, 4], [5, 6, 7, 8]]
  >     let index = if env.args().at(1) == .Some("read") {
  >         UInt64(2)
  >     } else {
  >         UInt64(1)
  >     }
  >     let result = pick(pixels.as_slice(), index)
  >     let position = if env.args().at(1) == .Some("write") {
  >         UInt64(2)
  >     } else {
  >         UInt64(1)
  >     }
  >     defer var words = mem.Vec.filled(2, UInt32(0)).unwrap()
  >     var fill = inout [position] |inout left: mem.View[UInt32], inout _right: mem.View[UInt32]| {
  >         write(&left, position)
  >     }
  >     &words.split(2, &fill)
  >     if result == [UInt8(5), 6, 7, 8] && words[0] == 0 && words[1] == 9 {
  >         0
  >     } else {
  >         1
  >     }
  > }
  > LIN
  $ linea dump-mlir --function=pick indexed.lin > read.mlir
  $ test "$(grep -c 'call @linea_trap(' read.mlir)" -eq 2
  $ linea dump-mlir --function=write indexed.lin > write.mlir
  $ test "$(grep -c 'call @linea_trap(' write.mlir)" -eq 3
  $ for mode in -O0 -O3; do
  >     linea run --check-storage "$mode" indexed.lin || exit 1
  >     for operation in read write; do
  >         if sh -c 'linea run --check-storage "$1" indexed.lin -- "$2" > runtime.log 2>&1; exit "$?"' sh "$mode" "$operation" 2>/dev/null; then exit 1; fi
  >         grep -q 'index out of bounds' runtime.log || { cat runtime.log; exit 1; }
  >     done
  > done
