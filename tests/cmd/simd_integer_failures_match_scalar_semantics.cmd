All eight integer domains execute runtime-dependent failures through the same
ordinary library: plain and requested calls must trap at the identical source
operator with the exact scalar failure kind. Signed divisions put competing
zero/overflow lanes in both orders; addition and unsigned zero division fail in
the exact tail. The source mechanism gate follows each selected callee before
LLVM optimization and verifies checked packets and scalar replay.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_integer_failures"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_integer_failures.awk"; table="$source/expected.tsv"
  $ linea emit-mlir "$source" > lowered
  $ awk -f "$checker" "$table" lowered
  eight integer domains retain paired scalar and checked vector bodies with exact extents and replay
  $ mlir-opt lowered -o /dev/null
  $ cc -std=c99 -Wall -Wextra -Werror -pedantic "$LINEA_ROOT/tests/cmd/fixtures/simd_integer_failures.c" -o compare-failures
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage -O0 "$source" -o native-O0
  $ ./compare-failures "$PWD/native-O0" "$table" "$source/arithmetic/library.lin"
  8 integer domains: 40 plain/qualified runtime failures preserve exact scalar diagnostic and lane order
  $ PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage -O3 "$source" -o native-O3
  $ ./compare-failures "$PWD/native-O3" "$table" "$source/arithmetic/library.lin"
  8 integer domains: 40 plain/qualified runtime failures preserve exact scalar diagnostic and lane order

Negative controls retain unrelated requested bodies and cannot substitute for the
actual selected operation, exact semantic extent or first-invalid-lane rule.

  $ reject_integer() { if awk -f "$checker" "$table" "$1" > actual 2>&1; then cat actual; echo "integer checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/func.call/s/add_i16[$]2421simd\[10\]/add_i16/' lowered > wrong-target
  $ reject_integer wrong-target wrong-Int16-selected-target
  wrong-Int16-selected-target rejected
  $ sed '/^  func.func.*add_u16.*simd/,/^  }$/ { /arith.addi.*vector</s/arith.addi/arith.subi/; }' lowered > wrong-operation
  $ reject_integer wrong-operation wrong-UInt16-requested-operation
  wrong-UInt16-requested-operation rejected
  $ sed '/^  func.func.*divide_i16.*simd/,/^  }$/s/vector.reduction <or>/vector.reduction <and>/' lowered > wrong-reduction
  $ reject_integer wrong-reduction missing-any-lane-failure-reduction
  missing-any-lane-failure-reduction rejected
  $ sed '/^  func.func.*add_i16.*simd/,/^  }$/ { /_packets = arith.constant/s/constant [0-9][0-9]*/constant 999999/; }' lowered > wrong-tail
  $ reject_integer wrong-tail wrong-Int16-semantic-extent
  wrong-Int16-semantic-extent rejected
  $ sed -E '/_processed = arith.muli/s/(_resume#0, %l[0-9]+)_width/\1_one/' lowered > wrong-resume
  $ reject_integer wrong-resume replay-cursor-not-scaled-by-packet-width
  replay-cursor-not-scaled-by-packet-width rejected
