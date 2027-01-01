# Optimized execution profiling

Run the same Linea application with opt-in compiler and runtime instrumentation:

```fish
linea profile -O3 examples/mini-gpt --gpu --trace trace.json -- --help
```

The CLI accepts the ordinary optimized build levels and application arguments.
Trace paths are exclusive. Program failure retains its exit status. Trace
publication failure on a successful program returns a failure status.
Use repeatable `--include-call <name>` options to include normally omitted
library call sites whose concrete callee name contains the supplied text.
For example, `--include-call blocked_product_pullback --include-call
seeded_product` selects the CPU pullback boundaries without tracing every
scalar operation. The default authored and device-call selection remains
active. Choose narrow names when a selected function is called in a hot loop.

## Capture an existing GPU executable

For provider diagnostics, an ordinary optimized executable can enable a
GPU-only runtime capture without recompilation:

```fish
env LINEA_PROFILE_RUNTIME_TRACE=provider.json LINEA_PROFILE_TIMESTAMPS=0 ./application
```

The runtime records actual submission, shader and provider identities with
the same bounded trace buffer. The output path must be new. The runtime
publishes the trace only after the stream closes successfully. A failed
publication turns a successful program exit into status 1 and preserves
an existing application error. Use a separate
execution for this diagnostic and hash the executable before and after both
runs. For paired numerical qualification, call `profile.record_executable()`
after opening the device and require success. It records the SHA-256 of the
running image obtained through `env.executable_identity()`. The verifier
requires the footer's `executable_sha256` to match the manifest as well as
the trace file digest. This detects accidental substitution. A mutable trace
and manifest still require an independent trusted capture process.

The trace footer marks `runtime_gpu_only: true`. It carries no
compiler-instrumented source scopes or compiler shader manifest, so full
source-attribution qualification refuses it. Timestamp-disabled captures
also cannot qualify device interval timing.

## Trace schema 2

The top-level JSON object contains `traceEvents` and `linea` metadata with
`schema`, `gpu_requested`, `device_clock_calibrated` and `dropped_events`. Chrome Trace Event host
intervals use microseconds relative to the profiling start. Each authored
call site records its file, line, column, caller, callee and lowered
instruction identity. Each invocation has a `call_id` and `parent_call_id`
(zero for a root). The scope stack follows the logical fiber across carrier
transfers, while native threads outside fibers have independent stacks.
Every logical continuation has a stable numeric `logical_lane`, used as
the host event's Chrome Trace `tid`. The whole-program span remains on
lane zero, and GPU completion observations remain on lane one. Native
carrier identifiers are recorded separately as `start_carrier` and
`end_carrier`; a fiber may migrate between them. A lane interval measures
elapsed time and can include waits, so it is not a CPU execution sample.
The native GPU submission captures the scope before waiting for admission
and carries it through recording and completion. A new task starts its own
root. Missing records can leave a parent identity without a recorded span.

GPU dispatch records use host completion observation instants. They contain
`device_id`, `submission_id`, `command_id`, `stage`, `pipeline_id`,
`shader_hash` (FNV-1a of the actual shader image), direct or indirect dispatch
geometry, the push words and workgroup width. A command ID identifies reusable
recording storage; submission ID and stage identify an individual dispatch.
A classified product emits separate records for its classifier and both
indirect product commands. An indirect command may execute zero work.

`queued_ns`, `accepted_ns`, and `completed_ns` record absolute host monotonic
clock readings. `first_tick` and `last_tick` retain raw device clock values as
decimal strings, with timestamp valid bits and period. A query failure marks
`valid_ticks` false. The advertised period is a conversion scale. Equal raw
values can occur even when the dispatch takes time. Query pools are reused
with command recordings and read after ordinary completion, without waiting
for each dispatch. Host and GPU events use separate bounded buffers and are written at exit.
The trace reports `dropped_host_events` and `dropped_gpu_events` independently
when a buffer is exhausted. Set `LINEA_PROFILE_CAPACITY` to an
integer from 1 through 1,048,576 when more bounded trace storage is needed.
`LINEA_PROFILE_CLASSIFIER=1` adds classifier argument readback to diagnostic
runs. `classifier_outcome` is -1 when unknown, 0 for fallback and 1 for
tiled admission. Use separate timing runs without the extra readback.
Matrix plan cache fields describe direct classified-product plan lookups,
insertions, evictions, calibration and stale observations. Count each
submission once even when it emitted three dispatch commands.

