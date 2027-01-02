# 448. Indexed window scoring observes per-target losses

Status: Accepted, 2026-12-21. Extends
[0439](0439-indexed-forward-plans-snapshot-authoritative-model-values.md).

## Context

Validation and sampled gap measurements reuse the indexed forward plan but
need only one loss per observed target. Reading every vocabulary score back
to the host increases transfers and waits and repeats forward submissions
for independent windows that can share one fixed-geometry recording.
Historical ordered evaluation sums the scalar Float64 class-loss expression
in target order. Exhaustive validation may repeat a leading context prefix
to cover its last targets and must count that overlap only once.

## Decision

The host row-loss operation uses the existing scalar Float64 class loss
once per row. It rejects invalid target geometry before scoring, and marks
a nonfinite row with NaN. Strict indexed inference uses that exact expression
on CPU and GPU, reading the selected resident logits on the latter. CPU
Accelerated inference likewise uses the scalar expression on its host output.

Accelerated resident indexed inference preserves the selected logits'
dependency chain through the existing stable Float32 GPU class-loss stages.
The common stages retain the maximum, half-shifted target score, normalized
competing mass and compensated class reductions. The training branch still
queues its gradient placement and mean in their existing order. The
inference branch needs neither. It downloads the row loss and competing
mass, two Float32 words per physical row. Below the existing small-loss
threshold the loss word is in its original units. Otherwise it is in half
units, so host Float64 reconstruction can recover twice the largest finite
Float32 score's magnitude without overflow. This accelerated evaluation
is approximate in the same row arithmetic as the device training loss;
it is held to the existing independent Float64 validation tolerance.
Explicit Strict does not silently select the approximate path.
Predictable target errors are refused before the selected forward replay.
A resident failure after admission releases and settles the taken result
and replay through their existing owners, leaving the indexed plan
terminal. A new plan is required to retry.

IndexedWindowScorer owns reusable fixed-span coordinate and target buffers.
Its sampler supplies each real window once in logical order, even when the
final physical batch has fewer windows. Unused slots are filled with valid
zero coordinates and contribute no losses. Each real window identifies its
leading context rows to skip. The scorer considers only the remaining
targets, rejects nonfinite scored rows, verifies the logical target count,
adds losses in the original Float64 order and divides once. Scoring targets
are distinct from labels used in the recorded model graph.

The range-based sampler names checked starts in borrowed input and
target slices and the excluded context count. It can return an explicit
application error convertible from `TrainingError`. The scorer validates
both ranges before copying through its reused buffers; the fixed-array
sampling overload uses the same private scoring loop.

For an output width of 256 Float32 classes, Accelerated resident scoring
transfers eight bytes per physical row to the host instead of 1024 bytes
of logits. It also uploads four bytes per target for the class selection.
Padding contributes physical work and transfer bytes but no logical
targets. Strict GPU retains the full-logit readback. No elapsed-time or
numerical-parity claim follows from these byte counts alone.

## Alternatives considered

**Use a Float32 batch mean.** This rounds before the ordered host
accumulation and cannot remove overlapping context or padded row losses
without modifying the model. It also cannot represent an arbitrarily
large finite individual row's full gap.

**Use the existing mean and gradient for inference.** This builds the
gradient and batch reduction even when neither is needed. Keep the
shared stable row computation and stop after the required results.

**Launch one recording per validation window.** Bound independent
window geometry and retain one plan. Sample counts, overlap and exact
scoring order remain explicit, independent of physical batch padding.
