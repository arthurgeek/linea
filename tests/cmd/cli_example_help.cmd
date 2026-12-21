The examples use the command schema to answer help without opening a file,
fetching a page or requiring operands.

  $ linea build "$LINEA_ROOT/examples/link-checker" -o links
  $ ./links --help > help
  $ grep -q -- '--jobs' help
  $ ./links -h > short-help
  $ cmp help short-help
  $ linea build "$LINEA_ROOT/examples/github-issues" -o issues
  $ ./issues --help > help
  $ grep -q -- '--pages' help
  $ grep -q -- '--trust-api' help
  $ GITHUB_TOKEN=fixture-token ./issues owner/repo --api HTTP://127.0.0.1:1 --trust-api > out 2> err
  [1]
  $ test ! -s out && grep -q 'requires an HTTPS API' err
  $ GITHUB_TOKEN=fixture-token ./issues owner/repo --api https://127.0.0.1:1 > out 2> err
  [1]
  $ test ! -s out && grep -q 'use --trust-api' err
  $ GITHUB_TOKEN=fixture-token ./issues owner/repo --api HTTPS://API.GITHUB.COM:443 --pages 0
  0 open in owner/repo, 0 pages
  $ ./issues -h > short-help
  $ cmp help short-help
  $ linea build "$LINEA_ROOT/examples/wait_for_service.lin" -o wait_for_service
  $ ./wait_for_service --help > help
  $ grep -q 'SECONDS' help
  $ ./wait_for_service 5432 1 extra > out 2> err
  [64]
  $ test ! -s out && grep -q 'unexpected argument' err
  $ ./wait_for_service 5432 18446744074 > out 2> err
  [64]
  $ test ! -s out && grep -q 'representable duration' err
  $ ./wait_for_service 5432 invalid > out 2> err
  [64]
  $ test ! -s out && grep -q 'invalid value' err
  $ ./wait_for_service 5432 "$(printf '\377')" > out 2> err
  [64]
  $ test ! -s out && grep -q 'argument 2 is not valid UTF-8' err
