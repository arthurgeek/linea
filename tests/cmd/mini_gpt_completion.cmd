Exclusive transcript.
Exercise the canonical decoder on a tiny corpus. The same executable
provides training, exact resume, held-out scoring, weights-only import
and generation. The corpus is long enough for both regions at context 4.

  $ linea build -O2 "$LINEA_ROOT"/examples/mini-gpt -o demo
  $ ./demo --help > usage
  $ cmp usage "$LINEA_ROOT"/tests/examples/mini-gpt.out
  $ ./demo --device gpu --help > gpu-usage
  $ cmp usage gpu-usage
  $ ./demo evaluate missing-model missing-corpus --profile-windows 1 > refusal 2>&1
  [64]
  $ grep -c -- '--profile-windows requires --profile' refusal
  1
  $ ./demo evaluate missing-model missing-corpus --context 65536 > refusal 2>&1
  [64]
  $ grep -c 'invalid evaluation context or sample count' refusal
  1
  $ ./demo evaluate missing-model missing-corpus --samples 1 --profile --profile-windows 2 > refusal 2>&1
  [64]
  $ grep -c -- '--profile-windows exceeds --samples' refusal
  1
  $ ./demo generate missing-model prompt --temperature 0 > refusal 2>&1
  [64]
  $ grep -c 'invalid generation sampling policy' refusal
  1
  $ ./demo train missing-corpus bad --resume missing-model --batch 3 --effective-batch 8 > refusal 2>&1
  [64]
  $ grep -c 'must be a multiple of --batch' refusal
  1
  $ ./demo train missing-corpus bad --init-from missing-model --width 8 --heads 3 > refusal 2>&1
  [64]
  $ grep -c 'must be divisible by --heads' refusal
  1
  $ ./demo train missing-corpus bad --resume missing-model --context 65536 > refusal 2>&1
  [64]
  $ grep -c 'invalid model or training geometry' refusal
  1
  $ ./demo train missing-corpus bad --init-from missing-model --width 32768 > refusal 2>&1
  [64]
  $ grep -c 'invalid model or training geometry' refusal
  1
  $ printf 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz' > corpus
  $ ./demo train corpus first --device cpu --steps 1 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --export weights > first.log
  $ grep '^saved ' first.log
  saved 1 updates to first
  $ ./demo evaluate first missing-corpus --device gpu --profile --profile-windows 2 > refusal 2>&1
  [64]
  $ grep -c -- '--profile-windows exceeds the physical batch size' refusal
  1
  $ ./demo evaluate first missing-corpus --device gpu --context 5 > refusal 2>&1
  [64]
  $ grep -c 'invalid evaluation context or sample count' refusal
  1
  $ grep '^exported ' first.log
  exported model weights to weights

Change only the version byte in each archive header. Every reader must
identify the unsupported schema before creating a new training output.

  $ cp first old-training
  $ offset=$(LC_ALL=C grep -abo 'linea-causal-decoder-6' old-training | head -1 | cut -d: -f1)
  $ printf linea-causal-decoder-5 | dd of=old-training bs=1 seek="$offset" conv=notrunc 2>dd.log
  $ cp weights old-weights
  $ offset=$(LC_ALL=C grep -abo 'linea-causal-decoder-weights-4' old-weights | head -1 | cut -d: -f1)
  $ printf linea-causal-decoder-weights-3 | dd of=old-weights bs=1 seek="$offset" conv=notrunc 2>dd.log
  $ for archive in old-training old-weights; do for command in "describe $archive" "evaluate $archive corpus --device cpu" "generate $archive ABC --device cpu"; do ./demo $command 2>&1 || echo "rejected"; done; done > rejected
  $ ./demo train corpus stale --device cpu --steps 1 --resume old-training >> rejected 2>&1
  [1]
  $ ./demo train corpus stale --device cpu --steps 1 --init-from old-weights >> rejected 2>&1
  [1]
  $ test ! -e stale
  $ grep -c '^rejected$' rejected
  6
  $ grep '^error:' rejected | sort | uniq -c | awk '{$1=$1; print}'
  4 error: UnsupportedSchema(checkpoint schema linea-causal-decoder-5, supported schemas linea-causal-decoder-6 and linea-causal-decoder-weights-4)
  4 error: UnsupportedSchema(checkpoint schema linea-causal-decoder-weights-3, supported schemas linea-causal-decoder-6 and linea-causal-decoder-weights-4)

