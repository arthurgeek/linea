A non-terminating derived command record settles its selected child before
ancestor fields. Repeated global spellings retain their exact failure scope
even after the application maps a typed reason to a domain diagnostic.
Native byte paths and explicit omissions retain the existing schema contract.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_single_parse/parse_nested_settlement.lin" --check-storage -O3 -o nested
  $ ./nested --shared root branch --shared branch finish --shared leaf
  parse leaf
  parse branch
  parse root
  run root
  release leaf
  release branch
  release root
  $ ./nested --shared '!root' branch --shared '!branch' finish --shared='!leaf' > result.txt 2>&1
  [64]
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  parse !leaf
  reason invalid value '!leaf' for option '--shared'
  error: invalid supplied option
  usage: nested branch finish [options]
  $ ./nested --shared '!root' branch --shared '!branch' finish --shared leaf > result.txt 2>&1
  [64]
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  parse leaf
  parse !branch
  release leaf
  reason invalid value '!branch' for option '--shared'
  error: invalid supplied option
  usage: nested branch <command> [options]
  $ ./nested branch --shared branch finish --shared leaf > result.txt 2>&1
  [64]
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  parse leaf
  parse branch
  release leaf
  release branch
  reason missing required option '--shared'
  error: missing required option '--shared'
  usage: nested <command> [options]
  $ ./nested --shared root branch finish --shared leaf > result.txt 2>&1
  [64]
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  parse leaf
  release leaf
  reason missing required option '--shared'
  error: missing required option '--shared'
  usage: nested branch <command> [options]
  $ ./nested --shared root --notify note branch --shared branch finish --shared leaf > result.txt 2>&1
  [64]
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  parse leaf
  parse branch
  parse root
  release root
  parse note
  release note
  release leaf
  release branch
  reason field '--notify' requires '--backup'
  error: field '--notify' requires '--backup'
  usage: nested <command> [options]
  $ ./nested --shared '!root' --notify note branch --shared branch finish --shared leaf > result.txt 2>&1
  [64]
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  parse leaf
  parse branch
  parse !root
  release leaf
  release branch
  reason invalid value '!root' for option '--shared'
  error: invalid supplied option
  usage: nested <command> [options]
  $ ./nested --shared root empty
  parse root
  run root
  release root
  $ name=$(printf 'file-\377'); ./nested --shared root --config "$name" branch --shared branch finish --shared leaf
  parse leaf
  parse branch
  parse root
  run root
  release leaf
  release branch
  release root
  $ ./nested --shared root branch finish --help > result.txt 2>&1
  $ grep -E '^(parse |release |reason |error:|usage:|run )' result.txt
  usage: nested branch finish [options]