Dispatch instants remain on the host completion lane. The optional raw clock
samples described below allow a separate reconciler to align device intervals.
Host call intervals may include waits and overlap. Summing durations does not
establish critical-path or exclusive execution time. Source metadata currently
covers direct authored calls, numerical-library call boundaries, and native GPU submissions. The compiler embeds a shader image
manifest with the concrete operation symbol, variant, FNV-1a identity and
SHA-256 of each compiled image. The invocation links preserve nested scopes
and their retained submission ancestry. The additive `origin_call_id` field
identifies the source invocation of a recorded operation when present.
The tape preserves this identity separately from numerical values, passes it
to the generated forward and reverse steps, and links subsequent submissions
on the executing logical continuation. A zero identity means no recorded
origin. A missing event due to trace capacity is distinguishable from a zero
identity. Independently started tasks need explicit origin propagation.

The checkout's `build/qualification/profile-gpu.fish` verifies the recorded
matrix fixture. It requires unique dispatch identities, the live call and
its ancestors, and the recording origin. It removes each of those spans in
turn and requires rejection even when all dispatches and drop counts agree.
This check covers the fixture only.

The following historical export uses the separate local analyzer described
below. To export the nearest authored application call for each GPU dispatch
along with its immediate library call and the recorded invocation chain:

```fish
./profile-dispatches trace.json --ancestry > ancestry.csv
```

The reader follows recorded parent identities, even when a child completed
before its parent. Require complete ancestry for attribution. A partial
export with an omitted span is diagnostic only. The ancestry export requires traces containing the additive
invocation identity fields. The additional origin columns identify the
recording site, independently of the live call chain. `origin_present` is
true only when the referenced host invocation is retained. To group actual
recorded-stage intervals by original graph invocation and kernel geometry,
use `profile-dispatches trace.json FROM_NS UNTIL_NS --recorded-hotspots`.
The output also identifies the live application caller, including operations
without a recorded graph origin. It preserves invalid and zero-duration
interval counts and sorts by
recorded interval sum. These intervals can overlap and are not exclusive
kernel time.

`std.profile` also supports application-defined recorded computations.
`profile.enabled()` answers false in an ordinary build. `profile.capture()`
returns an opaque, copyable, execution-local `Origin`. `profile.link(origin)`
sets the logical continuation's association and returns its previous origin;
use `defer profile.restore(previous)` to restore it on every exit. Capture
and link do not start or wait for GPU work. An origin is meaningful only in
the current trace and carries no ownership or synchronization authority.
The compiler lowers the diagnostic runtime calls to zero in ordinary builds.
The tape and matrix program reserve provenance storage only when profiling.

## Calibration

```fish
linea profile -O3 runtime/tests/gpu_runtime/profile_calibration.lin --gpu --trace calibration.json
```

The calibration fixture exercises identical independent compute submissions,
more arithmetic, and chained dispatches across increasing element counts. It
checks the computed results. Compare raw valid timestamp intervals and their
zero count by geometry and command structure. Compare optimized uninstrumented
runs separately to establish overhead. Empty command buffers and external
Metal timestamp correlation require additional device-level measurements.

When the Vulkan device supports `VK_KHR_calibrated_timestamps` or its EXT
predecessor with both the device and a monotonic host clock domain, the runtime
captures a paired timestamp at open, every 256 completed submissions, and at
close. Each `gpu.calibration` instant records the device tick, the driver host
clock tick, host domain identifier, `max_deviation_ns`, timestamp valid bits
and period, and Linea host monotonic timestamps immediately before and after the
query. Raw and monotonic host clocks can have different origins. The host
bracket and driver deviation remain explicit rather than equating the two.
Invalid or unsupported observations carry a nonzero `result` and `valid=false`.
`clock_calibration_samples`, `clock_calibration_failures` and
`dropped_clock_samples` count the independent bounded sample stream. The existing
`device_clock_calibrated` flag remains false because dispatch event timestamps
in the Chrome Trace JSON are still host completion observations.

Set `LINEA_PROFILE_TIMESTAMPS=0` to record dispatch identities and host
submission observations without requesting Vulkan timestamp queries or clock
calibration. This is useful when an independent native GPU trace provides
its own device timing. `gpu_timestamps_requested` in trace metadata records
this choice; dispatches have `valid_ticks=false` and `timestamp_bits=0`.
The default is `1` for GPU profiling. An invalid value is rejected.

