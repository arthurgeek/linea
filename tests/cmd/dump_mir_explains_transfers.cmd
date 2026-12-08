An optional MIR explanation identifies the snapshot taken before the
destination index reinitializes the source. Ordinary dumps stay unchanged.

  $ source="$LINEA_ROOT/tests/arrays/columnar/row_assignment_snapshots_moved_value.lin"
  $ linea dump-mir --function=replace "$source" > plain.mir
  $ linea dump-mir --function=replace --explain-transfers "$source" > explained.mir
  $ grep -q 'move_value.* // snapshot the source before evaluating the assignment destination' explained.mir
  $ sed 's/ \/\/ snapshot the source before evaluating the assignment destination$//' explained.mir > normalized.mir
  $ cmp plain.mir normalized.mir

  $ source="$LINEA_ROOT/tests/arrays/columnar/row_copy_and_owning_iteration.lin"
  $ linea dump-mir --explain-transfers "$source" > copies.mir
  $ grep -Fq ' // preserve the independent value requested by copy(...)' copies.mir

A swizzle explains why it saves its operand before the lane writes.

  $ source="$LINEA_ROOT/tests/numerical_values/swizzle_indexed_assignment_evaluates_once.lin"
  $ linea dump-mir --detail=full --explain-transfers "$source" > swizzle.mir
  $ grep -q 'copy_value.* // snapshot source lanes before the swizzle writes' swizzle.mir

Only the MIR view accepts this option.

  $ if linea dump-mono --explain-transfers "$source" > unsupported.out 2> unsupported.err; then exit 1; fi
  $ grep -Fq 'it belongs to `dump-mir`' unsupported.err
