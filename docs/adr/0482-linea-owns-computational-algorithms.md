# 482. Linea owns computational algorithms

Status: Accepted, 2026-12-31. Supersedes only the handwritten specializations
in [0372](0372-recorded-gelu-admits-a-qualified-gaussian-cdf-algorithm.md),
[0373](0373-recorded-causal-softmax-admits-qualified-row-algorithms.md),
[0374](0374-recorded-layer-normalization-admits-qualified-row-algorithms.md),
[0377](0377-native-compensated-sums-preserve-ordered-prefixes.md),
[0378](0378-native-philox-uses-explicit-checked-entry-sources.md),
[0397](0397-native-ordered-sums-preserve-scalar-prefixes.md),
[0398](0398-native-ordered-sum-prefixes-group-loads.md),
[0404](0404-ordered-softmax-adjoint-fallback-parallelizes-rounded-products.md),
[0458](0458-excluded-softmax-weights-do-not-advance-compensation.md),
[0475](0475-native-layer-normalization-preserves-ordered-forward-statistics.md)
and [0476](0476-native-softmax-preserves-ordered-probability-statistics.md).
Supersedes the Apple CPU provider and
independently contracted CPU adjoints in [0364](0364-matrix-products-select-a-numerical-contract.md).
Preserves its numerical contracts and the ordering requirements of
[0452](0452-strict-recorded-contractions-preserve-live-adjoint-seeds.md).

## Context

The CPU library already expressed GELU, masked softmax, matrix contraction
and compensated gradient norms. Adding separate C implementations gave
different targets separate places to maintain coefficients, masks and
exceptional values. Granting individual library methods access to raw
addresses made the safety boundary depend on a mathematical operation.

## Decision

Write each expressible algorithm once in Linea. Before proposing native
computation, identify the precise missing language capability, show why
existing safe operations fail and improve the general capability first.
Poor generated code calls for a compiler or lowering change. The same
capability must be available to ordinary Linea programs under the same
ownership, bounds, initialization, aliasing and lifetime rules.

The compiler recognizes general operations and their contracts. It must
never grant raw access or special semantics by the name of a numerical
library algorithm. Preserve shape and ownership facts through lowering.
Target-specific instruction selection belongs to compiler backends.
CPU and GPU applications share a source computation wherever their
contracts permit. Device-specific cooperation requires general device
operations. A second implementation may serve as a test oracle outside
production execution.

Accelerated remains the default. Strict remains explicit. A difference
between policies must follow from a documented numerical contract or
capability. Neither selects an implementation language. CPU products now
use the ordered Linea path for both policies. The same holds for their
adjoints, including shared operands and live seeds. Gradient norms use
the ordered compensated Linea reduction. GELU and masked softmax use
their Linea scalar and row implementations. The GPU uses the ordinary
split map, ordered axis reduction and composed normalization operations.
The compiler no longer identifies private activation, normalization or
addition callbacks to substitute another implementation. SIMD square
roots use the scalar environment boundary for each lane.

Keep the trusted boundary small. Foundational libraries, OS interfaces
and GPU driver bindings are permitted. Prefer direct, checked Linea FFI.
An optional computational provider must be isolated, identifiable and
have an independent Linea implementation. Moving an algorithm into an
external library does not count as migration. Native dependencies require
a documented capability gap, safety contract, migration path and tests.
Legacy implementations are migration work, not precedent for additions.

The [native migration inventory](../native-runtime.md) records the duties,
replacement paths and regression requirements for the remaining functions.
The build source tests check the reviewed native inventory and compiler
authority boundaries in `build/native-boundary.txt`. Review every change
to that inventory against this decision. Classify the responsibility and
record the capability gap, replacement and regression evidence before
changing an entry. The inventory records source identity, not a line limit.
Removing a dependency removes its entry.

## Consequences

The CPU library no longer needs BLAS loading, native operand classification,
projection counters or vector-specific activation and normalization calls.
The portable path may take longer. Numerical results, checked publication
and deterministic ordering remain binding. A timing target cannot justify
duplicating the algorithm.

The migration starts with computation and proceeds through checked memory,
atomics, synchronization, scheduling, filesystem and platform bindings.
Implement development tools and compiler components in Linea as the language
can express them. The Zig compiler bootstraps the first Linea compiler.
Successive self-builds must agree on language behavior and reproduce outputs
where the build contract permits. Self-hosting and reducing native facilities
are separate milestones.

## Alternatives considered

Keeping a handwritten implementation per target makes each numerical change
and safety proof depend on several independently maintained versions.
Special-casing library functions in semantic analysis gives their authors
privileges unavailable to other developers. A native line-count limit alone
would reward moving the same computation into an opaque dependency.
