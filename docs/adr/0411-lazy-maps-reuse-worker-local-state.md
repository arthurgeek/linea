# 411. Lazy maps reuse worker-local state

Status: Accepted — 2026-12-20. Extends [0276](0276-independent-jobs-run-through-one-bounded-window.md) and [0302](0302-a-lazy-map-yields-in-input-or-completion-order.md).

## Context

A lazy map already bounds running workers, pulled items and results, and
supports both input and completion order. Its shared read-only transform
cannot retain a mutable client or scratch buffer across jobs. The link
checker therefore opens a client for every URL and discards each connection.

## Decision

`task.lazy_map_with(items, transform, worker:, order:, policy:)` and the allocator
form `lazy_map_with_in` use the same lazy-map scheduler. The factory is an
owned, copyable, shareable function. A worker invokes its own factory on
its task, producing owned mutable state that implements `Release`.
It then lends the state to the transform for each item it receives. Results
own their storage and may be fallible values. The worker retains its state
locally and only publishes results through the session.

The sequential policy and allocator-refusal fallback construct a single
caller-local state lazily, only when there is an item for it. They reuse
it for subsequent caller-local jobs. Once constructed, the caller-local
state occupies one of the policy's worker slots, so the policy bounds the
number of resource-owning workers regardless of a preparation refusal. An
unstarted or empty map constructs
nothing. The scheduler chooses the sequence of items a particular worker
handles. The result order follows the selected
`Order` and existing wait-set contract.

Each worker settles its state as it ends. The caller-local state is
settled when the map finishes. `stop` prevents further pulls, and `release`
waits for jobs already started and settles both results and workers. A
successful `finish` or release joins every worker after the started jobs
finish. A `Result` held as worker state can represent resource construction
failure, which the transform can report in its owned result values. It is
retained as that worker's state, so later jobs never implicitly retry its
factory.

The stateless lazy and collected maps use a factory whose local state is
unit, and retain the same scheduling and allocation behavior. The new
operation does not create an executor or change the HTTP server default.

## Alternatives considered

Creating a client for every item wastes connections and repeats setup.
Moving mutable resources between worker tasks or introducing a persistent
shared executor adds ownership and settlement obligations to each caller.
Keeping an independent scheduler for stateful work duplicates the existing
window, wait-set, ordering and stop logic. Constructing the resource in a
worker instead permits state confined to that worker's lifetime.
