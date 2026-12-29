# Compare MiniGPT training receipts

Build the comparator with `linea build tools/mini-gpt-compare -o mini-gpt-compare`.
Give it a comparison manifest and retain the unmodified logs from the measured
processes.

```sh
./mini-gpt-compare comparison.json
```

The manifest contains `schema_version: 1`, the full `baseline_identity` and
`candidate_identity` strings emitted by MiniGPT, the shared `data_sha256`, and
a `pairs` array. Each pair gives `baseline_log`, `candidate_log` and a
`baseline_first` Boolean recording which process ran first. Resolve log paths
from the current directory. Supply five to 64 distinct pairs and alternate
the order from one pair to the next.

The tool requires matching host and provider identity fields, absolute update
intervals, geometry, physical and effective batch, target exposure, sampler
and dropout state, starting archive, initialization and optimizer contracts.
Both programs must report Accelerated numerics and matrix arithmetic. It
reports the median, minimum and maximum candidate-to-baseline elapsed ratios.

The manifest records execution order. Keep the machine's isolation and thermal
observations with it, and check sustained workloads and numerical outputs
separately. This comparator reads the versioned MiniGPT Linea receipt format.
The completion transcript still uses its dedicated fixture verifier.

## Assemble a panel from retained inputs

Run `mini-gpt-compare --assemble-panel paths.json > panel.json` from
the directory containing the evidence. The command reads the original
adapter inputs and runs the production verifier before writing a panel.
It keeps valid measurements that exceed the time limits. Use `--production`
to check those limits.

Set `schema_version` to 1. Supply five to 64 ordered `trials` and one
`sustained` trial. Each trial contains `linea_first` and paths named
`linea`, `torch` and `low_level`. Each path names the JSON input for
`--adapt-training` or `--adapt-workload`, including the output of
`--record-end-to-end`. Record the actual order of the runs. For either
evaluation workload include `evaluation_inputs` as described below.
Leave out that field for other workloads.

The assembler computes the file digests, reads the identities, geometry,
protocols and exposure from the measurements, and verifies the remaining
trials against them. It refuses a repeated measurement, a missing file
or mismatched evidence. The output is a schema-2 production panel.

## V9 production timing gate

Run `mini-gpt-compare --production panel.json` for one workload and one
execution environment. A schema-2 panel records the following fields.

- `architecture` is the full V9 geometry. It has context 256, depth 6,
  width 384, six heads, feed width 1536, tied weights and vocabulary 65
  for characters or 256 for bytes. `batch` holds `physical` 8 or 32 and
  `effective` 64.
- `data_sha256` identifies the corpus. `workload` is one of `training`,
  `evaluation_full`, `evaluation_sampled`, `generation_cached`,
  `generation_rolling` or `end_to_end`.
- For `evaluation_full` and `evaluation_sampled`, include
  `evaluation_inputs` with `corpus` and `checkpoint` file records.
  Each record contains `log` and `log_sha256`. Use the original corpus and
  the exact archive evaluated by all three implementations. The production
  gate reopens both, checks the model, split and source execution, and
  recomputes the token identity of the held-out region. A full pass must
  cover every target in that region. Omit this field for other workloads.
- `linea_identity` and `low_level_identity` are distinct executable
  identities with the same host and CPU, Metal or Vulkan environment.
  `torch_identity` identifies the reference build.
  Use the native `execution-v1` identity from the low-level training
  snapshot or a `decoder-execution-1` identity from a decoder runner.
  The high-level application always uses `decoder-execution-1`.
- `short_protocol` and `sustained_protocol` are distinct SHA-256 values
  identifying the two measurement protocols. `short_units` and
  `sustained_units` give their work sizes. Training measures targets in
  complete updates of 16,384 targets each. Use the same unit for all
  three implementations in a workload.
  Training, sampled validation, both generation modes and end-to-end work
  require strictly more sustained units. Sampled validation extends the
  same window stream with the same seed and span. Generation keeps the
  prompt, seed, top-k, top-p and temperature fixed. The longer reference
  must begin with the entire short output, including the untimed prefix
  and first eviction for rolling generation. For full validation, retain a
  separate, fixed-size replay of the complete corpus with the same target
  count and selection digest. This checks another complete pass. Retain
  independent stability observations for the sustained run.
