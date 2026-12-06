A library is checked with all its own modules. Checking an individual module
or a consumer may leave sibling callers unloaded.

  $ mkdir -p app/support/common app/support/diagnostics
  $ printf '{"dependencies":{"support":{"path":"support"}}}\n' > app/linea.json
  $ printf '{"kind":"library","name":"support"}\n' > app/support/linea.json
  $ printf 'import support.common\nfn main() -> UInt8 { common.answer() }\n' > app/main.lin
  $ printf 'pub fn answer() -> UInt8 { 0 }\n' > app/support/support.lin
  $ printf 'pub fn answer() -> UInt8 { 0 }\ninternal fn diagnostic_status() -> UInt8 { 0 }\n' > app/support/common/common.lin
  $ printf 'import common\npub fn status() -> UInt8 { common.diagnostic_status() }\n' > app/support/diagnostics/diagnostics.lin
  $ linea check app
  $ linea check app/support/common/common.lin
  $ linea check app/support
  $ printf 'pub fn status() -> UInt8 { 0 }\n' > app/support/diagnostics/diagnostics.lin
  $ linea check app
  $ linea check app/support/common/common.lin
  $ linea check app/support > report 2>&1; test "$?" -eq 1
  $ grep -Fq 'error[N-Unused]' report
  $ grep -Fq 'diagnostic_status' report
