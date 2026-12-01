A requested loop reads a borrowed slice and writes an ordinary array layout.
Packed reads use the descriptor's extent. A short slice reports the same
failure and source location as the ordinary loop.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/borrowed_slice.lin"
  $ linea dump-mlir --function=collect "$source" > slice.mlir
  $ awk -v source=collect -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" slice.mlir
  $ grep -q '_slice_fits' slice.mlir
  $ linea emit-mlir "$source" > full.mlir
  $ awk '/^  func.func .*std[.]simd;load_partial/{helper=1} /^  }$/{helper=0} helper && /llvm[.]load.*vector</{packed++} END{exit !packed}' full.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ sed 's/let array: @simd \[Float32; 17\].*/let array: [Float32; 3] = bench.black_box([Float32(1.0), 2.0, 3.0])/' "$source" > short.lin
  $ sed 's/@simd //g' short.lin > ordinary.lin
  $ for mode in short ordinary; do
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null; then
  >         echo "$mode accepted a short slice"; exit 1
  >     fi
  > done
  $ grep -q 'index out of bounds' short.err
  $ sed 's/short[.]lin/ordinary.lin/g' short.err > normalized.err
  $ cmp ordinary.err normalized.err
