Indirect callables transport the complete Option and Result representations.
The tests cross both sides of each return ABI, including fresh None and error
alternatives and a Result that returns ownership of its columnar vector in Err.

  $ source="$LINEA_ROOT/tests/cmd/fixtures/growable_callable_abi/sum_payloads.lin"
  $ linea run --check-storage -O0 "$source"
  $ linea run --check-storage -O3 "$source"
  $ linea dump-mir "$source" > sums.mir
  $ grep 'call_indirect' sums.mir | grep -Fc ' : @soa Option[Slice[Particle]]'
  1
  $ grep 'call_indirect' sums.mir | grep -Fc ' : @soa Result[Slice[Particle], UInt8]'
  1
  $ grep 'call_indirect' sums.mir | grep -Fc ' : @soa Result[(), Vec[Particle, SystemAllocator]]'
  1

An ordinary Option parameter cannot substitute for the qualified callable ABI.

  $ sed '/^alias Require /s/options: @soa Option/options: Option/' "$source" > wrong_layout.lin
  $ linea check wrong_layout.lin 2> wrong_layout.err
  [1]
  $ grep -Fc 'error[T-Mismatch]' wrong_layout.err
  2
  $ grep -Fq 'found `fn(sink @soa Option[Slice[Particle]])' wrong_layout.err
