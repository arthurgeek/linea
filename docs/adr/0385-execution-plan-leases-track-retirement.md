# 385. Execution-plan leases track retirement

Status: Accepted, 2026-12-19. Extends
[0381](0381-pending-operations-and-selections-own-execution.md).

## Context

A replay's host workspace can be discarded independently of its accepted
commands. Counting spare workspaces cannot establish an outstanding replay
limit. Returning a workspace from another recording must also never mint a
new lease for a plan.

## Decision

A matrix execution plan owns a fixed number of host lease slots. Each
successful claim retains the slot table and records its unique generation.
The host runtime handles the bounded table with atomic claim and retirement
operations. There is no allocation per claim and no added GPU submission.
The slot table stays alive until its owner and every ticket retire.

A selected replay issued by a plan holds its ticket until every original
command settles. The replay retains a completion witness for each selected
output before allowing it to move to another owner. It observes all
completion results, including after the first failure, before returning
its ticket to the table. Explicit completion and release settle the same
lease. A successfully recycled empty workspace may be accepted only by the
plan that issued it. Independent completion discards its host workspace;
that plan may allocate a replacement on the next claim. Raw selected
replays and standalone workspaces remain available for advanced execution.

## Consequences

The configured depth bounds outstanding replay work independently of the
number of spare host allocations. Submission failure, completion failure,
and release recover capacity after accepted work settles. No operation
returns a foreign ticket to a different plan. Output tensors may continue
through dependent jobs under their own ownership and device references.
The original replay's completion witnesses add host observation at
retirement, which is included in measured complete-operation comparisons.

## Alternatives considered

Counting reusable containers cannot prove work has retired. A global
mutable lease registry would couple unrelated execution plans. A separate
host task per plan would add scheduling and synchronization on every
claim and retirement. A fixed reference-counted table keeps the shared
lifetime state bounded and permits independent plans to execute concurrently.
