The notes CLI tool manages a collection of notes with tags, priority,
status, and structured output formatting.

  $ linea build "$LINEA_ROOT"/examples/notes -o notes

Flattened global output options are available for completion at the root
and after selecting a child command.

  $ ./notes --complete '--for' | tr '\000' '\n'
  none
  --format
  $ ./notes --complete '--for' list | tr '\000' '\n'
  none
  --format

With no arguments, the tool displays its usage.

  $ ./notes
  usage: notes <command> [options]
  
  Manage personal notes
  
  commands:
    add <title>    add a new note
    list           list matching notes
    done <id>      mark a note as completed
    remove <id>    delete a note by ID
    show <id>      display single note details
    help           display this help message
  
  options:
    --json                            shortcut for --format json
    --table                           shortcut for --format table
    --format <value>                  output format: table or json
    --config <value>                  path to configuration file (default: notes.cfg)
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  
  choices:
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together


Adding notes records titles, priorities, and tags.

  $ ./notes add "Write design doc" --tags work,spec --priority high
  added note 1: "Write design doc" [high]
  $ ./notes add "Buy groceries" --tags home,errands --priority low
  added note 2: "Buy groceries" [low]
  $ ./notes add "Review Linea PR" --tags work --priority normal
  added note 3: "Review Linea PR" [normal]

Listing notes in table format shows aligned columns.

  $ ./notes list --table
  ID  STATUS  PRIORITY  TITLE             TAGS
  1   [open]  high      Write design doc  work, spec
  2   [open]  low       Buy groceries     home, errands
  3   [open]  normal    Review Linea PR   work

Filtering by tag displays only matching notes.

  $ ./notes list --tag work --table
  ID  STATUS  PRIORITY  TITLE             TAGS
  1   [open]  high      Write design doc  work, spec
  3   [open]  normal    Review Linea PR   work

Marking a note as completed updates its status.

  $ ./notes done 1
  completed note 1: "Write design doc"

Listing notes in JSON format emits a structured array.

  $ ./notes list --json
  [{"id":1,"title":"Write design doc","status":"done","priority":"high","tags":["work","spec"]},{"id":2,"title":"Buy groceries","status":"open","priority":"low","tags":["home","errands"]},{"id":3,"title":"Review Linea PR","status":"open","priority":"normal","tags":["work"]}]

Showing details of a single note.

  $ ./notes show 1 --table
  ID:          1
  Status:      done
  Priority:    high
  Title:       Write design doc
  Tags:        work, spec

Filtering by status.

  $ ./notes list --status open --table
  ID  STATUS  PRIORITY  TITLE             TAGS
  2   [open]  low       Buy groceries     home, errands
  3   [open]  normal    Review Linea PR   work

Removing a note deletes it from the store.

  $ ./notes remove 2
  removed note 2: "Buy groceries"

Looking up a removed note fails with an honest error.

  $ ./notes show 2
  error: note 2 not found
  [1]

An unknown command reports a usage error.

  $ ./notes nonexistent
  error: unknown command 'nonexistent'
  usage: notes <command> [options]
  
  Manage personal notes
  
  commands:
    add <title>    add a new note
    list           list matching notes
    done <id>      mark a note as completed
    remove <id>    delete a note by ID
    show <id>      display single note details
    help           display this help message
  
  options:
    --json                            shortcut for --format json
    --table                           shortcut for --format table
    --format <value>                  output format: table or json
    --config <value>                  path to configuration file (default: notes.cfg)
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  
  choices:
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

A subcommand displays its own usage and options when requested.

  $ ./notes add --help
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together

The help command followed by a subcommand also displays that subcommand's usage.

  $ ./notes help add
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together

Omitting a required positional argument reports an error.

  $ ./notes add
  error: missing required argument 'title'
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Providing an invalid value for an option reports an error.

  $ ./notes add "Design review" --priority urgent
  error: invalid priority, expected 'low', 'normal', or 'high'
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Passing duplicate options across root and subcommand is rejected.

  $ ./notes --config a.cfg list --config b.cfg
  error: duplicate option '--config'
  usage: notes list [options]
  
  list matching notes
  
  options:
    --status <value>    filter by status (open, done, all)
    --tag <value>       filter by tag
    -h, --help          show help
  
  global options:
    --json              shortcut for --format json
    --table             shortcut for --format table
    --format <value>    output format: table or json
    --config <value>    path to configuration file (default: notes.cfg)
  
  choices:
    --status: all, open, done
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

An explicit configuration file that does not exist is rejected.

  $ ./notes list --config missing.cfg
  error: failed to read configuration file
  [1]

Conflicting format options are rejected.

  $ ./notes list --json --table
  error: conflicting output format options: cannot specify both --json and --table
  usage: notes <command> [options]
  
  Manage personal notes
  
  commands:
    add <title>    add a new note
    list           list matching notes
    done <id>      mark a note as completed
    remove <id>    delete a note by ID
    show <id>      display single note details
    help           display this help message
  
  options:
    --json                            shortcut for --format json
    --table                           shortcut for --format table
    --format <value>                  output format: table or json
    --config <value>                  path to configuration file (default: notes.cfg)
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  
  choices:
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Providing an invalid note ID reports an error.

  $ ./notes done abc
  error: invalid note ID, expected a number
  usage: notes done <id> [options]
  
  mark a note as completed
  
  arguments:
    <id>               note id
  
  options:
    -h, --help          show help
  
  global options:
    --json              shortcut for --format json
    --table             shortcut for --format table
    --format <value>    output format: table or json
    --config <value>    path to configuration file (default: notes.cfg)
  
  choices:
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Adding a note with an empty title is rejected.

  $ ./notes add ""
  error: note title cannot be empty
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Extra unexpected positional arguments are rejected.

  $ ./notes add "My title" extra
  error: unexpected argument 'extra'
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Providing an invalid status filter reports an error.

  $ ./notes list --status invalid
  error: unknown status, expected 'open', 'done', or 'all'
  usage: notes list [options]
  
  list matching notes
  
  options:
    --status <value>    filter by status (open, done, all)
    --tag <value>       filter by tag
    -h, --help          show help
  
  global options:
    --json              shortcut for --format json
    --table             shortcut for --format table
    --format <value>    output format: table or json
    --config <value>    path to configuration file (default: notes.cfg)
  
  choices:
    --status: all, open, done
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]


