# MiniGPT

MiniGPT trains a causal Transformer, evaluates held-out text and generates a
continuation. The model, training loop and decoder are shared across devices.

## Run the example

Use a plain-text corpus with the 65-symbol Tiny Shakespeare alphabet for
character mode. For other corpora select `--vocabulary bytes`. Each byte
becomes one token. Both modes use the same model and tied output table.

```fish
linea build -O3 examples/mini-gpt -o mini-gpt
./mini-gpt train corpus.txt step100.safetensors --device cpu --steps 100
./mini-gpt evaluate step100.safetensors corpus.txt --device cpu --training-probe --provenance eval.json
./mini-gpt generate step100.safetensors "JULIET:" --device cpu --tokens 512 --seed 42 --top-k 8 --temperature 1
```

Use `--device metal`, `--device vulkan`, `--device gpu` or `--device auto`
to select a different device. An explicit device request requires that
backend. Fresh training uses Accelerated numerics and matrix products.
For an ordered reference, select `--numerics strict --matrix-arithmetic strict`.

Generation writes each sampled token to stdout as soon as it is ready.
The prompt is excluded. Character mode emits one character per token;
byte mode preserves the original bytes, including split UTF-8 sequences.
Use `--buffered` to wait for successful generation before writing. Timed
generation always buffers the continuation to keep output outside the
measurement. A streaming failure can leave a partial continuation on stdout.

```fish
./mini-gpt generate step100.safetensors "JULIET:" --device metal --tokens 128 --seed 42
```

## Architecture and training

The default model has 256 positions, width 384, six pre-normalized blocks,
six 64-wide attention heads, and a 1,536-wide GELU feed-forward layer.
It uses learned absolute positions, gain-only layer normalization with
epsilon 0.00001, no linear bias and a tied vocabulary projection. The
character model has 10,745,088 unique parameters. The byte model has
10,818,432. The initialization and dropout seeds default to 1337.

AdamW uses beta values 0.9 and 0.99, epsilon 0.00000001 and decay 0.1 on
matrix parameters. Gains have zero decay. A global norm limit of 1 applies
before the optimizer update. The learning rate rises to 0.001 at update 101
and decays on a cosine schedule toward 0.0001. The default 5,000 updates
each score 64 windows of 256 targets, in physical batches of eight windows.

For a short CPU trial, use a smaller geometry and a fresh destination.

```fish
./mini-gpt train corpus.txt small.safetensors --device cpu --vocabulary bytes \
    --context 32 --width 32 --depth 2 --heads 4 --feed 128 \
    --batch 2 --effective-batch 4 --steps 5 --report-every 1
```

## Evaluation and checkpoints

Evaluate any corpus that the checkpoint tokenizer can encode. The receipt
records the original training digest and the digest of the supplied corpus.
The validation region and optional training probe both come from the supplied
corpus. Exact resume needs the original text to reproduce sampling. To start
training on a different corpus with existing weights, use `--init-from`.

The default upstream split takes the first floor(90%) of the corpus for
training. The matched split reserves the final floor(10%) for validation.
Both regions must contain at least one more symbol than the context.
Evaluation scores every held-out target once, including the overlapping
final window. Use `--context` to shorten the context or `--samples` for
deterministic windows with replacement. The training probe uses a separate
seed and the same query positions. The gap is validation minus training loss
in bits per byte. Both accepted encodings map exactly one byte to each token.
The receipt identifies the archive kind and schema, source and evaluation
execution, physical and effective batches, validation geometry, token identity
and probe seed. It also records the most recent numerical continuation.
Use `--profile` to observe the first validation window, or add
`--profile-windows N` to pool the first N selected windows, up to the
physical batch size. Scoring still uses the entire requested selection.
The profile includes all queries in those windows, including repeated
prefixes. It reports per-layer activation and branch statistics and
nearest-rank p50, p90 and p99 of the variance across features in each
residual row. Each head reports mean peak probability, mean distance in
tokens, entropy divided by the log of the visible key count, and the
mean probability and peak frequency of the immediately preceding token.
Entropy and previous-token statistics exclude the first query of each window.

```fish
./mini-gpt describe step100.safetensors
./mini-gpt train corpus.txt step200.safetensors --device cpu --resume step100.safetensors --steps 100
./mini-gpt evaluate step200.safetensors corpus.txt --device cpu --context 128 --samples 200 --training-probe --profile
```

