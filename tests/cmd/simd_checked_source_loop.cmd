An ordinary indexed loop checks arithmetic in full vector packets. If a
packet fails, scalar execution resumes at its first iteration and reports
the earliest failure in source order.

  $ linea emit-mlir "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin" > checked.mlir
  $ awk '/^  func.func.*lin[.];transform.*simd/{selected=1} /^  }$/{selected=0} selected && /arith[.]muli .*vector<[0-9]+xi64>/{multiply++} selected && /vector[.]reduction <or>/{checks++} END{exit !(multiply && checks)}' checked.mlir
  $ awk '/^  func.func.*lin[.];transform_masked.*simd/{selected=1} /^  }$/{selected=0} selected && /arith[.]andi .*vector<[0-9]+xi1>/{masks++} selected && /llvm[.]intr[.]masked[.]store/{stores++} END{exit !(masks && stores)}' checked.mlir
  $ mlir-opt checked.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin"
  $ sed 's/Int32(1), 2,/Int32(30000000), 2147483647,/' "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin" > overflow.lin
  $ sed 's/@simd //' overflow.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 overflow.lin > overflow.out 2> overflow.err; exit "$?"' 2>/dev/null; then echo 'overflow was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' overflow.err
  $ sed 's/overflow[.]lin/ordinary.lin/g' overflow.err > normalized.err
  $ cmp ordinary.err normalized.err

An unused result still checks for failure. The first five iterations succeed
before overflow occurs.

  $ awk '/let shifted =/{print "        let _discarded = values[index] + 2147483642"} {print}' "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin" > unused.lin
  $ sed 's/@simd //' unused.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O0 unused.lin > unused.out 2> unused.err; exit "$?"' 2>/dev/null; then echo 'unused overflow was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O0 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'unused overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' unused.err
  $ sed 's/unused[.]lin/ordinary.lin/g' unused.err > normalized.err
  $ cmp ordinary.err normalized.err
