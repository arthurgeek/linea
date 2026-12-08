Ordinary callees specialize for storage and execution independently.
The MIR view shows the physical slot and the requested computation.

  $ linea dump-mir --function=update "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/staged_record_bits.lin" > update.mir
  $ awk '/^function / { body++ } /^local \$0 @soa / { soa[body]=1 } /^@simd loop / { simd[body]=1 } END { for (i=1;i<=body;i++) print (soa[i]?"SoA":"ordinary"), (simd[i]?"SIMD requested":"no SIMD request") }' update.mir | LC_ALL=C sort
  SoA SIMD requested
  ordinary SIMD requested
  ordinary no SIMD request

Columnar storage alone adds no execution request.

  $ linea dump-mir --function=replace "$LINEA_ROOT/tests/arrays/columnar/row_assignment_snapshots_moved_value.lin" > replace.mir
  $ awk '/^function / { body++ } /^local \$0 @soa / { soa[body]=1 } /^@simd loop / { simd[body]=1 } END { for (i=1;i<=body;i++) print (soa[i]?"SoA":"ordinary"), (simd[i]?"SIMD requested":"no SIMD request") }' replace.mir | LC_ALL=C sort
  SoA no SIMD request
  ordinary no SIMD request
