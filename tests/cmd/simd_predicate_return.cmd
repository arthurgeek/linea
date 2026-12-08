A returned reduction can consume a private full-width mask inside the producer
loop. Predicated writes retain the initial elements in unselected lanes.
A short borrowed input still reaches the producer's original bounds failure.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/lane_regions/predicate_return.lin"
  $ linea emit-mlir "$source" > predicate.mlir
  $ awk '/^  func.func .*lin[.];all_positive/ {body=1} /^  }$/ {body=0} body && /vector.reduction <and>/ {seen=1} body && /llvm[.]intr[.]masked[.]store/ {store=1} END {exit !(seen && !store)}' predicate.mlir
  $ awk '/^  func.func .*lin[.];any_outside/ {body=1} /^  }$/ {body=0} body && /vector.reduction <or>/ {seen=1} body && /llvm[.]intr[.]masked[.]store/ {store=1} END {exit !(seen && !store)}' predicate.mlir
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea test --deny-skips -O3 "$source" > trap.out
  $ grep -q '1 passed, 0 failed' trap.out
