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

  $ awk '/let shifted =/{print "        let _ = values[index] + 2147483642"} {print}' "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin" > unused.lin
  $ sed 's/@simd //' unused.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O0 unused.lin > unused.out 2> unused.err; exit "$?"' 2>/dev/null; then echo 'unused overflow was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O0 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'unused overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' unused.err
  $ sed 's/unused[.]lin/ordinary.lin/g' unused.err > normalized.err
  $ cmp ordinary.err normalized.err

Signed 64-bit lanes check the operand and result signs for addition and
subtraction. Unsigned lanes check carry or borrow. A 128-bit product checks
that narrowing preserves the exact value.

  $ sed -e 's/Int32/Int64/g' -e 's/let shifted = values\[index\] + 1/let shifted = values[index] + 2 - 1/' "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin" > signed.lin
  $ sed -e 's/Int32/UInt64/g' -e 's/let shifted = values\[index\] + 1/let shifted = values[index] + 2 - 1/' "$LINEA_ROOT/tests/codegen/simd_checked_source_loop.lin" > unsigned.lin
  $ for sign in signed unsigned; do linea emit-mlir "$sign.lin" > "$sign.mlir" || exit 1; mlir-opt "$sign.mlir" -o /dev/null || exit 1; done
  $ for sign in signed unsigned; do grep -q 'arith.muli.*vector<.*xi128>' "$sign.mlir" && grep -q 'arith.cmpi ne.*vector<.*xi128>' "$sign.mlir" && ! grep -q 'llvm.intr.[su].*with.overflow.*vector<' "$sign.mlir" || exit 1; done
  $ grep -q 'arith.xori.*vector<.*xi64>' signed.mlir
  $ grep -q 'arith.cmpi slt.*vector<.*xi64>' signed.mlir
  $ grep -q 'arith.subi.*vector<.*xi64>' unsigned.mlir
  $ awk '$3=="arith.addi" && /vector<[0-9]+xi64>/{sub(/,$/, "", $4); addend[$1]=$4} $3=="arith.cmpi" && $4=="ult," && /vector<[0-9]+xi64>/{sub(/,$/, "", $5); if ($5 in addend && addend[$5]==$6) carry++} END{exit !carry}' unsigned.mlir
  $ for sign in signed unsigned; do for opt in 0 3; do PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage "-O$opt" "$sign.lin" || exit 1; done; done
  $ sed 's/Int64(1), 2,/Int64(100000000000000000), 9223372036854775807,/' signed.lin > wide-overflow.lin
  $ sed 's/@simd //' wide-overflow.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 wide-overflow.lin > wide-overflow.out 2> wide-overflow.err; exit "$?"' 2>/dev/null; then echo 'wide overflow was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'wide overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' wide-overflow.err
  $ sed 's/wide-overflow[.]lin/ordinary.lin/g' wide-overflow.err > normalized.err
  $ cmp ordinary.err normalized.err

An unsigned add overflows in the second lane. Replay must report the same
failure as the ordinary loop.

  $ sed 's/UInt64(1), 2,/UInt64(1), 18446744073709551615,/' unsigned.lin > carry.lin
  $ sed 's/@simd //' carry.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 carry.lin > carry.out 2> carry.err; exit "$?"' 2>/dev/null; then echo 'unsigned carry was accepted'; exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then echo 'unsigned carry was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' carry.err
  $ sed 's/carry[.]lin/ordinary.lin/g' carry.err > normalized.err
  $ cmp ordinary.err normalized.err
