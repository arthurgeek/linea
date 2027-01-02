# 440. Resident row stores preserve exclusive destinations

Status: Accepted, 2026-12-20. Extends
[0439](0439-indexed-forward-plans-snapshot-authoritative-model-values.md). Extended by
[0441](0441-logical-prefix-products-own-resident-attention-publication.md).

## Context

Incremental numerical algorithms need to update a bounded region of a
persistent device allocation. Reconstructing the full matrix on every
append repeats earlier work and allocates another destination. Downloading
and uploading the changed region crosses the host/device boundary. The
resident scalar collection already writes one raw word to a private
destination while retaining the producer and its storage.

## Decision

Generalize the existing scalar store shader to copy contiguous raw words
into a checked destination offset. The runtime validates the source and
destination byte ranges, device instance and physical nonoverlap before
dispatch. A retained producer, when supplied, must still identify the
source's current generation. A refused submission does not consume it.
The ordinary submission path retains both allocations until retirement
and assigns a new destination generation. The scalar collection retains
its original one-word ABI and uses the same primitive.

`gpu.overwrite_rows(&destination, source, first)` is the synchronous,
typed operation. The mutable destination is exclusively borrowed until
the command settles; the source stays borrowed. Width and row capacity
are checked before submission, and empty ranges are shape-checked
no-ops even across different device instances. Nonempty sources must
belong to the same open device instance. Float and integer words and
the device Boolean representation are copied without conversion.
Submission errors propagate. If an admitted execution fails, the caller
must discard or restore the affected range before reading it again.
There is no additional device data buffer or host transfer.

A future asynchronously managed append plan may use the retained-producer
ABI while retaining the private destination and its completion. It must
publish the new cache length only after all required writes and consumers
settle, and must invalidate its partial state after failure. This decision
does not expose an asynchronous mutable borrow to the public caller.
A growing attention cache must also avoid reading the uninitialized or
obsolete suffix of its physical allocation; that is an independent
live-prefix operation. Learned absolute positions may require cache
reconstruction on a sliding-window rollover.

## Consequences

The primitive can support bounded key/value caches and other resident
matrix updates without a second copy kernel or allocation domain.
Tests cover invalid ranges and foreign device instances, native word
preservation across multiple workgroups, untouched adjacent rows, failure
admission and retained-producer/refusal retirement. CPU-only builds report
the same unavailable ABI. Physical provider qualification and recurrent
execution performance remain required before using the primitive for
production cached generation.

## Alternatives considered

The existing strided copy accepts a source offset and produces a whole
destination allocation. Minting an overlapping arena view of an owned
destination would bypass its exclusive ownership and introduce additional
lifetime assumptions. A host staging copy would add synchronization and
transfer work. Extending the existing private scalar store keeps one
native operation, checked range geometry and the established producer
retirement machinery. Public synchronous settlement is sufficient for
standalone updates; a future asynchronous plan must establish its own
longer-lived ownership explicitly.
