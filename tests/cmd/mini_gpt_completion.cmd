Exercise the canonical decoder on a tiny corpus. The same executable
provides training, exact resume, held-out scoring, weights-only import
and generation. The corpus is long enough for both regions at context 4.

  $ linea build -O2 "$LINEA_ROOT"/examples/mini-gpt -o demo
  $ ./demo --help > usage
  $ cmp usage "$LINEA_ROOT"/tests/examples/mini-gpt.out
  $ printf 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz' > corpus
  $ ./demo train corpus first --device cpu --steps 1 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --export weights > first.log
  $ grep '^saved ' first.log
  saved 1 updates to first
  $ grep '^exported ' first.log
  exported model weights to weights
  $ ./demo describe first | sed -n '1,2p'
  vocabulary bytes (256 symbols)
  context 4 layers 2 width 4 heads 2 feed 8 tied true
  $ ./demo train corpus resumed --device cpu --steps 1 --resume first > resumed.log
  $ grep '^saved ' resumed.log
  saved 2 updates to resumed
  $ ./demo train corpus direct --device cpu --steps 2 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 > direct.log
  $ cmp direct resumed


Weights alone must reproduce the checkpoint's scores and seeded sample.

  $ ./demo evaluate first corpus --device cpu --training-probe > checkpoint.log
  $ ./demo evaluate weights corpus --device cpu --training-probe --provenance weights.json > weights.log
  $ grep -c '"application_schema":"linea-causal-decoder-weights-4".*"archive_kind":"weights".*"archive_version":"1"' weights.json
  1
  $ grep -E '^(validation|training) targets ' checkpoint.log > checkpoint.scores
  $ grep -E '^(validation|training) targets ' weights.log > weights.scores
  $ cmp checkpoint.scores weights.scores
  $ ./demo generate first ABC --device cpu --tokens 8 --seed 42 > checkpoint.sample
  $ ./demo generate weights ABC --device cpu --tokens 8 --seed 42 --buffered > weights.sample
  $ cmp checkpoint.sample weights.sample
  $ ./demo evaluate resumed corpus --device cpu --training-probe --profile --provenance eval.json > eval.log
  $ grep -c '^layer ' eval.log
  2
  $ grep -c '^validation targets ' eval.log
  1
  $ grep -c '"application_schema":"linea-causal-decoder-6".*"archive_kind":"training".*"archive_version":"3-indexed"' eval.json
  1
  $ grep -c '"physical_batch":1,"effective_batch":2' eval.json
  1
  $ grep -c 'gap_bits_per_token' eval.json
  1
  $ printf 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ' > other
  $ ./demo evaluate resumed other --device cpu --provenance other.json > other.log
  $ grep -c '^validation targets ' other.log
  1
  $ grep -c '"training_corpus_sha256":"[0-9a-f]*","corpus_sha256":"[0-9a-f]*"' other.json
  1
  $ ./demo train other wrong-corpus --device cpu --steps 1 --resume first > refusal 2>&1
  [1]
  $ test ! -e wrong-corpus
  $ ./demo generate resumed ABC --device cpu --tokens 8 --seed 42 > generated
  $ ./demo generate direct ABC --device cpu --tokens 8 --seed 42 > again
  $ cmp generated again
  $ wc -c < generated | tr -d ' '
  8
  $ ./demo train other imported --device cpu --steps 1 --init-from weights --batch 1 --effective-batch 2 > imported.log
  $ grep '^saved ' imported.log
  saved 1 updates to imported
  $ ./demo train other restarted --device cpu --steps 1 --init-from first --batch 1 --effective-batch 2 > restarted.log
  $ grep '^saved ' restarted.log
  saved 1 updates to restarted
  $ ./demo train corpus control --device cpu --steps 1 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --vocabulary ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz --split 20 > control.log
  $ ./demo describe control | sed -n '1p'
  vocabulary alphabet (52 symbols)
  $ ./demo generate control '@' --device cpu --tokens 8 > invalid-token 2>&1
  [1]
  $ ./demo train corpus wrong --device cpu --steps 1 --resume first --effective-batch 4 > refusal 2>&1
  [1]
  $ test ! -e wrong
  $ ./demo train corpus wrong --device cpu --steps 1 --batch 3 --effective-batch 4 > refusal 2>&1
  [64]
  $ test ! -e wrong
  $ ./demo train corpus wrong --device cpu --resume first --init-from weights > refusal 2>&1
  [64]
  $ test ! -e wrong
  $ ./demo train corpus wrong --device cpu --steps 1 --split 100 > refusal 2>&1
  [64]
  $ test ! -e wrong

Check that unusable destinations and unsupported geometry fail before training.

  $ ./demo train corpus clash --device cpu --steps 1 --export ./clash > refusal 2>&1
  [1]
  $ test ! -e clash
  $ ./demo train corpus missing/child --device cpu --steps 1 > refusal 2>&1
  [1]
  $ ./demo train corpus direct --device cpu --steps 1 > refusal 2>&1
  [1]
  $ cmp direct resumed
  $ ./demo train corpus wrong --device cpu --steps 1 --width 4096 --depth 2 --heads 16 --feed 16384 --batch 1 --effective-batch 1 > refusal 2>&1
  [64]
  $ grep -c 'checkpoint size or header limits' refusal
  1
  $ test ! -e wrong
  $ ./demo train corpus wrong --device cpu --steps 1 --width 7 --heads 2 > refusal 2>&1
  [64]
  $ grep -c 'must be divisible by --heads' refusal
  1
  $ test ! -e wrong
  $ ./demo train missing-corpus wrong --device cpu --steps 1 --init-from weights --width 8 > refusal 2>&1
  [64]
  $ grep -c 'initial weights must match the requested architecture' refusal
  1
  $ grep -c '^usage: mini-gpt train ' refusal
  1
  $ test ! -e wrong
  $ ./demo generate weights "" --device cpu > refusal 2>&1
  [64]
  $ grep -c 'prompt must contain at least one token' refusal
  1
  $ grep -c '^usage: mini-gpt generate ' refusal
  1
