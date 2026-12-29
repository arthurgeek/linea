Checked lookup distinguishes absent variables and invalid UTF-8, while the
ordinary API continues to treat invalid UTF-8 as absent.

  $ linea build "$LINEA_ROOT"/tests/cmd/fixtures/env_checked_lookup.lin -o lookup
  $ env -u LINEA_CHECKED_VALUE ./lookup
  checked: absent
  ordinary: absent
  $ LINEA_CHECKED_VALUE=hello ./lookup
  checked: hello
  ordinary: hello
  $ LINEA_CHECKED_VALUE="a$(printf '\377')z" ./lookup
  checked: invalid UTF-8 at 1
  ordinary: absent
