# 332. Deferred device pipelines have one submission boundary

Status: Accepted. Extends
[0329](0329-device-tensors-preserve-their-element-type.md) with deferred
submission of multiple operations.

## Context

Each pending operation reports queue acceptance to its caller. A deferred
computation can assemble several stages before exposing that boundary.
The measured mapped reduction saves dispatch cost for a small tensor, while
materializing its map distributes the work across the device for a large
tensor. A choice between those forms belongs to the planner.

## Decision

A deferred pipeline holds typed stage edges, shapes, admitted callables,
and observations of the external inputs. It can start with only an input
observation and gains submission once an operation is appended. Building it
validates its edges and leaves device execution for submit. Submit is the
caller's single submission boundary and can queue several recordings. It
hands back a pending final result in the first input's allocation domain.
Earlier accepted work keeps its own resource pins until settlement if a
later batch fails. The final result becomes visible only after the complete
pipeline succeeds.

A zip, Cartesian map or matrix product can join two nonempty plans.
Submission queues both branches and makes their consumer depend on both
results. The join retains the left allocation domain, and later stages
use the joined result's shape and element type.

The planner may record existing kernels in one command buffer. Each stage
has immutable bindings and the barriers needed by its reads and writes.
Private intermediate storage can be reused after its last consumer. In a
linear map chain, at most two private ranges are live at once. The final
write goes directly to the output. Batch admission accounts separately for
queued recordings and retained bytes. A single chain receives a bounded
share so independent requests can still enter the queue.

An AOT-certified fused image is a candidate when its stage rounding and
ordered reductions or dot products match the separate kernels. The planner
compares measured complete costs on the target, including preparation.
It can choose a materialized map to expose more parallel work and can
choose whether to classify a matrix for tiling in the same recording.
Candidate preparation can fall back before queue acceptance. Accepted
work settles through its own fence or terminal device state.

## Consequences

Eager callers still observe each queue acceptance. Deferred callers can
trade access to intermediate values for batching and storage reuse. The
runtime has to retain all referenced pipelines and buffers until the last
command using them has settled. Tests must cover independent progress,
queue rejection, device loss, dropped results and bitwise agreement with
eager execution across every admitted numerical profile.

## Alternatives considered

Batching eager appends would hide a queue rejection the caller could observe
between appends. Always fusing saves one intermediate but can serialize
mapping behind the ordered reduction. A separate batch boundary allows both
materialization and fusion to compete under the same completion contract.
