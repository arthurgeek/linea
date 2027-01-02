# 387. Model optimizer state follows named parameters

Status: Accepted, 2026-12-19. Extends
[0382](0382-model-parameters-outlive-graph-recordings.md).
Extended by [0477](0477-module-specifications-build-owned-trainers.md).

## Context

A model's canonical parameter registry defines optimizer groups, but a
standalone vector of equally shaped optimizer states loses each state's
parameter identity. A caller could exchange those states and still satisfy
shape and arithmetic group checks.

## Decision

`nn.ModelOptimizer` owns one scheduled optimizer state per canonical model
parameter. Construction uses the model's registered groups. Restoration
accepts `nn.NamedOptimizerState` values, which each carry a checked canonical
parameter handle and matching optimizer state. The complete ordered schema
is validated before a restored optimizer is published. Aliases share the
canonical state's clock and moments.

Model-oriented CPU and resident GPU trainers bind the named optimizer to
its model before use. The public optimizer-state observation is immutable;
only the trainer and checked restoration own publication. The lower-level
numerical optimizer APIs remain available for explicit custom training.

An indexed checkpoint extends the canonical model dictionary with named
optimizer groups and both moment arrays, a synchronized update clock,
physical geometry, numerical and matrix policies, clipping, data digest,
source execution identity and application-schema-tagged typed state. The
application validates its own state against the saved clock. Inspection
returns owned metadata but cannot establish model compatibility. Exact
restoration checks the complete source contract, model and aliases before
publishing any weights or optimizer. Explicit numerical continuation must
validate the original source contract before selecting a target policy.
Weights-only import validates the application state, model identity and
canonical record names and stages the weights before publication; it
does not decode optimizer arrays. An independent weights-only dictionary
can carry its own typed application schema.

## Consequences

The reference Transformer uses the same persistent name and group identity
for eager training, device upload, checkpoint restoration and state
extraction. An equal tensor shape cannot silently associate an optimizer
state with the wrong model parameter.
