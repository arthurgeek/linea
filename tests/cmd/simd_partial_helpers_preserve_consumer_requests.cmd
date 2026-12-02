Public partial helpers retain ordinary array storage and call ABI. Their
results select the packed entry of an unchanged consumer, including after a
plain result annotation. The ordinary controls select its scalar entry.
The packed entry covers each array with full packets and an exact scalar tail.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_consumers"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_consumers.awk"
  $ linea emit-mlir "$source" > lowered
  $ awk -f "$checker" lowered
  public partial loads select exact 3-element and 5-element packed consumers
  ordinary controls and plain/requested partial-store ABI retained
  $ mlir-opt lowered -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

Mutations must fail in the selected consumer, even with unrelated vectors
present. An unrelated array cannot provide the public-load result.

  $ reject_partial() { if awk -f "$checker" "$1" > actual 2>&1; then cat actual; echo "partial checker accepted $2"; exit 1; fi; echo "$2 rejected"; }
  $ plain=$(awk '/^  func.func .*;twice\[3\]/ && !/[$]2421simd\[/ { split($0, words, "\""); print words[2]; exit }' lowered)
  $ awk -v plain="$plain" '/func.call .*;twice\[3\].*[$]2421simd\[/ && !changed { changed=sub(/@"[^"]+"/, "@\"" plain "\"") } { print } END { if (!changed) exit 1 }' lowered > wrong-target
  $ mlir-opt wrong-target -o /dev/null
  $ reject_partial wrong-target wrong-selected-consumer
  wrong-selected-consumer rejected
  $ sed '/^  func.func.*twice\[3\].*simd/,/^  }$/ { /arith.mulf .*: vector</s/arith.mulf/arith.addf/; }' lowered > wrong-vector
  $ mlir-opt wrong-vector -o /dev/null
  $ reject_partial wrong-vector wrong-selected-vector-operation
  wrong-selected-vector-operation rejected
  $ awk '/^  func.func / { selected = /;twice\[3\].*[$]2421simd\[/ } /^  }$/ { selected=0 } selected && $3=="arith.select" && /vector</ { $5=$6 ","; changed=1 } { print } END { if (!changed) exit 1 }' lowered > wrong-nan
  $ mlir-opt wrong-nan -o /dev/null
  $ reject_partial wrong-nan missing-canonical-nan-result
  missing-canonical-nan-result rejected
  $ sed '/^  func.func.*twice\[5\].*simd/,/^  }$/ { /_packets = arith.constant/s/constant [0-9][0-9]*/constant 9/; }' lowered > wrong-count
  $ reject_partial wrong-count wrong-packet-count
  wrong-packet-count rejected
  $ sed '/^  func.func.*twice\[5\].*simd/,/^  }$/ { /_cleanup = arith.constant/s/constant [0-9][0-9]*/constant 0/; }' lowered > wrong-start
  $ reject_partial wrong-start wrong-scalar-tail-start
  wrong-scalar-tail-start rejected
  $ sed '/^  func.func.*twice\[5\].*simd/,/^  }$/s/arith.constant 5 : i64/arith.constant 4 : i64/' lowered > wrong-end
  $ reject_partial wrong-end wrong-scalar-tail-end
  wrong-scalar-tail-end rejected
  $ sed '/func.call/s/;load_partial\[/;unrelated_load[/' lowered > wrong-load
  $ reject_partial wrong-load missing-public-load-provenance
  missing-public-load-provenance rejected
  $ awk '
  > /func.call.*;load_partial\[Float32,3\]/ { loaded=1 }
  > /func.call.*;twice\[3\]/ {
  >     if (!loaded && unrelated == "") {
  >         unrelated=$0
  >         sub(/^.*@"[^"]+"\([^,]+, /, "", unrelated)
  >         sub(/\).*$/, "", unrelated)
  >     } else if (loaded && unrelated != "" && !changed) {
  >         changed=sub(/, %[^)]+\)/, ", " unrelated ")")
  >     }
  > }
  > { print }
  > END { if (!changed) exit 1 }' lowered > disconnected-load
  $ mlir-opt disconnected-load -o /dev/null
  $ reject_partial disconnected-load disconnected-public-load-output
  disconnected-public-load-output rejected