The application schema alone cannot authorize an obsolete indexed format.

  $ cp first old-progress
  $ offset=$(LC_ALL=C grep -abo '3-indexed' old-progress | head -1 | cut -d: -f1)
  $ printf 2 | dd of=old-progress bs=1 seek="$offset" conv=notrunc 2>dd.log
  $ ./demo describe old-progress > refusal 2>&1
  [1]
  $ ./demo train corpus stale --device cpu --steps 1 --resume old-progress --numerical-continuation > refusal 2>&1
  [1]
  $ test ! -e stale

  $ ./demo describe first | sed -n '1,2p'
  vocabulary bytes (256 symbols)
  context 4 layers 2 width 4 heads 2 feed 8 tied true
  $ ./demo train corpus auto --vocabulary auto --steps 0 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --device cpu > auto.log
  $ ./demo describe auto | sed -n '1p'
  vocabulary alphabet (52 symbols)
  $ ./demo evaluate auto corpus --device cpu --split 10 > initial.log
  $ ./demo evaluate auto corpus --device cpu --split 10 --training-probe corpus > refusal 2>&1
  [1]
  $ printf 'bytes' > alphabet
  $ ./demo train corpus conflict --vocabulary auto --vocabulary-file alphabet --steps 0 --device cpu > refusal 2>&1
  [64]
  $ ./demo train corpus resumed --device cpu --steps 1 --resume first > resumed.log
  $ grep '^saved ' resumed.log
  saved 2 updates to resumed

Changing either arithmetic policy requires explicit numerical continuation.
An omitted matrix policy must retain its archived value. The resulting
checkpoint must support exact continuation under the new policy pair.

  $ ./demo train corpus wrong-numerics --device cpu --steps 1 --resume first --numerics strict > refusal 2>&1
  [1]
  $ ./demo train corpus wrong-matrix --device cpu --steps 1 --resume first --matrix-arithmetic strict > refusal 2>&1
  [1]
  $ test ! -e wrong-numerics && test ! -e wrong-matrix
  $ ./demo train corpus changed --device cpu --steps 1 --resume first --numerics strict --numerical-continuation > changed.log
  $ ./demo describe changed | grep -c 'source execution .* numerics strict matrix accelerated$'
  1
  $ ./demo train corpus resumed-change --device cpu --steps 1 --resume changed > changed.log
  $ ./demo train corpus explicit-change --device cpu --steps 1 --resume changed --numerics strict --matrix-arithmetic accelerated > changed.log
  $ cmp resumed-change explicit-change
  $ ./demo describe resumed-change | grep -c 'training checkpoint, source updates 3,'
  1
  $ ./demo train corpus wrong-policy --device cpu --steps 1 --resume changed --numerics accelerated > refusal 2>&1
  [1]
  $ test ! -e wrong-policy
  $ ./demo train corpus wrong-data --device cpu --steps 1 --resume changed --numerical-continuation --effective-batch 4 > refusal 2>&1
  [1]
  $ test ! -e wrong-data

  $ ./demo train corpus clash --device cpu --steps 1 --resume first --checkpoint-every 2 --export ./clash.step2.safetensors > refusal 2>&1
  [1]
  $ grep -c '^execution ' refusal
  0
  [1]
  $ test ! -e clash
  $ test ! -e clash.step2.safetensors
  $ ./demo train corpus clash --device cpu --steps 1 --resume first --evaluate-every 2 --keep-best --export clash.best.safetensors > refusal 2>&1
  [1]
  $ grep -c '^execution ' refusal
  0
  [1]
  $ test ! -e clash
  $ test ! -e clash.best.safetensors
  $ ./demo train corpus clash --device cpu --steps 1 --resume first --export ./clash > refusal 2>&1
  [1]
  $ grep -c '^execution ' refusal
  0
  [1]
  $ test ! -e clash
  $ printf sentinel > clash.step3.safetensors
  $ ./demo train corpus clash --device cpu --steps 2 --resume first --checkpoint-every 1 > refusal 2>&1
  [1]
  $ grep -c '^execution ' refusal
  0
  [1]
  $ test ! -e clash
  $ test ! -e clash.step2.safetensors
  $ grep -c '^sentinel$' clash.step3.safetensors
  1
  $ ./demo train corpus large --device cpu --steps 10000000 --resume first --checkpoint-every 1 --export ./large.step10000001.safetensors > refusal 2>&1
  [1]
  $ test ! -e large
  $ test ! -e large.step2.safetensors
  $ ./demo train corpus window --device cpu --steps 3 --resume first --profile-gradients --profile-skip 1 --profile-updates 1 > window.log
  $ grep -c '^clipped .* of 1 updates' window.log
  1
  $ printf sentinel > clash.best.safetensors
  $ ./demo train corpus clash --device cpu --steps 1 --resume first --evaluate-every 2 --keep-best > refusal 2>&1
  [1]
  $ grep -c '^execution ' refusal
  0
  [1]
  $ test ! -e clash
  $ grep -c '^sentinel$' clash.best.safetensors
  1
  $ ./demo train corpus direct --device cpu --steps 2 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --checkpoint-every 1 --evaluate-every 1 --keep-best > direct.log 2> direct.stage
  $ cmp direct resumed
  $ cmp direct.step1.safetensors first
  $ cmp direct.step2.safetensors direct
  $ grep -c 'validation loss' direct.log
  2
  $ grep -Ec '^best checkpoint staged beside direct[.]best[.]safetensors as [.]linea-save-[0-9a-f]{32}$' direct.stage
  1
  $ test ! -e "$(awk '/^best checkpoint staged/ {print $NF}' direct.stage)"
  $ grep -c '^published direct.best.safetensors$' direct.stage
  1
  $ cmp direct.best.safetensors first
  $ ./demo train corpus improving --device cpu --steps 2 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --initialization-seed 2 --checkpoint-every 1 --evaluate-every 1 --keep-best > improving.log 2> improving.stage
  $ cmp improving.best.safetensors improving.step2.safetensors
  $ ./demo train corpus repeated --device cpu --steps 4 --context 4 --depth 2 --width 4 --heads 2 --feed 8 --batch 1 --effective-batch 2 --initialization-seed 1 --checkpoint-every 1 --evaluate-every 1 --keep-best > repeated.log 2> repeated.stage
  $ cmp repeated.best.safetensors repeated.step4.safetensors
  $ for curve in direct improving repeated; do awk '/^update [0-9]+ validation loss / {if (!seen++ || $5 < best) {best = $5; winner = $2; changes++}} END {print winner, changes}' "$curve.log"; done
  1 1
  2 2
  4 3
  $ ./demo train corpus missing-evaluation --keep-best --device cpu > refusal 2>&1
  [64]


