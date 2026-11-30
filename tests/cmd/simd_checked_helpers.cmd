Ordinary indexed and lending loops lift transitive checked calls. Their vector
failure masks exclude inactive lanes. An invalid packet replays the calls in
scalar iteration order to report the original failure.

  $ source="$LINEA_ROOT/tests/codegen/simd_checked_helpers.lin"
  $ linea emit-mlir "$source" > helpers.mlir
  $ awk '/^  func.func private @linea[.]lanes[.]/{active=1} /^  }$/{active=0} active && /arith[.]muli .*vector</{mul++} active && /arith[.]divsi .*vector</{div++} active && /func.call @linea[.]lanes[.].* -> \(vector<.*vector<.*xi1>/ {checked++} END{exit !(mul && div && checked)}' helpers.mlir
  $ grep -q 'scf.condition(%loop_keep)' helpers.mlir
  $ mlir-opt helpers.mlir -o /dev/null
  $ LINEA_REAL_CC=$(command -v cc); export LINEA_REAL_CC
  $ mkdir no-vectorizers; cp "$LINEA_ROOT/tests/cmd/fixtures/lane_regions/no_vectorizers_cc.sh" no-vectorizers/cc; chmod +x no-vectorizers/cc
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O0 "$source"
  $ PATH="$PWD/no-vectorizers:$PATH" linea run --check-storage -O3 "$source"

The first lane fails in the nested multiplication. The second lane fails in
its earlier addition. The packet must report the first lane's multiplication.

  $ sed 's/Int32(1), -2/Int32(21474836), 2147483647/' "$source" > packed.lin
  $ sed 's/@simd //' packed.lin > scalar.lin
  $ for opt in 0 3; do
  >     for mode in packed scalar; do
  >         if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage "$1" "$2.lin" > "$2.out" 2> "$2.err"; exit "$?"' sh "-O$opt" "$mode" 2>/dev/null; then
  >             echo "$mode accepted a checked helper overflow"; exit 1
  >         fi
  >     done
  >     grep -q 'linea: integer overflow at ' packed.err || exit
  >     sed 's/packed[.]lin/scalar.lin/g' packed.err > normalized.err
  >     cmp scalar.err normalized.err || exit
  > done

The checked call still executes when its result is unused.

  $ awk '/output\[i\] = compute/ { print "        let _discarded = compute(values[i])"; print "        output[i] = values[i]"; next } { print }' packed.lin > discarded.lin
  $ if PATH="$PWD/no-vectorizers:$PATH" sh -c 'linea run --check-storage -O3 discarded.lin > discarded.out 2> discarded.err; exit "$?"' 2>/dev/null; then echo 'discarded call lost its failure'; exit 1; fi
  $ sed 's/discarded[.]lin/scalar.lin/g' discarded.err > normalized.err
  $ cmp scalar.err normalized.err

A uniform runtime bound can be very large. A checked helper loop must return
its failure mask promptly once an active lane fails.

  $ sed 's/black_box(UInt64(2))/black_box(UInt64(9223372036854775807))/' "$source" > counted.lin
  $ PATH="$PWD/no-vectorizers:$PATH" linea build --check-storage -O3 counted.lin -o counted
  $ status=0; sh -c 'timeout 10 ./counted > counted.out 2> counted.err; exit "$?"' 2>/dev/null || status=$?; test "$status" = 134 && grep -q 'linea: integer overflow at ' counted.err