An argument that is not UTF-8 is reported by its position.

  $ ./notes add 'a'"$(printf '\303')"'z'
  error: argument 2 is not valid UTF-8
  usage: notes add <title> [options]
  
  add a new note
  
  arguments:
    <title>            note title
  
  options:
    --tags <value>        comma-separated list of tags
    --priority <value>    note priority (low, normal, high)
    -h, --help            show help
  
  global options:
    --json                shortcut for --format json
    --table               shortcut for --format table
    --format <value>      output format: table or json
    --config <value>      path to configuration file (default: notes.cfg)
  
  choices:
    --priority: low, normal, high
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

A value can be attached to its option with `=`.

  $ ./notes list --format=json
  [{"id":1,"title":"Write design doc","status":"done","priority":"high","tags":["work","spec"]},{"id":3,"title":"Review Linea PR","status":"open","priority":"normal","tags":["work"]}]

An option followed by a declared flag has no value.

  $ ./notes list --format --json
  error: option '--format' requires a value
  usage: notes list [options]
  
  list matching notes
  
  options:
    --status <value>    filter by status (open, done, all)
    --tag <value>       filter by tag
    -h, --help          show help
  
  global options:
    --json              shortcut for --format json
    --table             shortcut for --format table
    --format <value>    output format: table or json
    --config <value>    path to configuration file (default: notes.cfg)
  
  choices:
    --status: all, open, done
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

Help for a command that does not exist is an error.

  $ ./notes help nosuch
  error: unknown command 'nosuch'
  usage: notes <command> [options]
  
  Manage personal notes
  
  commands:
    add <title>    add a new note
    list           list matching notes
    done <id>      mark a note as completed
    remove <id>    delete a note by ID
    show <id>      display single note details
    help           display this help message
  
  options:
    --json                            shortcut for --format json
    --table                           shortcut for --format table
    --format <value>                  output format: table or json
    --config <value>                  path to configuration file (default: notes.cfg)
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  
  choices:
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

After `--`, a word is an argument and never a command.

  $ ./notes -- list
  error: unexpected argument 'list'
  usage: notes <command> [options]
  
  Manage personal notes
  
  commands:
    add <title>    add a new note
    list           list matching notes
    done <id>      mark a note as completed
    remove <id>    delete a note by ID
    show <id>      display single note details
    help           display this help message
  
  options:
    --json                            shortcut for --format json
    --table                           shortcut for --format table
    --format <value>                  output format: table or json
    --config <value>                  path to configuration file (default: notes.cfg)
    -h, --help                        show help
    --generate-completions <shell>    generate shell completions (fish, bash, zsh)
  
  choices:
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together
  [64]

The help of a subcommand lists the global options too.

  $ ./notes help list
  usage: notes list [options]
  
  list matching notes
  
  options:
    --status <value>    filter by status (open, done, all)
    --tag <value>       filter by tag
    -h, --help          show help
  
  global options:
    --json              shortcut for --format json
    --table             shortcut for --format table
    --format <value>    output format: table or json
    --config <value>    path to configuration file (default: notes.cfg)
  
  choices:
    --status: all, open, done
    --format: table, json
  
  constraints:
    --json and --table cannot be supplied together

A closed output stream after persistence reports confirmation failure without
panicking. Each mutation still takes effect.

  $ ./notes add "Saved without confirmation" >&- 2> err
  [1]
  $ grep -q 'note changes were saved, but the confirmation could not be written' err
  $ ./notes list --format=json > state
  $ grep -q '"id":4,"title":"Saved without confirmation","status":"open"' state
  $ ./notes done 4 >&- 2> err
  [1]
  $ grep -q 'note changes were saved, but the confirmation could not be written' err
  $ ./notes list --format=json > state
  $ grep -q '"id":4,"title":"Saved without confirmation","status":"done"' state
  $ ./notes remove 4 >&- 2> err
  [1]
  $ grep -q 'note changes were saved, but the confirmation could not be written' err
  $ ./notes list --format=json > state
  $ ! grep -q '"id":4' state

Zero is outside the note ID domain. Refusing the command leaves the existing
archive byte-for-byte unchanged.

  $ cp notes.json notes-before.json
  $ ./notes done 0 > zero-error 2>&1
  [64]
  $ grep -q '^error: invalid note ID, expected a positive number$' zero-error
  $ cmp -s notes.json notes-before.json

A manually authored zero-ID archive is invalid. Opening it for a mutation
fails before saving anything, so the original bytes remain available.

  $ printf '%s\n' '[{"id":0,"title":"legacy zero","status":"open","priority":"normal","tags":[]}]' > notes.json
  $ cp notes.json notes-zero.json
  $ ./notes add "Must not rewrite" > zero-store-error 2>&1
  [1]
  $ grep -q '^error: failed to open notes store: failed to parse notes JSON data$' zero-store-error
  $ cmp -s notes.json notes-zero.json
  $ mv notes-before.json notes.json
