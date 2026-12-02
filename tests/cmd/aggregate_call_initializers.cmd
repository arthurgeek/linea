An internal call can construct a fresh local directly. An assignment still
reads the old value throughout the call, even when that value is the target.

  $ cat > initialize.lin <<'LIN'
  > fn make(input: [UInt64; 4]) -> [UInt64; 4] {
  >     [input[1], input[2], input[3], input[0] + 1]
  > }
  > fn initialize(input: [UInt64; 4]) -> UInt64 {
  >     let result = make(input)
  >     result[0] + result[3]
  > }
  > fn update() -> UInt64 {
  >     var values: [UInt64; 4] = [20, 30, 40, 50]
  >     values = make(values)
  >     values[0] + values[3]
  > }
  > fn main() -> UInt8 {
  >     let input: [UInt64; 4] = [20, 30, 40, 50]
  >     if initialize(input) == 51 && update() == 51 { 0 } else { 1 }
  > }
  > LIN
  $ linea dump-mlir --function=initialize initialize.lin > initialize.mlir
  $ grep -Eq 'call @source[.]make[(]%s[0-9]+,' initialize.mlir
  $ ! grep -q 'llvm.intr.memcpy' initialize.mlir
  $ linea dump-mlir --function=update initialize.lin > update.mlir
  $ grep -Eq 'call @source[.]make[(]%rs[0-9]+,' update.mlir
  $ linea run -O0 --check-storage initialize.lin
  $ linea run -O3 --check-storage initialize.lin
