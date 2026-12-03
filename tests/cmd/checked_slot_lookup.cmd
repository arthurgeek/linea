Indexed writes and checked lookups preserve bounds and report the first
failure in source order. Negative fractions that truncate to zero are valid
indices.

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
  >     defer let source: mem.Vec[Float32] = mem.Vec.from_fn(64, |i| Float32(i % 4) - 0.5).unwrap()
  >     defer var target: mem.Vec[UInt32] = mem.Vec.from_fn(64, |_i| UInt32(0)).unwrap()
  >     fill(&target, source, [1, 2, 4, 8], 63)
  >     if target[0] == 1 && target[61] == 1 && target[62] == 2 && target[63] == 0 { 0 } else { 1 }
  > }
  > EOF
  $ linea run --check-storage -O0 slots.lin
  $ linea run --check-storage -O3 slots.lin
  $ sed 's/Float32(i % 4) - 0.5/if i % 4 == 0 { Float32(0.0) } else { Float32(i % 4) - 0.5 }/' slots.lin > positive.lin
  $ linea run --check-storage -O3 positive.lin
  $ sed 's/Float32(i % 4) - 0.5/if i < 8 { Float32(i % 4) } else { if i == 8 { Float32.from_bits(2147483648) } else { Float32(i % 4) - 0.5 } }/' slots.lin > mixed.lin
  $ linea run --check-storage -O3 mixed.lin
  $ sed 's/\[1, 2, 4, 8\], 63)/[1, 2, 4, 8], 65)/' slots.lin > short.lin
  $ if sh -c 'linea run --check-storage -O3 short.lin > short.out 2> short.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -Fq 'index out of bounds' short.err
  $ sed 's/Float32(i % 4) - 0.5/if i == 36 { Float32(4.0) } else { if i == 37 { Float32.from_bits(2143289344) } else { Float32(0.0) } }/' slots.lin > bad-lookup.lin
  $ if sh -c 'linea run --check-storage -O3 bad-lookup.lin > bad-lookup.out 2> bad-lookup.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -Eq 'index out of bounds at .*bad-lookup.lin:3:' bad-lookup.err
