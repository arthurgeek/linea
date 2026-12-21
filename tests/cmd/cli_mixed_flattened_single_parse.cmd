A flattened argument group may contain an arbitrary handwritten descriptor.
Its typed validation is eager; proven generated fields retain one parser call
per supplied value, including the selected child's fields. A later eager
refusal preserves the earlier generated field's diagnostic.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_mixed_flattened_settlement.lin" --check-storage -O3 -o mixed
  $ ./mixed --root root --manual manual --prefix prefix finish --leaf leaf --inner inner --suffix suffix --tail tail > accepted.txt
  $ grep '^parse ' accepted.txt | sort
  parse inner
  parse leaf
  parse manual
  parse manual
  parse prefix
  parse root
  parse suffix
  parse tail
  $ grep '^release ' accepted.txt | sort
  release inner
  release leaf
  release manual
  release manual
  release prefix
  release root
  release suffix
  release tail
  $ grep -q '^run root manual tail$' accepted.txt
  $ ./mixed --root '!root' --manual '!manual' --prefix prefix finish --leaf leaf --inner inner --suffix suffix --tail tail > refused.txt 2>&1
  [64]
  $ grep -q "^reason invalid value '!root' for option '--root'" refused.txt
  $ grep '^parse ' refused.txt | sort
  parse !manual
  parse !root
  $ ./mixed --root root --manual '!manual' --prefix prefix finish --leaf leaf --inner inner --suffix suffix --tail tail > refused.txt 2>&1
  [64]
  $ grep -q "^reason invalid value '!manual' for option '--manual'" refused.txt
  $ grep '^parse ' refused.txt | sort
  parse !manual
  parse root
  $ grep '^release ' refused.txt
  release root
  $ ./mixed --root root --manual refuse --prefix prefix finish --leaf leaf --inner inner --suffix suffix --tail tail > refused.txt 2>&1
  [64]
  $ grep -q '^reason argument decoder refused a checked schema$' refused.txt
  $ grep -q '^usage: flat finish' refused.txt
  $ grep '^parse ' refused.txt | sort
  parse refuse
  parse refuse
  parse root
  $ grep '^release ' refused.txt | sort
  release refuse
  release refuse
  release root

A flattened ancestor may have no local proven slots at all. The generated
selected child still retains its own proof and one parse per supplied value.

  $ LINEA_TEST_BARE=1 ./mixed --manual manual finish --leaf leaf > bare.txt
  $ grep '^parse ' bare.txt | sort
  parse leaf
  parse manual
  parse manual
  $ grep '^release ' bare.txt | sort
  release leaf
  release manual
  release manual
  $ grep -q '^run bare manual$' bare.txt

The process boundary reports the original custom error and the reached
command's contextual usage without replaying typed validators.

  $ LINEA_TEST_BARE=1 ./mixed --manual refuse finish --leaf leaf > bare.txt 2>&1
  [64]
  $ grep -q '^error: manual refusal$' bare.txt
  $ grep -q '^usage: bare finish' bare.txt
  $ grep '^parse ' bare.txt | sort
  parse refuse
  parse refuse
  $ grep '^release ' bare.txt | sort
  release refuse
  release refuse
