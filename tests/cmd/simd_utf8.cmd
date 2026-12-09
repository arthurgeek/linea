UTF-8 validation scans complete ASCII blocks with explicit SIMD. Unaligned
slices, scalar tails and sequences that cross a block keep their exact offsets.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_utf8"
  $ linea emit-mlir "$source" > utf8.mlir
  $ awk '/^  func.func .*std[.]text;validate_utf8/{validator=1} /^  }$/{validator=0} validator && /func[.]call .*std[.]text;is_ascii_block/{seen=1} END{exit !seen}' utf8.mlir
  $ awk '/^  func.func .*std[.]simd;load_partial/{load=1} /^  }$/{load=0} load && /llvm[.]load .*vector<[0-9]+xi8>/{seen=1} END{exit !seen}' utf8.mlir
  $ awk '/^  func.func .*std[.]simd;less/{compare=1} /^  }$/{compare=0} compare && /arith[.]cmpi ult, .*vector<[0-9]+xi[0-9]+>/{seen=1} END{exit !seen}' utf8.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
