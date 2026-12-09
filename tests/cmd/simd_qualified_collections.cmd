A growable vector's explicit request follows the views lent by split and
the read-only range returned by subspan. Both kernels use ordinary signatures.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/qualified_record_range.lin"
  $ cp "$source" ordinary.lin
  $ sed 's/@simd mem.Vec/@soa @simd mem.Vec/' "$source" > columnar.lin
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ for layout in ordinary columnar; do
  >     linea dump-mir --function=update "$layout.lin" > "$layout-update.mir" && grep -q '^@simd loop ' "$layout-update.mir" || exit
  >     linea dump-mir --function=bits "$layout.lin" > "$layout-bits.mir" && grep -q '^@simd loop ' "$layout-bits.mir" || exit
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$layout.lin" || exit
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$layout.lin" || exit
  > done
  $ grep -Fq 'local $0 View[Reading]' ordinary-update.mir
  $ grep -Fq 'local $0 @soa View[Reading]' columnar-update.mir
  $ grep -Fq 'local $0 Slice[Reading]' ordinary-bits.mir
  $ grep -Fq 'local $0 @soa Slice[Reading]' columnar-bits.mir

Physical layout alone leaves the same columnar loops ordinary.

  $ sed 's/@simd //g' columnar.lin > storage-only.lin
  $ linea dump-mir --function=update storage-only.lin > storage-only.mir
  $ grep -Fq 'local $0 @soa View[Reading]' storage-only.mir
  $ ! grep -q '^@simd loop ' storage-only.mir

An applied alias of the collection can carry the same written request.

  $ awk '/^fn main/ { print "alias Readings[T] = mem.Vec[T]"; print "" } { sub(/@simd mem[.]Vec\[Reading\]/, "@simd Readings[Reading]"); print }' ordinary.lin > named.lin
  $ linea dump-mir --function=update named.lin > named.mir
  $ grep -q '^@simd loop ' named.mir

A known function can request execution on its declared view independently of
the caller's vector.

  $ sed 's/@simd //g; s/inout rows: mem[.]View/inout rows: @simd mem.View/' ordinary.lin > view.lin
  $ linea dump-mir --function=update view.lin > view.mir
  $ grep -q '^@simd loop ' view.mir

The caller can also run a kernel directly on the vector. Both an unallocated
vector and a reserved vector with no live rows execute zero packets.

  $ for layout in ordinary columnar; do
  >     awk '/^fn update/ { sub(/mem[.]View/, "mem.Vec") } /    defer var rows/ || /    &rows[.]reserve/ { print; print "    update(&rows, 2.0)"; next } /    var write =/ { skip = 1; next } /    &rows[.]split/ { print "    update(&rows, scale)"; skip = 0; next } !skip { sub(/rows\[0\][.]signal != 0[.]0/, "rows[0].signal != 0.5"); print }' "$layout.lin" > "$layout-owned.lin"
  >     linea dump-mlir --function=update "$layout-owned.lin" > "$layout-owned.mlir" && grep -Eq 'arith[.]mulf .* : vector<[0-9]+xf32>' "$layout-owned.mlir" || exit
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$layout-owned.lin" || exit
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$layout-owned.lin" || exit
  > done

Spare capacity does not authorize a SIMD access beyond the live rows.

  $ for layout in ordinary columnar; do
  >     awk '/    update\(&rows, 2[.]0\)/ { next } { sub(/\.\.rows[.]length\(\) \{/, "..(rows.length() + 1) {"); print }' "$layout-owned.lin" > "$layout-overrun.lin"
  >     sed 's/@simd //g' "$layout-overrun.lin" > "$layout-reference.lin"
  >     for mode in overrun reference; do
  >         if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$layout-$mode" 2>/dev/null; then
  >             echo "$layout-$mode accepted an out-of-bounds row"; exit 1
  >         fi
  >     done
  >     grep -q 'index out of bounds' "$layout-overrun.err" || exit
  >     sed 's/-overrun[.]lin/-reference.lin/g' "$layout-overrun.err" > "$layout-normalized.err"
  >     cmp "$layout-reference.err" "$layout-normalized.err" || exit
  > done
