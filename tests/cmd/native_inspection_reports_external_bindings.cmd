Selected extern declarations retain source identity and report their canonical
C binding even when the inspected Linea module contains only a declaration.
The prototype resolver maps both source spellings to the same actual symbol.

  $ root="$LINEA_ROOT/tests/ffi/two_externs_c_gives_one_symbol_share_it"
  $ linea dump-llvm --function=pairs.pairs_add "$root" > add.ll
  $ grep -c '^; source declaration pairs.pairs_add ' add.ll
  1
  $ grep -c '^; native symbol pairs_add: no standalone function body in optimized artifact' add.ll
  1
  $ grep -c '^define ' add.ll
  0
  [1]
  $ linea dump-llvm --function=pairs.pairs_sum "$root" > sum.ll
  $ grep -c '^; source declaration pairs.pairs_sum ' sum.ll
  1
  $ grep -c '^; native symbol pairs_add: no standalone function body in optimized artifact' sum.ll
  1
  $ grep -c '^; native symbol pairs_sum' sum.ll
  0
  [1]
  $ linea dump-asm --function=pairs.pairs_sum "$root" > sum.s
  $ grep -Ec '^[;#] source declaration pairs.pairs_sum ' sum.s
  1
  $ grep -Ec '^[;#] native symbol _?pairs_add: no standalone function body in optimized artifact' sum.s
  1
