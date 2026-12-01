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