- `trials` contains five to 64 short trials. `sustained` holds the
  long trial separately. Each has a `linea_first` Boolean and three
  records named `linea`, `torch` and `low_level`. Alternate the first
  implementation across short trials. Every record provides `log` and
  the lowercase SHA-256 of that file as `log_sha256`. The comparator
  refuses repeated log contents, even under different names.

Each slot can point directly to the adapter input described below, or to
the normalized JSON output of that adapter. Both paths require separate
numerical evidence and reopen the original files. A bare measurement log
alone is insufficient for production comparison.

Use the original MiniGPT timing log as the `measurement` for `linea` training.
The tool validates
the real version-2 receipt, including Accelerated policies, the optimizer
contract, initialization, target count and sampler state. Short training
trials must match the same trajectory. A sustained interval can extend the
end update with the same start, checkpoint and configuration.

Normalized records contain `identity`, `protocol`, `architecture`, `batch`,
`data_sha256`, `workload`, `numerics`, `matrix_arithmetic`, `units`,
`elapsed_ns` and `verified`. Both numerical policies must be
`"accelerated"`. The adapter sets `verified` only after its independent
numerical comparison. Retain the numerical comparison and machine isolation
records alongside the logs. The production gate verifies retained outputs
against the common reference. Standalone normalization can still read an
independent report without all the files required for qualification.
Normalized training records must contain the `origin` produced by
`--adapt-training`. The production gate rereads both original files from
the current directory and checks the role, environment, update interval,
target count, time and evidence against the panel. All implementations must use
the same initial weights and offsets within each phase. The sustained
phase extends the offsets and retains the original initial weights.
Training qualification requires retained independent reference and result
files for all three roles. The reference digest and compared value count
must match across roles and trials within each phase.
The PyTorch version and model Git blob must remain the same across
all trials, including the sustained interval. For every workload the three
roles must use the same reference digest and compared value count within
each phase. For generation the count covers the complete output including
the untimed prefix and eviction.

The result reports the median of the short ratios and the sustained ratio for
both references. Each result must be at most 1.50 against PyTorch and 1.05
against low-level Linea. The engineering target against PyTorch is 1.25.
A successful invocation covers only the supplied workload.

## Check the complete V9 matrix

Run `mini-gpt-compare --matrix matrix.json`. Use `schema_version: 1` and
a `panels` array of file records with `log` and `log_sha256`, each naming
one complete schema-2 production panel. Every panel is checked against
both references, with the same short and sustained limits as `--production`.

Use one MiniGPT executable and execution environment per backend. The
matrix checks the PyTorch version and model Git blob from the original
measurements on that backend. It also pins each direct executable across
its workload family. Training and end-to-end share one control, full and
sampled evaluation share another, and both generation modes share a third.
Use the same corpus for each profile across all backends. Different
backends can have independent builds.

The required profiles are characters at physical batch 8 and 32 and
bytes at physical batch 8, all with effective batch 64. Each profile
requires all six workloads on CPU, Metal and Vulkan, for 54 cells.
Bytes at physical batch 32 is an additional supported control. Its
panels must pass when supplied. The gate reports each missing or failed
cell and rejects duplicates. It never pools ratios across workloads,
backends or profiles.

The training adapter currently reads PyTorch CPU and MPS recordings.
The Vulkan training cell still requires a compatible independent reference
and its raw measurement format. A partial matrix reports the missing cell
until that evidence is available.

## Normalize reference training logs

Run `mini-gpt-compare --adapt-training input.json > record.json` to produce
one training record for the production comparison. The command
reads files only. It does not launch a model or import a Python package.

The schema-1 input has two observation records, `measurement` and
`evidence`. Each supplies `log` and `log_sha256`. The files must be
distinct and their SHA-256 digests must match. A malformed input or
missing evidence exits with an error before publishing a record.

