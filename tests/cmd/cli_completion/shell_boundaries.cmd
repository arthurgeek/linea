Completion token boundaries and attached values. The native query is common to
all adapters. Exercise each installed shell without changing its configuration.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/probe.lin" -o probe
  $ ./probe --complete '--device=me' | tr '\000' '\n'
  attached
  --device=
  $ ./probe --complete '-qdme' | tr '\000' '\n'
  attached
  -qd
  $ ./probe --complete '--mode=me' | tr '\000' '\n'
  attached_choices
  --mode=
  metal
  $ ./probe --complete '-qmvu' | tr '\000' '\n'
  attached_choices
  -qm
  vulkan
  $ ./probe --complete 'm' 'two words' --mode | tr '\000' '\n'
  none
  metal
  $ ./probe --complete 'me' --device=cpu --device | tr '\000' '\n'
  none
  $ ./probe --complete '--on' 'two words' "$(printf 'a\nb')" | tr '\000' '\n'
  none
  --only
  $ ./probe --generate-completions fish probe > probe.fish
  $ ./probe --generate-completions bash probe > probe.bash
  $ ./probe --generate-completions zsh probe > probe.zsh
  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/other.lin" -o other
  $ ./other --generate-completions fish other > other.fish
  $ ./other --generate-completions bash other > other.bash
  $ ./other --generate-completions zsh other > other.zsh
  $ touch media-file
  $ cp probe 'probe copy café-日本😀'
  $ ./probe --generate-completions bash './probe copy café-日本😀' > probe-path.bash
  $ if command -v fish >/dev/null 2>&1; then fish --no-config "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/fish.fish"; fi
  $ if test -x /bin/bash; then /bin/bash "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/bash.bash"; fi
  $ if command -v bash >/dev/null 2>&1 && bash -c 'type complete >/dev/null 2>&1'; then bash "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/bash.bash"; fi
  $ if command -v zsh >/dev/null 2>&1; then zsh -f "$LINEA_ROOT/tests/cmd/fixtures/cli_completion/zsh.zsh"; fi
  $ ./probe --generate-completions zsh 'alpha=beta'
  error: Zsh completion cannot register an executable name containing =
  [64]
  $ ./probe --generate-completions fish -p
  error: completion executable names must not begin with a dash; use an explicit path
  [64]
