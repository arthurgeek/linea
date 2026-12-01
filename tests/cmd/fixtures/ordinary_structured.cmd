Structured loop emission is independent of SIMD qualification. Existing checked
integer control flow remains intact, including a dynamically invalid input.

  $ linea emit-mlir "$LINEA_ROOT"/tests/cmd/fixtures/ordinary_structured > ordinary.mlir
  $ awk -f "$LINEA_ROOT"/tests/cmd/fixtures/ordinary_structured.awk ordinary.mlir
  ordinary array arithmetic uses a scalar SCF loop without SIMD qualification
  checked integer arithmetic retains its original CFG and traps
  $ mlir-opt ordinary.mlir -o /dev/null
  $ linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/ordinary_structured
  $ linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/ordinary_structured
  $ if { linea run --check-storage -O0 "$LINEA_ROOT"/tests/cmd/fixtures/ordinary_structured -- overflow > overflow.out 2> overflow.err; } 2> /dev/null; then echo 'overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' overflow.err
  $ if { linea run --check-storage -O3 "$LINEA_ROOT"/tests/cmd/fixtures/ordinary_structured -- overflow > overflow.out 2> overflow.err; } 2> /dev/null; then echo 'overflow was accepted'; exit 1; fi
  $ grep -q 'linea: integer overflow' overflow.err
