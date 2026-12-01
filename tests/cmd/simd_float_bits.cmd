A floating-point bitcast preserves signed zero and NaN payloads at the
reinterpretation boundary. A bitcast of a computed NaN observes Linea's
canonical representation. Exercise helper and direct loop casts and an
incomplete final packet.

  $ fixture="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/float_bits.lin"
  $ linea emit-mlir "$fixture" > bits.mlir
  $ grep -Eq 'arith[.]bitcast .* : vector<[0-9]+xf32> to vector<[0-9]+xi32>' bits.mlir
  $ grep -Eq 'arith[.]bitcast .* : vector<[0-9]+xi32> to vector<[0-9]+xf32>' bits.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$fixture"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$fixture"

  $ sed -e 's/Float32/Float64/g' -e 's/UInt32/UInt64/g' -e 's/4290847557/18444512265010992197/g' -e 's/2147483648/9223372036854775808/g' -e 's/2139095041/9218868437227405313/g' -e 's/2143289344/9221120237041090560/g' "$fixture" > double.lin
  $ linea emit-mlir double.lin > double.mlir
  $ grep -Eq 'arith[.]bitcast .* : vector<[0-9]+xf64> to vector<[0-9]+xi64>' double.mlir
  $ grep -Eq 'arith[.]bitcast .* : vector<[0-9]+xi64> to vector<[0-9]+xf64>' double.mlir
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 double.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 double.lin
