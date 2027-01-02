# 483. Training observes published gradients

Status: Accepted, 2027-01-01. Supersedes only the phase timing provisions
of [0480](0480-prepared-indexed-training-accumulates-physical-batches.md)
and [0446](0446-prepared-training-records-one-objective-on-each-backend.md).

## Context

The experiment that measured each training phase used a callback between
operations. The timing tool has been retired. Its remaining callbacks did
nothing for ordinary training and gradient profiling. A phase boundary
between two submissions also says little about when the device completed
either operation.

## Decision

Use `GradientObservation` for training diagnostics on both backends.
An observer can request the norm of the averaged gradient before clipping.
After successful publication it receives the requested norm and the applied
multiplier. The observation window advances once per committed update,
including updates that skipped the norm. A failed proposal advances neither
the window nor the optimizer clock.

Remove the phase callbacks and their timing vocabulary. Keep progress
reporting at the update boundary. Use execution traces for investigating
host operations and device submissions. Historical timing measurements
retain the meaning of the version that recorded them.

## Alternatives

Keeping a second observer for phase timing would preserve an unused
extension point and require every training path to maintain its ordering.
Measuring device phases by waiting after each submission would change
the execution being observed.

## Consequences

Ordinary training uses `NoGradientObservation`. The trainer still computes
the norm when clipping requires it. The gradient profile tests cover skipped
and bounded windows. The trainer tests check publication and rejected
updates. The prepared session retains its existing sampling, accumulation
and recovery contracts.
