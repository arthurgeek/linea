A `.lin` file named on the command line selects its own module as the entry of
the program its manifest identifies. `check` reads that module and everything
it reaches, even where the program's `main` never imports it; `run` runs that
module's own `main`, and refuses a module that declares none.

  $ mkdir -p app/util app/tools
  $ printf '{}\n' > app/linea.json
  $ printf 'fn main() -> UInt8 {\n    3\n}\n' > app/main.lin
  $ printf 'pub fn helper() -> UInt8 {\n    nope\n}\n' > app/util/u.lin
  $ printf 'fn main() -> UInt8 {\n    9\n}\n' > app/tools/gen.lin
  $ mkdir app/shapes
  $ printf 'pub fn area(width: UInt8, height: UInt8) -> UInt8 {\n    width * height\n}\n' > app/shapes/area.lin
  $ linea check app/util/u.lin
  error[N-Undefined]: undefined name `nope`
   --> app/util/u.lin:2:5
    |
  2 |     nope
    |     ^^^^ no binding with this name is in scope
  [1]
  $ linea check app
  $ linea run app/tools/gen.lin
  [9]
  $ linea check app/shapes/area.lin
  $ linea run app/shapes/area.lin
  error: the module of 'app/shapes/area.lin' declares no `main`, so there is nothing to run
    name a file of a module that declares one, or the program's own directory
  [64]
  $ linea run app/main.lin
  [3]

Discovery follows calls from a named module without a main, including a
private root that instantiates a generic in an imported module. The private
function refers to itself without calling itself. The concrete precondition
is known only after the generic call is specialized.

  $ mkdir -p app/diagnostics app/relay app/limits
  $ printf 'pub fn limited[let lanes: UInt64](_: [UInt8; lanes]) -> UInt64 where requires(lanes <= 3) { lanes }\n' > app/limits/count.lin
  $ printf 'import limits\npub fn forward[let count: UInt64](values: [UInt8; count]) -> UInt64 { limits.limited[count](values) }\n' > app/relay/forward.lin
  $ printf 'import relay\nfn private_answer() -> UInt64 {\n    let _ = private_answer\n    relay.forward[3]([1, 2, 3])\n}\n' > app/diagnostics/check.lin
  $ linea check app/diagnostics/check.lin
  $ printf 'import relay\nfn private_answer() -> UInt64 {\n    let _ = private_answer\n    relay.forward[4]([1, 2, 3, 4])\n}\n' > app/diagnostics/check.lin
  $ linea check app/diagnostics/check.lin > result.out 2> result.err; test "$?" -eq 1
  $ grep -Fq 'error[T-Precondition]' result.err
  $ grep -Fq 'app/relay/forward.lin' result.err
  $ grep -Fq 'limits.limited[count](values)' result.err