The measurement is one of the following.

- For `linea`, capture stdout from the actual timed training command with
  `--report-every 0 --measure-from N`. The adapter validates the version-2
  receipt and the resolved optimizer and sampler state. For imported
  weights, the report's `initial_sha256` must match the recorded digest.
- For `low_level`, use the direct training control below or the historical
  two-line CSV with the header
  `backend,effective_windows,physical_windows,from_update,end_update,targets,elapsed_ns`
  and one complete, newline-terminated data row. The backend is
  `cpu` or `gpu`. The evidence supplies the concrete provider identity.
- For `torch`, use the JSON emitted by the external training adapter.
  The record must supply `workload`, `mode`, `device`, `torch`,
  `model_git_blob`, `corpus_sha256`, `initial_sha256`, `offsets_sha256`,
  `threads`, `windows`, `physical_windows`, `warmup_updates`,
  `completed_updates`, `measured_updates`, `targets` and `elapsed_ns`.
  It must describe `training` in `training_only` mode. The supported
  device labels are `cpu` and `mps`.

The second file is the independent numerical checker's schema-1 report.
It supplies the original `measurement_sha256`, the `implementation`,
`protocol`, execution `identity`, `backend` (`CPU`, `Metal` or
`Vulkan`), `architecture`, `batch`, corpus `data_sha256`, `initial_sha256`,
`offsets_sha256`, `from_update`, `end_update`, `workers`, `numerics`
and `matrix_arithmetic`. A Torch report also supplies `torch_version`
and `model_git_blob`. Use the same fields as the actual recorded run.
The comparison result must supply `reference_sha256`, `result_sha256`,
a positive `compared_values` count and zero `mismatches`. Retain the
independent checker's inputs and output. The adapter checks this report
and its linkage to the measurement. The numerical comparison itself runs
outside this command.

The adapter computes target exposure from the update clocks, checks
the measured duration and metadata, and includes the input manifest
with both file paths and digests in the record's `origin`. Use the SHA-256
of the resulting record in the corresponding production panel slot.

## Measure direct training from an imported model

Build `linea build tools/mini-gpt-compare/train -o mini-gpt-train`.
Run `mini-gpt-train WEIGHTS CORPUS CHECKPOINT OFFSETS STEPS WARMUP DEVICE`.
Use the same accelerated weights-only archive and original corpus for
both implementations. The control inherits the archive geometry, batch
and split. Its optimizer, seeds, dropout, clipping, workers and replay
depth use the canonical fresh-training defaults. Match the archive batch
and split explicitly on the high-level run. For example, for a character
archive with the upstream split and physical batch 8 use

```sh
./mini-gpt-train weights corpus direct offsets 3 1 cpu > direct.log
./mini-gpt train corpus high --init-from weights --device cpu --split upstream --batch 8 --effective-batch 64 --steps 3 --measure-from 1 --report-every 0 > high.log
```

The control drives the same prepared decoder and optimizer kernels. The
clock starts after warmup and stops after the last complete update.
It then replays the sampler, verifies its final cursor and draw count,
and writes the indexed checkpoint and all accepted offsets, including
warmup. Both output paths must be new. The version-2 stdout receipt uses
the `execution-v1` namespace. Use `--prove-training` on each log with
the same independent Strict checkpoint, corpus, source weights and
offsets. Only the accelerated result checkpoint and timing log differ.
The control supports small correctness fixtures. Production comparison
requires V9 geometry and a qualified batch.

## Record complete native processes

Run `mini-gpt-compare --record-end-to-end plan.json > adapter.json` from
the panel directory. This command launches the chosen training executable.
It uses the parent monotonic clock from launch through process exit, including
checkpoint publication. Input checks and numerical comparison happen outside
that clock. The output is a schema-2 input for `--adapt-workload` or a panel.

The plan takes the following fields.

- `schema_version` is 1. Set `implementation` to `linea` for the application
  or `low_level` for the direct training control. Supply the corresponding
  executable path in `executable`. Select `cpu`, `metal` or `vulkan` in `device`.