Weights alone must reproduce the checkpoint's scores and seeded sample.

  $ ./demo evaluate first corpus --device cpu --split 10 --training-probe corpus > checkpoint.log
  $ ./demo evaluate weights corpus --device cpu --split 10 --training-probe corpus --provenance weights.json > weights.log
  $ grep -c '"application_schema":"linea-causal-decoder-weights-4".*"archive_kind":"weights".*"archive_version":"1"' weights.json
  1
  $ grep -E '^(validation|training) targets ' checkpoint.log > checkpoint.scores
  $ grep -E '^(validation|training) targets ' weights.log > weights.scores
  $ cmp checkpoint.scores weights.scores
  $ ./demo generate first ABC --device cpu --tokens 8 --seed 42 > checkpoint.sample
  $ ./demo generate weights ABC --device cpu --tokens 8 --seed 42 --buffered > weights.sample
  $ cmp checkpoint.sample weights.sample

The request exceeds the FIFO capacity on the supported Linux and macOS
runners. With the reader draining just one byte, the producer cannot finish
writing the continuation before the reader closes. The sink must stop.

  $ mkfifo continuation
  $ (trap '' PIPE; exec ./demo generate first ABC --device cpu --tokens 2097152 --seed 42) > continuation 2> interrupted & producer=$!
  $ dd if=continuation of=prefix bs=1 count=1 2>/dev/null
  $ wait "$producer"
  [1]
  $ head -c 1 checkpoint.sample | cmp - prefix
  $ grep -q BrokenPipe interrupted

