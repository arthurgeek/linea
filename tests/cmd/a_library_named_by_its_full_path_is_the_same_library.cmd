A root named on the command line by its absolute path, from the directory
holding it, is the root its relative name names. A library's tests compile
to the same code whichever spelling reaches it. The comparison normalizes
the recorded source paths and their lengths in `Location`.

  $ mkdir -p sample
  $ printf '{ "kind": "library", "name": "sample" }\n' > sample/linea.json
  $ printf 'fn answer() -> UInt8 {\n    7\n}\n' > sample/answer.lin
  $ cat > sample/tests.lin <<'EOF'
  > import std.testing
  > test "the library returns its answer" {
  >     testing.assert_eq(answer(), 7, "the answer changed")?
  >     .Ok(())
  > }
  > EOF
  $ linea emit-mlir --tests "$(pwd)"/sample/ > absolute.mlir
  $ linea emit-mlir --tests ./sample > dotted.mlir
  $ grep -m 1 -o '@"lin\.;answer"' absolute.mlir
  @"lin.;answer"
  $ sed -e "s|$(pwd)/||g" -e '/@linea_file/ s/!llvm\.array<[0-9]* x i8>/!llvm.array<N x i8>/' -e '/%sf[0-9]* = arith\.constant/ s/constant [0-9]*/constant N/' absolute.mlir > absolute.compared
  $ sed -e '/@linea_file/ s/!llvm\.array<[0-9]* x i8>/!llvm.array<N x i8>/' -e '/%sf[0-9]* = arith\.constant/ s/constant [0-9]*/constant N/' dotted.mlir > dotted.compared
  $ cmp absolute.compared dotted.compared
