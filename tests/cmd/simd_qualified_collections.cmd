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