- Set `steps` to the total updates and `warmup` to a positive smaller count.
  Use the same imported weights and default training trajectory for each role.
  Give the phase's lowercase SHA-256 in `protocol`.
- Set `processes` to 1 for a short run or 2 through 64 for a sustained run.
  Each process starts from the same weights and has its own output.
- `inputs` and `reference` are file records with `log` and `log_sha256`.
  The former names a JSON object containing `corpus`, `source` (the weights
  archive) and `offsets`, each a file record. The latter names the Strict
  indexed checkpoint after the same number of updates.
- Choose a fresh `prefix` in an existing directory outside the checkout.
  The tool checks destination names before launch and uses create-new writes.
  Each process leaves its checkpoint, original training log and process
  timing under the prefix. The direct control also publishes its offsets.
  A failed trial can leave partial files. Use a new prefix for a retry.

The recorder verifies the actual accelerated receipts, accepted offsets and
checkpoint values against the Strict reference. Each process includes the
original training log as `artifacts.training`. The verifier reopens it and
checks that its training interval fits within the process wall clock and
that the receipt matches the measured executable, inputs and checkpoint.
The recorder publishes the evidence
only after every process passes. For multiple processes, the aggregate
clock sums their individual wall times. The same command accepts small
fixtures for correctness checks. Production still requires V9 geometry,
matching PyTorch evidence and separate short and sustained trials.

## Verify a native training result

Use `mini-gpt-compare --prove-training files.json > evidence.json` for a
high-level seeded, imported or resumed training run or a direct imported
training control. The execution namespace identifies the role. Run the same
training independently with both numerical policies set to `strict`.
The schema-1 request contains `measurement` for the unmodified accelerated
training log, a `protocol` SHA-256, `inputs` with `corpus` and `offsets`
file records, and `artifacts` with `reference` and `result` file records
for the two indexed checkpoints. Each file record contains `log` and
`log_sha256`.

Record all accepted starting offsets from the initial seed through the
final update, including warmup. Use one little-endian UInt64 per window.
The checker replays the sampler on the retained corpus and checks the
accepted offsets, raw draw count and final cursor. For an imported model
the initial digest is the original weights archive digest. Supply the
archive as `inputs.source` to check its bytes against the recorded digest.
For seeded training omit `source`. The checker reconstructs the canonical
state dictionary from the initialization seed, geometry and stream order
and hashes its complete encoded bytes, including alias metadata.

For resume, `inputs.source` is mandatory and names the original indexed
checkpoint. Its SHA-256 is the initial identity for this segment. The
checker verifies the complete archive, matching configuration and corpus,
source update before the measured interval, and cursor and raw draw count
at the source boundary. Include all offsets from the initial sampler seed,
including steps before resume. Use `--numerical-continuation` for the
independent Strict control. Its recorded parent must match the exact
source checkpoint.

The checker validates both indexed archives, including their architecture,
optimizer and progress. All tensor names, shapes, types and nonfloating
payloads must agree except the progress word specifying the two required
matrix policies. Each finite Float32 weight and moment must differ
from the Strict control by at most 0.000001 plus 0.00001 times its
absolute reference value. The report counts every compared Float32.
The production gate reopens the files and repeats the checks.

An independent numerical oracle can also be supplied as the optional
`independent` file record in a native `--prove-training` request. Export
the model weights and both AdamW moments directly from the independent
runner in a Float32-only safetensors archive. Use the same `model.` and
`optimizer.` names as the indexed checkpoint, keeping each moment in its
parameter's shape. The checker verifies all names, shapes, values and
counts against both the Strict and Accelerated checkpoints. The report
retains that file record for repeat verification. A CPU oracle can check
a GPU result with the same inputs. Its values supply numerical evidence
only. Each performance comparison still requires actual timing from the
same backend, including a separately supported PyTorch provider.

