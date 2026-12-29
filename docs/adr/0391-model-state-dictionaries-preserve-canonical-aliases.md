# 391. Model state dictionaries preserve canonical aliases

Status: Accepted, 2026-12-20. Extends
[0382](0382-model-parameters-outlive-graph-recordings.md).

## Context

A persistent model owns one storage value per canonical parameter.
Recording-local graph values and traversal order are unsuitable serialized
identities. The model must support tied layers, recompilation and loading
into an independently constructed instance.

## Decision

`nn.Parameters.state_dict()` produces owned SafeTensors parts using
canonical parameter names and logical shapes. Each unique parameter occurs
once. Versioned metadata associates every alias name with its canonical
parameter. The ordinary SafeTensors encoder provides the complete
representation, so a separate tensor container is unnecessary.

`load_state_dict(archive)` requires the complete model schema, including
exact tensor count, names, Float32 shapes and aliases. It rejects nonfinite
weights, allocates and checks every replacement before publishing the new
storage, and leaves the previous parameters unchanged on failure. A
different registration order can load the same dictionary by name. Tied
aliases continue to name one canonical storage slot.

Optimizer state and training provenance have independent lifetimes. A
weight dictionary leaves them to the model's optimizer and checkpoint
interfaces.

The contiguous archive convenience consumes the already encoded parts and
reuses the header vector when appending the payload. Weight byte and file
conveniences delegate to the canonical dictionary writer and transactional
loader. File writes use the existing multipart atomic publication path with
private permissions, and reads require an explicit maximum size. Complete
module training checkpoints expose the same file boundary, preserving the
architecture, optimizer, numerical policy and sampler validation.

## Consequences

Applications can store and restore a named model without manually mapping
parameter slots to archive records. Encoded parts can be saved without
copying the complete payload. The round-trip test restores an independently
ordered schema, including a tied rectangular weight and signed zero. The
failure test covers an incompatible alias, a missing tensor, a nonfinite
last tensor and unexpected additional storage. In each case neither model
weight is published.