Set `LINEA_PROFILE_LABELS=1` to request Vulkan debug labels when supported
and names for native Metal command buffers and compute encoders.
Labels identify device, submission, command, dispatch stage, shader hash and
entry. The `debug_labeled` field distinguishes available Vulkan labels. When
a command-buffer object name is established, `command_named` is true and
the name is `linea-submit-DEVICE-SUBMISSION-COMMAND`, formed from the three
trace identifiers. The submission identifier changes on recording reuse.
An explicit MPS request on Vulkan can span three physical commands.
The classifier precedes the Metal command and the Vulkan fallback.
The Metal command either encodes the admitted MPS product or signals
the shared timeline after rejection. Each stage records its command
identity and naming result. Keep labels and classifier readback outside
ordinary timing comparisons.

The physical regression can require calibrated timestamps and labels on a
known capable device:

```fish
fish build/qualification/profile-gpu.fish (which linea) --require-calibration
```

Inside the development shell, `linea --print-compiler-path` resolves the
checkout's selected executable. The qualification scripts record its path
and SHA-256, then check the digest again after execution. They also save
the checkout revision, tracked patch and untracked file names. The checkout
revision describes the sources at capture time. Use `linea-update` to build
the release compiler from that checkout before collecting a new run.

The examples below that use `tools/` assume a separate local copy of the
research utilities. The checkout supplies the qualification scripts and
verifier in `build/qualification/`.

On the M1 Pro the isolated fixture preserved all 60 GPU records under a
64-event capacity, captured two valid clock samples and labeled every recorded
dispatch. The full optimized V9 physical-eight two-update profile retained
69 clock samples without omissions. Its second update's 10,310 dispatches all
mapped within their submission envelopes, while 4,583 intervals still had equal
ticks. Calibrated clocks do not by themselves repair that limitation.

Historical diagnostic timestamp logs used the positional `gpu_timestamp`
record. `linea run tools/profile-timestamps.lin -- RAW_LOG` normalizes eight-field
and extended thirteen-field numeric records into named CSV columns. The
extended diagnostic record must not be parsed by treating its last two fields
as timestamps.

## Rank dispatch intervals

The trace analyzer and numerical benchmark commands in this section document
local development tools used for historical measurements. They require a local
copy of those tools. The runtime profiling interface and hardware regression
fixtures are included in Linea.

Build the Linea trace analyzer and provide the inclusive start and exclusive
end of the relevant update on the host monotonic clock:

```sh
linea build -O3 tools/profile-dispatches.lin -o profile-dispatches
./profile-dispatches trace.json "$update_start_ns" "$update_end_ns" --hotspots > hotspots.csv
```

The report groups dispatches by actual shader hash, entry, source location,
dispatch geometry and push words. Groups are ordered by recorded device
interval sum. The median and nearest-rank P95 include valid equal-timestamp
intervals. Invalid timestamp observations contribute to the call count but
are excluded from those statistics. Look up the shader hash in the trace's
image manifest to identify the concrete numerical function. The analyzer
also reports the interval sum and union on stderr. It accepts a trace of up
to 512 MiB and rejects comparisons across device clock domains.

Omit `--hotspots` to emit the individual dispatch records. The interval sum
and the union do not establish exclusive kernel execution time, especially
when zero-duration records are common. Use a separate synchronized operator
benchmark to test the latency of an operation before extrapolating its cost.


## Matrix decisions and pipeline residency

```fish
./profile-dispatches trace.json "$update_start_ns" "$update_end_ns" --matrix-decisions > matrix-decisions.csv
./profile-dispatches trace.json "$update_start_ns" "$update_end_ns" --pipeline-residency > pipelines.csv
```

The matrix report counts the ordinary product record once per request,
including classified requests with separately recorded classifier and tiled
commands. Rows identify the entry and original geometry, with classified,
admitted, rejected and unknown counts and observed cache events. The
residency report groups all dispatches by device, shader hash and entry,
counting each distinct pipeline identity once per key. More than one identity
for the same key demonstrates recreation during the selected window. Use a
window covering multiple complete warmed updates when diagnosing cyclic
cache eviction. Both reports work with device timestamp sampling disabled.


