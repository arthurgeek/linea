A copy of the standard library keeps its manifest identity when the
directory has a different name, even one containing a space. Its tests
call symbols under the same import route as the original.

  $ cp -R "$LINEA_ROOT"/std "my lib"
  $ linea emit-mlir --tests --filter "mem.one handle serves" "my lib" > copy.mlir 2>&1; echo "emit a copy $?"
  emit a copy 0
  $ grep -c 'my\$20lib' copy.mlir
  0
  [1]
  $ grep -m 1 -o '@"lin\.std\.mem;system"' copy.mlir
  @"lin.std.mem;system"
