Derived leaf records parse each supplied value once. Owned values settle on
success and refusal, including repeated and paired fields. The dynamic schema
remains checked; process reporting does not repeat the typed parser.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_plain_settlement.lin" --check-storage -O3 -o parse_plain_settlement
  $ ./parse_plain_settlement --value a --optional b
  schema begin
  arguments begin
  parse a
  parse b
  run a true
  release b
  release a
  $ ./parse_plain_settlement --value a --optional '!' > rejected.txt 2>&1
  [64]
  $ grep -E '^(schema begin|arguments begin|parse |release |error:|exit )' rejected.txt
  schema begin
  arguments begin
  parse a
  parse !
  release a
  error: invalid value '!' for option '--optional'
  exit 64

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_pair_settlement.lin" --check-storage -O3 -o parse_pair_settlement
  $ ./parse_pair_settlement a b
  schema begin
  arguments begin
  parse a
  parse b
  run true
  release b
  release a
  $ ./parse_pair_settlement
  schema begin
  arguments begin
  run false
  $ ./parse_pair_settlement a '!' > rejected.txt 2>&1
  [64]
  $ grep -E '^(schema begin|arguments begin|parse |release |error:|exit )' rejected.txt
  schema begin
  arguments begin
  parse a
  parse !
  release a
  error: invalid value '!' for argument 'B'
  exit 64
  $ ./parse_pair_settlement a > rejected.txt 2>&1
  [64]
  $ grep -E '^(schema begin|arguments begin|parse |release |error:|exit )' rejected.txt
  schema begin
  arguments begin
  parse a
  release a
  error: fields 'A' and 'B' must be supplied together
  exit 64

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_settlement.lin" --check-storage -O3 -o parse_settlement
  $ ./parse_settlement --value a --extra b --extra c --optional d
  schema begin
  arguments begin
  parse a
  parse b
  parse c
  parse d
  run a 2 true
  release d
  release c
  release b
  release a
  $ ./parse_settlement --value a --extra b --extra '!' > rejected.txt 2>&1
  [64]
  $ grep -E '^(schema begin|arguments begin|parse |release |error:|exit )' rejected.txt
  schema begin
  arguments begin
  parse a
  parse b
  parse !
  release b
  release a
  error: invalid value '!' for option '--extra'
  exit 64

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_alias_default.lin" --check-storage -O3 -o parse_alias_default
  $ ./parse_alias_default
  schema begin
  parse 1
  parse 2
  arguments begin
  parse 1
  run 1
  $ ./parse_alias_default --two
  schema begin
  parse 1
  parse 2
  arguments begin
  parse 2
  run 2
  $ ./parse_alias_default --value 3
  schema begin
  parse 1
  parse 2
  arguments begin
  parse 3
  run 3

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_choice_settlement.lin" --check-storage -O3 -o parse_choice_settlement
  $ ./parse_choice_settlement --modes first --modes second
  parse first
  parse second
  arguments begin
  parse first
  parse second
  run 2
  $ ./parse_choice_settlement --modes first --modes hidden --modes '!' > rejected.txt 2>&1
  [64]
  $ grep -E '^(schema begin|arguments begin|parse |release |error:|exit )' rejected.txt
  parse first
  parse second
  arguments begin
  parse first
  parse hidden
  error: invalid value 'hidden' for option '--modes'
  exit 64

An explicit version is a successful informational invocation. Required
positionals are bypassed, the application is not invoked and an output
failure reports status one.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/version_process.lin" --check-storage -O3 -o version_process
  $ ./version_process --version
  application 1.0
  $ ./version_process -V
  application 1.0
  $ ./version_process 12
  run 12
  $ ./version_process --version >&- 2> version-error.txt
  [1]
  $ grep -q '^error: cannot write the version:' version-error.txt
