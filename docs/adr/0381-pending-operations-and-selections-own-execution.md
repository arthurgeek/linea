# 381. Pending operations and selections own execution

Status: Accepted, 2026-12-19. Extends
[0342](0342-batched-matrix-products-share-strict-contraction.md) and
[0364](0364-matrix-products-select-a-numerical-contract.md). Extended by
[0385](0385-execution-plan-leases-track-retirement.md).

## Context

Pending and saved tensor results already carry jobs, shapes and storage
loans, and a matrix selection already owns its compiled program, effective
arithmetic and retirement schedule. Free functions duplicated the method
convention used by other resident operations.

## Decision

Independent pending chains are consumed by methods on `Pending`, including
`zip`, `concat`, `matmul`, mapped and compiled products, and batched
products. `PendingInput` methods retain their separate saved-dependency
contract. A retained right dependency advances only the left chain. Mapping
uses `map` on pending, saved and deferred owners. Existing kernels and carry
contracts implement the operation; ownership and dispatch semantics are
preserved. The ordinary pending product inherits the Accelerated default.

`MatrixSelection.compile` constructs a selection. Its `warm`, `queue`,
`queue_in` and `prepare_input_transposes` operations use the selected program
and numerical policy. A `MatrixExecutionPlan` owns a bounded pool of reusable workspaces; the
returned replay owns its leased workspace until completion or recycling.
The plan refuses another queue operation when every workspace is leased.
Raw program execution and manually managed workspaces remain available for
advanced callers.

## Consequences

Callers use the operation on its owning value and the superseded free
pending and selected-replay entry points disappear. Explicit saved inputs,
compiled epilogues and transfers retain their distinct contracts. No new
copy, device transfer, dispatch or observation is introduced by the migration.

## Alternatives considered

Keeping wrappers would leave parallel interfaces and require future
features to choose between them. Combining pending and saved owners into a
single consuming method would hide their different rights to advance a job.
