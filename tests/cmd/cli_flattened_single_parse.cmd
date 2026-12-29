A nested flattened command shares the typed receipt of its enclosing record.
The enclosing fields before the flattened group decode first, the group's
direct child precedes its own fields, and later fields settle in declaration
order. Refusals release every successfully constructed owned value exactly once.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_flattened_settlement.lin" --check-storage -O3 -o flat
  $ ./flat --root root --prefix prefix finish --leaf leaf --inner inner --suffix suffix --tail tail > accepted.txt
  $ grep -E '^(parse |run )' accepted.txt
  parse root
  parse prefix
  parse leaf
  parse inner
  parse suffix
  parse tail
  run root tail
  $ grep '^release ' accepted.txt | sort
  release inner
  release leaf
  release prefix
  release root
  release suffix
  release tail
  $ ./flat --root '!root' --prefix prefix finish --leaf '!leaf' --inner inner --suffix suffix --tail tail > refused.txt 2>&1
  [64]
  $ grep -E '^(parse |release |run )' refused.txt
  parse !root
  $ grep -q '^usage: flat <command>' refused.txt
  $ ./flat --root root --prefix prefix finish --leaf '!leaf' --inner inner --suffix suffix --tail tail > refused.txt 2>&1
  [64]
  $ grep -E '^(parse |run )' refused.txt
  parse root
  parse prefix
  parse !leaf
  $ grep '^release ' refused.txt | sort
  release prefix
  release root
  $ grep -q '^usage: flat finish' refused.txt
  $ ./flat --root root --prefix prefix finish --leaf leaf --inner '!inner' --suffix suffix --tail tail > refused.txt 2>&1
  [64]
  $ grep -E '^(parse |run )' refused.txt
  parse root
  parse prefix
  parse leaf
  parse !inner
  $ grep '^release ' refused.txt | sort
  release leaf
  release prefix
  release root
  $ grep -q '^usage: flat <command>' refused.txt
  $ ./flat --root root --prefix prefix finish --leaf leaf --inner inner --suffix suffix > refused.txt 2>&1
  [64]
  $ grep -q '^reason missing required option' refused.txt
  $ grep -q '^usage: flat <command>' refused.txt
  $ grep -E '^(parse |release |run )' refused.txt
  [1]