## Align device intervals with the host timeline

```fish
./profile-dispatches trace.json "$update_start_ns" "$update_end_ns" --aligned > aligned.csv
```

This mode requires a bounded host window and at least two valid samples from
one device clock domain. It uses modular tick differences (refusing the
ambiguous half-period case), the reported period and neighboring host brackets.
The nominal mapping uses the nearer sample; the observed envelope covers both
neighboring projections including the driver's deviations. These are empirical
bounds, not a guarantee against unobserved clock drift. The output reports
relative nanoseconds, both projected bounds and whether a dispatch intersects
its observed queued-to-completed envelope. Coverage is clipped to the window
and that submission envelope. The inner union contracts each interval by the
observed uncertainty and the outer union expands it, including equal-tick
records. The analyzer reports all three unions without double counting overlaps.

The wall-time partition gives priority to recorded nominal device intervals,
then uncovered time with an accepted submission outstanding, then uncovered
queueing, then time outside all known submission envelopes. Host wait/drop and
other GPU host call unions are separate and may overlap those categories.
An outstanding submission does not establish that the GPU was executing or
idle during that time. The aligned report is therefore a reconciliation of
observations, not a complete exclusive kernel profile.

## Independent Metal execution evidence

On macOS, a Metal System Trace export can provide process-attributed active
intervals independently of Vulkan timestamp queries. After recording the
process, export the `metal-gpu-intervals` table and analyze it with the same
Linea tool:

```fish
xcrun xctrace export --input program.trace --xpath "/trace-toc/run[@number='1']/data/table[@schema='metal-gpu-intervals']" --output intervals.xml
./profile-dispatches intervals.xml "$target_pid" --metal-intervals > metal-active.csv
```

The reader resolves xctrace XML `id` and `ref` attributes, including process
identities defined inside nested formatted labels, and selects active rows
whose process column matches the requested PID. It reports the compute interval
sum and overlap-safe union on the trace's own time axis. The exported interval
schema is specific to the Metal System Trace table. To join native intervals
with Linea submissions, export the object-label table from the same recording:

```fish
xcrun xctrace export --input program.trace --xpath "/trace-toc/run[@number='1']/data/table[@schema='metal-object-label']" --output objects.xml
./profile-dispatches intervals.xml "$target_pid" trace.json objects.xml --metal-source > metal-source.csv
```

The object-label table can retain a command name even when the interval's
formatted label is generic. The analyzer joins by native command-buffer ID,
requires agreement with any explicit interval name, then verifies all three
Linea identifiers against the physical command within its logical submission.
The CSV includes the number of Linea stages in that command and the native encoder category
(1 compute, 2 timestamp counter blit, 3 other blit, 0 unclassified).
The summary reports matched rows and the union of correlated compute encoder
intervals separately from the broader process-level active union. A native
command with several Linea stages retains that group rather than assigning
its entire elapsed time to an individual stage. Check the recording duration
and captured work; a successful target exit alone does not establish complete
capture coverage or a common host/device time axis.

Append the host window's start and end nanoseconds before `--metal-source`
to select one training update. The summary compares captured and expected logical
submissions, physical commands and stages within that window. Each selected native interval
bounds the clock offset using the corresponding host queue admission and
completion observations. The intersection provides an offset interval when
the two clocks are consistent. A reversed interval indicates inconsistent
observations, so the tool leaves the clocks unaligned.

Rank the verified native compute intervals by their source-correlated
command signatures:

```fish
./profile-dispatches metal-source.csv trace.json --native-hotspots > native-hotspots.csv
```

Rows group the exact sequence of shader identities, dispatch geometry and
recorded or live source locations. The analyzer unions active compute
intervals within each physical command, excludes counter and other blit intervals,
and reports the sum, median and p95 of these command unions. The historical
`submissions` count column contains the number of command groups; it equals
the logical submission count for the original single-command path. A one-stage
command has an independently measured native compute interval. Multi-stage
commands remain grouped. Summed command unions can overlap and must
be compared with the separate overlap-safe global union.

