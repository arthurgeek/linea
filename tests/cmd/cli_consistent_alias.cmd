Consistent choice aliases are a single typed option. The explicit spelling
is parsed exactly once, even across subcommand scope and diagnostic refusal.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_consistent_alias.lin" --check-storage -O3 -o consistent
  $ ./consistent --first run --mode FIRST > accepted
  $ sed -n '/arguments begin/,$p' accepted
  arguments begin
  parse FIRST
  run First
  $ ./consistent --mode first run --first > accepted
  $ sed -n '/arguments begin/,$p' accepted
  arguments begin
  parse first
  run First
  $ ./consistent --first run --mode second > refused 2> err
  [64]
  $ sed -n '/arguments begin/,$p' refused
  arguments begin
  parse second
  exit 64
  $ grep -q "fields '--first' and '--mode' cannot be supplied together" err
  $ ./consistent --mode SECOND run --first > refused 2> err
  [64]
  $ sed -n '/arguments begin/,$p' refused
  arguments begin
  parse SECOND
  exit 64
  $ ./consistent --first run --first > refused 2> err
  [64]
  $ sed -n '/arguments begin/,$p' refused
  arguments begin
  exit 64
