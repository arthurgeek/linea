Synthetic inputs exercise the native checker's width policy only. They do not
establish executable LLVM or native lowering; the runtime-source transcript
qualifies the actual compiler output separately.

  $ checker="$LINEA_ROOT/tests/cmd/fixtures/simd_native_runtime.awk"; input="$LINEA_ROOT/tests/cmd/fixtures/simd_native_checker.ll"
  $ awk -v mode=llvm -f "$checker" "$input"
  lin.array_kernel;step$21simd[10]
  $ sed 's/<2 x float>/<4 x float>/g' "$input" > four-lanes.ll
  $ awk -v mode=llvm -f "$checker" four-lanes.ll
  lin.array_kernel;step$21simd[10]
  $ reject() { if awk -v mode=llvm -f "$checker" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed 's/<2 x float>/float/g' "$input" > scalar-only.ll
  $ reject scalar-only.ll scalar-only
  scalar-only rejected

Arithmetic width does not prove memory extent. A verifier-valid four-element
load/store control uses wider SSA arithmetic with inactive upper lanes.

  $ wide="$LINEA_ROOT/tests/cmd/fixtures/simd_native_checker_wide.ll"
  $ opt -passes=verify -disable-output "$wide"
  $ awk -v mode=llvm -f "$checker" "$wide"
  lin.array_kernel;step$21simd[10]
  $ sed 's/fmul <8 x float>/fsub <8 x float>/' "$wide" > wrong-wide-operation.ll
  $ opt -passes=verify -disable-output wrong-wide-operation.ll
  $ reject wrong-wide-operation.ll missing-wide-multiply
  missing-wide-multiply rejected
  $ sed 's/fmul <2 x float>/fadd <2 x float>/' "$input" > missing-multiply.ll
  $ reject missing-multiply.ll missing-multiply
  missing-multiply rejected
  $ native="$LINEA_ROOT/tests/cmd/fixtures/simd_native_checker.s"; callee='lin.array_kernel;step$21simd[10]'
  $ awk -v mode=native -v target=arm64 -v callee="$callee" -f "$checker" "$native"
  selected O0 callee has native packed Float32 multiply/add
  $ sed 's/[.]2s/.4s/g' "$native" > four-lanes.s
  $ awk -v mode=native -v target=aarch64 -v callee="$callee" -f "$checker" four-lanes.s
  selected O0 callee has native packed Float32 multiply/add