For a native encoding-order export, also collect the application encoders
table. A stage can be timed independently when its physical command has a
one-to-one ordered sequence of compute encoder records. For a single-stage
command whose application encoder row is missing, the independently recorded
encoder object label and physical command identity can establish the compute
interval. Multistage commands still require the recorded encoding order. The command's first
logical stage ordinal preserves the classifier, native product and fallback
ordering across split submissions. A verified
classifier followed by two mutually exclusive indirect matrix dispatches
can instead expose a classifier and a selected-product interval. In that
case the product row has zero dispatch-grid fields because the active
branch has not been established by the encoding order alone. The two
candidate dispatches retain their shared matrix geometry in the push words.

```fish
xcrun xctrace export --input program.trace --xpath "/trace-toc/run[@number='1']/data/table[@schema='metal-application-encoders-list']" --output encoders.xml
./profile-dispatches metal-source.csv encoders.xml objects.xml trace.json "$target_pid" "$begin_ns" "$end_ns" --native-stage-hotspots > stage-hotspots.csv
./profile-dispatches metal-source.csv encoders.xml objects.xml trace.json "$target_pid" "$begin_ns" "$end_ns" --native-stage-budget > stage-budget.csv
./profile-dispatches metal-source.csv encoders.xml objects.xml trace.json "$target_pid" "$begin_ns" "$end_ns" --native-source-budget > source-budget.csv
```

The stage budget groups by kernel entry. The source budget groups repeated
recording invocations and their dispatched kernels by the stable source
location and specialized caller/callee. The attribution column identifies
a recorded operation, a live application call or the dispatch location if
no authored call is available. These cumulative durations can overlap; use
the reconciled interval union for wall-time coverage. The detailed report
retains the source invocation, shader and tensor geometry. Stages without an observed active
interval remain unavailable; unmatched encoding cardinalities retain their
command-level measurements. The measured native compute total is reported
separately from unresolved compute intervals.

An independent native Metal completion observer can supply CSV rows with
`index,label,status,gpu_start_seconds,gpu_end_seconds,kernel_start_seconds,kernel_end_seconds,commit_before_ns,callback_at_ns`.
Use the same Linea trace and optional host update window:

```fish
./profile-dispatches native.csv trace.json "$update_start_ns" "$update_end_ns" --metal-completions > buffer-intervals.csv
./profile-dispatches buffer-intervals.csv trace.json --native-buffer-hotspots > buffer-hotspots.csv
```

The completion-observation mode uses the whole native command-buffer
execution envelope (kind 4). This includes work and gaps within that buffer,
and has a separate report contract from compute-only encoder intervals.
When the host/native clock bounds intersect, both modes partition the host
window into the observed native interval union, outstanding-submission time
outside that union, queued-submission time outside outstanding envelopes, and
time outside all envelopes. The partition counts overlaps once and preserves
the unexplained portion explicitly.

When both native sources were captured in the same process execution, select
the same complete update in both exports. Pass the `window_ns` value from the
host-window summaries to reconcile the command-buffer and encoder intervals:

```fish
./profile-dispatches buffer-intervals.csv metal-source.csv "$window_ns" --native-reconcile > native-partition.csv
```

This requires exactly one completion envelope for each matched physical command,
agreement of device, submission, command and stage identities, and a common clock offset
that places every selected encoder interval within its own command buffer.
The report separates compute union, non-compute active union outside compute,
time within buffer envelopes outside all observed active intervals, and time
outside the envelopes. Counter, other and unknown encoder unions are also
reported independently and can overlap. An incomplete capture or inconsistent
clock containment fails rather than guessing an offset. The intervals inside
buffers without an observed encoder remain unattributed scheduling or other
work; measuring them does not identify their cause.

When the independent timestamp conventions disagree slightly, the caller may
supply an explicit maximum boundary discrepancy in nanoseconds. This keeps
strict reconciliation as the default:

```fish
./profile-dispatches buffer-intervals.csv metal-source.csv "$window_ns" 21 --native-reconcile-bounded > native-bounds.csv
```

The clock intersection is expanded by the requested discrepancy at each
boundary. Every selected encoder must still fit within that allowance for its
own command buffer, with the same submission identities. The bounds report
includes the requested allowance, the possible active time outside native
buffer envelopes and a conservative interval for the time inside envelopes
without observed active encoders. Each encoder can protrude by at most twice
the allowance; the sum bounds the union even where protrusions overlap. This
is a bound on the recorded interval alignment under the explicitly chosen
allowance. It is not a calibration of physical timestamp accuracy.

## Submission phase measurements

