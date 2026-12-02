An exclusive unsigned range starting at zero can walk a scalar counter.
The dynamic upper bound is evaluated once and continue still advances it.

  $ cat > range.lin <<'EOF'
  > fn upper(inout calls: UInt64, count: UInt64) -> UInt64 {
  >     calls += 1
  >     count
  > }
  > fn sum(inout calls: UInt64, count: UInt64) -> UInt64 {
  >     var total = UInt64(0)
  >     for i in UInt64(0)..upper(&calls, count) {
  >         if i == 1 { continue }
  >         if i == 4 { break }
  >         total += i
  >     }
  >     total
  > }
  > fn endpoints() -> Bool {
  >     var count = UInt64(0)
  >     for i in 0..UInt8(255) {
  >         if i == 255 { return false }
  >         count += 1
  >     }
  >     var reverse = UInt64(0)
  >     for i in UInt8(3)..0 { reverse = reverse * 10 + UInt64(i) }
  >     var inclusive = UInt64(0)
  >     for i in UInt8(0)..=2 { inclusive = inclusive * 10 + UInt64(i + 1) }
  >     count == 255 && reverse == 321 && inclusive == 123
  > }
  > fn main() -> UInt8 {
  >     var calls = UInt64(0)
  >     if sum(&calls, 0) == 0 && sum(&calls, 8) == 5 && calls == 2 && endpoints() { 0 } else { 1 }
  > }
  > EOF
  $ linea run -O3 range.lin
  $ linea dump-mlir --function=sum range.lin > range.mlir
  $ ! grep -E 'func.call .*next' range.mlir
