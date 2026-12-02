An ordinary counted loop can check two storage ranges before processing any
elements. Numeric conversion and lookup checks remain inside the loop.

  $ cat > slots.lin <<'EOF'
  > import std.mem
  > fn lookup(table: [UInt32; 4], index: UInt64) -> UInt32 {
  >     table[index]
  > }
  > fn fill(inout target: mem.Vec[UInt32], source: mem.Vec[Float32], table: [UInt32; 4], count: UInt64) {
  >     for i in UInt64(0)..count {
  >         target[i] = lookup(table, UInt64(source[i]))
  >     }
  > }
  > fn main() -> UInt8 {
  >     defer let source: mem.Vec[Float32] = mem.Vec.from_fn(64, |i| Float32(i % 4)).unwrap()
  >     defer var target: mem.Vec[UInt32] = mem.Vec.from_fn(64, |_i| UInt32(0)).unwrap()
  >     fill(&target, source, [1, 2, 4, 8], 64)
  >     if target[0] == 1 && target[63] == 8 { 0 } else { 1 }
  > }
  > EOF
  $ linea run --check-storage -O3 slots.lin
  $ linea dump-mlir --function=fill slots.lin > fill.mlir
  $ grep -q 'cf.cond_br %slot_fast' fill.mlir
  $ sed 's/\[1, 2, 4, 8\], 64)/[1, 2, 4, 8], 65)/' slots.lin > short.lin
  $ if sh -c 'linea run --check-storage -O3 short.lin > short.out 2> short.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -Fq 'index out of bounds' short.err
  $ sed 's/Float32(i % 4)/Float32(i + 4)/' slots.lin > bad-lookup.lin
  $ if sh -c 'linea run --check-storage -O3 bad-lookup.lin > bad-lookup.out 2> bad-lookup.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -Eq 'index out of bounds at .*bad-lookup.lin:3:' bad-lookup.err
  $ sed '/for i in UInt64(0)\.\.count {/a\
  >         \&target.reserve(128).unwrap()' slots.lin > grows.lin
  $ linea dump-mlir --function=fill grows.lin > grows.mlir
  $ if grep -q 'cf.cond_br %slot_fast' grows.mlir; then exit 1; fi
