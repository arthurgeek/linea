Changing a planner's interleave allowance changes the number of independent
OR accumulators. Each schedule visits the same bytes, including short inputs
and positions on either side of a packet or group boundary.

  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ LINEA_REAL_PLANNER=$(command -v linea-target-plan); export LINEA_REAL_PLANNER
  $ mkdir tools
  $ cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" tools/cc
  $ printf '%s\n' '#!/bin/sh' '"$LINEA_REAL_PLANNER" | sed "s/\"max_interleave\":[0-9][0-9]*/\"max_interleave\":$LINEA_TEST_PACKETS/g"' > tools/linea-target-plan
  $ chmod +x tools/cc tools/linea-target-plan
  $ export PATH="$PWD/tools:$PATH"
  $ source="$LINEA_ROOT/tests/simd/unsigned_or_fold_packets.lin"
  $ for packets in 1 2 4 8; do LINEA_TEST_PACKETS=$packets linea emit-mlir "$source" > "fold-$packets.mlir" || exit; done
  $ ! grep -Eq '_or_group:[0-9]+ = scf.for' fold-1.mlir
  $ for packets in 2 4 8; do grep -Fq "_or_group:$packets = scf.for" "fold-$packets.mlir" || exit; done
  $ for packets in 1 2 4 8; do test "$(grep -Ec 'vector.reduction <or>.*vector<[0-9]+xi8> into i8' "fold-$packets.mlir")" = 1 || exit; done
  $ for packets in 1 2 4 8; do LINEA_TEST_PACKETS=$packets linea run --check-storage -O3 "$source" || exit; done
  $ LINEA_TEST_PACKETS=8 linea run --check-storage -O0 "$source"

The runtime bound must trap before a grouped or scalar read can exceed the
extent. The SIMD call reports the same precondition as the ordinary call.

  $ awk '/^fn flags/ { exit }; { print }' "$source" > bounds.lin
  $ printf '%s\n' 'import std.bench' 'fn main() -> UInt8 {' '    let input: [UInt8; 1025] = mem.filled(0)' '    let qualified: borrow @simd [UInt8; 1025] = borrow input' '    fold(*qualified, bench.black_box(UInt64(1026)), 4)' '}' >> bounds.lin
  $ sed 's/@simd //' bounds.lin > ordinary.lin
  $ for opt in 0 3; do
  >     for mode in bounds ordinary; do
  >         if LINEA_TEST_PACKETS=4 sh -c 'linea run --check-storage "$1" "$2.lin" > "$2.out" 2> "$2.err"; exit "$?"' sh "-O$opt" "$mode" 2>/dev/null; then
  >             echo "$mode accepted an out-of-range input"; exit 1
  >         fi
  >     done
  >     grep -q 'precondition failed' bounds.err || exit 1
  >     sed 's/bounds[.]lin/ordinary.lin/g' bounds.err > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done
