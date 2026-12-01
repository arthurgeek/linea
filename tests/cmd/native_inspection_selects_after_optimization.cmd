Native inspection selects source instances after optimizing the complete module.
Both paths preserve the exact surviving export adapter and only its referenced
constant. Helpers without standalone bodies report that fact without a cause.

  $ linea dump-asm --function=marker "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > marker.s
  $ linea dump-asm --scope=all --detail=full "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > all.s
  $ grep -c 'source declaration marker ' marker.s
  1
  $ grep -Ec 'native exported adapter _?marker ' marker.s
  1
  $ grep -c 'no standalone function body in optimized artifact' marker.s
  1
  $ grep -c 'visible-only-constant' marker.s
  1
  $ grep -c 'unrelated-never-selected' marker.s
  0
  [1]
  $ awk '/-- Begin function marker([[:space:]]|$)/ { p=1 } p { print } /-- End function/ && p { exit }' marker.s > selected-body.s
  $ awk '/-- Begin function marker([[:space:]]|$)/ { p=1 } p { print } /-- End function/ && p { exit }' all.s > full-body.s
  $ test -s selected-body.s
  $ cmp -s selected-body.s full-body.s
  $ linea dump-asm --function=magnitude "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > magnitude.s
  $ awk '/-- Begin function magnitude([[:space:]]|$)/ { p=1 } p { print } /-- End function/ && p { exit }' magnitude.s > selected-magnitude.s
  $ awk '/-- Begin function magnitude([[:space:]]|$)/ { p=1 } p { print } /-- End function/ && p { exit }' all.s > full-magnitude.s
  $ test -s selected-magnitude.s
  $ cmp -s selected-magnitude.s full-magnitude.s

Optimized LLVM is a distinct stopping point of the production Clang pipeline.
The raw form verifies, and source selection retains its identical body.

  $ linea dump-llvm --function=marker "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > marker.ll
  $ linea dump-llvm --scope=all --detail=full "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > all.ll
  $ cc -Wno-override-module -x ir -c all.ll -o all.o > verify.out 2> verify.err
  $ grep -c '^define .*@marker(' marker.ll
  1
  $ grep -c '^define .*@unrelated(' marker.ll
  0
  [1]
  $ grep -c 'visible-only-constant' marker.ll
  1
  $ grep -c 'unrelated-never-selected' marker.ll
  0
  [1]
  $ awk '/^define .*@marker\(/ { p=1 } p { print } /^}/ && p { exit }' marker.ll > selected-body.ll
  $ awk '/^define .*@marker\(/ { p=1 } p { print } /^}/ && p { exit }' all.ll > full-body.ll
  $ test -s selected-body.ll
  $ cmp -s selected-body.ll full-body.ll
  $ linea dump-llvm --function=work.identity "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > helper.ll
  $ grep -c 'source declaration work.identity ' helper.ll
  2
  $ grep -c 'no standalone function body in optimized artifact' helper.ll
  2
  $ grep -c '^define ' helper.ll
  0
  [1]
  $ grep -c 'source declaration work.identity .*args=\[UInt64\]' helper.ll
  1
  $ grep -c 'source declaration work.identity .*args=\[Float64\]' helper.ll
  1

The default level matches the explicit production default, O2. Full LLVM text
only differs in the per-invocation module filename, never compilation selection.

  $ linea dump-llvm -O2 --scope=all --detail=full "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection > explicit.ll
  $ sed '/^; ModuleID = /d' all.ll > default-normalized.ll
  $ sed '/^; ModuleID = /d' explicit.ll > explicit-normalized.ll
  $ cmp -s default-normalized.ll explicit-normalized.ll

The file spelling selects the same root. O0 exposes the original helper body;
selection preserves whatever that production optimization level actually emits.

  $ linea dump-asm --function=marker "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection/main.lin > file.s
  $ awk '/-- Begin function marker([[:space:]]|$)/ { p=1 } p { print } /-- End function/ && p { exit }' file.s > file-body.s
  $ cmp -s selected-body.s file-body.s
  $ linea dump-llvm -O0 --function=work.identity "$LINEA_ROOT"/tests/cmd/fixtures/native_inspection/main.lin > original.ll
  $ grep -c '^define ' original.ll
  2
  $ grep -c 'no standalone function body in optimized artifact' original.ll
  0
  [1]

Changing source presentation leaves the complete optimizer input unchanged.
A pass-through tool records the real invocation and runs the original Clang.

  $ mkdir tools
  $ cp "$LINEA_ROOT/tests/cmd/fixtures/native_inspection_cc.sh" tools/cc
  $ chmod +x tools/cc
  $ real_cc="$(command -v cc)"
  $ PATH="$PWD/tools:$PATH" LINEA_REAL_CC="$real_cc" LINEA_NATIVE_FLAGS="$PWD/user.flags" LINEA_NATIVE_INPUT="$PWD/user-input.ll" linea dump-llvm --function=marker "$LINEA_ROOT/tests/cmd/fixtures/native_inspection" > observed-user.ll
  $ PATH="$PWD/tools:$PATH" LINEA_REAL_CC="$real_cc" LINEA_NATIVE_FLAGS="$PWD/all.flags" LINEA_NATIVE_INPUT="$PWD/all-input.ll" linea dump-llvm --scope=all --detail=full "$LINEA_ROOT/tests/cmd/fixtures/native_inspection" > observed-all.ll
  $ cmp -s user-input.ll all-input.ll
  $ grep -cx -- '-O2' user.flags
  1
  $ grep -cx -- '-emit-llvm' user.flags
  1
  $ grep -cx -- '-S' user.flags
  1
  $ grep -c '^define ' user-input.ll > before.count
  $ grep -c '^define ' observed-all.ll > after.count
  $ test "$(cat before.count)" -gt "$(cat after.count)"

Callback adapters are associated through actual production foreign-entry
metadata. Their source ownership does not come from a native symbol prefix.

  $ callback_root="$LINEA_ROOT/tests/ffi/a_copyable_handle_may_be_a_callback_context"
  $ linea dump-llvm --function=counter.seen "$callback_root" > callback.ll
  $ grep -c 'native called_back adapter .*for instance=' callback.ll
  1
  $ awk '/^define .*@.*lcb\./ { p=1 } p { print } /^}/ && p { exit }' callback.ll > callback-body.ll
  $ test -s callback-body.ll
  $ grep -q 'call.*@linea_foreign_enter(' callback-body.ll
