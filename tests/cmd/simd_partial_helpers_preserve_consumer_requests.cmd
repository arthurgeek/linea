Public partial helpers retain ordinary array storage and call ABI. Their explicit
result request reaches an unchanged ordinary consumer even through a plain result
annotation. Ordinary controls before and after stay scalar; width5 checks the
exact five-element logical extent. This gate does not claim that the helpers'
memory loops themselves use vector loads or masked stores.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_consumers"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_consumers.awk"
  $ linea emit-mlir "$source" > lowered
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" lowered
  public partial loads feed exact logical width3/width5 requested consumers
  ordinary controls and plain/requested partial-store ABI retained
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"

Mutations must fail in the selected consumer, even with other vectors present.
The public-load output flow is checked independently of the consumer's name.

  $ reject_partial() { if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" "$1" > actual 2>&1; then cat actual; echo "partial checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/func.call/s/twice\[3\][$]21simd\[1\]/twice[3]/' lowered > wrong-target
  $ reject_partial wrong-target wrong-selected-consumer
  wrong-selected-consumer rejected
  $ sed '/^  func.func.*twice\[3\].*simd/,/^  }$/ { /arith.mulf/d; }' lowered > missing-vector
  $ reject_partial missing-vector missing-selected-vector-operation
  missing-selected-vector-operation rejected
  $ sed '/_limit = arith.constant 5 : index/s/5 : index/4 : index/' lowered > tensor-tail
  $ reject_partial tensor-tail tensor-is-not-vector-tail
  tensor-is-not-vector-tail rejected
  $ sed '/func.call/s/;load_partial\[/;unrelated_load[/' lowered > wrong-load
  $ reject_partial wrong-load missing-public-load-provenance
  missing-public-load-provenance rejected
  $ awk '/func.call.*;load_partial\[/ { loaded=1; print; next } loaded && /"llvm.intr.memcpy"/ { sub(/llvm.intr.memcpy/, "unrelated_copy"); loaded=0 } { print }' lowered > disconnected-load
  $ reject_partial disconnected-load disconnected-public-load-output
  disconnected-public-load-output rejected
