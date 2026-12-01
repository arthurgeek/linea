Public partial memory helpers use target-selected packed reads and writes for
full-active regions. The source uses an odd extent, scalar-aligned subspans and
raw Float32 bits. Execution checks every output and the untouched prefix.
This checks final LLVM IR separately from consumer arithmetic specialization.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_memory"; checker="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_memory.awk"
  $ linea dump-llvm -O3 "$source" --scope=all > optimized
  $ awk -f "$checker" optimized
  public partial load and store retain packed snapshot transfers
  $ linea run --check-storage -O0 "$source"
  partial odd guard raw bits retained
  $ linea run --check-storage -O3 "$source"
  partial odd guard raw bits retained

Removing packed writes must invalidate the mechanism check.

  $ awk '!/store <[0-9]+ x float>/' optimized > missing-writes
  $ if awk -f "$checker" missing-writes > actual 2>&1; then cat actual; echo "accepted missing packed writes"; exit 1; fi

Verifier-valid checker controls must distinguish a private snapshot from the
actual second heap owner, independently of value-use counts.

  $ control="$LINEA_ROOT/tests/cmd/fixtures/simd_partial_memory_checker.ll"
  $ opt -passes=verify -disable-output "$control"
  $ awk -f "$checker" "$control"
  public partial load and store retain packed snapshot transfers
  $ reject_copy() { opt -passes=verify -disable-output "$1" || return 1; if awk -f "$checker" "$1" > actual 2>&1; then cat actual; echo "accepted $2"; return 1; fi; echo "$2 rejected"; }
  $ sed 's/ptr %output, align 4/ptr %temporary, align 4/' "$control" > duplicate-snapshot.ll
  $ reject_copy duplicate-snapshot.ll duplicate-snapshot-is-not-publication
  duplicate-snapshot-is-not-publication rejected
  $ sed 's/ptr %output, align 4/ptr %source, align 4/' "$control" > wrong-owner.ll
  $ reject_copy wrong-owner.ll publication-to-input-owner
  publication-to-input-owner rejected
