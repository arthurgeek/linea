A checked wide intermediate requires Int64 independently of its storage
bindings. Each converted output fits its original four-byte element type.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_wide_intermediate.lin"
  $ for body in signed unsigned minimum_remainder; do
  >   linea dump-mlir --target=gpu --stage=image --function="$body" "$fixture" > "$body.dis" || exit
  >   grep -q 'OpCapability Int64' "$body.dis" || exit
  >   grep -q 'OpDecorate %_runtimearr_uint ArrayStride 4' "$body.dis" || exit
  >   if grep -Eq 'OpCapability Float64|OpSRem|OpSMod' "$body.dis"; then exit 1; fi
  > done
  $ for body in signed minimum_remainder; do grep -q 'OpSDiv' "$body.dis" || exit; done
  $ grep -q 'OpUMod' unsigned.dis

A wide source check still requires a proof before its operation or conversion
can be emitted without the host trap.

  $ for body in signed_bad unsigned_bad minimum_division_bad; do
  >   if linea dump-mlir --target=gpu --stage=lowered --function="$body" "$fixture" > refused 2>&1; then exit 1; else test "$?" -eq 64 || exit 1; fi
  >   grep -q 'no admitted GPU implementation matches the selected source functions' refused || exit 1
  > done

The host registry requires shader Int64 and advertises three four-byte
bindings for each admitted map.

  $ linea build -O3 --keep "$fixture" -o wide
  $ tag=$(((4 << 48) | (4 << 40) | (4 << 32) | 1024 | 256 | 128 | 16))
  $ test "$(grep -c "%kind = llvm.mlir.constant($tag : i64)" wide.mlir)" -eq 3