Open the writer while the reader is present, then wait for the reader to
close before starting generation. Ignoring SIGPIPE lets the child report
the failed write even when there is no reader for the first token.

  $ ( : < continuation ) & reader=$!
  $ exec 3> continuation
  $ wait "$reader"
  $ (trap '' PIPE; exec ./demo generate first ABC --device cpu --tokens 8 --seed 42) >&3 2> closed
  [1]
  $ exec 3>&-
  $ grep -q BrokenPipe closed
  $ rm continuation
  $ ./demo evaluate resumed corpus --device cpu --split 10 --training-probe corpus --profile --provenance eval.json > eval.log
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
  $ grep -c '"training_relationship":"same_source_disjoint"' eval.json
  1
  $ grep -c '"evaluation_start_byte":94,"evaluation_end_byte":104,"training_end_byte":94' eval.json
  1
  $ grep -Fq '"training_corpus_sha256":"cfb85488b390ba5b86d238f299d101f211766b71bb262993f7698d70e8322e70","corpus_sha256":"cfb85488b390ba5b86d238f299d101f211766b71bb262993f7698d70e8322e70"' eval.json
  $ grep -Fq '"validation":{"span":4,"windows":3,"targets":9,"sample_seed":null,"source":{"first":1121951607896496156,"second":415170161411685666,"third":2312788510192499822,"fourth":16637631549688478972}' eval.json
  $ grep -Fq '"source":{"first":12623815758030594547,"second":15489721441298727854,"third":15870812584451137098,"fourth":14824348716454067647}' eval.json
  $ cp corpus duplicate
  $ ./demo evaluate resumed duplicate --device cpu --training-probe corpus > refusal 2>&1
  [1]
  $ grep -c '^error: OverlappingTrainingProbe$' refusal
  1
  $ ./demo evaluate resumed duplicate --device cpu --split 10 --training-probe corpus > matched.log
  $ ./demo evaluate resumed corpus --device cpu --training-probe corpus --provenance overlap.json > refusal 2>&1
  [1]
  $ grep -c '^error: OverlappingTrainingProbe$' refusal
  1
  $ test ! -e overlap.json
  $ ./demo evaluate resumed corpus --device cpu --split 20 --training-probe corpus > refusal 2>&1
  [1]
  $ grep -c '^error: OverlappingTrainingProbe$' refusal
  1
  $ ./demo evaluate resumed corpus --device cpu --provenance overlap.json > overlap.log
  $ grep -c '"training_relationship":"same_source_overlap"' overlap.json
  1
  $ grep -c '"evaluation_start_byte":0,"evaluation_end_byte":104,"training_end_byte":94' overlap.json
  1
  $ grep -c '"profile":{"population":"all_queries","attention_population":"all_queries","distributed":false,"windows":\[{"index":0,"start":0,"first_scored_query":0}\],"attention_queries_per_head":4}' eval.json
  1
  $ ./demo evaluate resumed corpus --device cpu --profile --profile-distributed --provenance distributed.json > distributed.log
  $ grep -c '"profile":{"population":"all_queries","attention_population":"all_queries","distributed":true,"windows":\[{"index":[1-9]' distributed.json
  1
  $ ./demo evaluate resumed corpus --device cpu --split 10 --profile --profile-distributed --profile-scored-attention --provenance scored.json > scored.log
  $ grep -c '"attention_population":"scored_queries"' scored.json
  1
  $ ./demo evaluate resumed corpus --device cpu --split 6 --profile --profile-distributed --profile-scored-attention --provenance tail.json > tail.log
  $ ./demo evaluate resumed corpus --device cpu --split 6 --profile --profile-distributed --provenance all.json > all.log
  $ grep -c '"index":1,"start":1,"first_scored_query":3}\],"attention_queries_per_head":1' tail.json
  1
  $ grep -c '"index":1,"start":1,"first_scored_query":3}\],"attention_queries_per_head":4' all.json
  1
  $ awk '/^head 0 / {print ($4 > 0.24 && $4 < 0.26 && $6 > 1.49 && $6 < 1.51); exit}' tail.log
  1
  $ awk '/^head 0 / {print ($4 > 0.51 && $4 < 0.53 && $6 > 0.74 && $6 < 0.76); exit}' all.log
  1
  $ ./demo evaluate resumed corpus --device cpu --profile-scored-attention > refusal 2>&1
  [64]
  $ printf 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ' > other
  $ ./demo evaluate resumed other --device cpu --provenance other.json > other.log
  $ grep -c '^validation targets 103 ' other.log
  1
  $ ./demo evaluate resumed other --device cpu --split 10 --training-probe corpus > comparison.log
  $ grep -c '^validation targets 9 ' comparison.log
  1
  $ grep -c '^training targets ' comparison.log
  1
  $ grep -c '"training_relationship":"different_source_unverified"' comparison.log
  1
  $ ./demo evaluate resumed other --device cpu --training-probe other > refusal 2>&1
  [1]
  $ printf ABC > short
  $ ./demo evaluate resumed short --device cpu --context 2 > short.log
  $ grep -c '^validation targets 2 ' short.log
  1
  $ ./demo evaluate resumed short --device cpu --context 5 > refusal 2>&1
  [64]
  $ grep -c 'invalid evaluation context or sample count' refusal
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
  $ grep -c '^execution ' refusal
  0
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
