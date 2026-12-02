Checked float conversions use the scalar truncation bounds and replay invalid
lanes in source order. Inactive lanes never feed invalid values to LLVM.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea emit-mlir "$fixtures/float_to_int.lin" > conversion.mlir
  $ grep -Eq 'arith[.]fptoui .* : vector<[0-9]+xf32> to vector<[0-9]+xi32>' conversion.mlir
  $ grep -Eq 'arith[.]select .* : vector<[0-9]+xi1>, vector<[0-9]+xf32>' conversion.mlir
  $ mlir-opt conversion.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$fixtures/float_to_int.lin"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$fixtures/float_to_int.lin"

A uniform floating-point helper can feed a checked conversion in a varying
branch. Its input and conversion result must use the same packet shape.

  $ sed -e 's/UInt8(values\[index\])/UInt8(uniform())/' -e 's/packed\[0\] == 0/packed[0] == 42/' -e 's/packed\[2\] == 127/packed[2] == 42/' "$fixtures/float_to_int.lin" > uniform-cast.lin
  $ printf '\nfn uniform() -> Float32 { 42.5 }\n' >> uniform-cast.lin
  $ linea emit-mlir uniform-cast.lin > uniform-cast.mlir
  $ grep -Eq 'arith[.]fptoui .* : vector<[0-9]+xf32> to vector<[0-9]+xi32>' uniform-cast.mlir
  $ mlir-opt uniform-cast.mlir -o /dev/null
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 uniform-cast.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 uniform-cast.lin
  $ sed -e 's/index % 2 == 0/values[index] > 300.0/' -e 's/UInt8(values\[index\])/UInt8(uniform())/' "$fixtures/float_to_int.lin" > inactive-cast.lin
  $ printf '\nfn uniform() -> Float32 { 256.0 }\n' >> inactive-cast.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 inactive-cast.lin

Out-of-range conversions preserve the original scalar trap and its operand
classification.

  $ sed -e 's/-0[.]75/256.0/' -e 's/255[.]75/Float32.from_bits(2143289344)/' -e 's/let ordinary = convert(bench.black_box(copy(values)))/let ordinary: [UInt8; 17] = mem.filled(0)/' "$fixtures/float_to_int.lin" > failure.lin
  $ sed 's/@simd //' failure.lin > ordinary.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 failure.lin > failure.out 2> failure.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 ordinary.lin > ordinary.out 2> ordinary.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'linea: value out of range for its type' failure.err
  $ sed 's/failure[.]lin/ordinary.lin/g' failure.err > normalized.err
  $ cmp ordinary.err normalized.err
  $ sed -e 's/values\[0\] = 256.0/values[0] = Float32.from_bits(2143289344)/' -e 's/values\[1\] = Float32.from_bits(2143289344)/values[1] = 256.0/' failure.lin > nan.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 nan.lin > nan.out 2> nan.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'linea: not a number' nan.err
  $ sed -e 's/Float32/Float64/g' -e 's/UInt8/Int64/g' -e 's/fn main() -> Int64/fn main() -> UInt8/' "$fixtures/float_to_int.lin" > signed.lin
  $ linea emit-mlir signed.lin > signed.mlir
  $ grep -Eq 'arith[.]fptosi .* : vector<[0-9]+xf64> to vector<[0-9]+xi64>' signed.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 signed.lin

Conversion checks after a divergent helper preserve paired execution.

  $ sed -e 's/-> \[Float32; 33\]/-> [UInt8; 33]/' -e 's/var result: \[Float32; 33\] = mem.filled(0.0)/var result: [UInt8; 33] = mem.filled(0)/' -e 's/result\[index\] = advance(values\[index\])/result[index] = UInt8(advance(values[index]))/' -e 's/[.]to_bits()//g' "$fixtures/paired_bounded.lin" > paired-byte.lin
  $ linea emit-mlir paired-byte.lin > paired-byte.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' paired-byte.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 paired-byte.lin

When all exits of a bounded paired helper fit the integer destination, the
packet carries the count as an integer through its wrapper and cast. An
out-of-range wrapper exit retains the checked conversion and scalar replay.

  $ cp "$fixtures/paired_count_cast.lin" wrapped.lin
  $ linea emit-mlir wrapped.lin > wrapped.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' wrapped.mlir
  $ if grep -Eq 'arith[.](uitofp|fptoui) .* : vector<' wrapped.mlir; then exit 1; fi
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 wrapped.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 wrapped.lin

When the target admits four independent packets, a proved bounded count can
fill that schedule while a short extent still uses its original group.

  $ mkdir four-packet-tools
  $ cat > four-packet-tools/cc <<'WRAPPER'
  > #!/bin/sh
  > exec "$LINEA_REAL_CC" -target arm64-apple-macosx14.0.0 -mcpu=apple-m1 "$@"
  > WRAPPER
  $ chmod +x four-packet-tools/cc
  $ PATH="$PWD/four-packet-tools:$PATH" linea emit-mlir wrapped.lin > wider.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]w8[.]p2[(]' wider.mlir
  $ sed -e 's/33/9/g' -e 's/\[20\]/[8]/g' wrapped.lin > short.lin
  $ PATH="$PWD/four-packet-tools:$PATH" linea emit-mlir short.lin > short.mlir
  $ grep -Eq 'func.call @linea[.]lanes[.].*[.]w4[.]p2[(]' short.mlir

Additional counter representations and wrapper exits preserve their previous
conversion and replay behavior.
  $ sed 's/Float32/Float64/g' wrapped.lin > double-count.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 double-count.lin
  $ sed 's/^    advance(start)$/    advance(start) + 0.5/' wrapped.lin > observed.lin
  $ linea emit-mlir observed.lin > observed.mlir
  $ grep -Eq 'arith[.]fptoui .* : vector<' observed.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 observed.lin
  $ sed -e 's/return limit()/return 256.0/' -e 's/Float32(index) - 5.0/0.0/' -e 's/let ordinary = apply(bench.black_box(copy(values)))/let ordinary: [UInt8; 33] = mem.filled(0)/' wrapped.lin > overflow.lin
  $ linea emit-mlir overflow.lin > overflow.mlir
  $ grep -Eq 'arith[.]fptoui .* : vector<' overflow.mlir
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 overflow.lin > overflow.out 2> overflow.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'linea: value out of range for its type' overflow.err

A checked conversion inside the divergent helper must still trap. The paired
schedule admits helpers whose iteration and calls cannot fail arithmetically.

  $ sed -e 's/x += 1.0/x += Float32(UInt8(x))/' -e 's/let ordinary = apply(bench.black_box(copy(values)))/let ordinary: [Float32; 33] = mem.filled(0.0)/' "$fixtures/paired_bounded.lin" > inner-cast.lin
  $ linea emit-mlir inner-cast.lin > inner-cast.mlir
  $ if grep -Eq 'func.call @linea[.]lanes[.].*[.]p2\(' inner-cast.mlir; then exit 1; fi
  $ grep -Eq 'arith[.]fptoui .* : vector<' inner-cast.mlir
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 inner-cast.lin > inner-cast.out 2> inner-cast.err; exit "$?"' 2>/dev/null; then exit 1; fi
  $ grep -q 'linea: value out of range for its type' inner-cast.err
