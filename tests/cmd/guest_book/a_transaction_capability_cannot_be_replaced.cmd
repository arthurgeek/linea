Managed transactions expose a non-Owned scoped capability. The underlying
connection stays inaccessible, and even a second scoped capability is not
an admissible replacement for `mem.replace`.

  $ mkdir app
  $ printf '{ "dependencies": { "sqlite": { "path": "%s/packages/sqlite", "extern": true } } }\n' "$LINEA_ROOT" > app/linea.json
  $ printf 'import sqlite\nimport std.mem\n\npub fn replace_scope(inout connection: sqlite.Transaction, sink replacement: sqlite.Transaction) -> sqlite.Transaction {\n    mem.replace(&connection, replacement)\n}\n\nfn main() -> UInt8 {\n    0\n}\n' > app/main.lin
  $ linea check app > refused.log 2>&1
  [1]
  $ grep -Fq 'error[T-Bound]' refused.log
  $ grep -Fq 'Owned' refused.log

Directly exchanging two scoped owners would also retain a borrowed scope in
the other argument without a retention contract, so it must be refused.

  $ printf 'import sqlite\n\npub fn exchange_scopes(inout left: sqlite.Transaction, inout right: sqlite.Transaction) {\n    let previous = left\n    left = right\n    right = previous\n}\n\nfn main() -> UInt8 {\n    0\n}\n' > app/main.lin
  $ linea check app > refused.log 2>&1
  [1]
  $ grep -Eq 'error\[(O-|T-BorrowContract)' refused.log

Even when a generic exchange explicitly declares that each argument retains
the other, a managed callback may not leave its scope carrying the other
connection's observation.

  $ printf 'import sqlite\n\nfn exchange_scopes(inout left: sqlite.Transaction, inout right: sqlite.Transaction) where retains(right: left), retains(left: right) {\n    let previous = left\n    left = right\n    right = previous\n}\n\npub fn attempt(inout database: sqlite.Database, inout outer: sqlite.Transaction) {\n    var nested = inout [inout outer] |inout other: sqlite.Transaction| -> Result[(), sqlite.Error] where carries() {\n        exchange_scopes(&outer, &other)\n        .Ok(())\n    }\n    let result = &database.transaction(&nested)\n    result.release()\n}\n\nfn main() -> UInt8 {\n    0\n}\n' > app/main.lin
  $ linea check app > refused.log 2>&1
  [1]
  $ grep -Fq 'error[O-Escapes]' refused.log
  $ sed 's/where carries() {/where carries(), retains(other: outer) {/' app/main.lin > app/retained.tmp
  $ mv app/retained.tmp app/main.lin
  $ linea check app > refused.log 2>&1
  [1]
  $ grep -Fq 'error[T-BorrowContract]' refused.log
