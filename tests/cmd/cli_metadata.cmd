Inline typed argument metadata shares parsing, constraints, help and process
exit statuses with the existing command schema. Aliases supply their
canonical field exactly once; typed defaults and paired refined positionals
are decoded through the normal record lifecycle.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_metadata/interactive.lin" -o interactive
  $ ./interactive
  Cpu 150 false
  $ ./interactive --gpu -n3 --verbose 1 0
  Gpu 3 true
  1 0
  $ ./interactive --device cpu 0 1
  Cpu 150 false
  0 1

  $ ./interactive --help
  usage: interactive [A] [B] [options]
  
  Train a small classifier.
  
  options:
    --cpu                             Equivalent to --device Cpu
    --gpu                             Equivalent to --device Gpu
    --verbose
    --device <value>                  Device request. (default: Cpu)
    -n, --steps <value>               Training updates. [range: >= 1] (default: 150)
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  
  choices:
    --device: cpu, gpu
  
  expected values:
    A: value in 0..=1
    B: value in 0..=1
  
  constraints:
    A and B must be supplied together
  $ ./interactive --steps 0 > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: invalid value '0' for option '--steps'
  $ ./interactive 2 1 > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: invalid value '2' for argument 'A'
  $ ./interactive 1 > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: fields 'A' and 'B' must be supplied together
  $ ./interactive --gpu --device cpu > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: duplicate option '--device'
  $ ./interactive --device nope > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: invalid value 'nope' for option '--device'

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_metadata/dependency.lin" -o dependency
  $ ./dependency
  $ ./dependency --init 7 --export
  $ ./dependency --export > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: field '--export' requires '--init'
  $ ./dependency --resume 1 --init 7 > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: fields '--resume' and '--init' cannot be supplied together
  $ grep -F -- '--export requires --init' rejected.txt
    --export requires --init

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/cli_metadata/float_bounds.lin" -o float_bounds
  $ ./float_bounds
  $ ./float_bounds --rate 0.5
  $ ./float_bounds --rate 0.1 > rejected.txt 2>&1
  [64]
  $ head -n 1 rejected.txt
  error: invalid value '0.1' for option '--rate'
