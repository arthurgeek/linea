A user-written loop writes a borrowed view using explicit vector stores.
The runtime prefix fits the view and cannot overwrite any other input or
descriptor during packet execution. A constant array element feeds every
lane through a scalar load and broadcast. A short view keeps the scalar failure.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/borrowed_view.lin"
  $ linea dump-mlir --function=update "$source" > view.mlir
  $ awk -v source=update -v expected=1 -v operation=arith.mulf -f "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/packed_entries.awk" view.mlir
  $ awk '/llvm[.]load .* !llvm.ptr -> f32/{scalar[$1]=1} /vector[.]broadcast .*f32 to vector</ && scalar[$4]{seen=1} END{exit !seen}' view.mlir
  $ grep -q '_slice_fits' view.mlir
  $ grep -q 'arith.cmpi uge' view.mlir
  $ grep -Eq 'llvm[.]store .*alignment = 1 : i64.*vector<' view.mlir
  $ library="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_memory"
  $ linea emit-mlir "$library" > library.mlir
  $ awk '/^  func.func .*std[.]simd;store_partial/{helper=1} /^  }$/{helper=0} helper && /llvm[.]store.*vector</{packed++} END{exit !packed}' library.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$library"
  partial odd guard raw bits retained
  $ sed 's/mem.Vec.filled(18,/mem.Vec.filled(4,/' "$source" > short.lin
  $ sed 's/@simd //g' short.lin > ordinary.lin
  $ for mode in short ordinary; do
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1.lin" > "$1.out" 2> "$1.err"; exit "$?"' sh "$mode" 2>/dev/null; then
  >         echo "$mode accepted a short view"; exit 1
  >     fi
  > done
  $ grep -q 'index out of bounds' short.err
  $ sed 's/short[.]lin/ordinary.lin/g' short.err > normalized.err
  $ cmp ordinary.err normalized.err
  $ sed 's/active <= 17/active <= 8/;s/values\[i\] \*/values[i * 2] */' "$source" > strided.lin
  $ if linea dump-mlir --function=update strided.lin > strided.out 2> strided.err; then exit 1; fi
  $ grep -q 'error\[T-SimdExecution\]' strided.err
