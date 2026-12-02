# 327. Callers request a general SIMD execution domain

Status: Accepted — 2026-12-01. Extends
[0323](0323-simd-qualifies-an-ordinary-array.md) with explicit vector lowering
and admission rules for requested computations.

## Context

An ordinary array interface lets a caller select SIMD without requiring a
library author to expose hardware vector types. Retaining that request through
specialization is necessary but insufficient: a scalar loop and a vectorization
hint can still produce scalar execution when the backend declines the request.
Granting explicit vector lowering only to recognized collection implementations
would make equivalent user-written loops second-class implementations.

## Decision

`@simd` requests a compiler-driven execution domain for ordinary array values.
It changes neither logical type identity nor storage, scalar alignment, ABI,
ownership, copying or settlement. Ordinary functions accept qualified and
unqualified arrays through the same interfaces.

Requested data-parallel computations must lower to explicit vector operations
independently of LLVM's loop and SLP vectorizers, including any separate forced
vectorization preparation. An unsupported requested computation produces a
source-located compilation diagnostic identifying the blocking operation and
transitive call path. Failure to lower is not evidence that a loop is sequential.

Scalar bookkeeping, uniform calculations, proved sequential computations,
remainder handling and semantics-preserving hardware legalization remain
permitted. Opaque transport across an ordinary ABI does not itself request
vector execution inside an unavailable body. An opaque or effectful callback
inside requested numerical work must have a proved vector-compatible
implementation or be diagnosed.

A proved vector implementation may guard runtime memory conditions such as
borrowed extents and overlap. A guard must establish the bounds and
independence needed by that vector implementation. If it fails, the original
scalar traversal preserves access and failure order. When the guard passes,
complete packets execute explicitly and the remainder follows scalar semantics.
A lifted loop with a lane-dependent exit retains each lane's state and result
until that lane exits. Packets may bound speculative loop work before committing
stores. If a checked operation fails or a helper exhausts the budget, the packet
discards staged writes and resumes the original traversal at the first
uncommitted element. Replay can complete successfully or report the original
source failure. A failed compile-time admission still requires a diagnostic.

Admission follows resolved semantics, retained execution requests, dataflow,
memory provenance and dependencies, control flow, and available function bodies.
No library name, declaration identity, signature, fixed local/block count or
predetermined instruction sequence grants admission. Indexed loops, lending
loops and collection implementations consume the same infrastructure.
Compiler-internal primitive operations and optimization patterns remain valid;
an optimization pattern cannot define access to the execution domain.

Request propagation remains separate from legality, uniformity, transitive
function lifting and target planning. Analyses retain immutable side tables
keyed by the MIR identities they describe. A vector plan must account for every
skipped control operation, state change, memory access and possible failure.
After target-independent admission, the planner selects a fixed vector width
using costs for the compilation target. Width is a backend fact. Source
specialization and logical TypeIds remain independent of it. The target tuple
and a digest of the admitted body bind the planner request and reply. Native
conformance outcomes key on emitted IR, the toolchain stamps and the
compilation target.

The target planner selects one packet width and reports LLVM's interleave
allowance. A separate scheduling proof can stage a verified composition
of repeated numerical calls or interleave independent packets of a divergent
helper. When a proved bounded count fits its integer destination and the
target allows at least four packets, the region may group four packets
as two vectors for LLVM to legalize. Every schedule must preserve the
same admitted accesses and scalar semantics.

SIMD analysis, lowering and execution planning remain architecture-independent.
Vector widths, interleaving, register availability, instruction costs and other
hardware-dependent profitability facts come from MLIR and LLVM for the
compilation target. The compiler contains no architecture-specific width or
interleave defaults, register counts, latency tables or scheduling policies;
the machine running the compiler does not select a cross-compilation plan.

Prefer existing MLIR and LLVM transformations when they preserve the execution
contract. Automatic-vectorizer independence does not prohibit backend inlining,
unrolling, scheduling, legalization or register allocation. A generic planner
consuming LLVM target information is justified only where existing optimization
infrastructure does not provide the required behavior.

Vector execution preserves scalar rounding, NaN representation obligations,
checked arithmetic, bounds, operand evaluation, ownership and aliasing behavior.
Inactive lanes cannot introduce accesses or failures. Checked computations must
preserve the first observable failing iteration and operation. Strict reductions
cannot reassociate; independent output axes may vectorize while maintaining
each output's ordered contraction. Destination forwarding needs its own proof
of snapshot, initialization, ownership and failure equivalence.

## Consequences

Library authors write ordinary functions; library consumers choose SIMD. The
compiler must infer uniform and varying values, lift eligible helper bodies,
and prove independence without requiring SIMD-specific library APIs. This is
more compiler work than directive-based vectorization and requires explicit
diagnostics for unsupported requested regions.

Indexed and lending loops, fresh ordinary destinations, nested helpers and
captured values require the same legality and lifting rules as collection
operations. Checked failures and control flow constrain which schedules are
valid. Target widths and schedules need representative measurements; one
workload cannot establish a universal execution strategy. Inspecting live
vector computations before automatic vectorization distinguishes deliberate
vector construction from backend optimization.

## Alternatives considered

- A distinct public SIMD collection type: prevents unchanged ordinary array APIs
  from expressing the caller's execution choice.
- LLVM vectorization hints or forced passes alone: cannot establish explicit
  vector construction independent of those passes.
- Privileged collection intrinsics: exclude equivalent user implementations.
- Silent scalar fallback for unsupported requested numerical work: makes the
  execution request unverifiable without inspecting generated code.
- Target widths in the representation-propagation solver: mixes source request
  identity with hardware planning and multiplies source contexts unnecessarily.
- Hardware-specific scheduling tables or architecture switches in lowering:
  duplicate backend knowledge and replace the selected target's information
  with assumptions the language compiler would have to maintain separately.
- Unconditionally selecting one execution schedule: optimizes one workload's
  instruction dependencies or locality at the expense of others.
