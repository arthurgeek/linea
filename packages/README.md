# Reusable native packages

[SQLite](sqlite/sqlite.lin) wraps the system SQLite library through an explicit native dependency. Its manifest grants `extern` to its own module and compiles the small C shim. Applications depend on the package with a relative path and explicit `"extern": true` consent. The [Guest Book example](../examples/guest-book/) demonstrates the connection, statement, typed query and scoped transaction APIs.

`linea test packages/sqlite` runs the package's own tests. The repository's `zig build example-tests` gate walks both application and package roots.
