Runtime inputs and complete results cross optimizer barriers. Both source calls
use one unchanged ordinary array function. The O0 proof follows the qualified
call target in production LLVM, then checks only that native function body.
Native qualification currently covers ARM64/aarch64 and x86_64 baselines;
other targets fail this qualification explicitly, independently of the portable
LLVM vector guarantee. No export or inlining attributes are added to the fixture.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_native_runtime"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_native_runtime.awk"
  $ linea build --check-storage --keep -O0 "$source" -o native-O0
  $ ./native-O0
  $ ./native-O0 different-runtime-count
  $ linea dump-asm -O0 "$source" > native-O0.s
  $ awk -v mode=llvm -f "$checker" native-O0.ll > callee
  $ sed 's/[$]21profiles\[[0-9,]*\]$//; s/[$]2421simd/$21simd/' callee
  lin.array_kernel;step$21simd[10]
  $ if ! cc -dumpmachine > native-target 2> native-target.stderr; then cat native-target.stderr; exit 1; fi
  $ awk -v mode=native -v callee="$(cat callee)" -v target="$(cat native-target)" -f "$checker" native-O0.s
  selected O0 callee has native packed Float32 multiply/add
  $ linea build --check-storage --keep -O2 "$source" -o native-O2
  $ ./native-O2
  $ ./native-O2 different-runtime-count
  $ linea dump-asm -O2 "$source" > native-O2.s
  $ if ! cc -O0 -Wno-override-module -S -emit-llvm -x ir native-O0.ll -o native-O0.optimized.ll 2> native-O0.optimize.stderr; then cat native-O0.optimize.stderr; exit 1; fi
  $ if ! cc -O2 -Wno-override-module -S -emit-llvm -x ir native-O2.ll -o native-O2.optimized.ll 2> native-O2.optimize.stderr; then cat native-O2.optimize.stderr; exit 1; fi

O2 may inline or merge the source helpers. Only O0 is required to retain the
selected callee; both native executables must satisfy the raw-bit oracle.
Mutations keep unrelated instructions elsewhere in the module so a global
instruction search cannot substitute for the selected source operation.

  $ reject_llvm() { if awk -v mode=llvm -f "$checker" "$1" > actual 2>&1; then cat actual; echo "checker accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed '/^define.*array_kernel;step[$]2421simd\[10\]/,/^}/s/fmul \(<[0-9][0-9]* x float>\)/fadd \1/' native-O0.ll > wrong-vector-op.ll
  $ reject_llvm wrong-vector-op.ll missing-selected-vector-multiply
  missing-selected-vector-multiply rejected
  $ sed '/^define.*array_kernel;step[$]2421simd\[10\]/s/array_kernel;step/array_kernel;unrelated/' native-O0.ll > unrelated-vector-body.ll
  $ reject_llvm unrelated-vector-body.ll unrelated-vector-body
  unrelated-vector-body rejected
  $ sed '/^define.*@"lin[.];main"/,/^}/s/array_kernel;step[$]2421simd\[10\]/array_kernel;step/' native-O0.ll > wrong-source-target.ll
  $ reject_llvm wrong-source-target.ll wrong-source-call-target
  wrong-source-call-target rejected
  $ awk '/^define.*@"lin[.];main"/ { in_main=1 } in_main && /call.*array_kernel;step[$]2421simd/ { requested=1 } in_main && requested && /call.*black_box/ { requested=0; next } /^}/ { in_main=0 } { print }' native-O0.ll > missing-result-barrier.ll
  $ reject_llvm missing-result-barrier.ll missing-complete-result-observation
  missing-complete-result-observation rejected
  $ sed '/^"_*lin[.]array_kernel;step[$]2421simd\[10\][^"]*":/,/-- End function/ { /^[[:space:]]*\(fmul\|mulps\|vmulps\)/d; }' native-O0.s > missing-packed-multiply.s
  $ if awk -v mode=native -v callee="$(cat callee)" -v target="$(cat native-target)" -f "$checker" missing-packed-multiply.s > actual 2>&1; then cat actual; echo 'native checker accepted missing multiplication'; exit 1; fi
  $ printf 'missing-selected-native-multiply rejected\n'
  missing-selected-native-multiply rejected
  $ sed '/^"_*lin[.]array_kernel;step[$]2421simd\[10\][^"]*":/s/array_kernel;step/array_kernel;unrelated/' native-O0.s > unrelated-native-body.s
  $ if awk -v mode=native -v callee="$(cat callee)" -v target="$(cat native-target)" -f "$checker" unrelated-native-body.s > actual 2>&1; then cat actual; echo 'native checker accepted unrelated arithmetic'; exit 1; fi
  $ printf 'unrelated-native-body rejected\n'
  unrelated-native-body rejected
  $ if awk -v mode=native -v callee="$(cat callee)" -v target=riscv64-qualification-not-defined -f "$checker" native-O0.s > actual 2>&1; then echo 'unsupported target was qualified'; exit 1; fi
  $ grep -q 'unsupported native qualification target:' actual
