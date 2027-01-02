# 445. Decoder segments share cache publication and recorded execution

Status: Accepted, 2026-12-21. Extends
[0439](0439-indexed-forward-plans-snapshot-authoritative-model-values.md) and
[0441](0441-logical-prefix-products-own-resident-attention-publication.md).

## Context

A decoder with learned absolute positions can reuse the key and value
projections of every earlier token while its prefix grows. After eviction,
positions change and a full-window forward computation is necessary. The
model definition should be shared by ordinary training, full-prefix
evaluation and one-token inference. Recording a second decoder implementation
would multiply the numerical, parameter identity and failure contracts.

## Decision

A decoder definition supplies the ordinary graph for a full prefix, selecting
one key and value projection per block and its last vocabulary row. The same
definition supplies graph functions for a single indexed token and absolute
position, three block projections, the residual and feed-forward portion
after attention, and the final vocabulary projection. The existing indexed
forward selection records independent selected roots and mutable inputs.
All recorded dimensions, indices and parameter identities are checked.
Inference uses the supplied model's immutable parameter snapshot. Every segment binds
parameter shapes before planning and copies only the reachable authoritative
weights for execution. Existing eager and captured-primal recording APIs
retain their ordinary behavior.

A CPU or GPU factory prepares those same graph segments. CPU reuses the
existing planned forward executor and a preallocated row staging buffer.
CPU attention heads reserve their keys, values, scores, weights and result
storage when opened. The resident path retains each segment's pending
dependency, including the residual used by two subsequent consumers. The
GPU head bank queues projected row slices, both private row stores, live
prefix products, normalization and output concatenation. The explicit
matrix and softmax policies follow the inference configuration. Native
unmasked normalization is eligible only on a supported device and axis,
and uses a device-formed zero mask. The ordered path remains available.
The added mask formation is a performance cost to measure.

Each resident segment retains its existing selected-replay workspace until
the final vocabulary result has completed. Only that row is read back.
Afterward the commands and every head's publication token settle, and the
whole token is published. A failed step consumes the prepared owner and
invalidates the high-level decoder; subsequent callers must prepare it
again. Shape and capacity refusals before an append preserve published
state. Initial prefill records the full prompt once and uses its selected
projections to populate heads without recomputing attention. The prefill
recording is released after use. A full cache refuses extension. For an
absolute-position model, the application then reuses a fixed-context
last-logit plan, recomputing the shifted positions with no second device
implementation.

The bounded `generate_tokens` operation checks the definition
geometry, prompt, random address range, context and sampling policy before
preparing a plan. The model declares its learned maximum context. An
explicit device owner is lent for either CPU or resident execution. Growth
uses the incremental cache; after eviction one fixed-context full-prefix
plan is reused. The sampler consumes one deterministic random draw per
returned token, and no partial output escapes refusal.

The reusable causal decoder owns its embedding, position table, ordered
pre-normalized blocks, final normalization and output projection. Its
constructor checks the visible layer geometry and derives the context and
vocabulary from the registered shapes. Full logits, training loss, cache
prefill and an incremental append use the same layer handles. The training
dropout plan assigns streams by layer and site and maps an update and
logical window range to checked random offsets. A plan for another geometry
or physical batch cannot be used for the loss.

Profiling selects the input residual, attention update, intermediate
residual, feed-forward update and activation from each block of the
same packed recording. Cache selection remains a separate mode. The
selected CPU and resident plans must preserve observation order and
settle their output storage. Only the explicit profile operation copies
the selected activations to host storage. The paired statistics center
each token's features before pooling, so independent shifts in a token's
mean do not become spurious covariance. Profiles suppress dropout and
include every query position of the requested windows.

## Alternatives considered

Keeping a handwritten CPU cache alongside a separate GPU decoder would
duplicate the layer mathematics and make parameter layouts difficult to
compare. Downloading hidden results between GPU segments would remove
residency. Recording an entire growing prefix for each sampled byte would
rebuild the graph and repeat projections that are still valid. Treating
cached rows as valid after the absolute positions move would change the
model's semantics. The selected-segment implementation preserves the shared
graph and existing executor while making cache ownership and retirement
explicit.

## Verification

The library fixtures compare CPU and resident multihead cache results to
the independent fixed attention oracle. Model fixtures compare every strict
last vocabulary score across successive cached and full-prefix executions,
refuse an overflowing append, and compare seeded sampling across the first
eviction. Exact builds and physical/performance results are recorded in the
qualification evidence; the separate per-workload acceptance gates still
apply.
