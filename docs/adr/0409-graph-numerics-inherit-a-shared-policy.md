# 409. Graph numerics inherit a shared policy

Status: Accepted, 2026-12-20.
Extended by [0477](0477-module-specifications-build-owned-trainers.md).

## Context

The neural-network graph already records a matrix arithmetic policy. Its
normalization and attention layers default independently to Strict and its
explicit activation operation requires selecting a GELU algorithm. A model
must repeat numerical configuration inside its mathematical definition.
MiniGPT also needs to restore older numerical contracts with independently
recorded matrix and activation policies.

## Decision

The gradient tape owns a `tensor.Numerics` selection. `nn.Numerics` is an
alias for the same type; graphs and execution contexts inherit the tape
contract when they record operations. Accelerated is the
ordinary default and Strict selects the ordered matrix, GELU,
normalization and causal softmax policies. The recording accepts an
optional explicit matrix override. Its GELU convenience operation and
ordinary normalization and attention layers inherit the graph selection
unless the caller supplies an explicit operation policy.

Existing explicit GradientActivation values continue to request their
stated algorithm. The tape exposes inherited GELU, LayerNorm and softmax
operations with explicit per-operation overrides. Direct pending GPU
LayerNorm and masked softmax operations default to Accelerated. Softmax
dropout retains its selected forward arithmetic for the pullback.
Scalar and fixed-array operation contracts and ordered reduction grouping
remain unchanged where no qualified alternative exists. Resident compilation inherits the
recorded matrix policy and the operations' recorded numerical algorithms.
An explicitly supplied matrix compilation override remains available.
Rank-two last-axis masked softmax uses the qualified masked row provider
when eligible, including a caller-supplied mask. Unmasked and general-axis
operations retain the existing portable path.
Eligibility and fallback remain governed by the underlying numerical
contracts.

A CPU training plan retains the requested graph policy across its
recordings. MiniGPT resolves its archived numerical contract once when
constructing the graph, including the independent matrix field. The
model's forward code expresses the mathematical operations directly.

## Consequences

Fresh high-level graphs permit the previously qualified accelerated
algorithms. Explicit Strict and historical mixed-policy checkpoints
remain representable. There is no additional dispatch, transfer or
runtime synchronization from policy selection. Tests must check the
recorded operation descriptors as well as the default and explicit
matrix policy. Physical numerical and performance qualification remain
independent requirements.

## Alternatives considered

Repeating individual algorithm choices in each application duplicates
configuration and makes accidental defaults inconsistent. Selecting a
global mutable policy would compromise independent plans and replay.
Strict reference tapes and legacy resident decoder calls now spell their
archived numerical policy explicitly; the historically independent matrix
selection remains an explicit override. This preserves their numerical
control while the ordinary public defaults become coherent.
