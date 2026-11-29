Requests survive source transport into unchanged ordinary library consumers.
The oracle inspects the selected downstream calls and their actual operations,
including plain controls, swapped generic components and capture overwrite.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/simd_mode_transport > transport.mlir
  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_mode_transport.awk"
  $ awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" transport.mlir
  imported alias and explicit result select downstream vector bodies
  return arms and generic positions retain independent requests
  capture writeback promotes and strong overwrite clears the request
  $ mlir-opt transport.mlir -o /dev/null
  $ sed 's/arith.addf/arith.subf/g' transport.mlir > wrong-operation
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" wrong-operation > actual 2>&1; then cat actual; exit 1; fi
  $ sed '/_limit = arith.constant 4 : index/s/4 : index/3 : index/' transport.mlir > wrong-width
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" wrong-width > actual 2>&1; then cat actual; exit 1; fi
  $ sed 's/%a0: !llvm[.]ptr)/%a0: !llvm.ptr, %mode: i1)/' transport.mlir > hidden-mode
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" hidden-mode > actual 2>&1; then cat actual; exit 1; fi
  $ sed 's/func.call @"lin.transport;result_consumer[$]21simd\[1\]"/func.call @"lin.transport;result_consumer"/' transport.mlir > lost-result
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" lost-result > actual 2>&1; then cat actual; exit 1; fi
  $ sed 's/func.call @"lin.transport;generic_consumer"/func.call @"lin.transport;generic_consumer$21simd[1]"/' transport.mlir > promoted-plain-component
  $ if awk -f "$LINEA_ROOT/tests/cmd/fixtures/simd_logical_loops.awk" -f "$checker" promoted-plain-component > actual 2>&1; then cat actual; exit 1; fi
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/simd_mode_transport
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/simd_mode_transport
