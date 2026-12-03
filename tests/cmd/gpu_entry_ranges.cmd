A bounded loop with a proved Float32 lattice can check its input range once.
A backedge that skips the counter update cannot use the same proof.

  $ for name in bounded unchecked_backedge; do
  >   linea dump-mlir --target=gpu --stage=image --gpu-profile=guarded-fma --function="$name" "$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_entry_ranges.lin" > "$name.dis" || exit
  > done
  $ grep -q 'OpName .* "linea_range_dev' bounded.dis
  $ awk '/^ *%linea_range_dev[^ ]* = OpFunction / { body = 1 } /OpFunctionEnd/ { body = 0 } body && /OpFunctionCall .*%linea_(guarded|replay)_/ { bad = 1 } body && /OpFunctionCall .*%linea_native_f32_mul/ { native = 1 } END { exit (bad || !native) }' bounded.dis
  $ if grep -q 'OpName .* "linea_range_dev' unchecked_backedge.dis; then exit 1; fi