Use `--prove-training` for the Linea role in a production panel. The
low-level and PyTorch runners may provide independent reports for inspection.
For production include `artifacts.reference` and `artifacts.result` in
the independent numerical report. Each is a file record with `log` and
`log_sha256`. Use the Strict checkpoint from the Linea proof as the
common reference and each runner's own output as the result. Independent
files may contain identical bytes. The adapter hashes each file with
bounded scratch and verifies both claimed digests. For PyTorch production
training, the result must be the Float32-only safetensors export described
above. The panel rereads the tensors, compares every weight and moment
with the Strict checkpoint and checks the reported count. Reports without
retained outputs can be normalized for inspection, but cannot qualify a panel.

## Normalize evaluation, generation and end-to-end logs

Run `mini-gpt-compare --adapt-workload input.json > record.json` for each
implementation. The schema-2 input uses the same `measurement` and
`evidence` file records as training. The production gate requires this
origin for all three implementations. It reopens both files, checks the
recorded clocks and rejects mismatched roles, inputs, weights, backends,
workers and repeated contents. Keep the original logs accessible from the
directory where the panel runs.

The independent schema-1 report supplies `measurement_sha256`, `contract`,
`reference_sha256`, `result_sha256`, a positive `compared_values` and
zero `mismatches`. For generation, count every compared byte in the
complete continuation, including the untimed prefix and first eviction.
A single JSON continuation uses at most one context of cached draws.
Rolling JSON requires one to a context of prefix draws and one eviction
in addition to the measured draws. For CSV, the count must match the
full trace across all prompts. The contract contains the following fields.

- `implementation` is `linea`, `low_level` or `torch`. Supply the actual
  `identity`, `backend` and `workers`. CPU worker counts must match the
  Linea execution identity.
- `workload`, `protocol`, `architecture`, `batch`, `data_sha256`,
  `numerics` and `matrix_arithmetic` must match the panel and policies.
- `weights_sha256` identifies the common initial model. `inputs_sha256`
  identifies the exact evaluation windows, generation prompts with sampling
  settings, or end-to-end inputs. All three implementations must agree on
  the weights and the inputs within each phase. The sustained inputs may
  extend those of the short trials.
- `units` and `elapsed_ns` give the measured exposure and duration. Use
  validation targets for evaluation, generated tokens for cached generation,
  tokens strictly after the first eviction for rolling generation, and
  complete process invocations for end-to-end work.

Use the original stderr record from MiniGPT `evaluate` or `generate` with
`--timings SHA256` as the JSON measurement for the high-level implementation.
For a PyTorch runner, supply a JSON object with `contract`, the nonempty
runtime version in `torch`, and a 40-digit hexadecimal `model_git_blob`.
Repeat the same values in the independent report as `torch_version` and
`model_git_blob`. The verifier checks both against the raw measurement and
requires one build across the short and sustained trials. An older PyTorch
measurement containing only the contract can still be normalized for inspection.
For native end-to-end observations, supply the contract itself as the JSON
measurement. Each runner must record the actual timing and input identities.
The adapter checks the report against that measurement. The independent
checker remains responsible for comparing numerical outputs. A report
without retained outputs can be normalized for inspection. For production
supply the original `artifacts.reference` and `artifacts.result` files,
or the complete set of native end-to-end invocations below. The adapter
rechecks Linea outputs, all generation bytes and the PyTorch validation
mean against the Strict reference. The production gate also compares
the PyTorch end-to-end checkpoints and verifies the original evaluation
inputs declared in the panel.

For production use the native low-level controls in this directory.
Legacy CSV clocks remain readable for inspection. They omit the physical
batch or time different work, so they cannot qualify a panel. Both CSV
formats require their exact header and newline-terminated rows.

- Evaluation uses
  `backend,protocol,split,seed,context,first_window_ns,remaining_windows,remaining_targets,remaining_ns`.
  Use the `linea` matched split or the `nano` upstream split, context 256,
  and the validation row with seed 0 for full evaluation. Sampled evaluation uses the validation row
  with seed 17 followed by the training row with seed 23. The independent
  score must use the same validation seed. The adapter checks
  the window and target counts and adds only the validation intervals.
