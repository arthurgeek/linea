# 439. Indexed forward plans snapshot authoritative model values

Status: Accepted, 2026-12-20. Extends
[0435](0435-execution-contexts-reuse-ordinary-numerical-functions.md). Extended by
[0440](0440-resident-row-stores-preserve-exclusive-destinations.md),
[0445](0445-decoder-segments-share-cache-publication-and-recorded-execution.md),
[0446](0446-prepared-training-records-one-objective-on-each-backend.md) and
[0448](0448-indexed-window-scoring-observes-per-target-losses.md).

## Context

The indexed training plan owns its recorded model and replays changing
microbatch indices and labels. Evaluation and inference require only the
forward graph, including embeddings, positions and changing supervised
labels where applicable. The existing selected matrix program can omit all
adjoints, but its seed retains the output shape even when no operation reads
it. Reusing the training plan would allocate unused optimizer and adjoint
state and would couple inference to parameter-gradient coverage.

## Decision

`GradientTape.matrix_indexed_forward` records only forward operations and
checks the supplied packed coordinates and labels against the recorded
bindings and their forward order. Its unused seed is a single scalar; the
existing selected-program seed contract remains available for its callers.
`nn.IndexedForwardPlan` binds the authoritative model values once, including
only those parameter inputs reachable from the selected output; aliases
continue to refer to their canonical storage. This is an immutable weight
snapshot. An updated model requires a new snapshot. Stochastic dropout is
refused for this inference plan.

The plan owns the selected resident execution, input and class-target
bindings and a single replay slot. It checks device identity, coordinate
bounds, label cardinality and class bounds before changing anything.
Successful calls update the changing input bindings, complete the selected
output and settle the replay before recycling the workspace. A backend
failure invalidates the plan because class binding writes may have been
partially submitted. Results remain resident until explicitly read. No
model-parameter upload or graph recording repeats during a stable session.

The CPU variant reuses the same logical `MatrixProgram` and its last-consumer
analysis. `tensor.CpuMatrixForwardPlan` owns immutable input and mask storage
and executes only forward operations through the existing host tensor
kernels. It checks that no operation or selected output reads the seed,
including older recordings with an output-shaped seed. Matrix products retain
the recorded policy and caller worker selection. The eager tape and forward
executor share compensated normalization and LayerNorm component arithmetic.
Intermediate slots are retired at their last consumer. A forward plan may
select several retained outputs and explicitly designate mutable dense input
slots. A checked refresh writes within the existing input allocation and
invalidates prior observations; refused refreshes preserve both data and
observations. Starting a run invalidates previous outputs, including a run
refused for missing root selection or invalid sample geometry. Execution
failures clear partial intermediate owners. A rejected sample leaves input
snapshots intact. An output that is also an immutable input is copied into
an independent owned result when requested. Backward and stochastic
operations are refused at forward-plan construction.

Rank-two sum and mean recordings use the existing checked reduction geometry
and per-slot retirement. A two-axis sum flattens in logical row-major order;
a singleton reduction still adds to positive zero. Mean emits a separate
uniform Float32 division of the total and of the incoming adjoint before
broadcasting it. Empty reduced lines retain the eager IEEE zero/NaN contract;
no constant matrix is allocated for the divisor.

`nn.CpuIndexedForwardPlan` applies the same authoritative reachable parameter
lookup as the resident plan. `nn.IndexedInference` provides one host-observing
interface for either selected device. The resident path downloads only the
selected output and adopts that vector as the host result. A mismatch in
requested device returns InvalidState, and underlying typed validation and
execution errors remain available. The CPU path retains the logical plan and
weight snapshots across calls; existing CPU operations still allocate their
outputs, including reshape copies. Allocation reuse and measured public API
cost remain further work.

MiniGPT's existing ByteLayers registration can construct its canonical
inference parameters without restoring optimizer moments. Its forward
function serves both the training loss and an indexed forward recording,
including a checked shorter causal context and disabled dropout.

## Consequences

The shared forward path and selected persistent resident execution are
available to an indexed model independently of a training session. Tests
cover order, geometry, restored authoritative values, changed inputs and
labels, invalid retries and reuse. The CPU reusable forward executor and host-observing facade use the same
logical recording; exact native behavior and performance need qualification.
The production scorer reuses this forward recording for sampled and held-out
validation with per-target Float64 loss and the original accumulation order.
The historical ordered reference remains independently available. Prepared
dense classifier batches refresh only changing features and labels while
retaining authoritative weights. Exact provider and performance qualification
and efficient incremental cached generation remain open.

## Alternatives considered

A second resident graph engine would duplicate binding, selection, device
validation and replay lifetime rules. Keeping a full-sized unused gradient
seed wastes memory for logits. Rebinding from an unrelated graph could use
stale weights. A constructor recording directly from authoritative model
storage and an explicit forward-only binding contract reuse established
operations and define a clear publication boundary.
