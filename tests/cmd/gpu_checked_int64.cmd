The generated endpoint pairs execute only the callables whose arithmetic,
narrowing and addresses are proved. Check the admitted bodies without
requiring a GPU.

  $ fixture="$LINEA_ROOT/runtime/tests/gpu_runtime/numerical_checked_int64.lin"
  $ linea dump-mlir --target=gpu --stage=lowered "$fixture" > checked.mlir
  $ admitted() { grep -Fq "func.func @\"source.$1\"(" checked.mlir; }
  $ for body in signed_add signed_sub signed_mul signed_div_positive signed_div_negative signed_rem_positive signed_rem_negative signed_div_wide signed_rem_wide signed_order unsigned_add unsigned_sub unsigned_mul unsigned_div unsigned_rem unsigned_order signed_narrow unsigned_narrow bounded_index bounded_wide_index; do
  >   admitted "$body" || { echo "missing admitted body $body"; exit 1; }
  > done

Unchecked arithmetic can overflow or underflow. An unknown divisor and
the signed minimum divided by minus one each prevent admission of both
division and remainder.

  $ for body in unchecked_signed_add unchecked_signed_sub unchecked_signed_mul unchecked_signed_div unchecked_signed_rem unchecked_min_div unchecked_min_rem unchecked_unsigned_add unchecked_unsigned_sub unchecked_unsigned_mul unchecked_unsigned_div unchecked_unsigned_rem; do
  >   if admitted "$body"; then echo "unexpectedly admitted $body"; exit 1; fi
  > done

Narrowing needs a destination range proof. Addressing needs an independent
bounds proof even when a full-width offset would fit the integer register.
Discarding the high word would turn an out-of-bounds offset into an in-bounds
index.

  $ for body in unchecked_signed_narrow unchecked_unsigned_narrow unchecked_index unchecked_high_index; do
  >   if admitted "$body"; then echo "unexpectedly admitted $body"; exit 1; fi
  > done
