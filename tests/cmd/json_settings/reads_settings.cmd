The settings reader, built once, decodes each file below into its settings
and writes them back as JSON, or says why it cannot.

  $ linea build "$LINEA_ROOT"/examples/json_settings.lin -o settings

A file that holds every field decodes and is written back.

  $ ./settings "$LINEA_ROOT"/tests/cmd/json_settings/settings.json > out
  $ cat out
  {"name":"gateway","ports":[443,8443],"enabled":true}

A field the settings do not declare is refused, naming where it sits.

  $ ./settings "$LINEA_ROOT"/tests/cmd/json_settings/unknown.json > out
  unknown field at $["extra"]
  [1]
  $ cat out

A value of the wrong kind inside a list is refused, naming its index.

  $ ./settings "$LINEA_ROOT"/tests/cmd/json_settings/nested.json > out
  wrong kind of value at $["ports"][1]
  [1]
  $ cat out

Settings that decode but break a rule of their own are refused with the rule.

  $ ./settings "$LINEA_ROOT"/tests/cmd/json_settings/domain.json > out
  ports must be nonzero
  [1]
  $ cat out

The shared configuration record has checked defaults, and file fields
override only the values actually provided by the file.

  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_WORKERS -u LINEA_SERVICE_VERBOSE ./settings --service
  {"port":8080,"workers":8,"verbose":false}
  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_WORKERS -u LINEA_SERVICE_VERBOSE ./settings --service "$LINEA_ROOT"/tests/cmd/json_settings/service_partial.json
  {"port":8080,"workers":3,"verbose":false}
  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_WORKERS -u LINEA_SERVICE_VERBOSE ./settings --service "$LINEA_ROOT"/tests/cmd/json_settings/service.json
  {"port":9090,"workers":4,"verbose":true}

Environment values override decoded file values, and actual CLI presence takes
precedence even when the explicit value equals the declared default.

  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_VERBOSE LINEA_SERVICE_WORKERS=6 ./settings --service "$LINEA_ROOT"/tests/cmd/json_settings/service.json --port 8080 --quiet
  {"port":8080,"workers":6,"verbose":false}
  $ env -u LINEA_SERVICE_PORT LINEA_SERVICE_WORKERS=6 LINEA_SERVICE_VERBOSE=false ./settings --service "$LINEA_ROOT"/tests/cmd/json_settings/service.json --workers 8 --verbose
  {"port":9090,"workers":8,"verbose":true}
  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_VERBOSE LINEA_SERVICE_WORKERS=0 ./settings --service
  invalid LINEA_SERVICE_WORKERS
  [1]
  $ ./settings --service --quiet --verbose
  --verbose conflicts with --quiet
  [1]
  $ ./settings --workers 8
  service tuning options require --service
  [1]

An explicitly supplied invalid value must fail before any default or
configuration file can replace it.

  $ ./settings --service --workers 0 > invalid.out 2> invalid.err
  [1]
  $ test ! -s invalid.out
  $ grep -Fq "invalid value '0' for option '--workers'" invalid.err
  $ ./settings --service --port bad > invalid.out 2> invalid.err
  [1]
  $ test ! -s invalid.out
  $ grep -Fq "invalid value 'bad' for option '--port'" invalid.err

Invalid UTF-8 in a present environment override is a refusal, even with an
explicit CLI replacement.

  $ env -u LINEA_SERVICE_WORKERS -u LINEA_SERVICE_VERBOSE LINEA_SERVICE_PORT="$(printf '\377')" ./settings --service --port 8080
  invalid LINEA_SERVICE_PORT
  [1]
  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_VERBOSE LINEA_SERVICE_WORKERS="$(printf '\377')" ./settings --service
  invalid LINEA_SERVICE_WORKERS
  [1]
  $ env -u LINEA_SERVICE_PORT -u LINEA_SERVICE_WORKERS LINEA_SERVICE_VERBOSE="$(printf '\377')" ./settings --service
  invalid LINEA_SERVICE_VERBOSE
  [1]

Informational invocations complete before resolving file or environment
configuration.

  $ LINEA_SERVICE_WORKERS=0 ./settings --service --help > help
  $ grep -q -- '--workers' help
  $ LINEA_SERVICE_WORKERS=0 ./settings --generate-completions bash settings > completions
  $ grep -q '_linea_' completions
