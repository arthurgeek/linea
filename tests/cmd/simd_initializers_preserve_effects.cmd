A full SIMD overwrite still evaluates an initializer that may diverge
or write through a borrowed parameter.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/initializer_effects.lin"
  $ linea dump-mlir --function=overwrite_looping "$source" > loop.mlir
  $ grep -q 'vector.broadcast' loop.mlir
  $ grep -q 'func.call @source.looping(' loop.mlir
  $ linea dump-mlir --function=overwrite_marked "$source" > marked.mlir
  $ grep -q 'vector.broadcast' marked.mlir
  $ grep -q 'func.call @source.marks(' marked.mlir
  $ cp "$source" packed.lin
  $ sed 's/@simd //g' "$source" > scalar.lin
  $ for mode in packed scalar; do
  >   for level in 0 3; do
  >     linea build --check-storage "-O$level" "$mode.lin" -o effect || exit 1
  >     ./effect || exit 1
  >     status=0
  >     timeout 1s ./effect --repeat || status=$?
  >     test "$status" = 124 || exit 1
  >   done
  > done
