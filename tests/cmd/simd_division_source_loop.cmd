An ordinary loop can divide integers and compute their remainders with
explicit SIMD. The first lane is inactive and has a zero divisor.

  $ source="$LINEA_ROOT/tests/codegen/simd_division_source_loop.lin"
  $ linea emit-mlir "$source" > division.mlir
  $ grep -q 'arith.divsi.*vector<' division.mlir
  $ grep -q 'arith.remsi.*vector<' division.mlir
  $ mlir-opt division.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ sed -e 's/Int32/UInt64/g' -e 's/-7/7/g' -e 's/-3/3/g' -e 's/-21, -19, 19/21, 21, 21/' "$source" > unsigned.lin
  $ linea emit-mlir unsigned.lin > unsigned.mlir
  $ grep -q 'arith.divui.*vector<' unsigned.mlir
  $ grep -q 'arith.remui.*vector<' unsigned.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 unsigned.lin

Lane zero fails on signed overflow before lane one reaches its zero divisor.
The same order applies to remainder, including the narrower signed minimum.

  $ sed -e 's/Int32(0), 7, -7/Int32(-2147483648), 7, -7/' -e 's/Int32(0), 3, 3/Int32(-1), 0, 3/' "$source" > overflow.lin
  $ sed 's/let quotient = values\[index\] \/ divisors\[index\]/let quotient: Int32 = 0/' overflow.lin > remainder.lin
  $ sed -e 's/Int32/Int64/g' -e 's/-2147483648/-9223372036854775808/' overflow.lin > wide.lin
  $ for name in overflow remainder wide; do
  >     sed 's/@simd //' "$name.lin" > ordinary.lin
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 "$1" > packed.out 2> packed.err; exit "$?"' sh "$name.lin" 2>/dev/null; then
  >         echo 'packed overflow was accepted'; exit 1
  >     fi
  >     if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then
  >         echo 'ordinary overflow was accepted'; exit 1
  >     fi
  >     grep -q 'linea: integer overflow' packed.err || exit 1
  >     sed "s/$name[.]lin/ordinary.lin/g" packed.err > normalized.err
  >     cmp ordinary.err normalized.err || exit 1
  > done

An active zero divisor reports division by zero.

  $ sed 's/Int32(0), 3, 3/Int32(0), 0, 3/' "$source" > zero.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O0 zero.lin > zero.out 2> zero.err; exit "$?"' 2>/dev/null; then echo 'division by zero was accepted'; exit 1; fi
  $ grep -q 'linea: division by zero' zero.err