The application declares its commands and options with `std.cli` in
`arguments.lin`. The derived parser owns paths, flags and option spellings.
`options.lin` converts the spellings into typed requests in command order.
This preserves the diagnostic order when several settings are invalid and
lets evaluation and generation inspect the archive before checking its options.

Training reads explicit options into a typed set of overrides. On resume,
omitted settings retain their checkpoint values. An explicit value applies
even when it equals the fresh default. For example, `--dropout 0.2` requests
that rate and `--clip-norm 0` disables clipping. Exact resume checks these
settings against the checkpoint. When only `--numerics` is supplied, fresh
training selects the corresponding matrix arithmetic and a resumed run
retains its archived matrix policy.

The `describe` command checks the serialized extent, named layout and
tensor values. Its admission line distinguishes model restoration, a
checkpoint with training state, and the conservative bound for writing
a new checkpoint. A readable archive can exceed the latter bound because
new checkpoints must reserve space for the largest allowed header.
Continuation still requires compatible data, execution and configuration.

Exact resume checks the dataset, execution identity, model, optimizer,
physical and effective batch sizes, schedule and sampling state. The
`3-indexed` checkpoint uses application schema `linea-causal-decoder-5`.
The sampler records accepted windows separately from raw draws, including
rejections. Resume checks the accepted count against the update clock and
effective batch. It checks the digest and reconstructs the cursor from the
original seed without replaying training windows. These checks establish
internal consistency. Verifying the actual historical rejection count
requires the original corpus and a replay of the sampler.

Use `--numerical-continuation` with `--resume` for a supported execution
change. The transition records the prior checkpoint's SHA-256, update,
execution identities and numerical policies. Exact resumes preserve that
record. Each new numerical continuation links to its immediate predecessor.

Use `--export` to write model weights and `--init-from` to start a fresh
optimizer and sampling stream from those weights. The weights metadata uses
`linea-causal-decoder-weights-3`. Training checks that the complete optimizer
checkpoint fits the archive limit and that both output paths are distinct and
available. Atomic publication still requires new files. A checkpoint remains
available if its subsequent weights export fails.


Both formats encode the architecture and batch geometry in the same types.
For a diagnostic training segment, add `--profile-gradients` to report
the minimum, nearest-rank p50, p90, p99 and maximum global L2 norm of the
averaged gradient before clipping. The summary counts published updates
with an applied multiplier below one, including a zero count when clipping
is disabled. On resume the interval covers only the newly requested steps.
Profiling reserves one Float64 per update and adds device reductions and
scalar readbacks on GPU. Use it separately from `--measure-from`.

With `--report-every 0 --measure-from N`, the application prints a
version-2 `timing` receipt after the measured interval. It includes the
absolute update range, targets, elapsed nanoseconds, execution and numerical
policies, corpus and starting archive identities, final sampler state, and
the resolved training contract. The contract records both AdamW parameter
groups, their schedules, clipping, initialization, activation and normalization
epsilon. The initialization record contains either `seeded_normal` with the
seed, deviation and first stream, or `imported_weights` with the weights
digest. Fresh seeded runs have no starting archive. Timed resumes fingerprint
the source checkpoint before training.

For evaluation and generation, pass `--timings SHA256` with the lowercase
SHA-256 of the measurement protocol. The command emits one JSON timing
record on stderr. Stdout retains the evaluation report or raw generated
bytes. The record identifies the checkpoint, corpus, execution environment,
resolved numerical policies, geometry, batch and measured inputs.

Evaluation times validation on the prepared scorer and excludes optional
profiling and reporting. Use a separate invocation for `--training-probe`.
For cached generation, the clock covers the first prediction and the
remaining growing prefix. For rolling generation, it starts after the
first shifted prediction and counts only subsequent draws. Request at least
two tokens. A continuation ending at the first eviction has no sustained
interval and is refused with timing enabled. The generation input identity
is the SHA-256 of the compact JSON containing `prompt`, `count`, `seed`,
`top_k`, `top_p` and `temperature` in that order, with the resolved top-k.
The probability and temperature are widened from their resolved Float32
values to Float64 before JSON encoding.

The application reads `linea-causal-decoder-5` training checkpoints and
`linea-causal-decoder-weights-3` weights. Earlier V9 archives require
conversion with a compatible external reader before use.
