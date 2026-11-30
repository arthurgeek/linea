Two providers differ only in their associated Values definition: the requested
provider names a qualified alias. Their non-generic methods return Self.Values;
a free generic dispatch returns P.Values. No caller annotates its result.
Actual provider results must reach the unchanged array library with plain,
requested, plain selection and the ordinary array ABI.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_associated_type_qualification"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_associated_type_qualification.awk"
  $ linea check "$source"
  $ linea emit-mlir "$source" > lowered
  $ awk -v packed_op=addf -f "$LINEA_ROOT/tests/cmd/fixtures/simd_packed_float_stores.awk" -f "$checker" lowered > mechanism.stdout 2> mechanism.stderr; status=$?; cat mechanism.stdout; cat mechanism.stderr; test "$status" = 0 && touch qualified
  associated and Self result provenance selects plain/requested/plain unchanged consumers
  ordinary ABI, requested Float32 addition and canonical per-lane NaNs retained
  $ mlir-opt lowered -o /dev/null
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"

Controls require the actual source mechanism to qualify first. They retain
packed instructions elsewhere and verify each altered module before checking,
so a global vector search cannot stand in for the selected source callee.

  $ reject_assoc() { if awk -v packed_op=addf -f "$LINEA_ROOT/tests/cmd/fixtures/simd_packed_float_stores.awk" -f "$checker" "$1" > actual 2>&1; then cat actual; echo "associated checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ if test -f qualified; then sed '/^  func.func.*@"lin[.];main"/,/^  }$/ { /func.call/s/array_kernel;twice[$]2421simd\[1\]/array_kernel;twice/; }' lowered > wrong-target; mlir-opt wrong-target -o /dev/null && reject_assoc wrong-target wrong-selected-callee; else echo 'source mechanism not qualified; controls pending'; false; fi
  wrong-selected-callee rejected
  $ if test -f qualified; then sed 's/lin[.]array_kernel;twice[$]2421simd\[1\]/lin.unrelated;packed/g' lowered > unrelated-packed; mlir-opt unrelated-packed -o /dev/null && reject_assoc unrelated-packed unrelated-packed-body; else echo 'source mechanism not qualified; controls pending'; false; fi
  unrelated-packed-body rejected
