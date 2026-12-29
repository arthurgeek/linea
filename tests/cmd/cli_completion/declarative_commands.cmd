Derived command enums use the same process entrypoint for owned payloads,
empty commands, help and required selection.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/commands_probe.lin" -o commands-probe
  $ ./commands-probe echo hello
  hello
  $ ./commands-probe version
  version 1

  $ ./commands-probe --help
  usage: commands-probe <command> [options]
  
  Demonstrate a command enum.
  
  commands:
    echo <message>
    version
    help              display this help message
  
  options:
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)

  $ ./commands-probe
  error: missing required argument 'command'
  usage: commands-probe <command> [options]
  
  Demonstrate a command enum.
  
  commands:
    echo <message>
    version
    help              display this help message
  
  options:
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  [64]
