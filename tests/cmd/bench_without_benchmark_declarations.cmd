A root with standalone programs and no benchmark declarations has no work
for the benchmark runner. A nested program's main is outside that run.

  $ mkdir -p validators/build
  $ printf 'fn main() -> UInt8 { 0 }\n' > validators/ascii.lin
  $ printf 'fn main() -> UInt8 { 0 }\n' > validators/build/explicit.lin
  $ linea bench -O3 validators/
  no benchmarks in validators/
  0 measured, 0 failed
  $ linea bench --filter ascii validators/
  no benchmark name in validators/ holds "ascii"
  0 measured, 0 failed