```fish
./profile-dispatches trace.json "$update_start_ns" "$update_end_ns" --submission-phases > phases.csv
```

Each dispatch record carries the shared submission's host boundaries:
`queued_ns`, `reserved_ns`, `recording_started_ns`, `recorded_ns`,
`queue_entered_ns`, `queue_locked_ns`, `accepted_ns`,
`fence_wait_started_ns` and `completed_ns`. Reservation includes admission
credit acquisition and pinning. Preparation includes pipeline and recording
resources, and recording begins after `vkBeginCommandBuffer` succeeds. The
queue-entered/locked pair separates mutex acquisition from the Vulkan queue
call. Completion handoff covers the interval until the worker enters its
fence wait. These are elapsed spans, including any scheduling effects.

The analyzer counts one stage-zero record per completed submission and
reports the sum, median, nearest-rank p95 and clipped union for each phase.
Do not sum those unions or interpret a fence wait or admission delay as
removable overhead. The GPU may be executing work while callers wait for
admission. Missing or unordered boundaries fail this mode explicitly.

### Host phases outside native command-buffer execution

Use the completion observer CSV and the same complete host update window.

```fish
./profile-dispatches native.csv trace.json "$update_start_ns" "$update_end_ns" --native-gap-phases > gap-phases.csv
```

The report requires complete, matching submission, command and stage identities,
valid phase boundaries, no submission crossing the selected window and a
consistent common native-to-host clock offset range. For each host phase,
it computes the union of its intervals and the minimum and maximum of the
portion outside native command-buffer execution over that common offset
range. The interval sweep evaluates the endpoint differences where the
overlap's slope changes, including interior extrema. Every interval shares
the same clock offset. The output also includes the union of all host phases
and the complete window. Phase rows can overlap. These bounds describe
observed concurrency and do not establish that the host phase caused an
interval without GPU execution. In particular, an outstanding fence wait
may overlap a period when the device has no active command buffer.

### Credit backpressure diagnostics

GPU dispatches also record `credit_started_ns`, `credit_finished_ns`,
`credit_park_ns`, `credit_park_count`, the initial total/shared/chain credit
occupancy and `credit_limit`. The submission report aggregates the acquisition
and park durations separately from the elapsed admission phase. Initial
occupancy counts describe the first observation, not every subsequent retry.

`LINEA_PROFILE_SUBMISSION_CREDITS` optionally sets a bounded 16–128 credit
capacity for a GPU profiling run. It is intended for backpressure diagnostics.
The ordinary execution limit is 64 and is unaffected by the environment setting.
Keep other conditions identical and compare completed work, including driver
queue calls and memory. On the measured V9 physical-eight workload, increasing
the diagnostic limit from 64 to 128 eliminated 2.260 seconds of observed
credit parks but increased `vkQueueSubmit` time by 2.174 seconds. The initial
occupancy never exceeded 66 at the larger limit. The two profiled warmed
updates were 3.709 and 3.679 seconds, with matching checkpoints. This isolated
comparison does not demonstrate a material speedup from increased capacity.

### CPU sampling with Instruments

For an independent CPU execution profile on macOS, record a Time Profiler
trace and export the `time-profile` table. The actual table index can vary
with the Instruments version, so inspect the table of contents first.

```fish
xcrun xctrace record --template 'Time Profiler' --output cpu.trace --launch -- ./program
xcrun xctrace export --input cpu.trace --toc --output cpu-toc.xml
xcrun xctrace export --input cpu.trace --xpath "$time_profile_xpath" --output cpu.xml
./profile-dispatches cpu.xml --cpu-samples > cpu-samples.csv
```

The analysis resolves the export's image, stack, frame, state and weight
references. It associates each leaf sample with its image UUID, image
load address, symbol and actual sampled PC. Rows without a stack or image
retain empty identity columns. All sample weights are accumulated in
nanoseconds and grouped by thread state and leaf identity. The CSV ranks
those groups by total sample weight. The sample weight is an estimate
of thread execution time; weights from concurrently sampled threads
can exceed wall-clock elapsed time. Names are preserved as exported
(including XML attribute escaping). The full export contains the caller
stacks and sample timestamps for further correlation. For machine-code
inspection, match the executable or shared-cache image UUID before
translating a sampled address into its unslid image address.

