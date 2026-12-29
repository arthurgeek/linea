The unit converter, built once and run on each kind of measurement.

  $ linea build "$LINEA_ROOT"/examples/unit_converter.lin -o units

Each kind converts through its base unit and prints two decimals.

  $ ./units length 5 km mi
  5.0 km = 3.11 mi
  $ ./units weight 2.5 lb kg
  2.5 lb = 1.13 kg
  $ ./units temperature 100 C F
  100.0 C = 212.00 F
  $ ./units units
  length: mm cm m km in ft mi
  weight: g kg oz lb
  temperature: C F K

`--help` writes the help of the command it follows to standard output and
exits with 0.

  $ ./units --help
  usage: unit_converter <command>
  
  Convert a measurement from one unit to another
  
  commands:
    length <value> <from> <to>         convert mm, cm, m, km, in, ft or mi
    weight <value> <from> <to>         convert g, kg, oz or lb
    temperature <value> <from> <to>    convert C, F or K
    units                              list the units of each kind
  $ ./units temperature --help
  usage: unit_converter temperature <value> <from> <to>
  
  convert C, F or K
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to

A value the parse refuses is reported with the help of its command, and the
program exits with 64.

  $ ./units length five m ft
  error: invalid value 'five' for argument 'value'
  usage: unit_converter length <value> <from> <to>
  
  convert mm, cm, m, km, in, ft or mi
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to
  [64]
  $ ./units length 5 km
  error: missing required argument 'to'
  usage: unit_converter length <value> <from> <to>
  
  convert mm, cm, m, km, in, ft or mi
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to
  [64]

A value the parse accepts but the conversion cannot use is reported the same
way. A negative number is a value, not an option, so it reaches the
conversion; after `--` every word is a value, so `--` changes nothing here.

  $ ./units length -2 m ft
  error: a length cannot be negative
  usage: unit_converter length <value> <from> <to>
  
  convert mm, cm, m, km, in, ft or mi
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to
  [64]
  $ ./units temperature -300 C K
  error: no temperature is below absolute zero
  usage: unit_converter temperature <value> <from> <to>
  
  convert C, F or K
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to
  [64]
  $ ./units temperature -- -300 C K
  error: no temperature is below absolute zero
  usage: unit_converter temperature <value> <from> <to>
  
  convert C, F or K
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to
  [64]
  $ ./units weight 3 kg ft
  error: weight units are g, kg, oz and lb
  usage: unit_converter weight <value> <from> <to>
  
  convert g, kg, oz or lb
  
  arguments:
    <value>            the amount to convert
    <from>             the unit the amount is in
    <to>               the unit to convert to
  [64]

The opt-in adapters share the command schema and partial parser. An explicit
executable name lets a completion script register the name this test built.

  $ ./units --generate-completions fish units > units.fish
  $ tail -n 1 units.fish
  complete -c 'units' -f -a '(__linea_756e697473_complete)'
  $ ./units --generate-completions bash units > units.bash
  $ tail -n 1 units.bash
  complete -o filenames -F _linea_756e697473_complete -- 'units'
  $ ./units --generate-completions zsh units > units.zsh
  $ tail -n 1 units.zsh
  compdef _linea_756e697473_complete 'units'
  $ ./units --complete le | tr '\000' '\n'
  none
  length
  $ ./units --complete '' length | tr '\000' '\n'
  files
  --help
  -h
  $ ./units --complete '--' length -- | tr '\000' '\n'
  files
  $ ./units --complete '' length 5 km mi | tr '\000' '\n'
  none
  --help
  -h
  $ ./units --generate-completions unknown
  error: expected fish, bash or zsh
  [64]
  $ ./units --generate-completions fish ''
  error: completion requires a nonempty executable name
  [64]
  $ ./units --generate-completions fish "$(printf '\377')"
  error: argument 3 is not valid UTF-8
  [64]
  $ ./units --complete '' "$(printf '\377')"
  [64]
  $ ./units --hlep 2> typo.err
  [64]
  $ head -n 2 typo.err
  error: unrecognized option '--hlep'
  Did you mean '--help'?