- Generation uses
  `backend,prompt_index,prompt_tokens,prefix_ns,first_token_ns,growing_tokens,growing_ns,first_eviction_tokens,first_eviction_ns,sustained_tokens,sustained_ns`.
  Use ordered prompt indices from zero with the same draw count per prompt.
  Cached generation has no eviction and includes first-token and growing
  time. First-token time already includes the prefix. Rolling generation
  requires a first eviction and subsequent work for each prompt. It sums
  only the sustained count and time.

## Compare the actual evaluation or generation outputs

For a direct validation control, build
`linea build tools/mini-gpt-compare/evaluate -o mini-gpt-evaluate`.
Run `mini-gpt-evaluate WEIGHTS CORPUS SAMPLES SEED DEVICE PROTOCOL_SHA256`.
Use the same accelerated weights-only archive, corpus, device and protocol
as MiniGPT. Set `SAMPLES` to zero for full validation or use the same
positive window count and nonzero seed as `mini-gpt evaluate`. Leave the
training probe and profiling disabled on the high-level run.

The control prepares the same optimized indexed scorer before starting its
clock. It measures the validation pass, writes one validation score row on
stdout and a `low_level` JSON timing on stderr. Use these as the result
and measurement for `--prove-workload` with the Strict MiniGPT provenance
as the reference. The JSON timing path requires only the validation row.
The older sampled timing CSV still requires both its training and
validation score rows. Both character and byte archives are supported.
Small models can exercise the control and numeric checker. Production
adaptation still requires the full V9 geometry and batch.

For an independent generation control using the same optimized execution
kernels, build `linea build tools/mini-gpt-compare/generate -o mini-gpt-generate`.
Run `mini-gpt-generate WEIGHTS PROMPT COUNT SEED DEVICE PROTOCOL_SHA256`
with the exact weights-only archive also supplied to the canonical
`mini-gpt generate` command. The control accepts V9 character or byte
geometry, physical batch 8 or 32 with effective batch 64, and both
Accelerated policies. Use the same prompt and seed with top-k 200
(capped at 65 for characters), top-p 1 and temperature 0.8. Use a
nonempty prompt and request 2 to 1,048,576 new tokens. The cached
interval can use up to `256 - min(prompt_tokens, 256) + 1` draws.
Rolling requires at least two more draws so there is work after the
first eviction. The control writes raw bytes on stdout and a `low_level`
JSON timing on stderr.

The control uses the shared cached decoder for unshifted predictions and
the indexed forward plan for the rolling context. It samples directly from
the resulting logits using the same stream-zero Philox draws. It measures
the cached or sustained rolling interval independently of the application.
The reference shares the library's execution kernels, so the comparison
isolates orchestration above those kernels. Establish numerical accuracy
with a separate Strict run and retain the output and original inputs.
Use the production gate for qualification across paired and sustained
trials with the independent PyTorch control.

Run `mini-gpt-compare --prove-workload files.json > evidence.json` to
produce an independent numerical report from retained outputs. For this
command the schema-1 input supplies `measurement`, `contract` and
`artifacts`. The measurement is the same raw timing file used for
`--adapt-workload`. Supply the measured contract described above, including
the clock and execution settings from the runner. The `artifacts` object
contains two distinct file records named `reference` and `result` with
`log` and `log_sha256`. The reference must come from an independent run
on the same inputs.

- For evaluation, use the MiniGPT `--provenance` JSON from a reference
  run with both numerical policies set to `strict`. The measured output
  can be a second provenance file or the original low-level score CSV
  for the same split. The tool checks archive schema, checkpoint, corpus,
  vocabulary, context, batch, seed, target count and validation windows.
  Set `inputs_sha256` to the SHA-256 of the compact JSON encoding of the
  provenance file's `validation` object in its original field order.
  The comparison counts one mean validation loss. It accepts an absolute
  difference up to 0.000001 plus 0.00001 times the absolute reference loss.
  A PyTorch result can supply a JSON object with just the finite, nonnegative
  numeric field `mean_nats`. The checker applies the same tolerance.
