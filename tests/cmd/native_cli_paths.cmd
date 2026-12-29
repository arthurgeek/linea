Native byte CLI paths preserve the operating system's undecodable argument bytes.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/native_cli/probe.lin" -o native-path
  $ name=$(printf 'file-\377'); ./native-path "$name"
  file-\xff
  $ ./native-path --file "$name"
  file-\xff
  $ ./native-path "--file=$name"
  file-\xff
  $ ./native-path "-f$name"
  file-\xff
  $ dash=$(printf '\055\377'); ./native-path -- "$dash"
  -\xff
  $ ./native-path --complete "$name" | tr '\000' '\n'
  files
  $ ./native-path --complete "--file=$name" | tr '\000' '\n'
  attached
  --file=

The native path can be opened on each filesystem. Linux filesystems used by
CI also admit undecodable names, while macOS APFS rejects them before open.

  $ printf 'ordinary path\n' > ordinary-file; ./native-path --load ordinary-file
  ordinary path
  $ if test "$(uname -s)" = Linux; then
  >     printf 'native path\n' > "$name" || exit 1
  >     ./native-path --load "--file=$name" > opened || exit 1
  >     test "$(cat opened)" = 'native path' || exit 1
  > fi
