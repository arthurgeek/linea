All eight integer domains execute runtime-dependent failures through the same
ordinary library: plain and requested calls must trap at the identical source
operator with the exact scalar failure kind. Signed divisions put competing
zero/overflow lanes in both orders; addition and unsigned zero division fail in
the exact tail. The source mechanism gate follows each selected callee before
LLVM optimization, retaining the requested two-phase loop and failure guards.
Target packing is qualified separately by the selected native arithmetic gate.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_integer_failures"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_integer_failures.awk"; table="$source/expected.tsv"
  $ linea emit-mlir "$source" > lowered
  $ awk -f "$checker" "$table" lowered
  all eight integer domains retain paired scalar/qualified targets, guarded width-free arithmetic and exact semantic extents
  $ mlir-opt lowered -o /dev/null
  $ cc -std=c99 -Wall -Wextra -Werror -pedantic "$LINEA_ROOT/tests/cmd/fixtures/simd_integer_failures.c" -o compare-failures
  $ linea build --check-storage -O0 "$source" -o native-O0
  $ ./compare-failures "$PWD/native-O0" "$table" "$source/arithmetic/library.lin"
  8 integer domains: 40 plain/qualified runtime failures preserve exact scalar diagnostic and lane order
  $ linea build --check-storage -O3 "$source" -o native-O3
  $ ./compare-failures "$PWD/native-O3" "$table" "$source/arithmetic/library.lin"
  8 integer domains: 40 plain/qualified runtime failures preserve exact scalar diagnostic and lane order

Negative controls retain unrelated requested bodies and cannot substitute for the
actual selected operation, exact semantic extent or first-invalid-lane rule.

  $ reject_integer() { if awk -f "$checker" "$table" "$1" > actual 2>&1; then cat actual; echo "integer checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/func.call/s/add_i16[$]21simd\[10\]/add_i16/' lowered > wrong-target
  $ reject_integer wrong-target wrong-Int16-selected-target
  wrong-Int16-selected-target rejected
  $ sed '/^  func.func.*add_u16.*simd/,/^  }$/s/arith.addi/arith.subi/' lowered > wrong-operation
  $ reject_integer wrong-operation wrong-UInt16-requested-operation
  wrong-UInt16-requested-operation rejected
  $ sed '/^  func.func.*divide_i16.*simd/,/^  }$/s/arith.minui/arith.maxui/' lowered > wrong-order
  $ reject_integer wrong-order wrong-first-invalid-lane-reduction
  wrong-first-invalid-lane-reduction rejected
  $ sed '/^  func.func.*add_i16.*simd/,/^  }$/s/arith.constant 9 : index/arith.constant 10 : index/' lowered > wrong-tail
  $ reject_integer wrong-tail wrong-Int16-semantic-extent
  wrong-Int16-semantic-extent rejected