Use `--cpu-thread-samples` instead of `--cpu-samples` to retain the
Time Profiler thread object ID and exported thread label in each CSV group.
The object ID identifies a thread within the exported capture; it is not
the operating-system thread ID. This helps distinguish parallel library
workers from a caller when comparing matched CPU execution budgets.

### CPU matrix-product pullbacks

The numerical operator harness can measure the actual eager tape pullback
with a previously recorded matrix product and an explicit incoming
gradient. It reports the elapsed time of `backward_seeded`, including the
result allocation. The forward recording, extraction of the two gradients,
and optional raw result write are outside the measured interval.

```fish
linea build -O3 tools/numerical-gpu-bench.lin -o numerical-bench
./numerical-bench grad-mm-2048-384-1536 1 2 --cpu gradients.bin 127
```

Choose a new path for the raw output file.

The geometry is M, K, N. Raw data contains M×K left gradient values
followed by K×N right gradient values, as little-endian Float32 bits.
Input fixtures are deterministic.
`mm-M-K-N` retains the existing forward timing mode.

To aggregate selected host scopes, including standard-library calls:

```fish
linea profile -O3 tools/numerical-gpu-bench.lin --trace host.json --include-call seeded_product --include-call append_slice -- grad-mm-2048-384-1536 0 1 --cpu gradients.bin 127 8
./profile-dispatches host.json --host-hotspots > host-hotspots.csv
./profile-dispatches host.json --host-lanes > host-lanes.csv
```

The host tables group source location and caller/callee identity. The lane
variant retains logical continuation identity. Inclusive duration includes
nested calls and waits. `interval_union_ns` merges overlapping intervals
within each group; summing rows can count nested or concurrent work more
than once. Neither column measures exclusive on-CPU execution. Timestamps
and duration sums are in nanoseconds, and missing or reversed timestamps
contribute to the invalid count. Older traces without logical lane metadata
use lane zero.

### Native matrix products

With MPS interop, the trace records a Vulkan classifier, a Metal command
and an indirect strict fallback. The Metal event is `linea_mps_matrix_product`
for an admitted product or `linea_metal_barrier` for a rejected candidate. They share a submission and originating source. The
Metal command has its own pipeline and command identity and is recorded in
`gpu.metal.command`. Run `profile-dispatches trace.json --metal-matrix-commands`
for its separate timing and admission CSV. Use `profile-dispatches trace.json
START_NS END_NS --metal-matrix-summary` to group command durations by geometry,
orientation and classifier outcome. The grouping preserves the distinction
between admitted and rejected commands. `--accelerated-vulkan-stages` with
the same bounds reports the classifier and strict fallback intervals, joined
by submission identity. These Vulkan observations do not share the Metal
command-buffer timing domain. `--aligned-native` aligns both clock domains
to the host window: Vulkan uses calibrated timestamp samples, while Metal
uses a common offset conservatively bounded by its queue-lock and completion
observations. The combined CSV adds a `clock_domain` field. Coverage is a
bounded union of command and dispatch intervals, including scheduling effects.
A conflicting offset intersection is refused. The combined reader also
reports bounds for each host submission phase outside the observed GPU
interval union. Host phases can overlap each other; their outside times are
not additive. The MPS and barrier events have no handwritten shader hash.
`classifier_outcome` reports whether the product was admitted.
`metal_gpu_start_ns` and `metal_gpu_end_ns` are Metal's command-buffer GPU
time observations. They occupy a separate clock domain from Vulkan query
ticks and must be calibrated before combining timelines. Zero denotes an
unavailable observation. The interval includes the command's scheduling and
dependency effects, so use isolated measurements for kernel attribution.

Use `profile-dispatches trace.json --metal-host-phases` for one validated
CSV row per mixed-provider submission, including from a runtime-only capture.
New mixed-provider events include `args.metal_host` with preparation and
submission durations in nanoseconds. The indirect allocation, buffer export,
classifier command and fence creation, generated Metal preparation, MPS
preparation, and both Vulkan queue submissions have separate duration fields.
The MPS plan cache records a hit, miss or unavailable lookup. The completion
worker records when the classifier fence returned, the duration of the
admission readback, Metal commitment and return, and terminal Metal
completion. These timestamps use the same host clock as the submission.
They measure host observations, including scheduling and waiting, and may
overlap device work. They do not alone establish recoverable critical-path
time. A zero timestamp indicates an unobserved boundary.

