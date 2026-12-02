Propagating an allocation error with `?` preserves the execution request on
the successful result's tiles. The task callback receives exactly the request
of the frame that supplied its inputs.

  $ fixtures="$LINEA_ROOT/tests/cmd/fixtures/lane_regions"
  $ linea dump-mlir --scope=all "$fixtures/qualified_try_payload.lin" > frames.mlir
  $ awk '/^  func.func private @source[.]numerical([.]instance[0-9]+)?[(]/ { entry=1; calls++ } /^  }$/ { entry=0 } entry && /arith[.]mulf.*vector<[0-9]+xf32>/ { packed++ } END { exit !(calls == 2 && packed == 1) }' frames.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$fixtures/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ for opt in 0 3; do
  >     PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage "-O$opt" "$fixtures/qualified_try_payload.lin" || exit 1
  > done
