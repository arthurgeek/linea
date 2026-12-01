Semantic inspection has its own group in every compiler mode.

  $ linea dump-mlir --scope=bad missing.lin 2>/dev/null
  [64]
  $ linea help > help
  $ sed -n '/^inspection:/,/^debugging /p' help | awk '$1 ~ /^dump-/ { print $1 }'
  dump-expanded
  dump-mir
  dump-inferred
  dump-mono
  dump-mlir
  dump-llvm
  dump-asm
  $ grep -c '^      --scope=' help
  5