Host and GPU event buffers use their own record layouts. The trace footer
reports `event_storage_bytes` (allocated event and calibration buffer capacity)
and `populated_event_bytes` (occupied records), excluding per-submission
metadata and logical call stacks.

### Qualification and exploratory captures

The dispatch analyzer requires the trace completion footer and rejects dropped
required events by default. Append `--allow-partial` to inspect incomplete
captures. An exploratory result must be treated as partial evidence. Native
stage attribution requires the host interval used to select the encoder CSV,
and checks the independently expected command set. Older invocations without
an explicit host window require `--allow-partial`. Reports give the selected,
mapped and unresolved stages and separate summed activity from the union of
active intervals.

On Apple hardware, `zig build test-gpu-native-metal-matrix` checks native
provider admission. To qualify the public matrix operations, run the fixture
from the checkout root with a fresh directory for each capture.

```fish
set -l run (mktemp -d); or exit 1
fish build/qualification/qualify-matrix-provider.fish (which linea) "$run/metal" metal auto
fish build/qualification/qualify-matrix-provider.fish (which linea) "$run/generated" metal generated
fish build/qualification/qualify-matrix-provider.fish (which linea) "$run/mixed" vulkan mps
```

The verifier checks actual classifier outcomes for recorded adjoints,
transposed operands and chained products. On standalone Metal the automatic
case requires MPS admission. The runtime prefers MPS when available and
uses generated kernels when the framework is absent. On Vulkan, automatic selection uses the compiled Vulkan entry.
Metal interop requires an explicit MPS request. For a negative mixed control,
`LINEA_GPU_MATRIX_PROVIDER=vulkan` disables the optional Metal provider.
Use the same compiler and verifier as the mixed run. The capture must
succeed and the admission check must return status 1.

```fish
set -l compiler (cat "$run/mixed/compiler.path"); or exit 1
shasum -a 256 -c "$run/mixed/compiler.sha256"; or exit 1
env LINEA_GPU_BACKEND=vulkan LINEA_GPU_MATRIX_PROVIDER=vulkan LINEA_PROFILE_TIMESTAMPS=1 LINEA_PROFILE_CAPACITY=16384 "$compiler" profile -O3 tests/tensor/matrix_arithmetic_policy_gpu.lin --gpu --trace "$run/portable.json" -- --require-device --native-fixtures; or exit 1
jq -e '
    .linea.schema == 2 and .linea.gpu_requested and
    .linea.dropped_events == 0 and .linea.dropped_gpu_events == 0 and .linea.dropped_host_events == 0 and
    (.linea.gpu_devices | length) == 1 and
    .linea.gpu_devices[0].backend == "vulkan" and
    .linea.gpu_devices[0].requested_matrix_provider == "vulkan" and
    any(.traceEvents[]; .cat == "gpu.dispatch" and (.name | contains("matmul"))) and
    all(.traceEvents[]; .cat != "gpu.metal.command")
' "$run/portable.json"; or exit 1
"$run/mixed/verifier" --matrix-provider-fixture "$run/portable.json" vulkan linea_mps_matrix_product
test "$status" -eq 1; or exit 1
```

`LINEA_GPU_MATRIX_PROVIDER=mps` is a diagnostic override for the mixed
Vulkan/Metal provider. When available, an eligible product prepares an MPS
matrix plan and selects it after the classifier establishes admissible
operands. Ineligible products retain the qualified Vulkan fallback. The
admission gate under the MPS override requires actual MPS
commands rather than fallback alone. `--metal-matrix-commands` and its
summary identify the provider for each record. MPS command-buffer duration
is observable; its private shader hash and workgroup geometry are unavailable
and recorded as zero. The MPS override is a diagnostic control while the
complete workload and numerical envelope are being qualified.

For mixed-provider submission, retirement is established before releasing
accepted work's pins. The classifier and final Vulkan submission must both
be accepted before the completion worker commits Metal. If the final
submission is refused, the classifier is retired outside the queue and
predecessor locks. If Metal completes with an error, its terminal state is
observed before releasing the downstream timeline wait. A fence wait returning
success or device loss permits retirement. Transient wait failures are retried;
if retirement remains indeterminate the runtime retains its fail-stop invariant
because releasing the pins would allow accepted work to access freed storage.
