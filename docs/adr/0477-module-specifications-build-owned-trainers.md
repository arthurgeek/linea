# 477. Module specifications build owned trainers

Status: Accepted, 2026-12-20. Extends
[0382](0382-model-parameters-outlive-graph-recordings.md),
[0387](0387-model-optimizer-state-follows-named-parameters.md) and
[0409](0409-graph-numerics-inherit-a-shared-policy.md).
Extended by [0480](0480-prepared-indexed-training-accumulates-physical-batches.md).
Extended by [0454](0454-structural-models-derive-canonical-parameter-paths.md),
which requires the adjacent feature equality on the `Sequential` `Module`
implementation itself.

## Context

The typed `Module` interface permits statically compatible composition and
shared CPU/device recording. A supervised application still has to keep the
module's parameter handles, its canonical parameter registry, its
`SupervisedTrainer`, and its selected execution device together. Dense
construction also requires a mutable registry and a parameter group even
when the application is declaring its architecture before deciding how to
train it.

## Decision

Introduce `ModuleSpec`, whose `Built` associated type implements `Module`.
A specification describes construction independently of a parameter registry,
optimizer and selected device. `seeded_dense` and `dense_rows` provide seeded
and explicit initialization. Their names supply stable canonical weight and
bias names through the existing dense constructors. `relu` and `then` retain
the static feature equality between adjacent modules. A composed
specification materializes its layers in declaration order. Every dense
position consumes one deterministic Philox stream address, bounded to the
existing UInt32 stream space, including explicitly initialized positions.
Activation-only positions consume none. The specified seed and stream order
therefore reproduce independently built instances.

`train_model` materializes the specification into one fresh parameter
registry under the chosen optimizer group. It publishes an owning
`ModuleTrainer[M]` only after model construction, optimizer validation and
explicit device opening succeed. A partial refusal settles the temporary
model, registry and optimizer. The ordinary device choice defaults to CPU;
Accelerated arithmetic, automatic CPU workers and disabled clipping are
selected through existing numerical and execution types. The explicit
DeviceRequest determines which device is opened; only Auto permits CPU
fallback. The chosen physical device remains owned across subsequent
training and evaluation operations.

`ModuleTrainer` owns the built model, its `SupervisedTrainer`, device and
policies. `fit`, `fit_batches`, `evaluate` and `evaluate_batches` delegate to
the established module-aware paths. A successful fit consumes and returns
the same owning trainer, with updated canonical parameters and optimizer.
Its CPU and resident execution resources are retained within each segment
according to the underlying plan. The API makes no promise of retaining a
compiled plan across separate fit calls. `parameters` lends the canonical
registry for inspection and state dictionaries. `into_parts` transfers the
module, supervised session and device explicitly when an advanced caller
needs the underlying components.

`with_training` owns the model and device throughout a lexical training
segment. The callback receives an inout `ModuleTrainingSession` with
`step` for its bound batch and `step_batch` for replacement features and
labels of the same static geometry. The callback returns only owned values;
its CPU recording borrows a private `TrainingScope` identity. This avoids a
self-referential graph. A resident session keeps one compiled selection,
optimizer, feature binding and replay workspace through its steps. The
session retires on refusal and cannot publish partially completed state.
Only a successful segment downloads and publishes the synchronized model.
The fixed `fit` uses this scoped implementation. `fit_batches` retains the
sampler-driven path to avoid additional copies of large changing batches.

`TrainingScope` and `SupervisedTrainer.prepare_indexed` provide the same
prepared lifetime for indexed models. A step uses an invariant forward
recording (including the same architecture and geometry), an independently
sampled index/target batch and a checked monotonically advancing optimizer
clock. Its supplied forward callback must obey the same recording contract
as `fit_indexed`; resident execution records it at preparation. A scope and
selected device outlive the session. `finish` publishes canonical model and
optional moments; releasing a prepared session simply settles resources.

`ResidentPlan.prepare_training` combines recording compilation with
current authoritative weight binding. It validates the schema and canonical
aliases before choosing model values for parameter slots and recorded
values for constants. The existing two-phase `compile`/`training` interface
continues rebinding every parameter from the supplied model, so independently
compiled or stale recordings cannot leak old weights into training. There is
no public bypass flag. The joined constructor avoids uploading the captured
weights only to replace them during setup.

`restore_model` reconstructs the named architecture under the supplied
optimizer policy, validates and restores the complete supervised checkpoint
through the existing loader, then opens the selected execution device. A
checkpoint supplies authoritative weights and optimizer state, together with
the sampler. The initial reconstruction seed is immaterial to a successful
restore. The stored numerical policy governs continuation; device selection
remains an execution configuration. A custom specification must reproduce
its original forward architecture. The checkpoint validates its canonical
parameter schema and numerical contract, and the caller also preserves the
continuation clipping policy. `checkpoint` uses the trainer's chosen
numerical policy automatically.

The original `Sequential` implementation decision below is superseded by
0454's stronger type-level equality requirement. The `Sequential`
representation is opaque. Its constructor and `Module.then`
are the only public construction paths and both require static adjacent
feature equality. The `Module` implementation on `Sequential` can therefore
be unconditional; the checker already rejects an invalid construction and
`forward` checks input and output geometry. This also makes the associated
built module usable in a specification without repeating a conditional
implementation proof. The specification's own `SequenceSpec` constructor is
opaque and enforces the same equality. External code cannot use a record
literal or a generic constructor without the needed bound to bypass it.

## Consequences

XOR and MNIST declare architecture, optimizer policy and device once and
use the same training and reporting methods on CPU and GPU. The fixed
classification report's class dimension can be explicitly annotated to help
the compiler resolve const generic equality. The existing lower-level
module and parameter interfaces remain available for dynamic architectures,
custom parameter groups, tied weights and indexed Transformer training.

The facade adds model construction and ownership composition around the
existing calls. Parameter upload, graph planning, resident execution,
optimizer clock and checkpoint semantics remain those of the underlying
trainer. Native correctness and cost relative to the low-level APIs require
separate physical qualification; source composition alone does not establish
the specified steady-state overhead ceiling.

## Alternatives considered

A convenience trainer that takes an arbitrary separately stored module at
each call permits the application's module and canonical registry to diverge.
Owning the pair limits this possibility while the underlying validated APIs
remain available for advanced callers.

Binding the device through a mutable global would interfere with independent
sessions, deterministic replay, explicit device requests and resource
retirement. The trainer holds its own resource instead.

Adding a second training loop around the typed model would duplicate the
existing execution, failure and checkpoint contracts. A specification builds
the same registered module, and the facade delegates to its established
trainer.