- For generation, use the complete raw output bytes from both runs.
  The comparison checks every byte. For rolling generation the measured
  exposure covers only the sustained interval after the first eviction,
  while the result includes the preceding tokens. Use the same sampling
  stream for an exact comparison.
  For JSON rolling measurements and cached production panels, supply `artifacts.inputs` with the
  original compact generation input JSON and its SHA-256. Use the fields
  `prompt`, `count`, `seed`, `top_k`, `top_p` and `temperature` in that
  order, widening the resolved Float32 settings to Float64. The digest
  must equal `inputs_sha256`. The checker recomputes the measured exposure
  and requires every draw in the retained output. The native CSV path
  already carries the prompt lengths and all draw counts.
- For one end-to-end training invocation, use the two indexed checkpoints
  described above. Supply the process wall clock from the external runner,
  including executable startup and output publication. Set `units` to 1,
  `weights_sha256` to the imported archive digest and `inputs_sha256` to the
  accepted offsets digest. The checker verifies the archive pair and the
  measured executable identity. For both native implementations, include
  `artifacts.training` as a file record for the original training log and
  `artifacts.inputs` as a file record naming JSON with the same `corpus`,
  `offsets` and `source` file records as the training proof. The checker
  reopens the source weights and corpus and verifies the accepted offsets
  against the final cursor. Older native records without the child logs
  can be inspected with `--adapt-workload`. To qualify them, rebuild the
  evidence with `--prove-workload` and the original logs.
  This supports a short trial. For PyTorch, supply the Strict checkpoint
  and a Float32-only result as for training. The measurement wraps the
  contract with `torch` and `model_git_blob`, as for evaluation.
- For sustained end-to-end training, use the same schema-1
  `--prove-workload` request with `invocations` in place of `artifacts`.
  Give each of two to 64 separate runs its own `measurement` file record
  and `artifacts` object with the Strict reference and a distinct result path.
  Include the input manifest and training log for each Linea run. Use the same protocol, executable, device,
  worker policy, geometry, batch, corpus, weights and offsets in each
  per-process timing JSON. Each records one unit and its own measured
  wall time. Independent deterministic invocations may produce the same
  result bytes.

  The outer `measurement` and `contract` describe the aggregate. Set
  `units` to the invocation count and `elapsed_ns` to the sum of the
  process-wall intervals. The checker reopens each run and compares all
  checkpoints. It rejects repeated timing records, repeated result paths,
  different references and inconsistent totals. The report records the
  shared reference digest, the sum of compared values and a SHA-256 over
  the ordered concatenation of the lowercase hexadecimal result digests.
  Retain the aggregate and all per-process files for `--adapt-workload`
  and production verification. All three roles require these retained runs
  for a multi-invocation panel. Each PyTorch measurement must identify the
  same runtime version and model revision as the aggregate.

The generated report retains both original file records. The production
gate checks their digests and repeats the comparison. This command also
supports smaller models for local correctness checks. The production gate
still requires V9 geometry and batch sizes. For other end-to-end workloads,
use a separate numerical report from an external checker. Keep the actual
timing boundaries and all original measurements with the comparison.

## GPU storage diagnostics

For a separate diagnostic run of the direct training, evaluation or generation
control, set `LINEA_PROFILE_RUNTIME_TRACE` to a new trace file and
`LINEA_PROFILE_STORAGE_INTERVALS=1`. Add `--storage-report FILE` to the
control's arguments. Use a GPU provider. CPU selection, an unavailable
capture and a pending submission at either observation are errors.
The report uses a new file, distinct from training checkpoints and offsets.

The interval spans one complete control operation. It includes preparation,
warmup and output materialization inside that operation. The host clock
brackets the two observations. Allocation, reuse and reused-byte counts
are deltas. Peak live and allocated bytes cover runtime-owned buffers.
The two optional Metal values describe the device at the end of the interval.
They have a different scope from runtime allocations and host RSS. Run
the timed comparison separately with capture disabled.
